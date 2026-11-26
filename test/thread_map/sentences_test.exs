defmodule ThreadMap.SentencesTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sentences

  test "splits on sentence ends and paragraph breaks" do
    assert Sentences.split("One two. Three four!\n\nFive six?") == [
             "One two.",
             "Three four!",
             "Five six?"
           ]

    assert Sentences.split(nil) == []
  end

  test "claim candidates prefer sentences that can stand alone as a claim" do
    text =
      "Not in my experience. I teach a bootcamp. The borrow checker made half my students quit."

    assert Sentences.claim_candidates(text) == ["The borrow checker made half my students quit."]
  end

  test "a comment of only short sentences keeps them all" do
    assert Sentences.claim_candidates("Exactly. So true.") == ["Exactly.", "So true."]
  end

  test "candidates are capped for Jev's choice limit" do
    text = Enum.map_join(1..100, " ", &"This is sentence number #{&1} here.")
    assert length(Sentences.claim_candidates(text)) == Sentences.max_candidates()
  end
end
