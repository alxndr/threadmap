defmodule ThreadMap.Models.Demo do
  @moduledoc """
  Crude, offline stand-ins for every model, so the interface can be tried
  without a TypeSafe key or local model servers. Enable with
  `THREADMAP_MODELS=demo`. The groupings it produces are NOT meaningful:
  relations come from keywords, matching from word overlap, and claims are
  each comment's first sentence.
  """

  @behaviour ThreadMap.Models.Embedder
  @behaviour ThreadMap.Models.Matcher
  @behaviour ThreadMap.Models.Proposer
  @behaviour ThreadMap.Models.Summarizer

  alias ThreadMap.Vectors

  @dimensions 256
  @stopwords ~w(the a an and or but of to in on for is are was were be it this that with as at by from i you we they he she not no yes so if just)

  @impl ThreadMap.Models.Embedder
  def embed(texts), do: {:ok, Enum.map(texts, &bag_of_words/1)}

  @impl ThreadMap.Models.Matcher
  def classify_relation(context) do
    text = String.downcase(context.own_text || "")

    label =
      cond do
        String.contains?(text, "?") ->
          :asks

        Regex.match?(~r/^(no\b|nope|wrong|disagree|not really|actually)/, text) ->
          :rebuts

        Regex.match?(~r/^(yes\b|exactly|agreed|this\b|\+1|same)/, text) and word_count(text) < 8 ->
          :supports

        Regex.match?(~r/\b(but|however|although)\b/, text) ->
          :rebuts

        true ->
          :extends
      end

    {:ok, Map.put(%{rebuts: 0.0, supports: 0.0, extends: 0.0, asks: 0.0}, label, 1.0)}
  end

  @impl ThreadMap.Models.Matcher
  def same_idea(context, claim), do: {:ok, overlap(context.own_text || "", claim)}

  @impl ThreadMap.Models.Matcher
  def same_claim(left, right), do: {:ok, overlap(left, right)}

  @impl ThreadMap.Models.Proposer
  def propose(context) do
    first =
      context.own_text
      |> String.split(~r/(?<=[.!?])\s+/u, trim: true)
      |> List.first("")
      |> String.trim()

    if word_count(first) < 4,
      do: {:ok, :no_substance},
      else: {:ok, [first |> String.split() |> Enum.take(25) |> Enum.join(" ")]}
  end

  @impl ThreadMap.Models.Summarizer
  def label([first | _]), do: {:ok, first |> String.split() |> Enum.take(9) |> Enum.join(" ")}

  @impl ThreadMap.Models.Summarizer
  def summarize(texts),
    do:
      {:ok,
       "Demo mode: #{length(texts)} comments, beginning: #{hd(texts) |> String.slice(0, 200)}"}

  defp overlap(left, right) do
    # cosine over content words, stretched so near-duplicates clear 0.67
    min(1.0, Vectors.cosine(bag_of_words(left), bag_of_words(right)) * 1.4)
  end

  defp bag_of_words(text) do
    text
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> Enum.reject(&(&1 in @stopwords))
    |> Enum.reduce(List.duplicate(0.0, @dimensions), fn word, vector ->
      List.update_at(vector, :erlang.phash2(word, @dimensions), &(&1 + 1.0))
    end)
  end

  defp word_count(text), do: text |> String.split() |> length()
end
