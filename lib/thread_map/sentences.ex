defmodule ThreadMap.Sentences do
  @moduledoc """
  Splits comment text into sentences, the units Jev chooses among when it
  selects a claim, a label or a key point. Everything shown to readers is one
  of these sentences verbatim.
  """

  # A sentence this short is a reaction ("Not in my experience.", "Exactly."),
  # not a claim that can stand on its own as an idea's text.
  @min_claim_words 5
  # Jev Choice questions accept at most 255 options; stay well under.
  @max_candidates 60

  @spec split(String.t() | nil) :: [String.t()]
  def split(nil), do: []

  def split(text) do
    text
    |> String.split(~r/(?<=[.!?])\s+|\n{2,}/u, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  @doc """
  Candidate claim sentences: those with at least #{@min_claim_words} words when the
  text has any, otherwise every sentence. At most #{@max_candidates}, in order.
  """
  @spec claim_candidates(String.t() | nil) :: [String.t()]
  def claim_candidates(text) do
    sentences = split(text)

    sentences
    |> Enum.filter(&(word_count(&1) >= @min_claim_words))
    |> case do
      [] -> sentences
      substantive -> substantive
    end
    |> Enum.take(@max_candidates)
  end

  def max_candidates, do: @max_candidates

  def word_count(text), do: text |> String.split() |> length()
end
