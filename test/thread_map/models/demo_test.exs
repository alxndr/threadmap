defmodule ThreadMap.Models.DemoTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Models.{Context, Demo}

  # The demo stands in for Jev, so it must show what Jev would: whole sentences
  # taken verbatim from comments, never phrases cut mid-sentence.
  test "proposes a whole sentence from the comment" do
    context = %Context{
      own_text: "Not Egyptian. The US dollar was a combination of older symbols. Look it up."
    }

    assert {:ok, ["The US dollar was a combination of older symbols."]} = Demo.propose(context)
  end

  test "a comment with no sentence long enough to stand alone has no claim" do
    assert {:ok, :no_substance} = Demo.propose(%Context{own_text: "Exactly. So true."})
  end

  test "labels with a whole member sentence" do
    assert {:ok, "The US dollar was a combination of older symbols."} =
             Demo.label([
               "Not Egyptian. The US dollar was a combination of older symbols.",
               "Other text here too."
             ])
  end
end
