defmodule ThreadMap.TreeTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.{Factory, Generators, Tree}

  describe "prune/1" do
    test "removes a deleted leaf" do
      thread =
        Factory.tree("""
        c1 alice: Point.
          c2 [deleted]
        """)

      pruned = Tree.prune(thread)
      assert Map.keys(pruned.comments) == ["c1"]
      assert Map.get(pruned.children, "c1", []) == []
    end

    test "keeps a deleted comment with a live reply, as a blank placeholder" do
      thread =
        Factory.tree("""
        c1 alice: Point.
          c2 [deleted]
            c3 bob: Reply.
        """)

      pruned = Tree.prune(thread)
      assert pruned.comments["c2"].status == :deleted
      assert Tree.placeholder?(pruned.comments["c2"])
      assert pruned.children["c2"] == ["c3"]
    end

    test "removes a chain of deleted comments with nothing live beneath" do
      thread =
        Factory.tree("""
        c1 alice: Point.
          c2 [deleted]
            c3 [deleted]
              c4 [dead] spam
        c5 [deleted]
        """)

      pruned = Tree.prune(thread)
      assert Map.keys(pruned.comments) == ["c1"]
      assert pruned.children[:root] == ["c1"]
    end

    test "treats a dead comment like a deleted one, even with text" do
      thread =
        Factory.tree("""
        c1 [dead] buy pills
        c2 [dead] still flagged
          c3 bob: But this reply is live.
        """)

      pruned = Tree.prune(thread)
      refute Map.has_key?(pruned.comments, "c1")
      assert Tree.placeholder?(pruned.comments["c2"])
    end

    test "removes a live leaf whose text is empty or whitespace" do
      thread =
        Factory.tree("""
        c1 alice: Point.
          c2 bob:
        """)

      assert Map.keys(Tree.prune(thread).comments) == ["c1"]
    end

    property "no leaf is blank, and every live non-empty comment survives" do
      check all(thread <- Generators.thread()) do
        pruned = Tree.prune(thread)

        for {id, comment} <- pruned.comments, Map.get(pruned.children, id, []) == [] do
          refute Tree.placeholder?(comment), "blank leaf #{id} survived"
        end

        for {id, comment} <- thread.comments, not Tree.placeholder?(comment) do
          assert Map.has_key?(pruned.comments, id)
        end

        assert_children_consistent(pruned)
      end
    end
  end

  describe "select/2" do
    setup do
      thread =
        Factory.tree("""
        c1 alice: One.
          c3 bob: Three.
            c6 carol: Six.
        c2 dave: Two.
          c4 [deleted]
            c5 erin: Five.
        """)
        |> Tree.prune()

      %{thread: thread}
    end

    test "returns the thread unchanged when within budget", %{thread: thread} do
      assert Tree.select(thread, 5) == %{thread | omitted: 0}
      assert Tree.select(thread, 50).omitted == 0
    end

    test "takes comments breadth-first and counts what it left out", %{thread: thread} do
      selected = Tree.select(thread, 3)
      # depth 1: c1, c2; depth 2: c3 (live), then the c4 placeholder holds no budget;
      # c5 is at depth 3 with c6, and the budget is gone
      assert selected.comments |> Map.keys() |> Enum.sort() == ["c1", "c2", "c3"]
      assert selected.omitted == 2
    end

    test "keeps placeholders needed as ancestors without spending budget", %{thread: thread} do
      selected = Tree.select(thread, 4)
      # c1, c2, c3 take three slots; at depth 3 c6 (under c3) ranks before c5 (under c4)
      assert selected.comments |> Map.keys() |> Enum.sort() == ["c1", "c2", "c3", "c6"]
      assert selected.omitted == 1

      selected = Tree.select(thread, 5)
      assert Map.has_key?(selected.comments, "c4")
      assert selected.children["c4"] == ["c5"]
    end

    property "kept parents are kept, depths are taken in order, budget holds" do
      check all(thread <- Generators.thread(), budget <- integer(0..40)) do
        pruned = Tree.prune(thread)
        selected = Tree.select(pruned, budget)
        live = fn t -> Enum.count(t.comments, fn {_, c} -> not Tree.placeholder?(c) end) end

        assert live.(selected) <= budget
        assert selected.omitted == live.(pruned) - live.(selected)

        for {_id, comment} <- selected.comments, comment.parent_id != nil do
          assert Map.has_key?(selected.comments, comment.parent_id)
        end

        kept_live_depths =
          for {_id, c} <- selected.comments, not Tree.placeholder?(c), do: c.depth

        left_out_live_depths =
          for {id, c} <- pruned.comments,
              not Tree.placeholder?(c),
              not Map.has_key?(selected.comments, id),
              do: c.depth

        if kept_live_depths != [] and left_out_live_depths != [] do
          assert Enum.max(kept_live_depths) <= Enum.min(left_out_live_depths)
        end

        assert_children_consistent(selected)
      end
    end
  end

  test "level_order/1 walks breadth-first in ranked order" do
    thread =
      Factory.tree("""
      c1 alice: One.
        c3 bob: Three.
      c2 dave: Two.
        c4 erin: Four.
        c5 fay: Five.
      """)

    assert Tree.level_order(thread) == ["c1", "c2", "c3", "c4", "c5"]
  end

  defp assert_children_consistent(thread) do
    listed = thread.children |> Map.values() |> List.flatten() |> Enum.sort()
    assert listed == thread.comments |> Map.keys() |> Enum.sort()

    for {parent, kids} <- thread.children, kid <- kids do
      expected_parent = if parent == :root, do: nil, else: parent
      assert thread.comments[kid].parent_id == expected_parent
    end
  end
end
