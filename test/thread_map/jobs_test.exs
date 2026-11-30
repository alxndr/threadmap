defmodule ThreadMap.JobsTest do
  # Uses the application's single Jobs queue.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias ThreadMap.{Budget, Factory, Jobs}
  alias ThreadMap.Fakes.Scripted

  setup do
    Scripted.put(%{
      default_relation: :rebuts,
      default_proposal: :first_sentence,
      default_same_idea: 0.0,
      default_same_claim: 0.0
    })

    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring. It really does.
        c2 bob: Juniors ramp faster remotely. We measured it.
      c3 carol: Offices cost too much.
      """)

    %{thread: thread}
  end

  defp submit(thread, opts \\ []) do
    job_id = Jobs.new_id()
    Phoenix.PubSub.subscribe(ThreadMap.PubSub, Jobs.topic(job_id))

    opts =
      opts |> Keyword.put_new(:fetch, fn _ -> {:ok, thread} end) |> Keyword.put(:job_id, job_id)

    {:ok, ^job_id, position} = Jobs.submit("t1", opts)
    {job_id, position}
  end

  test "runs a job and broadcasts progress in order", %{thread: thread} do
    {job_id, 0} = submit(thread)

    assert_receive {:started}
    assert_receive {:fetched, 3}
    assert_receive {:wave_done, 0, %{"final" => false}}
    assert_receive {:wave_done, 1, _}
    assert_receive {:cleanup_done, %{"final" => true, "ideas" => ideas, "details" => details}}
    assert length(ideas) == 3
    # the popups' data travels with the result
    assert map_size(details["comments"]) == 3
    _ = job_id
  end

  test "a second job queues behind the first and reports its position", %{thread: thread} do
    gate = self()

    slow_fetch = fn _ ->
      send(gate, :first_started)

      receive do
        :go -> {:ok, thread}
      end
    end

    {:ok, _first, 0} = Jobs.submit("t1", fetch: slow_fetch)
    assert_receive :first_started
    {second, 1} = submit(thread)

    assert_receive {:queued, 1}
    [running] = Task.Supervisor.children(ThreadMap.JobSupervisor)
    send(running, :go)

    assert_receive {:cleanup_done, _}, 2_000
    _ = second
  end

  test "a failed fetch broadcasts the reason", %{thread: thread} do
    {_job_id, _} = submit(thread, fetch: fn _ -> {:error, :not_found} end)
    assert_receive {:failed, :not_found}
  end

  describe "usage log" do
    setup do
      # Test logs show warnings only; usage lines are info.
      Logger.put_module_level(ThreadMap.Usage, :info)
      on_exit(fn -> Logger.delete_module_level(ThreadMap.Usage) end)

      previous = Application.get_env(:thread_map, :daily_token_budget)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:thread_map, :daily_token_budget, previous),
          else: Application.delete_env(:thread_map, :daily_token_budget)
      end)
    end

    # Runs a job whose fetch spends `tokens`, and waits until Jobs has handled its end.
    defp run_logged(thread, tokens) do
      test_pid = self()

      fetch = fn _ ->
        send(test_pid, {:task, self()})
        Budget.record(tokens)
        {:ok, thread}
      end

      capture_log([level: :info], fn ->
        {_job_id, _} = submit(thread, fetch: fetch, platform: :hacker_news)
        assert_receive {:task, task_pid}
        ref = Process.monitor(task_pid)
        assert_receive {:DOWN, ^ref, :process, ^task_pid, _}, 2_000
        _ = :sys.get_state(Jobs)
      end)
    end

    test "a run logs its start, then its comments and the tokens it used", %{thread: thread} do
      log = run_logged(thread, 4_500)

      assert log =~ ~r/usage run\.start job=\S+ platform=hacker_news thread=t1 requested=1000 /

      assert log =~
               ~r/usage run\.finish job=\S+ outcome=ok comments=3 tokens=4500 tokens_per_comment=1500 /
    end

    test "a refused run logs what it asked for and when the budget resets", %{thread: thread} do
      Application.put_env(:thread_map, :daily_token_budget, 0)

      log =
        capture_log([level: :info], fn ->
          assert {:error, {:exhausted, _}} =
                   Jobs.submit("t1", fetch: fn _ -> {:ok, thread} end, platform: :lobsters)
        end)

      assert log =~
               ~r/usage run\.refused platform=lobsters thread=t1 requested=1000 estimate=6000000 remaining=0 resets_at=\S+Z/
    end
  end
end
