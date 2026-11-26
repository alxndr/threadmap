defmodule ThreadMap.WavesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.{Factory, Generators, Tree, Waves}

  setup do
    thread =
      Factory.tree("""
      c1 alice: One.
        c3 bob: Three.
        c4 [deleted]
          c6 carol: Six.
      c2 dave: Two.
        c5 erin: Five.
      """)
      |> Tree.prune()

    %{thread: thread}
  end

  test "one wave per depth, shallowest first, in ranked breadth-first order", %{thread: thread} do
    assert Waves.plan(thread) == [["c1", "c2"], ["c3", "c5"], ["c6"]]
  end

  test "blank placeholders never appear in a wave", %{thread: thread} do
    refute "c4" in List.flatten(Waves.plan(thread))
  end

  test "a large depth splits into consecutive chunks", %{thread: thread} do
    assert Waves.plan(thread, 1) == [["c1"], ["c2"], ["c3"], ["c5"], ["c6"]]
  end

  property "every non-placeholder comment appears exactly once, depths never decrease" do
    check all(thread <- Generators.thread(), chunk_size <- integer(1..10)) do
      thread = Tree.prune(thread)
      waves = Waves.plan(thread, chunk_size)
      ids = List.flatten(waves)

      expected =
        for {id, comment} <- thread.comments, not Tree.placeholder?(comment), do: id

      assert Enum.sort(ids) == Enum.sort(expected)
      assert length(ids) == length(Enum.uniq(ids))

      depths = Enum.map(ids, &thread.comments[&1].depth)
      assert depths == Enum.sort(depths)
      assert Enum.all?(waves, &(length(&1) <= chunk_size and &1 != []))

      for wave <- waves do
        assert wave |> Enum.map(&thread.comments[&1].depth) |> Enum.uniq() |> length() == 1
      end
    end
  end
end
