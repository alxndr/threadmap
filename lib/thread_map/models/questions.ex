defmodule ThreadMap.Models.Questions do
  @moduledoc """
  Every question wording sent to Jev, kept in one place so it is easy to audit
  and edit. Decisions (thresholds, what to do with each answer) live in
  `ThreadMap.Matching` and `ThreadMap.Reconcile`, not here.

  Comment text is always sent as state, never inside a question, so a comment
  cannot rewrite the question it is judged by.
  """

  @doc "Choice: how a reply relates to the comment it answers."
  def relation do
    %{
      "type" => "choice",
      "instructions" => "How does `reply.own_words` respond to `parent_comment`?",
      "criteria" => %{
        "rebuts" =>
          "The reply disagrees with, contradicts or argues against the parent comment, including sarcastic agreement that mocks it.",
        "supports" =>
          "The reply agrees with the parent comment and adds no new claim of its own.",
        "extends" =>
          "The reply agrees with or accepts the parent comment and adds a distinct new point, example or consequence.",
        "asks" =>
          "The reply asks the parent comment's author a question or requests clarification or evidence."
      }
    }
  end

  @doc "Noul: does the reply make this idea's claim, with the same position?"
  def same_idea(claim) do
    %{
      "type" => "noul",
      "instructions" =>
        "Does `reply.own_words`, read as a reply to `parent_comment`, make this claim with the same position: \"#{claim}\"",
      "criteria" => %{
        "true" =>
          "The reply asserts this claim, or plainly takes the same side on it, even in different words.",
        "false" =>
          "The reply is about the same topic but takes the opposite side, makes a different claim, or only mentions the topic."
      }
    }
  end

  @doc "Noul: do two claims say the same thing with the same position?"
  def same_claim do
    %{
      "type" => "noul",
      "instructions" => "Do `claim_a` and `claim_b` make the same claim with the same position?",
      "criteria" => %{
        "true" => "A reader would count them as one point stated two ways.",
        "false" =>
          "They share a topic but take opposite sides, or one is narrower, broader or about a different aspect."
      }
    }
  end
end
