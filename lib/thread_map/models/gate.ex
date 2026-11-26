defmodule ThreadMap.Models.Gate do
  @moduledoc """
  A counting semaphore that caps concurrent calls to one model service across
  every job, so per-comment code can stay sequential and simple while the
  pipeline runs many comments at once.

  A caller that crashes while holding a slot releases it automatically.
  """

  use GenServer

  def start_link(opts) do
    GenServer.start_link(__MODULE__, Keyword.fetch!(opts, :max),
      name: Keyword.fetch!(opts, :name)
    )
  end

  @doc "Runs `fun` once a slot is free. Runs it directly when no gate is registered under `name`."
  def run(name, fun) do
    case GenServer.whereis(name) do
      nil ->
        fun.()

      _pid ->
        :ok = GenServer.call(name, :acquire, :infinity)

        try do
          fun.()
        after
          GenServer.cast(name, {:release, self()})
        end
    end
  end

  @impl true
  def init(max), do: {:ok, %{max: max, active: %{}, waiting: :queue.new()}}

  @impl true
  def handle_call(:acquire, {pid, _tag} = from, state) do
    if map_size(state.active) < state.max do
      {:reply, :ok, grant(state, pid)}
    else
      {:noreply, %{state | waiting: :queue.in(from, state.waiting)}}
    end
  end

  @impl true
  def handle_cast({:release, pid}, state), do: {:noreply, state |> drop(pid) |> admit_next()}

  @impl true
  def handle_info({:DOWN, _ref, :process, pid, _reason}, state) do
    waiting = :queue.filter(fn {waiting_pid, _tag} -> waiting_pid != pid end, state.waiting)
    {:noreply, %{state | waiting: waiting} |> drop(pid) |> admit_next()}
  end

  defp grant(state, pid), do: put_in(state.active[pid], Process.monitor(pid))

  defp drop(state, pid) do
    case Map.pop(state.active, pid) do
      {nil, _} ->
        state

      {monitor_ref, active} ->
        Process.demonitor(monitor_ref, [:flush])
        %{state | active: active}
    end
  end

  defp admit_next(state) do
    with true <- map_size(state.active) < state.max,
         {{:value, {pid, _tag} = from}, waiting} <- :queue.out(state.waiting) do
      GenServer.reply(from, :ok)
      admit_next(grant(%{state | waiting: waiting}, pid))
    else
      _ -> state
    end
  end
end
