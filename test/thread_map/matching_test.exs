defmodule ThreadMap.MatchingTest do
  use ExUnit.Case, async: true

  import Mox

  alias ThreadMap.Matching
  alias ThreadMap.Models.Context
  alias ThreadMap.Types.{Comment, Idea}

  setup :verify_on_exit!

  @models %{
    embedder: ThreadMap.EmbedderMock,
    matcher: ThreadMap.MatcherMock,
    proposer: ThreadMap.ProposerMock,
    summarizer: ThreadMap.SummarizerMock,
    retry_delays: []
  }

  @mentoring %Idea{
    id: 1,
    claim: "Remote work hurts mentoring",
    embedding: ThreadMap.Vectors.pack([1.0, 0.0, 0.0])
  }
  @docs %Idea{
    id: 2,
    claim: "Written docs fix mentoring",
    embedding: ThreadMap.Vectors.pack([0.0, 1.0, 0.0])
  }
  @cost %Idea{
    id: 3,
    claim: "Offices cost too much",
    embedding: ThreadMap.Vectors.pack([0.0, 0.0, 1.0])
  }

  defp comment(id, parent_id, own_text \\ "Some substantive words here.") do
    %Comment{
      id: id,
      parent_id: parent_id,
      depth: if(parent_id, do: 2, else: 1),
      own_text: own_text,
      text: own_text
    }
  end

  defp context(comment),
    do: %Context{comment_id: comment.id, own_text: comment.own_text, title: "Remote work"}

  defp probabilities(label),
    do: Map.put(%{rebuts: 0.0, supports: 0.0, extends: 0.0, asks: 0.0}, label, 0.9)

  test "a top-level comment matching an idea attaches and never classifies or proposes" do
    top = comment("c1", nil)

    expect(ThreadMap.EmbedderMock, :embed, fn [_] -> {:ok, [[1.0, 0.0, 0.0]]} end)

    expect(ThreadMap.MatcherMock, :same_idea, 3, fn _ctx, claim ->
      {:ok, if(claim == @mentoring.claim, do: 0.91, else: 0.1)}
    end)

    assert {:ok, result} = Matching.match(top, context(top), [@mentoring, @docs, @cost], @models)
    assert result.assignment.relation == :top_level
    assert result.assignment.idea_ids == [1]
    assert result.proposal == nil
  end

  test "a supporting reply scoring 0.8 on its parent's idea joins it with no embedding call" do
    reply = comment("c2", "c1")

    expect(ThreadMap.MatcherMock, :classify_relation, fn _ -> {:ok, probabilities(:supports)} end)

    expect(ThreadMap.MatcherMock, :same_idea, fn _ctx, "Remote work hurts mentoring" ->
      {:ok, 0.8}
    end)

    assert {:ok, result} =
             Matching.match(reply, context(reply), [@mentoring, @docs], @models,
               parent_idea_ids: [1]
             )

    assert result.assignment.relation == :supports
    assert result.assignment.idea_ids == [1]
  end

  test "a supporting reply scoring 0.5 on its parent's ideas falls through to the shortlist" do
    reply = comment("c2", "c1")

    expect(ThreadMap.MatcherMock, :classify_relation, fn _ -> {:ok, probabilities(:supports)} end)
    # the parent's idea in the supports step, then only the new shortlisted idea:
    # the parent's score is reused rather than asked for twice
    expect(ThreadMap.MatcherMock, :same_idea, 2, fn _ctx, claim ->
      {:ok, if(claim == @docs.claim, do: 0.75, else: 0.5)}
    end)

    expect(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[0.0, 1.0, 0.0]]} end)

    assert {:ok, result} =
             Matching.match(reply, context(reply), [@mentoring, @docs], @models,
               parent_idea_ids: [1]
             )

    assert result.assignment.idea_ids == [2]
  end

  test "a comment scoring 0.7 and 0.9 on two ideas attaches to both" do
    top = comment("c1", nil)

    expect(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[1.0, 1.0, 0.0]]} end)

    expect(ThreadMap.MatcherMock, :same_idea, 3, fn _ctx, claim ->
      {:ok, %{@mentoring.claim => 0.7, @docs.claim => 0.9, @cost.claim => 0.2}[claim]}
    end)

    assert {:ok, result} = Matching.match(top, context(top), [@mentoring, @docs, @cost], @models)
    assert result.assignment.idea_ids == [1, 2]
  end

  test "a score of exactly 0.67 attaches; 0.669 leads to a proposal" do
    top = comment("c1", nil)

    stub(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[1.0, 0.0, 0.0]]} end)
    expect(ThreadMap.MatcherMock, :same_idea, fn _, _ -> {:ok, 0.67} end)

    assert {:ok, %{assignment: %{idea_ids: [1]}}} =
             Matching.match(top, context(top), [@mentoring], @models)

    expect(ThreadMap.MatcherMock, :same_idea, fn _, _ -> {:ok, 0.669} end)
    expect(ThreadMap.ProposerMock, :propose, fn _ -> {:ok, ["A new claim."]} end)
    assert {:ok, result} = Matching.match(top, context(top), [@mentoring], @models)
    assert result.assignment.idea_ids == []
    assert result.proposal == ["A new claim."]
  end

  test "the parent's ideas are scored even when the embedding ranks them last" do
    reply = comment("c2", "c1")

    many =
      for n <- 10..19,
          do: %Idea{id: n, claim: "Idea #{n}", embedding: ThreadMap.Vectors.pack([1.0, 0.0, 0.0])}

    expect(ThreadMap.MatcherMock, :classify_relation, fn _ -> {:ok, probabilities(:rebuts)} end)
    expect(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[1.0, 0.0, 0.0]]} end)

    test_pid = self()

    expect(ThreadMap.MatcherMock, :same_idea, 9, fn _ctx, claim ->
      send(test_pid, {:scored, claim})
      {:ok, 0.1}
    end)

    expect(ThreadMap.ProposerMock, :propose, fn _ -> {:ok, ["Counterpoint."]} end)

    Matching.match(reply, context(reply), [@cost | many], @models, parent_idea_ids: [3])
    assert_received {:scored, "Offices cost too much"}
  end

  test "only the snapshot's ideas are candidates" do
    # Ideas proposed earlier in the same wave are not in the snapshot the wave
    # started with, so the matcher can never be asked about them.
    top = comment("c1", nil)
    expect(ThreadMap.ProposerMock, :propose, fn _ -> {:ok, ["Fresh claim."]} end)

    assert {:ok, %{proposal: ["Fresh claim."]}} = Matching.match(top, context(top), [], @models)
  end

  test "a reply to a placeholder never classifies, and has no parent ideas" do
    reply = comment("c3", "c2")

    expect(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[1.0, 0.0, 0.0]]} end)
    expect(ThreadMap.MatcherMock, :same_idea, fn _, _ -> {:ok, 0.9} end)

    assert {:ok, result} =
             Matching.match(reply, context(reply), [@mentoring], @models,
               parent_placeholder?: true,
               parent_idea_ids: [2]
             )

    assert result.assignment.relation == :parent_unknown
    assert result.assignment.idea_ids == [1]
  end

  test "a :no_substance proposal is returned for resolution after the wave" do
    reply = comment("c2", "c1", "No.")

    expect(ThreadMap.MatcherMock, :classify_relation, fn _ -> {:ok, probabilities(:rebuts)} end)
    expect(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[1.0, 0.0, 0.0]]} end)
    expect(ThreadMap.MatcherMock, :same_idea, fn _, _ -> {:ok, 0.1} end)
    expect(ThreadMap.ProposerMock, :propose, fn _ -> {:ok, :no_substance} end)

    assert {:ok, result} =
             Matching.match(reply, context(reply), [@mentoring], @models, parent_idea_ids: [1])

    assert result.proposal == :no_substance
    assert result.assignment.idea_ids == []
  end

  test "relation ties break rebuts, extends, asks, supports" do
    reply = comment("c2", "c1")
    tie = %{rebuts: 0.25, supports: 0.25, extends: 0.25, asks: 0.25}
    expect(ThreadMap.MatcherMock, :classify_relation, fn _ -> {:ok, tie} end)
    expect(ThreadMap.ProposerMock, :propose, fn _ -> {:ok, ["x"]} end)

    assert {:ok, %{assignment: %{relation: :rebuts}}} =
             Matching.match(reply, context(reply), [], @models)

    expect(ThreadMap.MatcherMock, :classify_relation, fn _ -> {:ok, %{tie | rebuts: 0.1}} end)
    expect(ThreadMap.ProposerMock, :propose, fn _ -> {:ok, ["x"]} end)

    assert {:ok, %{assignment: %{relation: :extends}}} =
             Matching.match(reply, context(reply), [], @models)
  end

  test "a reply that is only quotes supports its parent with no model calls" do
    reply = comment("c2", "c1", "")

    assert {:ok, result} =
             Matching.match(reply, context(reply), [@mentoring], @models, parent_idea_ids: [1])

    assert result.assignment.relation == :supports
    assert result.proposal == :no_substance
  end

  @tag capture_log: true
  test "a model failure after retries is an error" do
    top = comment("c1", nil)
    expect(ThreadMap.ProposerMock, :propose, 3, fn _ -> {:error, :timeout} end)

    assert {:error, :timeout} =
             Matching.match(top, context(top), [], %{@models | retry_delays: [0, 0]})
  end

  defmodule BundlingMatcher do
    @moduledoc false
    # Exports same_idea_many/2 and deliberately not a working same_idea/2.
    def same_idea_many(_context, claims),
      do: {:ok, Enum.map(claims, &if(&1 == "Written docs fix mentoring", do: 0.8, else: 0.1))}

    def same_idea(_context, _claim), do: raise("per-claim scoring should not be used")
  end

  test "an adapter exporting same_idea_many scores the whole shortlist in one call" do
    top = comment("c1", nil)
    expect(ThreadMap.EmbedderMock, :embed, fn _ -> {:ok, [[1.0, 0.0, 0.0]]} end)

    models = %{@models | matcher: BundlingMatcher}
    assert {:ok, result} = Matching.match(top, context(top), [@mentoring, @docs, @cost], models)
    assert result.assignment.idea_ids == [2]
  end
end
