defmodule ThreadMap.MatchingResolveTest do
  use ExUnit.Case, async: true

  alias ThreadMap.{Factory, Matching}
  alias ThreadMap.Types.{Assignment, Idea}

  @ideas %{
    1 => %Idea{id: 1, claim: "Remote work hurts mentoring"},
    2 => %Idea{id: 2, claim: "The data says remote juniors do fine"},
    3 => %Idea{id: 3, claim: "Mentoring is overrated anyway"}
  }

  defp assignments(entries) do
    Map.new(entries, fn {id, relation, idea_ids} ->
      {id, %Assignment{comment_id: id, relation: relation, idea_ids: idea_ids}}
    end)
  end

  test "pure agreement joins the parent's idea" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: Exactly.
      """)

    assignments = assignments([{"c1", :top_level, [1]}, {"c2", :supports, []}])
    {assignments, new_claims} = Matching.resolve_bare_replies(["c2"], thread, assignments, @ideas)

    assert assignments["c2"].idea_ids == [1]
    assert new_claims == []
  end

  test "pure negation joins a substantive rebutting sibling's idea" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: No, because the data says otherwise.
        c3 carol: No.
      """)

    assignments =
      assignments([{"c1", :top_level, [1]}, {"c2", :rebuts, [2]}, {"c3", :rebuts, []}])

    {assignments, new_claims} = Matching.resolve_bare_replies(["c3"], thread, assignments, @ideas)

    assert assignments["c3"].idea_ids == [2]
    assert new_claims == []
  end

  test "pure negation alone becomes a new idea that rebuts the parent's idea" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: No.
      """)

    assignments = assignments([{"c1", :top_level, [1]}, {"c2", :rebuts, []}])
    {assignments, new_claims} = Matching.resolve_bare_replies(["c2"], thread, assignments, @ideas)

    assert assignments["c2"].idea_ids == []
    assert new_claims == [%{claim: "Disagrees: Remote work hurts mentoring", comment_ids: ["c2"]}]
  end

  test "two bare negations and nothing else form one new idea with both comments" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: Wrong.
        c3 carol: Wrong.
      """)

    assignments = assignments([{"c1", :top_level, [1]}, {"c2", :rebuts, []}, {"c3", :rebuts, []}])

    {_assignments, new_claims} =
      Matching.resolve_bare_replies(["c2", "c3"], thread, assignments, @ideas)

    assert new_claims == [
             %{claim: "Disagrees: Remote work hurts mentoring", comment_ids: ["c2", "c3"]}
           ]
  end

  test "pure negation with two substantive rebutting siblings joins the higher-ranked one" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: No, because the data says otherwise.
        c3 carol: No, mentoring is overrated anyway.
        c4 dave: No.
      """)

    assignments =
      assignments([
        {"c1", :top_level, [1]},
        {"c2", :rebuts, [2]},
        {"c3", :rebuts, [3]},
        {"c4", :rebuts, []}
      ])

    {assignments, _} = Matching.resolve_bare_replies(["c4"], thread, assignments, @ideas)
    assert assignments["c4"].idea_ids == [2]
  end

  test "anything else with no substance joins no idea" do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring.
        c2 bob: lol
      c3 carol: Nice.
      c4 [deleted]
        c5 dave: No.
      """)

    assignments =
      assignments([
        {"c1", :top_level, [1]},
        {"c2", :extends, []},
        {"c3", :top_level, []},
        {"c5", :parent_unknown, []}
      ])

    {resolved, new_claims} =
      Matching.resolve_bare_replies(["c2", "c3", "c5"], thread, assignments, @ideas)

    assert resolved == assignments
    assert new_claims == []
  end
end
