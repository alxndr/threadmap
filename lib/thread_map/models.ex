defmodule ThreadMap.Models do
  @moduledoc """
  The pipeline's single door to every model: picks the configured adapter for a
  role, caps concurrency through a `Gate` per model service, and retries
  failures with backoff. See ADR 0003.
  """

  require Logger

  alias ThreadMap.Models.Gate

  @type role :: :embedder | :matcher | :proposer | :summarizer
  @type t :: %{
          embedder: module(),
          matcher: module(),
          proposer: module(),
          summarizer: module(),
          retry_delays: [non_neg_integer()]
        }

  # Default gates by role; an adapter serving several roles from one service
  # (Jev) overrides this with gate/1 so one cap covers them all.
  @gates %{
    embedder: ThreadMap.Models.Gate.Embedder,
    matcher: ThreadMap.Models.Gate.Matcher,
    proposer: ThreadMap.Models.Gate.LocalLLM,
    summarizer: ThreadMap.Models.Gate.LocalLLM
  }

  # placeholders, tuned during the prototype
  @default_concurrency [embedder: 8, matcher: 16, local_llm: 4]
  @default_retry_delays [250, 1_000]

  @doc "The models configured for this environment."
  @spec config() :: t()
  def config do
    configured = Application.get_env(:thread_map, :models, [])

    %{
      embedder: Keyword.fetch!(configured, :embedder),
      matcher: Keyword.fetch!(configured, :matcher),
      proposer: Keyword.fetch!(configured, :proposer),
      summarizer: Keyword.fetch!(configured, :summarizer),
      retry_delays: Keyword.get(configured, :retry_delays, @default_retry_delays)
    }
  end

  @doc "Child specs for the gates, for the application supervisor."
  def gate_children do
    limits =
      Keyword.merge(
        @default_concurrency,
        Application.get_env(:thread_map, :model_concurrency, [])
      )

    [
      {ThreadMap.Models.Gate.Embedder, limits[:embedder]},
      {ThreadMap.Models.Gate.Matcher, limits[:matcher]},
      {ThreadMap.Models.Gate.LocalLLM, limits[:local_llm]}
    ]
    |> Enum.map(fn {name, max} ->
      Supervisor.child_spec({Gate, name: name, max: max}, id: name)
    end)
  end

  @doc """
  Calls `fun.(adapter_module)` for `role` inside its gate, retrying an error or a
  raise once per entry in `models.retry_delays`, sleeping that many milliseconds first.
  """
  @spec call(t(), role(), (module() -> {:ok, term()} | {:error, term()})) ::
          {:ok, term()} | {:error, term()}
  def call(models, role, fun) do
    adapter = Map.fetch!(models, role)

    attempt(
      models.retry_delays,
      fn -> Gate.run(gate_for(adapter, role), fn -> safely(fun, adapter) end) end,
      role
    )
  end

  # An adapter serving several roles from one service (Jev) names its gate, so
  # its cap covers all of them; otherwise each role uses its default gate.
  defp gate_for(adapter, role) do
    if is_atom(adapter) and Code.ensure_loaded?(adapter) and function_exported?(adapter, :gate, 1),
      do: adapter.gate(role),
      else: @gates[role]
  end

  defp attempt(delays, run, role) do
    case run.() do
      {:ok, _value} = ok ->
        ok

      {:error, reason} = error ->
        case delays do
          [] ->
            Logger.warning("model call failed after retries", role: role, reason: inspect(reason))
            error

          [delay | rest] ->
            Process.sleep(delay)
            attempt(rest, run, role)
        end
    end
  end

  defp safely(fun, adapter) do
    case fun.(adapter) do
      {:ok, _} = ok -> ok
      {:error, _} = error -> error
      other -> {:error, {:unexpected_return, other}}
    end
  rescue
    exception -> {:error, {:raised, exception}}
  end
end
