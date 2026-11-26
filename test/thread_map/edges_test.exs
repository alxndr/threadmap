defmodule ThreadMap.EdgesTest do
  use ExUnit.Case, async: true

  alias ThreadMap.{Edges, Factory}
  alias ThreadMap.Types.{Assignment, Edge}

  defp assign(entries) do
    Map.new(entries, fn {id, relation, ideas} ->
      {id, %Assignment{comment_id: id, relation: relation, idea_ids: ideas}}
    end)
  end

  test "a reply adds one reply to the edge from each of its ideas to each of its parent's ideas" do
    thread =
      Factory.tree("""
      c1 alice: Parent in two ideas.
        c2 bob: Reply in two ideas.
      """)

    edges = Edges.build(thread, assign([{"c1", :top_level, [3, 4]}, {"c2", :rebuts, [1, 2]}]))

    assert Enum.map(edges, &{&1.from, &1.to, &1.reply_count}) == [
             {1, 3, 1},
             {1, 4, 1},
             {2, 3, 1},
             {2, 4, 1}
           ]

    assert Enum.all?(edges, &(&1.reply_pairs == [{"c2", "c1"}]))
  end

  test "a pair sharing an idea adds no edge for that pair" do
    thread =
      Factory.tree("""
      c1 alice: Parent.
        c2 bob: Reply.
      """)

    edges = Edges.build(thread, assign([{"c1", :top_level, [1, 2]}, {"c2", :extends, [1, 3]}]))
    assert Enum.map(edges, &{&1.from, &1.to}) == [{1, 2}, {3, 1}, {3, 2}]
  end

  test "supports, top-level and parent-unknown comments add no edges" do
    thread =
      Factory.tree("""
      c1 alice: Parent.
        c2 bob: Agreed, and more.
      c3 [deleted]
        c4 carol: Reply to deleted.
      """)

    assignments =
      assign([{"c1", :top_level, [1]}, {"c2", :supports, [2]}, {"c4", :parent_unknown, [3, 4]}])

    assert Edges.build(thread, assignments) == []
    assert Edges.replies_to_deleted(thread, assignments) == %{3 => 1, 4 => 1}
  end

  test "type is the majority relation; ties go rebuts, then extends, then asks" do
    thread =
      Factory.tree("""
      c1 alice: Parent.
        c2 bob: a
        c3 carol: b
        c4 dave: c
        c5 erin: d
      """)

    majority =
      assign([
        {"c1", :top_level, [1]},
        {"c2", :asks, [2]},
        {"c3", :asks, [2]},
        {"c4", :rebuts, [2]}
      ])

    assert [%Edge{type: :asks, reply_count: 3, by_type: %{asks: 2, rebuts: 1, extends: 0}}] =
             Edges.build(thread, majority)

    tie = assign([{"c1", :top_level, [1]}, {"c2", :asks, [2]}, {"c3", :extends, [2]}])
    assert [%Edge{type: :extends}] = Edges.build(thread, tie)

    three_way =
      assign([
        {"c1", :top_level, [1]},
        {"c2", :asks, [2]},
        {"c3", :extends, [2]},
        {"c4", :rebuts, [2]}
      ])

    assert [%Edge{type: :rebuts}] = Edges.build(thread, three_way)
  end

  test "A to B and B to A stay two separate edges" do
    thread =
      Factory.tree("""
      c1 alice: A.
        c2 bob: B.
          c3 carol: A again.
      """)

    edges =
      Edges.build(
        thread,
        assign([{"c1", :top_level, [1]}, {"c2", :rebuts, [2]}, {"c3", :rebuts, [1]}])
      )

    assert Enum.map(edges, &{&1.from, &1.to}) == [{1, 2}, {2, 1}]
  end

  test "an unassigned or idea-less parent contributes nothing" do
    thread =
      Factory.tree("""
      c1 alice: lol
        c2 bob: Reply.
      """)

    assert Edges.build(thread, assign([{"c1", :top_level, []}, {"c2", :rebuts, [1]}])) == []
  end
end
