defmodule ThreadMap.BudgetTest do
  # Changes the daily limit and the shared counters, which other tests read.
  use ExUnit.Case, async: false

  alias ThreadMap.Budget

  setup do
    previous = Application.get_env(:thread_map, :daily_token_budget)
    Application.put_env(:thread_map, :daily_token_budget, 100_000)
    :ets.delete_all_objects(Budget)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:thread_map, :daily_token_budget, previous),
        else: Application.delete_env(:thread_map, :daily_token_budget)

      :ets.delete_all_objects(Budget)
    end)
  end

  test "reserves within the day's limit and refuses past it, saying when it resets" do
    assert :ok = Budget.reserve("job-a", 60_000)
    assert {:error, {:exhausted, resets_at}} = Budget.reserve("job-b", 60_000)
    assert resets_at == Budget.resets_at()
    Budget.release("job-a")
    assert :ok = Budget.reserve("job-b", 60_000)
    Budget.release("job-b")
  end

  test "tokens Jev reports count against the day, and stay counted after release" do
    Budget.record(70_000)
    assert %{used: 70_000, remaining: 30_000} = Budget.status()
    assert {:error, {:exhausted, _}} = Budget.reserve("job-c", 40_000)
    assert Budget.affordable_comments() == div(30_000, Budget.estimate(1))
  end

  test "ignores reports without a token count" do
    Budget.record(nil)
    Budget.record(0)
    assert Budget.status().used == 0
  end

  test "the day resets at the next UTC midnight" do
    assert Budget.resets_at(~U[2026-11-28 23:59:00Z]) == ~U[2026-11-29 00:00:00Z]
  end

  test "a job the budget can't cover is refused, and a finished job frees its reservation" do
    assert {:error, {:exhausted, _}} =
             ThreadMap.Jobs.submit("t1", budget: 1_000, fetch: fn _ -> {:error, :x} end)

    Phoenix.PubSub.subscribe(ThreadMap.PubSub, ThreadMap.Jobs.topic("job-small"))

    assert {:ok, "job-small", _} =
             ThreadMap.Jobs.submit("t1",
               budget: 10,
               job_id: "job-small",
               fetch: fn _ -> {:error, :not_found} end
             )

    assert_receive {:failed, :not_found}, 1_000
    _ = :sys.get_state(ThreadMap.Jobs)
    _ = :sys.get_state(Budget)
    assert Budget.status().reserved == 0
  end
end
