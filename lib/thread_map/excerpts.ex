defmodule ThreadMap.Excerpts do
  @moduledoc """
  Chooses representative excerpts for an idea, only from authors' own words,
  and keeps an excerpt only if it appears verbatim in its comment.
  """

  alias ThreadMap.{Models, Vectors}
  alias ThreadMap.Types.{Comment, Idea, Thread}

  # placeholders
  @default_max 3
  @min_words 3
  # bound the embedding call for very large ideas
  @max_candidates 300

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

    case candidates do
      [] ->
        {:ok, []}

      _ ->
        with {:ok, embeddings} <-
               Models.call(
                 models,
                 :embedder,
                 & &1.embed(Enum.map(candidates, fn c -> c.text end))
               ) do
          scored = Enum.zip(candidates, embeddings)
          centroid = Vectors.centroid(embeddings)

          ranked =
            scored
            |> Enum.with_index()
            |> Enum.sort_by(fn {{_candidate, embedding}, index} ->
              {-Vectors.cosine(centroid, embedding), index}
            end)
            |> Enum.map(fn {{candidate, _}, _} -> candidate end)

          picked =
            ranked
            |> prefer_different_authors(max)
            |> Enum.filter(&verify(&1.text, thread.comments[&1.comment_id]))

          {:ok, picked}
        end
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
    |> String.split(~r/(?<=[.!?])\s+|\n{2,}/u, trim: true)
    |> Enum.map(&String.trim/1)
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
