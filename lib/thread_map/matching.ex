defmodule ThreadMap.Matching do
  @moduledoc """
  Per-comment matching: classify the reply, shortlist ideas, score them, attach
  or propose. Then, after each wave, resolve the replies that had nothing
  substantive to say.
  """

  alias ThreadMap.{Models, Tree, Vectors}
  alias ThreadMap.Models.Context
  alias ThreadMap.Types.{Assignment, Comment, Idea, Thread}

  # placeholders, tuned during the prototype
  @threshold 0.67
  @shortlist_size 8

  # Tie order for relation labels, most consequential first.
  @relation_order [:rebuts, :extends, :asks, :supports]

  defmodule Result do
    @moduledoc """
    What matching decided for one comment. `proposal` is nil when the comment
    attached to an idea, a list of claims to reconcile, or `:no_substance`.
    `embedding` is the comment's own-words vector when one was computed.
    """
    defstruct [:assignment, :proposal, :embedding]
  end

  def threshold, do: @threshold
  def shortlist_size, do: @shortlist_size

  @doc """
  Matches one comment against `snapshot`, the ideas as they stood when the wave
  started.

  Options:
    * `:parent_idea_ids` - ideas the parent comment belongs to
    * `:parent_placeholder?` - true when the parent is a deleted or dead placeholder
  """
  @spec match(Comment.t(), Context.t(), [Idea.t()], Models.t(), keyword()) ::
          {:ok, %Result{}} | {:error, term()}
  def match(%Comment{} = comment, %Context{} = context, snapshot, models, opts \\ []) do
    snapshot = Enum.sort_by(snapshot, & &1.id)
    ideas_by_id = Map.new(snapshot, &{&1.id, &1})
    parent_placeholder? = Keyword.get(opts, :parent_placeholder?, false)

    parent_ideas =
      if parent_placeholder?,
        do: [],
        else:
          opts
          |> Keyword.get(:parent_idea_ids, [])
          |> Enum.sort()
          |> Enum.flat_map(&List.wrap(ideas_by_id[&1]))

    cond do
      blank?(comment.own_text) ->
        only_quotes(comment, parent_placeholder?)

      comment.parent_id == nil ->
        match_ideas(comment, context, :top_level, snapshot, [], %{}, models)

      parent_placeholder? ->
        match_ideas(comment, context, :parent_unknown, snapshot, [], %{}, models)

      true ->
        classify_and_match(comment, context, snapshot, parent_ideas, models)
    end
  end

  defp blank?(text), do: text == nil or String.trim(text) == ""

  # Default awaiting confirmation (PRD: build defaults): a reply that is only quotes joins its parent's ideas as support,
  # like "+1"; a top-level one joins no idea. Both resolve after the wave.
  defp only_quotes(comment, parent_placeholder?) do
    relation =
      cond do
        comment.parent_id == nil -> :top_level
        parent_placeholder? -> :parent_unknown
        true -> :supports
      end

    {:ok,
     %Result{
       assignment: %Assignment{comment_id: comment.id, relation: relation},
       proposal: :no_substance
     }}
  end

  # Adapters may export classify_and_score/2 to answer the relation and the
  # same-idea scores in one request, since both read the same reply. The ideas
  # are scored speculatively, before the relation is known; the decisions below
  # are the same as the step-by-step path's. Not a behaviour callback, so plain
  # adapters and mocks need not define it.
  defp classify_and_match(comment, context, snapshot, parent_ideas, models) do
    if exports?(models.matcher, :classify_and_score, 2),
      do: classify_and_match_bundled(comment, context, snapshot, parent_ideas, models),
      else: classify_then_match(comment, context, snapshot, parent_ideas, models)
  end

  defp classify_and_match_bundled(comment, context, snapshot, parent_ideas, models) do
    with {:ok, shortlist, embedding} <- shortlist(context, snapshot, parent_ideas, models),
         claims = Enum.map(shortlist, &Idea.display_text/1),
         {:ok, {probabilities, scores}} <-
           Models.call(models, :matcher, & &1.classify_and_score(context, claims)) do
      relation = top_relation(probabilities)
      scores = shortlist |> Enum.map(& &1.id) |> Enum.zip(scores) |> Map.new()
      parent_matches = scores |> Map.take(Enum.map(parent_ideas, & &1.id)) |> attached()

      # A supporting reply joins the parent's ideas it matches, if any, before
      # any other idea (as in supports/5).
      idea_ids =
        if relation == :supports and parent_matches != [],
          do: parent_matches,
          else: attached(scores)

      case idea_ids do
        [] ->
          propose(comment, context, relation, embedding, models)

        _ ->
          {:ok,
           %Result{assignment: assignment(comment, relation, idea_ids), embedding: embedding}}
      end
    end
  end

  defp exports?(module, function, arity),
    do: Code.ensure_loaded?(module) and function_exported?(module, function, arity)

  defp classify_then_match(comment, context, snapshot, parent_ideas, models) do
    with {:ok, probabilities} <- Models.call(models, :matcher, & &1.classify_relation(context)) do
      relation = top_relation(probabilities)

      if relation == :supports and parent_ideas != [] do
        supports(comment, context, snapshot, parent_ideas, models)
      else
        match_ideas(comment, context, relation, snapshot, parent_ideas, %{}, models)
      end
    end
  end

  @doc "The highest-probability relation, ties broken rebuts, extends, asks, supports."
  def top_relation(probabilities) do
    @relation_order
    |> Enum.with_index()
    |> Enum.max_by(fn {label, index} -> {Map.get(probabilities, label, 0.0), -index} end)
    |> elem(0)
  end

  # A supporting reply is scored only against its parent's ideas first.
  defp supports(comment, context, snapshot, parent_ideas, models) do
    with {:ok, scores} <- score(context, parent_ideas, models) do
      case attached(scores) do
        [] -> match_ideas(comment, context, :supports, snapshot, parent_ideas, scores, models)
        idea_ids -> {:ok, %Result{assignment: assignment(comment, :supports, idea_ids)}}
      end
    end
  end

  # `known_scores` holds scores already computed for some ideas (the parent's,
  # from the supports step), so they are not requested twice.
  defp match_ideas(comment, context, relation, snapshot, parent_ideas, known_scores, models) do
    with {:ok, shortlist, embedding} <- shortlist(context, snapshot, parent_ideas, models),
         to_score = Enum.reject(shortlist, &Map.has_key?(known_scores, &1.id)),
         {:ok, new_scores} <- score(context, to_score, models) do
      scores = Map.merge(known_scores, new_scores)

      case attached(scores) do
        [] ->
          propose(comment, context, relation, embedding, models)

        idea_ids ->
          {:ok,
           %Result{assignment: assignment(comment, relation, idea_ids), embedding: embedding}}
      end
    end
  end

  defp shortlist(_context, [], parent_ideas, _models), do: {:ok, parent_ideas, nil}

  defp shortlist(context, snapshot, parent_ideas, models) do
    with {:ok, [embedding]} <-
           Models.call(models, :embedder, & &1.embed([context.own_text])) |> Vectors.pack_all() do
      nearest = Vectors.nearest(embedding, snapshot, @shortlist_size, & &1.embedding, & &1.id)
      {:ok, Enum.uniq_by(nearest ++ parent_ideas, & &1.id), embedding}
    end
  end

  # Adapters may export same_idea_many/2 to score every claim for one comment in
  # a single request (Jev bundles questions that share state). It is not a
  # behaviour callback, so plain adapters and mocks need not define it.
  defp score(_context, [], _models), do: {:ok, %{}}

  defp score(context, ideas, models) do
    if exports?(models.matcher, :same_idea_many, 2) do
      claims = Enum.map(ideas, &Idea.display_text/1)

      with {:ok, scores} <- Models.call(models, :matcher, & &1.same_idea_many(context, claims)) do
        {:ok, ideas |> Enum.map(& &1.id) |> Enum.zip(scores) |> Map.new()}
      end
    else
      Enum.reduce_while(ideas, {:ok, %{}}, fn idea, {:ok, scores} ->
        case Models.call(models, :matcher, & &1.same_idea(context, Idea.display_text(idea))) do
          {:ok, score} -> {:cont, {:ok, Map.put(scores, idea.id, score)}}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end
  end

  defp attached(scores) do
    for {idea_id, score} <- scores, score >= @threshold, do: idea_id
  end

  defp propose(comment, context, relation, embedding, models) do
    with {:ok, proposal} <- Models.call(models, :proposer, & &1.propose(context)) do
      {:ok,
       %Result{
         assignment: assignment(comment, relation, []),
         proposal: proposal,
         embedding: embedding
       }}
    end
  end

  defp assignment(comment, relation, idea_ids),
    do: %Assignment{comment_id: comment.id, relation: relation, idea_ids: Enum.sort(idea_ids)}

  @doc """
  Resolves the wave's replies whose proposer answer was `:no_substance`. Runs
  after the wave's reconciliation, so siblings' new ideas already exist.

    * pure agreement (`:supports`) joins every idea of the comment it replies to
    * pure negation (`:rebuts`) joins the ideas of the highest-ranked sibling that
      rebuts the same comment with substance
    * pure negations with no such sibling together form one new idea, claiming
      "Disagrees: <the parent's first idea>"
    * anything else joins no idea

  Returns the updated assignments and the new claims to turn into ideas, as
  `[%{claim: String.t(), comment_ids: [String.t()]}]`, in ranked order of the parent.

  A sibling in a later chunk of the same depth is not yet matched, so it cannot
  be chosen here; that only happens when a depth exceeds the chunk size.
  """
  @spec resolve_bare_replies([String.t()], Thread.t(), %{String.t() => Assignment.t()}, %{
          pos_integer() => Idea.t()
        }) ::
          {%{String.t() => Assignment.t()}, [%{claim: String.t(), comment_ids: [String.t()]}]}
  def resolve_bare_replies(bare_ids, %Thread{} = thread, assignments, ideas_by_id) do
    bare = MapSet.new(bare_ids)

    bare_ids
    |> Enum.group_by(&thread.comments[&1].parent_id)
    |> Enum.sort_by(fn {parent_id, _} -> rank_key(thread, parent_id) end)
    |> Enum.reduce({assignments, []}, fn {parent_id, replies}, {assignments, new_claims} ->
      replies = Enum.sort_by(replies, &rank_key(thread, &1))
      parent_ideas = parent_idea_ids(parent_id, thread, assignments)

      {assignments, negations} =
        resolve_group(replies, parent_id, parent_ideas, thread, assignments, bare)

      case {negations, parent_ideas} do
        {[], _} ->
          {assignments, new_claims}

        {_, []} ->
          {assignments, new_claims}

        {_, [first_idea | _]} ->
          claim = "Disagrees: " <> Idea.display_text(Map.fetch!(ideas_by_id, first_idea))
          {assignments, [%{claim: claim, comment_ids: negations} | new_claims]}
      end
    end)
    |> then(fn {assignments, new_claims} -> {assignments, Enum.reverse(new_claims)} end)
  end

  defp resolve_group(replies, parent_id, parent_ideas, thread, assignments, bare) do
    Enum.reduce(replies, {assignments, []}, fn reply_id, {assignments, negations} ->
      assignment = Map.fetch!(assignments, reply_id)

      case assignment.relation do
        :supports ->
          {Map.put(assignments, reply_id, %{assignment | idea_ids: parent_ideas}), negations}

        :rebuts ->
          case substantive_rebuttal(parent_id, thread, assignments, bare) do
            nil ->
              {assignments, negations ++ [reply_id]}

            idea_ids ->
              {Map.put(assignments, reply_id, %{assignment | idea_ids: idea_ids}), negations}
          end

        _ ->
          {assignments, negations}
      end
    end)
  end

  defp parent_idea_ids(nil, _thread, _assignments), do: []

  defp parent_idea_ids(parent_id, thread, assignments) do
    if Tree.placeholder?(thread.comments[parent_id]) do
      []
    else
      case Map.get(assignments, parent_id) do
        nil -> []
        assignment -> Enum.sort(assignment.idea_ids)
      end
    end
  end

  defp substantive_rebuttal(parent_id, thread, assignments, bare) do
    thread.children
    |> Map.get(parent_id || :root, [])
    |> Enum.find_value(fn sibling_id ->
      with false <- MapSet.member?(bare, sibling_id),
           %Assignment{relation: :rebuts, idea_ids: [_ | _] = idea_ids} <-
             Map.get(assignments, sibling_id) do
        idea_ids
      else
        _ -> nil
      end
    end)
  end

  defp rank_key(_thread, nil), do: {0, 0}

  defp rank_key(thread, comment_id) do
    comment = thread.comments[comment_id]
    siblings = Map.get(thread.children, comment.parent_id || :root, [])
    {comment.depth, Enum.find_index(siblings, &(&1 == comment_id)), comment_id}
  end
end
