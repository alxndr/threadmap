defmodule ThreadMap.Budget do
  @moduledoc """
  A daily budget of Jev input tokens, so a public deployment cannot spend more
  than a set amount a day (ADR 0018). Jev bills input tokens only.

  Two numbers count against the day's limit:

    * tokens **used**: every Jev response reports its input tokens, and
      `record/1` adds them to today's total (UTC);
    * tokens **reserved**: before a run starts, `reserve/2` sets aside an
      estimate for it (`estimate/1`), and refuses the run if used + reserved +
      the estimate would pass the limit. `release/1` frees it when the run ends.

  A running job's tokens count twice until it ends (in its reservation and as
  used), which errs on the side of refusing. Counts live in memory: a restart
  starts the day from zero, which can let through up to one more day's budget.
  """

  use GenServer

  @table __MODULE__
  # Measured: see estimate/1.
  @tokens_per_comment 6_000
  # placeholder default, about $1 a day at $0.042 per million input tokens
  @default_daily_tokens 25_000_000

  def start_link(opts),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "The day's token limit, from `config :thread_map, :daily_token_budget`."
  def daily_limit,
    do: Application.get_env(:thread_map, :daily_token_budget, @default_daily_tokens)

  @doc """
  Tokens a run over this many comments is expected to use. Measured on real
  threads: about #{@tokens_per_comment} input tokens per comment, across
  matching, reconciliation, labels and key points.
  """
  def estimate(comment_count), do: comment_count * @tokens_per_comment

  @doc "How many comments today's remaining budget covers."
  def affordable_comments(server \\ __MODULE__), do: div(remaining(server), @tokens_per_comment)

  @doc "Adds tokens a Jev response reported to today's total. Cheap; safe from any process."
  def record(tokens) when is_integer(tokens) and tokens > 0 do
    :ets.update_counter(@table, {:used, Date.utc_today()}, tokens, {{:used, Date.utc_today()}, 0})
    :ok
  rescue
    # the budget is not running (some tests, scripts): nothing to count
    ArgumentError -> :ok
  end

  def record(_tokens), do: :ok

  @doc "Tokens used so far today (UTC). Reads the counter directly; safe from any process."
  def used_today do
    case :ets.lookup(@table, {:used, Date.utc_today()}) do
      [{_, tokens}] -> tokens
      [] -> 0
    end
  rescue
    ArgumentError -> 0
  end

  @doc "Sets aside `tokens` for `job_id`, or refuses with when the budget resets."
  @spec reserve(String.t(), non_neg_integer(), GenServer.server()) ::
          :ok | {:error, {:exhausted, DateTime.t()}}
  def reserve(job_id, tokens, server \\ __MODULE__),
    do: GenServer.call(server, {:reserve, job_id, tokens})

  @doc "Frees a run's reservation; its actual use stays counted."
  def release(job_id, server \\ __MODULE__), do: GenServer.cast(server, {:release, job_id})

  @doc "Today's limit, use, reservations, what is left, and when it resets."
  def status(server \\ __MODULE__), do: GenServer.call(server, :status)

  defp remaining(server), do: status(server).remaining

  @doc "The next UTC midnight, when the day's count starts over."
  def resets_at(now \\ DateTime.utc_now()),
    do: DateTime.new!(Date.add(DateTime.to_date(now), 1), ~T[00:00:00], "Etc/UTC")

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    {:ok, %{reservations: %{}}}
  end

  @impl true
  def handle_call({:reserve, job_id, tokens}, _from, state) do
    status = current(state)

    if tokens <= status.remaining do
      {:reply, :ok, put_in(state.reservations[job_id], tokens)}
    else
      {:reply, {:error, {:exhausted, status.resets_at}}, state}
    end
  end

  def handle_call(:status, _from, state), do: {:reply, current(state), state}

  @impl true
  def handle_cast({:release, job_id}, state),
    do: {:noreply, %{state | reservations: Map.delete(state.reservations, job_id)}}

  defp current(state) do
    today = Date.utc_today()
    prune(today)

    used =
      case :ets.lookup(@table, {:used, today}) do
        [{_, tokens}] -> tokens
        [] -> 0
      end

    reserved = state.reservations |> Map.values() |> Enum.sum()
    limit = daily_limit()

    %{
      limit: limit,
      used: used,
      reserved: reserved,
      remaining: max(limit - used - reserved, 0),
      resets_at: resets_at()
    }
  end

  # Earlier days' counts are no longer needed.
  defp prune(today) do
    :ets.select_delete(@table, [
      {{{:used, :"$1"}, :_}, [{:"=/=", :"$1", {:const, today}}], [true]}
    ])
  end
end
