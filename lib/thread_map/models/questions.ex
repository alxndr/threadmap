defmodule ThreadMap.Models.Questions do
  @moduledoc """
  Every question wording sent to Jev, kept in one place so it is easy to audit
  and edit. Decisions (thresholds, what to do with each answer) live in code
  that reads the answers, not here.

  Commenters' text is always sent as state, never inside a question; options
  that stand for sentences point at them by path (`sentences.s3`), so a comment
  cannot rewrite the question it is judged by. Probed live in `eval/`.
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

  @doc """
  Choice: how a comeback relates to the comment it answers, asked over state
  that also holds the replier's earlier comment. The "rebuts" criterion names
  the case readers count as a rebuttal but `relation/0` alone often calls
  "extends": defending one's earlier comment against the parent's objection.
  Probed on 33 real HN comebacks in `eval/comeback_probe.exs`.
  """
  def comeback_relation do
    put_in(
      relation(),
      ["criteria", "rebuts"],
      "The reply disagrees with, contradicts or argues against the parent comment, including sarcastic agreement that mocks it, and including the reply's author defending their earlier comment against the parent comment's objection."
    )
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

  A more general wording of the same point counts as the same claim, so
  near-paraphrases merge. Probed live in eval/same_claim_variants.exs.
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

  @doc "Noul: does a comment state a claim of its own? (bare replies do not)"
  def makes_claim do
    %{
      "type" => "noul",
      "instructions" => "Does `comment` state a claim or argument of its own?",
      "criteria" => %{
        "true" => "The comment asserts something that could be agreed or disagreed with.",
        "false" =>
          "The comment only agrees, only disagrees, jokes, or reacts, without saying what or why."
      }
    }
  end

  @doc "Choice: which of the comment's sentences states its main claim?"
  def main_claim(sentence_keys) do
    %{
      "type" => "choice",
      "instructions" => "Which sentence in `sentences` states the main claim of `comment`?",
      "criteria" => sentence_options(sentence_keys)
    }
  end

  @doc "Choice: which sentence best states the point an idea's comments share? (the label)"
  def label(sentence_keys) do
    %{
      "type" => "choice",
      "instructions" =>
        "Which sentence in `sentences` best states the point most of `comments` make?",
      "criteria" => sentence_options(sentence_keys)
    }
  end

  @doc "Noul: does one sentence express the idea's point? (key points)"
  def key_point(sentence_key) do
    %{
      "type" => "noul",
      "instructions" =>
        "Does the sentence at `sentences.#{sentence_key}` express the point stated in `idea`, with the same position?",
      "criteria" => %{
        "true" => "It makes the idea's point, or gives a reason or example for it.",
        "false" => "It takes the opposite side, makes a different point, or is off topic."
      }
    }
  end

  defp sentence_options(keys), do: Map.new(keys, &{&1, "The sentence at `sentences.#{&1}`"})
end
