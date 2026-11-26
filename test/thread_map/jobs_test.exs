defmodule ThreadMap.JobsTest do
  # Uses the application's single Jobs queue.
  use ExUnit.Case, async: false

  alias ThreadMap.{Details, Factory, Jobs}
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
    assert_receive {:cleanup_done, %{"final" => true, "ideas" => ideas}}
    assert length(ideas) == 3

    assert {:ok, _thread, graph} = wait_for_result(job_id)
    assert length(graph.ideas) == 3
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
    assert {:ok, _, _} = wait_for_result(second)
  end

  test "a failed fetch broadcasts the reason", %{thread: thread} do
    {_job_id, _} = submit(thread, fetch: fn _ -> {:error, :not_found} end)
    assert_receive {:failed, :not_found}
  end

  test "details load members, verified excerpts and a cached summary", %{thread: thread} do
    {job_id, _} = submit(thread)
    assert_receive {:cleanup_done, _}
    {:ok, _thread, graph} = wait_for_result(job_id)
    idea = Enum.find(graph.ideas, &(&1.claim == "Remote work hurts mentoring."))

    assert {:ok, %{members: [%{author: "alice", permalink: permalink}]}} =
             Details.members(job_id, idea.id)

    assert permalink =~ "c1"

    assert {:ok, excerpts} = Details.excerpts(job_id, idea.id)

    assert Enum.map(excerpts, & &1.text) |> Enum.sort() == [
             "It really does.",
             "Remote work hurts mentoring."
           ]

    assert {:ok, "Summary of 1 comments."} = Details.summary(job_id, idea.id)
    count = Scripted.call_count()
    assert {:ok, "Summary of 1 comments."} = Details.summary(job_id, idea.id)
    assert Scripted.call_count() == count
  end

  defp wait_for_result(job_id, attempts \\ 50) do
    case Jobs.result(job_id) do
      :error when attempts > 0 ->
        Process.sleep(10)
        wait_for_result(job_id, attempts - 1)

      result ->
        result
    end
  end
end
