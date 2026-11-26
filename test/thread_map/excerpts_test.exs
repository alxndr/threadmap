defmodule ThreadMap.ExcerptsTest do
  use ExUnit.Case, async: true

  alias ThreadMap.{Excerpts, Factory, Quotes}
  alias ThreadMap.Fakes.Scripted
  alias ThreadMap.Types.Idea

  @models ThreadMap.Models.config()

  setup do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts junior mentoring. Juniors cannot overhear seniors.
        c2 bob: > Remote work hurts junior mentoring.
                Mentoring needs people in the same room. I have seen it fail remotely.
        c3 alice: Remote juniors miss hallway mentoring. That is the whole problem.
      """)

    marked =
      Map.new(thread.comments, fn {id, comment} ->
        {id, Quotes.mark(comment, thread.comments[comment.parent_id])}
      end)

    %{thread: %{thread | comments: marked}}
  end

  test "picks up to three excerpts from authors' own words, preferring different authors", %{
    thread: thread
  } do
    Scripted.put(%{})

    idea = %Idea{
      id: 1,
      claim: "Remote work hurts mentoring",
      comment_ids: MapSet.new(["c1", "c2", "c3"])
    }

    assert {:ok, excerpts} = Excerpts.pick(idea, thread, @models)
    assert length(excerpts) == 3
    authors = Enum.map(excerpts, & &1.author)
    assert "alice" in authors and "bob" in authors

    for excerpt <- excerpts do
      assert Excerpts.verify(excerpt.text, thread.comments[excerpt.comment_id])
      assert excerpt.permalink =~ excerpt.comment_id
    end
  end

  test "a quoted line closest to the centroid is still never picked", %{thread: thread} do
    # Make the quoted sentence the exact centroid direction: every other sentence
    # is orthogonal-ish, so only the quote would win if quotes were candidates.
    quoted = "Remote work hurts junior mentoring."
    Scripted.put(%{embeddings: %{quoted => [1.0, 0.0]}})

    idea = %Idea{id: 1, claim: "x", comment_ids: MapSet.new(["c2"])}
    {:ok, excerpts} = Excerpts.pick(idea, thread, @models)

    refute Enum.any?(excerpts, &(&1.text == quoted))
  end

  test "an excerpt altered by one character fails the verbatim check", %{thread: thread} do
    comment = thread.comments["c3"]
    assert Excerpts.verify("Remote juniors miss hallway mentoring.", comment)
    refute Excerpts.verify("Remote juniors miss hallway mentoring!", comment)
  end

  test "verification normalizes whitespace", %{thread: thread} do
    assert Excerpts.verify("Remote   juniors miss\nhallway mentoring.", thread.comments["c3"])
  end

  defmodule RankingMatcher do
    @moduledoc false
    # Judges only sentences mentioning "hallway" or "room" to make the idea's point.
    def rank_key_points(_idea, sentences),
      do: {:ok, Enum.map(sentences, &if(&1 =~ ~r/hallway|room/, do: 0.9, else: 0.1))}
  end

  test "with a ranking matcher, only sentences judged to make the point are kept", %{
    thread: thread
  } do
    Scripted.put(%{})
    models = %{@models | matcher: RankingMatcher}

    idea = %Idea{
      id: 1,
      claim: "Remote work hurts mentoring",
      comment_ids: MapSet.new(["c1", "c2", "c3"])
    }

    {:ok, excerpts} = Excerpts.pick(idea, thread, models)

    assert Enum.map(excerpts, & &1.text) |> Enum.sort() ==
             [
               "Mentoring needs people in the same room.",
               "Remote juniors miss hallway mentoring."
             ]
  end
end
