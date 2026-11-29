defmodule ThreadMap.Pipeline do
  @moduledoc """
  Orchestrates analysis of a fetched, pruned and selected thread: quote
  marking, the wave loop (match, reconcile, resolve bare replies), cleanup, and
  the display reductions. Reports progress through a `notify` callback after
  every wave, so the browser can render while deeper waves run.

  Concurrency: comments within a wave are matched in parallel; actual model
  calls are capped per service by `ThreadMap.Models.Gate`. Results are
  collected in input order, so the same inputs always produce the same graph.
  """

  require Logger

  alias ThreadMap.{
    Counts,
    Edges,
    Fold,
    Matching,
    Models,
    PanelData,
    Payload,
    Quotes,
    Reconcile,
    Tree,
    Waves
  }

  alias ThreadMap.Models.Context
  alias ThreadMap.Types.{Graph, Thread}

  # placeholder: comments matched at once; model gates cap the real calls
  # Comments matched at once. Jev answers at most 16 calls at a time (its
  # gate), so more tasks would only wait, each holding its comment's work.
  @default_concurrency 16
  @embed_batch 128

  @type event ::
          {:wave_done, non_neg_integer(), map()}
          | {:cleanup_done, map()}

  @doc """
  Runs the analysis and returns the final `Graph`.

  Options:
    * `:models` - model adapters (default `ThreadMap.Models.config/0`)
    * `:notify` - `fn event -> any end`, called with each `t:event/0`
    * `:concurrency` - comments matched at once
    * `:chunk_size` - wave chunk size
  """
  @spec analyze(Thread.t(), keyword()) :: Graph.t()
  def analyze(%Thread{} = thread, opts \\ []) do
    models = Keyword.get_lazy(opts, :models, &Models.config/0)
    notify = Keyword.get(opts, :notify, fn _event -> :ok end)
    concurrency = Keyword.get(opts, :concurrency, @default_concurrency)

    thread = mark_quotes(thread)

    waves =
      if opts[:chunk_size], do: Waves.plan(thread, opts[:chunk_size]), else: Waves.plan(thread)

    same_claim_cache = Reconcile.new_cache()

    initial = %{
      ideas: [],
      next_id: 1,
      assignments: %{},
      embeddings: %{},
      failed: MapSet.new(),
      same_claim_cache: same_claim_cache
    }

    state =
      waves
      |> Enum.with_index()
      |> Enum.reduce(initial, fn {wave, index}, state ->
        state = run_wave(wave, index, thread, state, models, concurrency)
        notify.({:wave_done, index, Payload.build(thread, graph(thread, state), false)})
        state
      end)

    state = cleanup(thread, state, models)
    graph = graph(thread, state)

    # The final payload also carries everything the popups need, so the
    # browser holds it and the server keeps nothing after the run (ADR 0009).
    payload =
      thread
      |> Payload.build(graph, true)
      |> Map.put("details", PanelData.build(thread, graph, models))

    notify.({:cleanup_done, payload})
    Reconcile.delete_cache(same_claim_cache)
    graph
  end

  @doc "Marks quotes in every live comment against its parent."
  def mark_quotes(%Thread{} = thread) do
    comments =
      Map.new(thread.comments, fn {id, comment} ->
        parent = if comment.parent_id, do: thread.comments[comment.parent_id]
        {id, Quotes.mark(comment, parent)}
      end)

    %{thread | comments: comments}
  end

  defp run_wave(wave, index, thread, state, models, concurrency) do
    snapshot = state.ideas

    results =
      wave
      |> Task.async_stream(&match_one(&1, thread, snapshot, state.assignments, models),
        max_concurrency: concurrency,
        ordered: true,
        timeout: :infinity
      )
      |> Enum.zip(wave)
      |> Enum.map(fn
        {{:ok, result}, comment_id} -> {comment_id, result}
        {{:exit, reason}, comment_id} -> {comment_id, {:error, {:exit, reason}}}
      end)

    state =
      Enum.reduce(results, state, fn
        {comment_id, {:ok, result}}, state ->
          state
          |> put_in([:assignments, comment_id], result.assignment)
          |> then(fn state ->
            if result.embedding,
              do: put_in(state, [:embeddings, comment_id], result.embedding),
              else: state
          end)

        {comment_id, {:error, reason}}, state ->
          Logger.warning("comment left out after model failures",
            comment_id: comment_id,
            reason: inspect(reason)
          )

          %{state | failed: MapSet.put(state.failed, comment_id)}
      end)

    candidates =
      for {comment_id, {:ok, %{proposal: claims}}} <- results,
          is_list(claims),
          claim <- claims,
          do: %{comment_id: comment_id, claim: claim}

    bare = for {comment_id, {:ok, %{proposal: :no_substance}}} <- results, do: comment_id

    state
    |> add_reconciled(candidates, index, models)
    |> add_bare_replies(bare, index, thread, models)
    |> sync_membership()
  end

  @doc """
  What the models see about one comment of a quote-marked thread: its own
  words, its parent's, the post title, and for a comeback (the parent answered
  a comment by this reply's own author) that earlier comment.
  """
  @spec context(Thread.t(), String.t()) :: Context.t()
  def context(%Thread{} = thread, comment_id) do
    comment = thread.comments[comment_id]
    parent = if comment.parent_id, do: thread.comments[comment.parent_id]

    %Context{
      comment_id: comment_id,
      own_text: comment.own_text,
      parent_text: parent && (parent.own_text || parent.text),
      earlier_own_text: earlier_own_text(comment, parent, thread),
      title: thread.title,
      quotes: comment.quotes
    }
  end

  # A comeback: the parent answered a comment by this reply's own author. That
  # earlier comment helps tell a defence of it ("rebuts") from building on the
  # parent ("extends"); see Questions.comeback_relation/0.
  defp earlier_own_text(_comment, nil, _thread), do: nil

  defp earlier_own_text(comment, parent, thread) do
    earlier = if parent.parent_id, do: thread.comments[parent.parent_id]

    comeback? =
      earlier != nil and comment.author != nil and earlier.author == comment.author and
        parent.author != comment.author

    if comeback?, do: earlier.own_text || earlier.text
  end

  defp match_one(comment_id, thread, snapshot, assignments, models) do
    comment = thread.comments[comment_id]
    parent = if comment.parent_id, do: thread.comments[comment.parent_id]
    context = context(thread, comment_id)

    parent_idea_ids =
      case parent && Map.get(assignments, parent.id) do
        %{idea_ids: idea_ids} -> idea_ids
        _ -> []
      end

    Matching.match(comment, context, snapshot, models,
      parent_idea_ids: parent_idea_ids,
      parent_placeholder?: parent != nil and Tree.placeholder?(parent)
    )
  end

  defp add_reconciled(state, candidates, index, models) do
    case Reconcile.wave(candidates, models,
           next_id: state.next_id,
           wave: index,
           same_claim_cache: state.same_claim_cache
         ) do
      {:ok, ideas, next_id} ->
        state |> add_ideas(ideas) |> Map.put(:next_id, next_id)

      {:error, reason} ->
        Logger.warning("wave reconciliation failed", wave: index, reason: inspect(reason))
        fail_comments(state, Enum.map(candidates, & &1.comment_id))
    end
  end

  defp add_bare_replies(state, [], _index, _thread, _models), do: state

  defp add_bare_replies(state, bare, index, thread, models) do
    ideas_by_id = Map.new(state.ideas, &{&1.id, &1})

    {assignments, new_claims} =
      Matching.resolve_bare_replies(bare, thread, state.assignments, ideas_by_id)

    state = %{state | assignments: assignments}

    case Reconcile.new_ideas(new_claims, models, next_id: state.next_id, wave: index) do
      {:ok, ideas, next_id} ->
        state |> add_ideas(ideas) |> Map.put(:next_id, next_id)

      {:error, reason} ->
        Logger.warning("creating ideas for bare replies failed",
          wave: index,
          reason: inspect(reason)
        )

        fail_comments(state, Enum.flat_map(new_claims, & &1.comment_ids))
    end
  end

  # New ideas carry their comments; record the membership on each comment's assignment.
  defp add_ideas(state, ideas) do
    assignments =
      for idea <- ideas, comment_id <- Enum.sort(idea.comment_ids), reduce: state.assignments do
        assignments ->
          update_in(assignments, [comment_id], fn assignment ->
            %{assignment | idea_ids: Enum.sort(Enum.uniq([idea.id | assignment.idea_ids]))}
          end)
      end

    %{state | ideas: state.ideas ++ ideas, assignments: assignments}
  end

  defp fail_comments(state, comment_ids) do
    %{
      state
      | failed: Enum.into(comment_ids, state.failed),
        assignments: Map.drop(state.assignments, comment_ids)
    }
  end

  # Assignments are the source of truth for membership; ideas mirror them.
  defp sync_membership(state) do
    members =
      for {comment_id, assignment} <- state.assignments,
          idea_id <- assignment.idea_ids,
          reduce: %{} do
        acc -> Map.update(acc, idea_id, MapSet.new([comment_id]), &MapSet.put(&1, comment_id))
      end

    ideas =
      state.ideas
      |> Enum.map(&%{&1 | comment_ids: Map.get(members, &1.id, MapSet.new())})
      |> Enum.reject(&(MapSet.size(&1.comment_ids) == 0))

    %{state | ideas: ideas}
  end

  defp cleanup(thread, state, models) do
    texts =
      for {comment_id, _} <- state.assignments,
          into: %{},
          do: {comment_id, thread.comments[comment_id].own_text || ""}

    embeddings = embed_missing(texts, state.embeddings, models)

    {ideas, assignments} =
      Reconcile.cleanup(state.ideas, state.assignments, models,
        comment_texts: texts,
        comment_embeddings: embeddings,
        same_claim_cache: state.same_claim_cache
      )

    sync_membership(%{state | ideas: ideas, assignments: assignments})
  end

  # Embeds every assigned comment matching did not embed, so labels are chosen
  # from texts nearest each idea's true centre. Failures only cost label quality.
  defp embed_missing(texts, embeddings, models) do
    texts
    |> Enum.reject(fn {comment_id, text} ->
      Map.has_key?(embeddings, comment_id) or String.trim(text) == ""
    end)
    |> Enum.sort()
    |> Enum.chunk_every(@embed_batch)
    |> Enum.reduce(embeddings, fn batch, embeddings ->
      case Models.call(models, :embedder, & &1.embed(Enum.map(batch, fn {_, text} -> text end)))
           |> ThreadMap.Vectors.pack_all() do
        {:ok, vectors} ->
          batch |> Enum.map(&elem(&1, 0)) |> Enum.zip(vectors) |> Enum.into(embeddings)

        {:error, _} ->
          embeddings
      end
    end)
  end

  @doc false
  def graph(thread, state) do
    ideas = Enum.sort_by(state.ideas, & &1.id)
    edges = Edges.build(thread, state.assignments)
    counts = Counts.compute(ideas, thread)

    %Graph{
      ideas: ideas,
      assignments: state.assignments,
      edges: edges,
      counts: counts,
      folded: Fold.fold(ideas, edges, counts, thread),
      replies_to_deleted: Edges.replies_to_deleted(thread, state.assignments),
      failed: MapSet.size(state.failed)
    }
  end
end
