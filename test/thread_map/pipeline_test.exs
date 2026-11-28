defmodule ThreadMap.PipelineTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.{Factory, Generators, Pipeline, Tree}
  alias ThreadMap.Fakes.Scripted

  @models ThreadMap.Models.config()

  defp analyze(thread, opts \\ []) do
    test_pid = self()

    Pipeline.analyze(
      thread,
      Keyword.merge(
        [models: @models, notify: &send(test_pid, {:event, &1}), concurrency: 4],
        opts
      )
    )
  end

  setup do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: No, our juniors ramped faster remotely.
          c3 alice: Only because you had written docs.
          c4 carol: Exactly.
        c5 dave: Exactly.
      c6 erin: Offices cost too much.
      """)
      |> Tree.prune()

    %{thread: thread}
  end

  defp script(overrides \\ %{}) do
    Map.merge(
      %{
        relations: %{"c2" => :rebuts, "c3" => :rebuts, "c4" => :supports, "c5" => :supports},
        proposals: %{
          "c1" => ["Remote work hurts mentoring."],
          "c2" => ["Juniors ramp faster remotely."],
          "c3" => ["Written docs explain remote success."],
          "c6" => ["Offices cost too much."]
        },
        same_idea: %{
          {"c4", "Juniors ramp faster remotely."} => 0.9,
          {"c5", "Remote work hurts mentoring."} => 0.9
        },
        default_same_idea: 0.1,
        default_same_claim: 0.1
      },
      overrides
    )
  end

  test "a thread with three depth levels produces three wave events, then cleanup", %{
    thread: thread
  } do
    Scripted.put(script())
    graph = analyze(thread)

    assert_received {:event, {:wave_done, 0, %{"final" => false}}}
    assert_received {:event, {:wave_done, 1, %{"final" => false}}}
    assert_received {:event, {:wave_done, 2, %{"final" => false}}}
    assert_received {:event, {:cleanup_done, %{"final" => true}}}
    refute_received {:event, {:wave_done, 3, _}}

    claims = graph.ideas |> Enum.map(& &1.claim) |> Enum.sort()

    assert claims == [
             "Juniors ramp faster remotely.",
             "Offices cost too much.",
             "Remote work hurts mentoring.",
             "Written docs explain remote success."
           ]

    mentoring = Enum.find(graph.ideas, &(&1.claim == "Remote work hurts mentoring."))
    juniors = Enum.find(graph.ideas, &(&1.claim == "Juniors ramp faster remotely."))

    # supporting replies joined their parents' ideas
    assert mentoring.comment_ids == MapSet.new(["c1", "c5"])
    assert juniors.comment_ids == MapSet.new(["c2", "c4"])

    # rebuttals became edges
    assert Enum.any?(
             graph.edges,
             &(&1.from == juniors.id and &1.to == mentoring.id and &1.type == :rebuts)
           )

    assert graph.failed == 0
  end

  test "events arrive in order", %{thread: thread} do
    Scripted.put(script())
    analyze(thread)

    events = collect_events()
    assert Enum.map(events, &elem(&1, 0)) == [:wave_done, :wave_done, :wave_done, :cleanup_done]
    assert events |> Enum.take(3) |> Enum.map(&elem(&1, 1)) == [0, 1, 2]
  end

  @tag capture_log: true
  test "a call that fails once and then succeeds is matched normally", %{thread: thread} do
    Scripted.put(script(%{failures: %{"c6" => 1}}))
    graph = analyze(thread)

    assert graph.failed == 0
    assert Enum.any?(graph.ideas, &(&1.claim == "Offices cost too much."))
  end

  @tag capture_log: true
  test "a comment whose calls always fail is counted as failed; every other comment lands", %{
    thread: thread
  } do
    Scripted.put(script(%{failures: %{"c6" => :always}}))
    graph = analyze(thread)

    assert graph.failed == 1
    refute Map.has_key?(graph.assignments, "c6")
    assert map_size(graph.assignments) == 5
    refute Enum.any?(graph.ideas, &MapSet.member?(&1.comment_ids, "c6"))
  end

  test "bare negations with no substantive sibling form a Disagrees idea that rebuts" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: No.
        c3 carol: Wrong.
      """)
      |> Tree.prune()

    Scripted.put(%{
      relations: %{"c2" => :rebuts, "c3" => :rebuts},
      proposals: %{
        "c1" => ["Remote work hurts mentoring."],
        "c2" => :no_substance,
        "c3" => :no_substance
      },
      default_same_idea: 0.1,
      default_same_claim: 0.1
    })

    graph = analyze(thread)
    disagrees = Enum.find(graph.ideas, &(&1.claim == "Disagrees: Remote work hurts mentoring."))
    assert disagrees.comment_ids == MapSet.new(["c2", "c3"])
    assert [%{from: from, type: :rebuts, reply_count: 2}] = graph.edges
    assert from == disagrees.id
  end

  test "cleanup merges duplicate ideas across waves and labels survivors", %{thread: thread} do
    Scripted.put(
      script(%{
        same_claim: %{
          {"Remote work hurts mentoring.", "Written docs explain remote success."} => 0.9
        },
        labels: %{"Remote work hurts mentoring." => "Mentoring suffers remotely"}
      })
    )

    graph = analyze(thread)
    assert length(graph.ideas) == 3
    merged = Enum.find(graph.ideas, &(&1.claim == "Remote work hurts mentoring."))
    assert MapSet.member?(merged.comment_ids, "c3")
    assert merged.label == "Mentoring suffers remotely"
  end

  defp collect_events(acc \\ []) do
    receive do
      {:event, event} -> collect_events([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "context/2" do
    setup do
      thread =
        Factory.tree("""
        c1 alice: Remote work hurts mentoring.
          c2 bob: No, written docs help juniors more.
            c3 alice: Docs never answer the question a junior actually has.
            c4 carol: Docs rot within a year.
              c5 carol: Even the good ones.
        """)
        |> Pipeline.mark_quotes()

      %{thread: thread}
    end

    test "a comeback carries the replier's earlier comment", %{thread: thread} do
      context = Pipeline.context(thread, "c3")
      assert context.parent_text == "No, written docs help juniors more."
      assert context.earlier_own_text == "Remote work hurts mentoring."
    end

    test "other replies carry no earlier comment", %{thread: thread} do
      # c4 is by someone else; c5 answers its own author's comment directly
      assert Pipeline.context(thread, "c4").earlier_own_text == nil
      assert Pipeline.context(thread, "c5").earlier_own_text == nil
      assert Pipeline.context(thread, "c2").earlier_own_text == nil
      assert Pipeline.context(thread, "c1").earlier_own_text == nil
    end

    test "deleted authors never count as the same person" do
      thread =
        Factory.tree("""
        c1 alice: Remote work hurts mentoring.
          c2 bob: No, written docs help juniors more.
            c3 alice: Docs never answer the question a junior actually has.
        """)
        |> then(fn thread ->
          without_author = fn comments, id -> Map.update!(comments, id, &%{&1 | author: nil}) end
          %{thread | comments: thread.comments |> without_author.("c1") |> without_author.("c3")}
        end)
        |> Pipeline.mark_quotes()

      assert Pipeline.context(thread, "c3").earlier_own_text == nil
    end
  end

  describe "properties over random threads" do
    @describetag capture_log: true

    defp random_script do
      %{
        default_relation: :rebuts,
        default_proposal: :first_sentence,
        default_same_idea: 0.0,
        default_same_claim: 0.0
      }
    end

    property "edges are real reply pairs, never self-loops, never from supporting replies" do
      check all thread <- Generators.thread(max_depth: 4),
                relation <- member_of([:rebuts, :supports, :asks]),
                max_runs: 30 do
        Scripted.put(%{random_script() | default_relation: relation})
        thread = Tree.prune(thread)
        graph = analyze(thread, notify: fn _ -> :ok end)

        for edge <- graph.edges do
          refute edge.from == edge.to

          for {reply_id, parent_id} <- edge.reply_pairs do
            assert thread.comments[reply_id].parent_id == parent_id
            refute graph.assignments[reply_id].relation == :supports
          end
        end

        for idea <- graph.ideas, do: assert(MapSet.size(idea.comment_ids) > 0)
      end
    end

    property "the same inputs and fakes yield byte-identical payloads" do
      check all thread <- Generators.thread(max_depth: 4), max_runs: 20 do
        Scripted.put(random_script())
        thread = Tree.prune(thread)

        first =
          thread
          |> analyze(notify: fn _ -> :ok end)
          |> then(&ThreadMap.Payload.build(thread, &1, true))

        second =
          thread
          |> analyze(notify: fn _ -> :ok end, concurrency: 1)
          |> then(&ThreadMap.Payload.build(thread, &1, true))

        assert JSON.encode!(first) == JSON.encode!(second)
      end
    end
  end
end
