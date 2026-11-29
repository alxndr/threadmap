defmodule ThreadMap.MatchingBundledTest do
  # Matching through an adapter that answers the relation and the same-idea
  # scores in one call (classify_and_score/2, as Jev does). The step-by-step
  # path is covered with mocks in matching_test.exs.
  use ExUnit.Case, async: true

  alias ThreadMap.Fakes.Scripted
  alias ThreadMap.Matching
  alias ThreadMap.Models.Context
  alias ThreadMap.Types.{Comment, Idea}

  @models ThreadMap.Models.config()

  @mentoring %Idea{
    id: 1,
    claim: "Remote work hurts mentoring",
    embedding: ThreadMap.Vectors.pack([1.0, 0.0])
  }
  @docs %Idea{
    id: 2,
    claim: "Written docs fix mentoring",
    embedding: ThreadMap.Vectors.pack([0.9, 0.1])
  }

  defp reply(own_text),
    do: %Comment{id: "c9", parent_id: "c1", depth: 2, own_text: own_text, text: own_text}

  defp match(comment, relation, scores) do
    Scripted.put(%{
      relations: %{"c9" => relation},
      same_idea: Map.new(scores, fn {claim, score} -> {{"c9", claim}, score} end),
      default_same_idea: 0.0,
      proposals: %{"c9" => ["A brand new point."]}
    })

    context = %Context{comment_id: "c9", own_text: comment.own_text, title: "Remote work"}
    Matching.match(comment, context, [@mentoring, @docs], @models, parent_idea_ids: [1])
  end

  test "a supporting reply that matches its parent's idea joins only that idea" do
    {:ok, result} =
      match(reply("Yes, mentoring suffers."), :supports, %{
        "Remote work hurts mentoring" => 0.9,
        "Written docs fix mentoring" => 0.9
      })

    assert result.assignment.relation == :supports
    assert result.assignment.idea_ids == [1]
  end

  test "a supporting reply that misses its parent's idea may join another" do
    {:ok, result} =
      match(reply("Docs are the answer."), :supports, %{"Written docs fix mentoring" => 0.9})

    assert result.assignment.idea_ids == [2]
  end

  test "a rebuttal joins every idea it matches" do
    {:ok, result} =
      match(reply("No, docs fix it."), :rebuts, %{
        "Remote work hurts mentoring" => 0.8,
        "Written docs fix mentoring" => 0.9
      })

    assert result.assignment.relation == :rebuts
    assert result.assignment.idea_ids == [1, 2]
  end

  test "a reply matching nothing proposes its own claim" do
    {:ok, result} = match(reply("Offices cost too much."), :extends, %{})
    assert result.proposal == ["A brand new point."]
    assert result.assignment.idea_ids == []
  end
end
