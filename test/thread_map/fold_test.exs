defmodule ThreadMap.FoldTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.{Counts, Factory, Fold}
  alias ThreadMap.Types.{Edge, FoldedEntry, Idea}

  # One author and comment per idea unless a test needs more.
  defp ideas(specs) do
    Enum.map(specs, fn {id, comment_ids} ->
      %Idea{id: id, claim: "idea #{id}", comment_ids: MapSet.new(comment_ids)}
    end)
  end

  defp edges(pairs),
    do:
      Enum.map(pairs, fn {from, to} ->
        %Edge{from: from, to: to, type: :rebuts, reply_count: 1}
      end)

  defp thread_for(comment_authors) do
    outline =
      Enum.map_join(comment_authors, "\n", fn {id, author} -> "#{id} #{author}: text #{id}" end)

    Factory.tree(outline)
  end

  defp fold(ideas, edges, thread),
    do: Fold.fold(ideas, edges, Counts.compute(ideas, thread), thread)

  test "two or more leaf children fold into one entry; one stays visible" do
    thread = thread_for([{"a", "u1"}, {"b", "u2"}, {"c", "u3"}, {"d", "u4"}, {"e", "u5"}])
    ideas = ideas([{1, ["a"]}, {2, ["b"]}, {3, ["c"]}, {4, ["d"]}, {5, ["e"]}])
    # 2 and 3 are leaves under 1; 5 is the only leaf under 4; 4 responds to 1
    edges = edges([{2, 1}, {3, 1}, {5, 4}, {4, 1}])

    entries = fold(ideas, edges, thread)
    assert [%FoldedEntry{under: 1, idea_ids: [2, 3]}] = entries
    assert Fold.hidden_ids(ideas, edges, entries) == MapSet.new([2, 3])
  end

  test "a leaf idea responding to several ideas is listed under each that folds" do
    thread = thread_for(for i <- 1..6, do: {"c#{i}", "u#{i}"})
    ideas = ideas(for i <- 1..6, do: {i, ["c#{i}"]})
    # leaf 3 responds to 1 and 2; 1 also has leaf 4; 2 also has leaf 5; 6 responds only to 2
    edges = edges([{3, 1}, {3, 2}, {4, 1}, {5, 2}, {6, 2}])

    entries = fold(ideas, edges, thread)
    assert Enum.map(entries, &{&1.under, &1.idea_ids}) == [{1, [3, 4]}, {2, [3, 5, 6]}]
  end

  test "a leaf that is some idea's only leaf child is drawn even when folded elsewhere" do
    thread = thread_for(for i <- 1..4, do: {"c#{i}", "u#{i}"})
    ideas = ideas(for i <- 1..4, do: {i, ["c#{i}"]})
    # 3 responds to 1 (folded with 4) and to 2 (its only leaf child)
    edges = edges([{3, 1}, {4, 1}, {3, 2}])

    entries = fold(ideas, edges, thread)
    assert Enum.map(entries, &{&1.under, &1.idea_ids}) == [{1, [3, 4]}]
    assert Fold.hidden_ids(ideas, edges, entries) == MapSet.new([4])
  end

  test "ideas with no edges fold into one unconnected entry when there are two or more" do
    thread = thread_for([{"a", "u1"}, {"b", "u2"}, {"c", "u3"}])

    assert [%FoldedEntry{under: :unconnected, idea_ids: [1, 2]}] =
             fold(ideas([{1, ["a"]}, {2, ["b"]}]), [], thread)

    assert fold(ideas([{1, ["a"]}]), [], thread) == []
  end

  test "entries sort by people, then comments, then ID, and preview the first two" do
    thread =
      thread_for([
        {"a", "u1"},
        {"b", "u2"},
        {"c", "u2"},
        {"d", "u3"},
        {"e", "u4"},
        {"f", "u5"},
        {"g", "u6"}
      ])

    # idea 2: 1 person, 2 comments; idea 3: 2 people; idea 4: 1 person, 1 comment; idea 5: 1/1
    ideas = ideas([{1, ["a"]}, {2, ["b", "c"]}, {3, ["d", "e"]}, {4, ["f"]}, {5, ["g"]}])

    [entry] = fold(ideas, edges([{2, 1}, {3, 1}, {4, 1}, {5, 1}]), thread)
    assert entry.idea_ids == [3, 2, 4, 5]
    assert entry.preview_ids == [3, 2]
  end

  test "entry totals count distinct people and comments, not sums" do
    thread = thread_for([{"a", "u1"}, {"b", "u2"}, {"c", "u2"}])
    # u2 appears in both folded ideas; comment b is in both
    ideas = ideas([{1, ["a"]}, {2, ["b"]}, {3, ["b", "c"]}])

    [entry] = fold(ideas, edges([{2, 1}, {3, 1}]), thread)
    assert {entry.people, entry.comments} == {1, 2}
  end

  test "folding is one pass and never cascades" do
    thread = thread_for(for i <- 1..6, do: {"c#{i}", "u#{i}"})
    # A(1) <- B(2) <- C(3) <- D(4), plus extra leaves 5 and 6 under C
    ideas = ideas(for i <- 1..6, do: {i, ["c#{i}"]})
    edges = edges([{2, 1}, {3, 2}, {4, 3}, {5, 3}, {6, 3}])

    entries = fold(ideas, edges, thread)
    assert Enum.map(entries, &{&1.under, &1.idea_ids}) == [{3, [4, 5, 6]}]
    hidden = Fold.hidden_ids(ideas, edges, entries)
    refute 2 in hidden
    refute 3 in hidden
  end

  property "every idea is visible or folded; folded ideas have no incoming edges; people never exceed comments" do
    check all idea_count <- integer(1..12),
              raw_edges <- list_of(tuple({integer(1..12), integer(1..12)}), max_length: 20),
              memberships <-
                list_of(list_of(integer(1..10), min_length: 1, max_length: 3), length: idea_count) do
      thread = thread_for(for i <- 1..10, do: {"c#{i}", "u#{rem(i, 4)}"})

      ideas =
        for {members, id} <- Enum.with_index(memberships, 1),
            do: %Idea{id: id, claim: "#{id}", comment_ids: MapSet.new(members, &"c#{&1}")}

      edges =
        raw_edges
        |> Enum.filter(fn {from, to} ->
          from != to and from <= idea_count and to <= idea_count
        end)
        |> Enum.uniq()
        |> edges()

      counts = Counts.compute(ideas, thread)
      entries = Fold.fold(ideas, edges, counts, thread)
      hidden = Fold.hidden_ids(ideas, edges, entries)
      in_entries = entries |> Enum.flat_map(& &1.idea_ids) |> MapSet.new()
      has_incoming = MapSet.new(edges, & &1.to)

      for idea <- ideas, idea.id in hidden, do: assert(idea.id in in_entries)
      assert MapSet.disjoint?(in_entries, has_incoming)

      for entry <- entries do
        assert entry.idea_ids == Enum.uniq(entry.idea_ids)
        assert entry.people <= entry.comments
      end

      for {_id, count} <- counts, do: assert(count.people <= count.comments)
    end
  end
end
