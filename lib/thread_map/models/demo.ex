defmodule ThreadMap.Models.Demo do
  @moduledoc """
  Crude, offline stand-ins for every model, so the interface can be tried
  without a TypeSafe key or local model servers. Enable with
  `THREADMAP_MODELS=demo`. The groupings it produces are NOT meaningful:
  relations come from keywords, matching from word overlap, and claims and
  labels are the first whole sentence that can stand alone. With
  `THREADMAP_MODELS=jev`, only its embeddings are used.
  """

  @behaviour ThreadMap.Models.Embedder
  @behaviour ThreadMap.Models.Matcher
  @behaviour ThreadMap.Models.Proposer
  @behaviour ThreadMap.Models.Summarizer

  alias ThreadMap.{Sentences, Vectors}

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

  # Like Jev, the demo shows only whole sentences taken verbatim from comments
  # (ADR 0007); it just picks them by position instead of by judgment.

  @impl ThreadMap.Models.Proposer
  def propose(context) do
    case Enum.find(Sentences.claim_candidates(context.own_text), &(Sentences.word_count(&1) >= 5)) do
      nil -> {:ok, :no_substance}
      sentence -> {:ok, [sentence]}
    end
  end

  # Member texts arrive nearest the idea's centre first; take that comment's
  # first sentence that can stand alone.
  @impl ThreadMap.Models.Summarizer
  def label(member_texts) do
    case Enum.find_value(member_texts, &List.first(Sentences.claim_candidates(&1))) do
      nil -> {:error, :no_sentences}
      sentence -> {:ok, sentence}
    end
  end

  defp overlap(left, right) do
    # cosine over content words, stretched so near-duplicates clear 0.67
    min(
      1.0,
      Vectors.cosine(Vectors.pack(bag_of_words(left)), Vectors.pack(bag_of_words(right))) * 1.4
    )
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
