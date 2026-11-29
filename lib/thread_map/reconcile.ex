defmodule ThreadMap.Reconcile do
  @moduledoc """
  Merges duplicate ideas: new claims proposed within one wave, and, after the
  last wave, every idea against its nearest neighbors. Merges are transitive
  (union-find): if A matches B and B matches C, all three become one idea.
  """

  require Logger

  alias ThreadMap.{Matching, Models, UnionFind, Vectors}
  alias ThreadMap.Types.{Assignment, Idea}

  # placeholders, tuned during the prototype
  @neighbors 8
  @label_texts 30

  @type candidate :: %{comment_id: String.t(), claim: String.t()}

  @doc """
  Turns a wave's candidate claims, given in ranked order, into new ideas.

  Each candidate is compared with `same_claim` against its #{@neighbors} nearest
  other candidates by embedding, to keep calls roughly linear. A merged idea
  keeps the claim of its earliest candidate, and IDs are assigned in that order.

  Options: `:next_id` (first ID to assign), `:wave` (index recorded on ideas),
  `:same_claim_cache` (see `new_cache/0`).
  Returns `{:ok, ideas, next_id}`.
  """
  @spec wave([candidate()], Models.t(), keyword()) ::
          {:ok, [Idea.t()], pos_integer()} | {:error, term()}
  def wave(candidates, models, opts) do
    next_id = Keyword.fetch!(opts, :next_id)
    wave_index = Keyword.get(opts, :wave)

    case candidates do
      [] ->
        {:ok, [], next_id}

      _ ->
        with {:ok, embeddings} <- embed(models, Enum.map(candidates, & &1.claim)) do
          indexed = candidates |> Enum.zip(embeddings) |> Enum.with_index()
          claims = Map.new(indexed, fn {{candidate, _}, index} -> {index, candidate.claim} end)

          sets =
            indexed
            |> neighbor_pairs(fn {{_, embedding}, _} -> embedding end, fn {_, index} -> index end)
            |> merge_matching(
              claims,
              models,
              UnionFind.new(Map.keys(claims)),
              opts[:same_claim_cache]
            )

          ideas =
            sets
            |> UnionFind.groups()
            |> Enum.with_index(next_id)
            |> Enum.map(fn {[first | _] = members, id} ->
              {{candidate, embedding}, _} = Enum.at(indexed, first)

              %Idea{
                id: id,
                claim: candidate.claim,
                embedding: embedding,
                created_in_wave: wave_index,
                comment_ids: MapSet.new(members, &Enum.at(candidates, &1).comment_id)
              }
            end)

          {:ok, ideas, next_id + length(ideas)}
        end
    end
  end

  @doc """
  Creates ideas directly from claims that need no reconciliation (the
  "Disagrees: ..." ideas formed from bare negations), embedding each claim.
  """
  @spec new_ideas([%{claim: String.t(), comment_ids: [String.t()]}], Models.t(), keyword()) ::
          {:ok, [Idea.t()], pos_integer()} | {:error, term()}
  def new_ideas([], _models, opts), do: {:ok, [], Keyword.fetch!(opts, :next_id)}

  def new_ideas(claims, models, opts) do
    next_id = Keyword.fetch!(opts, :next_id)

    with {:ok, embeddings} <- embed(models, Enum.map(claims, & &1.claim)) do
      ideas =
        claims
        |> Enum.zip(embeddings)
        |> Enum.with_index(next_id)
        |> Enum.map(fn {{claim, embedding}, id} ->
          %Idea{
            id: id,
            claim: claim.claim,
            embedding: embedding,
            created_in_wave: Keyword.get(opts, :wave),
            comment_ids: MapSet.new(claim.comment_ids)
          }
        end)

      {:ok, ideas, next_id + length(ideas)}
    end
  end

  @doc """
  The final pass after the last wave: merges each idea with matching nearest
  neighbors (keeping the lowest ID and uniting comments), rewrites assignments
  that pointed at merged-away ideas, then labels each surviving idea from up to
  #{@label_texts} member texts nearest its centroid. A failed label leaves the
  claim as the label. Summaries are never written here.

  Options: `:comment_texts` (comment ID to own text), `:comment_embeddings`
  (comment ID to own-text vector, where matching computed one),
  `:same_claim_cache` (see `new_cache/0`).
  """
  @spec cleanup([Idea.t()], %{String.t() => Assignment.t()}, Models.t(), keyword()) ::
          {[Idea.t()], %{String.t() => Assignment.t()}}
  def cleanup(ideas, assignments, models, opts \\ []) do
    ideas = Enum.sort_by(ideas, & &1.id)
    texts = Keyword.get(opts, :comment_texts, %{})
    comment_embeddings = Keyword.get(opts, :comment_embeddings, %{})

    claims = Map.new(ideas, &{&1.id, Idea.display_text(&1)})

    sets =
      ideas
      |> Enum.filter(& &1.embedding)
      |> neighbor_pairs(& &1.embedding, & &1.id)
      |> merge_matching(
        claims,
        models,
        UnionFind.new(Map.keys(claims)),
        Keyword.get(opts, :same_claim_cache)
      )

    by_id = Map.new(ideas, &{&1.id, &1})

    merged =
      sets
      |> UnionFind.groups()
      |> Enum.map(fn [keep_id | _] = ids ->
        comment_ids = ids |> Enum.map(&by_id[&1].comment_ids) |> Enum.reduce(&MapSet.union/2)
        %{by_id[keep_id] | comment_ids: comment_ids}
      end)

    assignments =
      Map.new(assignments, fn {comment_id, assignment} ->
        idea_ids =
          assignment.idea_ids |> Enum.map(&UnionFind.find(sets, &1)) |> Enum.uniq() |> Enum.sort()

        {comment_id, %{assignment | idea_ids: idea_ids}}
      end)

    {label_all(merged, texts, comment_embeddings, models), assignments}
  end

  # Unordered pairs of each item with its nearest neighbors, deduplicated and
  # sorted so calls happen in a deterministic order.
  defp neighbor_pairs(items, vector_fun, key_fun) do
    items
    |> Enum.flat_map(fn item ->
      others = Enum.reject(items, &(key_fun.(&1) == key_fun.(item)))

      vector_fun.(item)
      |> Vectors.nearest(others, @neighbors, vector_fun, key_fun)
      |> Enum.map(fn other -> Enum.min_max([key_fun.(item), key_fun.(other)]) end)
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  A cache of `same_claim` answers for one run, keyed by the unordered pair of
  claim texts. The final cleanup compares many pairs a wave already compared;
  the cache answers those without another model call. Pass it as
  `:same_claim_cache` to `wave/3` and `cleanup/4`, and `delete_cache/1` it after.
  """
  def new_cache, do: :ets.new(:same_claim_cache, [:set, :public, read_concurrency: true])

  def delete_cache(cache), do: :ets.delete(cache)

  defp same_claim(models, left_claim, right_claim, nil),
    do: Models.call(models, :matcher, & &1.same_claim(left_claim, right_claim))

  defp same_claim(models, left_claim, right_claim, cache) do
    key = Enum.sort([left_claim, right_claim])

    case :ets.lookup(cache, key) do
      [{^key, score}] ->
        {:ok, score}

      [] ->
        with {:ok, score} <- same_claim(models, left_claim, right_claim, nil) do
          :ets.insert(cache, {key, score})
          {:ok, score}
        end
    end
  end

  defp merge_matching(pairs, claims, models, sets, cache) do
    pairs
    |> Task.async_stream(
      fn {left, right} ->
        {left, right, same_claim(models, claims[left], claims[right], cache)}
      end,
      ordered: true,
      max_concurrency: 16,
      timeout: :infinity
    )
    |> Enum.reduce(sets, fn
      {:ok, {left, right, {:ok, score}}}, sets ->
        if score >= Matching.threshold(), do: UnionFind.union(sets, left, right), else: sets

      # A comparison that keeps failing simply does not merge.
      {:ok, {_left, _right, {:error, _}}}, sets ->
        sets
    end)
  end

  defp label_all(ideas, texts, comment_embeddings, models) do
    ideas
    |> Task.async_stream(&label(&1, texts, comment_embeddings, models),
      ordered: true,
      max_concurrency: 8,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, idea} -> idea end)
  end

  defp label(idea, texts, comment_embeddings, models) do
    case label_texts(idea, texts, comment_embeddings) do
      [] ->
        idea

      member_texts ->
        case Models.call(models, :summarizer, & &1.label(member_texts)) do
          {:ok, label} ->
            %{idea | label: label}

          {:error, reason} ->
            Logger.warning("labeling failed; keeping the claim",
              idea_id: idea.id,
              reason: inspect(reason)
            )

            idea
        end
    end
  end

  # Up to @label_texts member texts, nearest the centroid of the members' vectors
  # first; members without a vector follow in comment ID order.
  defp label_texts(idea, texts, comment_embeddings) do
    members =
      idea.comment_ids
      |> Enum.sort()
      |> Enum.filter(&(Map.get(texts, &1, "") |> String.trim() != ""))

    {with_vectors, without} = Enum.split_with(members, &Map.has_key?(comment_embeddings, &1))

    ordered =
      case Vectors.centroid(Enum.map(with_vectors, &comment_embeddings[&1])) do
        nil ->
          with_vectors

        centroid ->
          Vectors.nearest(
            centroid,
            with_vectors,
            length(with_vectors),
            &comment_embeddings[&1],
            & &1
          )
      end

    (ordered ++ without) |> Enum.take(@label_texts) |> Enum.map(&texts[&1])
  end

  defp embed(models, texts),
    do: models |> Models.call(:embedder, & &1.embed(texts)) |> Vectors.pack_all()
end
