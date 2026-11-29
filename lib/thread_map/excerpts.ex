defmodule ThreadMap.Excerpts do
  @moduledoc """
  Chooses an idea's key points: sentences from authors' own words (never
  quotes) that state the idea's point, kept only if they appear verbatim in
  their comment. They stand in for a written summary (ADR 0007).

  Embeddings shortlist the sentences nearest the idea's centre; when the
  matcher can rank key points (Jev), it keeps only sentences it judges to make
  the idea's point, so a nearby sentence arguing the opposite is never shown.
  """

  alias ThreadMap.{Models, Sentences, Vectors}
  alias ThreadMap.Types.{Comment, Idea, Thread}

  # placeholders
  @default_max 3
  @min_words 3
  # sentences embedded for very large ideas, and shortlisted for Jev
  @max_candidates 300
  @shortlist 20
  # a key point must be judged more likely than not to make the idea's point
  @key_point_threshold 0.5

  @type excerpt :: %{
          comment_id: String.t(),
          text: String.t(),
          author: String.t() | nil,
          permalink: String.t()
        }

  @spec pick(Idea.t(), Thread.t(), Models.t(), pos_integer()) ::
          {:ok, [excerpt()]} | {:error, term()}
  def pick(%Idea{} = idea, %Thread{} = thread, models, max \\ @default_max) do
    candidates =
      idea.comment_ids
      |> Enum.sort()
      |> Enum.map(&thread.comments[&1])
      |> Enum.reject(&is_nil/1)
      |> Enum.flat_map(&sentences/1)
      |> Enum.take(@max_candidates)

    with [_ | _] <- candidates,
         {:ok, embeddings} <-
           Models.call(models, :embedder, & &1.embed(Enum.map(candidates, fn c -> c.text end)))
           |> Vectors.pack_all(),
         shortlist = shortlist(candidates, embeddings),
         {:ok, ranked} <- judge(Idea.display_text(idea), shortlist, models) do
      picked =
        ranked
        |> prefer_different_authors(max)
        |> Enum.filter(&verify(&1.text, thread.comments[&1.comment_id]))

      {:ok, picked}
    else
      [] -> {:ok, []}
      {:error, _} = error -> error
    end
  end

  defp shortlist(candidates, embeddings) do
    centroid = Vectors.centroid(embeddings)

    candidates
    |> Enum.zip(embeddings)
    |> Enum.with_index()
    |> Enum.sort_by(fn {{_candidate, embedding}, index} ->
      {-Vectors.cosine(centroid, embedding), index}
    end)
    |> Enum.take(@shortlist)
    |> Enum.map(fn {{candidate, _}, _} -> candidate end)
  end

  defp judge(idea_text, shortlist, models) do
    if Code.ensure_loaded?(models.matcher) and
         function_exported?(models.matcher, :rank_key_points, 2) do
      texts = Enum.map(shortlist, & &1.text)

      with {:ok, scores} <- Models.call(models, :matcher, & &1.rank_key_points(idea_text, texts)) do
        ranked =
          shortlist
          |> Enum.zip(scores)
          |> Enum.with_index()
          |> Enum.filter(fn {{_candidate, score}, _} -> score >= @key_point_threshold end)
          |> Enum.sort_by(fn {{_candidate, score}, index} -> {-score, index} end)
          |> Enum.map(fn {{candidate, _}, _} -> candidate end)

        {:ok, ranked}
      end
    else
      {:ok, shortlist}
    end
  end

  # The best candidate from each author first, then the rest by nearness.
  defp prefer_different_authors(ranked, max) do
    {firsts, rest} =
      Enum.reduce(ranked, {[], []}, fn candidate, {firsts, rest} ->
        if Enum.any?(firsts, &(&1.author == candidate.author)),
          do: {firsts, [candidate | rest]},
          else: {[candidate | firsts], rest}
      end)

    (Enum.reverse(firsts) ++ Enum.reverse(rest)) |> Enum.take(max)
  end

  defp sentences(%Comment{own_text: own_text} = comment) when is_binary(own_text) do
    own_text
    |> Sentences.split()
    |> Enum.filter(&(length(String.split(&1)) >= @min_words))
    |> Enum.map(
      &%{comment_id: comment.id, text: &1, author: comment.author, permalink: comment.permalink}
    )
  end

  defp sentences(_comment), do: []

  @doc "True if `excerpt`, after whitespace normalization, appears exactly in the comment's own words."
  @spec verify(String.t(), Comment.t() | nil) :: boolean()
  def verify(_excerpt, nil), do: false

  def verify(excerpt, %Comment{own_text: own_text}) do
    normalized = normalize_whitespace(excerpt)
    normalized != "" and String.contains?(normalize_whitespace(own_text || ""), normalized)
  end

  defp normalize_whitespace(text), do: text |> String.split() |> Enum.join(" ")
end
