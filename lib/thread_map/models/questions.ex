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

  @doc """
  Noul: do two claims make the same point with the same position?

  Wording chosen in eval/same_claim_variants.exs (2026-11-26): an earlier
  version counted "one is narrower or broader" as different, which kept
  near-paraphrases such as "Remote work hurts junior mentoring" and "Juniors
  learn less when working remotely" apart (about 0.5). This version scored
  5/5 on tuning cases and 7/7 on held-out cases, against 3/5 and 6/7.
  """
  def same_claim do
    %{
      "type" => "noul",
      "instructions" => "Do `claim_a` and `claim_b` make the same point with the same position?",
      "criteria" => %{
        "true" =>
          "A reader would count them as one point stated two ways, even if one is worded more generally.",
        "false" => "They take opposite sides, or make different points about the same topic."
      }
    }
  end
end
