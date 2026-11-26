defmodule ThreadMap.QuotesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.{Factory, Generators, Quotes}
  alias ThreadMap.Types.Comment

  setup do
    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring because juniors cannot overhear seniors.
        c2 bob: > Remote work hurts mentoring because juniors cannot overhear seniors.
                Only without written docs.
        c3 carol: > Some unrelated outside quote from an article.
                  I agree with the article.
        c4 dave: *juniors cannot overhear seniors*
                 That is the real cost.
        c5 erin: *I really mean this*
                 Emphasis, not a quote.
        c6 fay: Teams with *good* docs do fine.
        c7 gus: > Remote work hurts mentoring because juniors cannot overhear seniors.
      """)

    %{thread: thread}
  end

  defp mark(thread, id) do
    comment = thread.comments[id]
    Quotes.mark(comment, thread.comments[comment.parent_id])
  end

  test "a paragraph starting with > is a quote; the rest is own_text", %{thread: thread} do
    marked = mark(thread, "c2")
    assert marked.own_text == "Only without written docs."

    assert [%{text: "Remote work hurts mentoring because juniors cannot overhear seniors."}] =
             marked.quotes
  end

  test "a quote closely matching the parent is source :parent", %{thread: thread} do
    assert [%{source: :parent}] = mark(thread, "c2").quotes
  end

  test "any other quote is source :external", %{thread: thread} do
    marked = mark(thread, "c3")

    assert [%{source: :external, text: "Some unrelated outside quote from an article."}] =
             marked.quotes

    assert marked.own_text == "I agree with the article."
  end

  test "an entirely italic paragraph matching the parent is a quote", %{thread: thread} do
    marked = mark(thread, "c4")
    assert [%{source: :parent, text: "juniors cannot overhear seniors"}] = marked.quotes
    assert marked.own_text == "That is the real cost."
  end

  test "an entirely italic paragraph not matching the parent stays as emphasis", %{thread: thread} do
    marked = mark(thread, "c5")
    assert marked.quotes == []
    assert marked.own_text == "I really mean this\n\nEmphasis, not a quote."
  end

  test "italics inside a sentence never count as a quote", %{thread: thread} do
    marked = mark(thread, "c6")
    assert marked.quotes == []
    assert marked.own_text == "Teams with good docs do fine."
  end

  test "a comment that is only quotes has empty own_text", %{thread: thread} do
    assert mark(thread, "c7").own_text == ""
  end

  test "a > line inside a paragraph is a quote too (HN keeps newlines within paragraphs)" do
    comment = %Comment{
      id: "x",
      depth: 1,
      paragraphs: [
        %{
          text: "From the README:\n> Internet: browsers can't open raw sockets\nNeat trick.",
          italic: false
        }
      ]
    }

    marked = Quotes.mark(comment, nil)
    assert marked.own_text == "From the README:\n\nNeat trick."

    assert [%{text: "Internet: browsers can't open raw sockets", source: :external}] =
             marked.quotes
  end

  test "a top-level comment's quotes are all external" do
    comment = %Comment{
      id: "x",
      depth: 1,
      paragraphs: [%{text: "> quoted", italic: false}, %{text: "mine", italic: false}]
    }

    assert %{quotes: [%{source: :external}], own_text: "mine"} = Quotes.mark(comment, nil)
  end

  describe "close_match?/2" do
    test "needs at least 80% of the quote's words in order in the parent" do
      parent = "one two three four five six seven eight nine ten"
      assert Quotes.close_match?("one two three four five six seven eight", parent)
      # 8 of 10 words appear in order
      assert Quotes.close_match?("one two three four five six seven eight xx yy", parent)
      # 7 of 10
      refute Quotes.close_match?("one two three four five six seven xx yy zz", parent)
      # all words present but out of order fails
      refute Quotes.close_match?("ten nine eight seven six five four three two one", parent)
    end

    test "ignores case and punctuation" do
      assert Quotes.close_match?("REMOTE work, hurts!", "Remote work hurts mentoring.")
    end
  end

  property "own_text plus quote texts lose and add no words" do
    check all(paragraphs <- Generators.paragraphs(), parent_paragraphs <- Generators.paragraphs()) do
      comment = %Comment{
        id: "x",
        depth: 2,
        paragraphs: paragraphs,
        text: paragraphs |> Enum.map(& &1.text) |> Enum.join("\n\n")
      }

      parent = %Comment{
        id: "p",
        depth: 1,
        paragraphs: parent_paragraphs,
        text: parent_paragraphs |> Enum.map(& &1.text) |> Enum.join("\n\n")
      }

      marked = Quotes.mark(comment, parent)

      words = fn text ->
        text |> String.split() |> Enum.reject(&(&1 == ">")) |> Enum.sort()
      end

      reassembled = Enum.join([marked.own_text | Enum.map(marked.quotes, & &1.text)], " ")
      assert words.(reassembled) == words.(comment.text)
    end
  end
end
