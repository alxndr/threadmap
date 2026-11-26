defmodule ThreadMap.CountsTest do
  use ExUnit.Case, async: true

  alias ThreadMap.{Counts, Factory}
  alias ThreadMap.Types.Idea

  test "people are distinct authors; comments are members; deleted authors count only as comments" do
    thread =
      Factory.tree("""
      c1 alice: one
      c2 alice: two
      c3 alice: three
      c4 alice: four
      c5 alice: five
      c6 alice: six
      c7 alice: seven
      c8 alice: eight
      c9 bob: nine
      """)

    thread = put_in(thread.comments["c9"].author, nil)
    alice = %Idea{id: 1, claim: "x", comment_ids: MapSet.new(~w(c1 c2 c3 c4 c5 c6 c7 c8))}
    shared = %Idea{id: 2, claim: "y", comment_ids: MapSet.new(~w(c1 c9))}

    assert Counts.compute([alice, shared], thread) == %{
             1 => %{people: 1, comments: 8},
             2 => %{people: 1, comments: 2}
           }
  end
end
