defmodule ThreadMap.Jobs do
  @moduledoc """
  Runs analyses one at a time and queues the rest, since a single inference
  machine serves every job (a default awaiting confirmation in the PRD: one runs, the rest wait with a
  visible position). Each job runs as a task under `ThreadMap.JobSupervisor`,
  so a crash in one job never affects another.

  Progress is broadcast on `Phoenix.PubSub` topic `"job:<id>"`:

    * `{:queued, position}` - jobs ahead of this one (0 = running next)
    * `{:started}`
    * `{:fetched, count}` - live comments fetched
    * `{:wave_done, index, payload}`
    * `{:cleanup_done, payload}`
    * `{:failed, reason}`

  Each job reserves its estimated Jev tokens from the daily budget when it
  is submitted, and releases them when it ends (`ThreadMap.Budget`, ADR 0018);
  a job the budget cannot cover is refused.

  Nothing is kept after a run: the final payload carries everything the
  browser's popups need, and the browser stores it (ADR 0009). Nothing is
  written to disk (ADR 0002).
  """

  use GenServer

  require Logger

  alias ThreadMap.{Pipeline, Tree}

  # Comments analyzed when no budget is given: the same per-run cap the
  # page applies (ADR 0018).
  @default_budget 1_000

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

  Returns `{:ok, job_id, position}`, where position counts jobs ahead, or
  `{:error, {:exhausted, resets_at}}` when today's budget cannot cover the
  job's estimate.
  """
  def submit(story_id, opts \\ [], server \\ __MODULE__) do
    GenServer.call(server, {:submit, story_id, opts, self()})
  end

  @impl true
  def init(_opts), do: {:ok, %{running: nil, queue: :queue.new()}}

  @impl true
  def handle_call({:submit, story_id, opts, submitter}, _from, state) do
    job = %{
      id: Keyword.get_lazy(opts, :job_id, &new_id/0),
      story_id: story_id,
      opts: opts,
      submitter: submitter
    }

    estimate = ThreadMap.Budget.estimate(Keyword.get(opts, :budget, @default_budget))

    case ThreadMap.Budget.reserve(job.id, estimate) do
      :ok ->
        state = %{state | queue: :queue.in(job, state.queue)}
        position = :queue.len(state.queue) - 1 + if(state.running, do: 1, else: 0)
        send(self(), :advance)
        {:reply, {:ok, job.id, position}, state}

      {:error, _} = refused ->
        {:reply, refused, state}
    end
  end

  @impl true
  def handle_info(:advance, state), do: {:noreply, advance(state)}

  def handle_info({ref, _result}, %{running: %{ref: ref, id: id}} = state) do
    Process.demonitor(ref, [:flush])
    ThreadMap.Budget.release(id)
    {:noreply, advance(%{state | running: nil})}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{running: %{ref: ref, id: id}} = state) do
    Logger.error("analysis job crashed", job_id: id, reason: inspect(reason))
    ThreadMap.Budget.release(id)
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

        Pipeline.analyze(thread, pipeline_opts)
        :ok

      {:error, reason} ->
        broadcast(job.id, {:failed, reason})
        :error
    end
  end

  defp broadcast(job_id, message),
    do: Phoenix.PubSub.broadcast(ThreadMap.PubSub, topic(job_id), message)

  @doc "A fresh, unguessable job ID."
  def new_id, do: 12 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
end
