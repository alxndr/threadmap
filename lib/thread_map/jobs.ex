defmodule ThreadMap.Jobs do
  @moduledoc """
  Runs analyses one at a time and queues the rest, since a single inference
  machine serves every job (spec default: one runs, the rest wait with a
  visible position). Each job runs as a task under `ThreadMap.JobSupervisor`,
  so a crash in one job never affects another.

  Progress is broadcast on `Phoenix.PubSub` topic `"job:<id>"`:

    * `{:queued, position}` - jobs ahead of this one (0 = running next)
    * `{:started}`
    * `{:fetched, count}` - live comments fetched
    * `{:wave_done, index, payload}`
    * `{:cleanup_done, payload}`
    * `{:failed, reason}`

  Finished results are kept in memory for #{div(3_600_000, 60_000)} minutes so the detail
  panel can load members, excerpts and summaries. Nothing is written to disk
  (ADR 0002).
  """

  use GenServer

  require Logger

  alias ThreadMap.{Pipeline, Tree}

  @results :thread_map_job_results
  # placeholder: how long a finished result stays available to the detail panel
  @result_ttl_ms 3_600_000
  # PRD F1: threads up to 10,000 comments
  @default_budget 10_000

  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  def topic(job_id), do: "job:" <> job_id

  @doc """
  Queues an analysis of `story_id`. Options:

    * `:budget` - live comments to analyze, filled breadth-first (default #{@default_budget})
    * `:fetch` - `fn story_id -> {:ok, thread} | {:error, reason} end` (default: the HN source)
    * `:pipeline_opts` - passed to `ThreadMap.Pipeline.analyze/2`
    * `:job_id` - an ID from `new_id/0`; subscribe to its topic before
      submitting so no event is missed

  Returns `{:ok, job_id, position}`, where position counts jobs ahead.
  """
  def submit(story_id, opts \\ [], server \\ __MODULE__) do
    GenServer.call(server, {:submit, story_id, opts, self()})
  end

  @doc "The finished `{thread, graph}` for a job, if still held."
  def result(job_id) do
    case :ets.lookup(@results, job_id) do
      [{^job_id, thread, graph, _finished_at}] -> {:ok, thread, graph}
      [] -> :error
    end
  end

  @doc "Replaces a held result's graph, for example after a summary is written."
  def update_graph(job_id, graph) do
    case :ets.lookup(@results, job_id) do
      [{^job_id, thread, _graph, finished_at}] ->
        :ets.insert(@results, {job_id, thread, graph, finished_at})

      [] ->
        false
    end
  end

  @impl true
  def init(_opts) do
    if :ets.whereis(@results) == :undefined do
      :ets.new(@results, [:named_table, :public, :set, read_concurrency: true])
    end

    {:ok, %{running: nil, queue: :queue.new()}}
  end

  @impl true
  def handle_call({:submit, story_id, opts, submitter}, _from, state) do
    purge_expired()

    job = %{
      id: Keyword.get_lazy(opts, :job_id, &new_id/0),
      story_id: story_id,
      opts: opts,
      submitter: submitter
    }

    state = %{state | queue: :queue.in(job, state.queue)}
    position = :queue.len(state.queue) - 1 + if(state.running, do: 1, else: 0)
    send(self(), :advance)
    {:reply, {:ok, job.id, position}, state}
  end

  @impl true
  def handle_info(:advance, state), do: {:noreply, advance(state)}

  def handle_info({ref, _result}, %{running: %{ref: ref}} = state) do
    Process.demonitor(ref, [:flush])
    {:noreply, advance(%{state | running: nil})}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{running: %{ref: ref, id: id}} = state) do
    Logger.error("analysis job crashed", job_id: id, reason: inspect(reason))
    broadcast(id, {:failed, :crashed})
    {:noreply, advance(%{state | running: nil})}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp advance(%{running: nil} = state) do
    case :queue.out(state.queue) do
      {{:value, job}, queue} ->
        task = Task.Supervisor.async_nolink(ThreadMap.JobSupervisor, fn -> run(job) end)
        announce_positions(queue, 1)
        %{state | running: %{id: job.id, ref: task.ref}, queue: queue}

      {:empty, _} ->
        state
    end
  end

  defp advance(state) do
    announce_positions(state.queue, 1)
    state
  end

  defp announce_positions(queue, ahead) do
    queue
    |> :queue.to_list()
    |> Enum.with_index(ahead)
    |> Enum.each(fn {job, position} -> broadcast(job.id, {:queued, position}) end)
  end

  defp run(job) do
    # The submitter is this job's logical caller; recording it lets test fakes
    # and stubs owned by the submitting process answer calls made here.
    Process.put(:"$callers", [job.submitter | Process.get(:"$callers", [])])
    broadcast(job.id, {:started})

    fetch = Keyword.get(job.opts, :fetch, &ThreadMap.Sources.HackerNews.fetch/1)

    case fetch.(job.story_id) do
      {:ok, thread} ->
        broadcast(job.id, {:fetched, thread.total_count})
        budget = Keyword.get(job.opts, :budget, @default_budget)
        thread = thread |> Tree.prune() |> Tree.select(budget)

        pipeline_opts =
          job.opts
          |> Keyword.get(:pipeline_opts, [])
          |> Keyword.put(:notify, &broadcast(job.id, &1))

        graph = Pipeline.analyze(thread, pipeline_opts)

        :ets.insert(
          @results,
          {job.id, Pipeline.mark_quotes(thread), graph, System.monotonic_time(:millisecond)}
        )

        :ok

      {:error, reason} ->
        broadcast(job.id, {:failed, reason})
        :error
    end
  end

  defp broadcast(job_id, message),
    do: Phoenix.PubSub.broadcast(ThreadMap.PubSub, topic(job_id), message)

  defp purge_expired do
    cutoff = System.monotonic_time(:millisecond) - @result_ttl_ms
    :ets.select_delete(@results, [{{:_, :_, :_, :"$1"}, [{:<, :"$1", cutoff}], [true]}])
  end

  @doc "A fresh, unguessable job ID."
  def new_id, do: 12 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
end
