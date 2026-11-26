defmodule ThreadMap.Fold do
  @moduledoc """
  Folding by engagement. A leaf idea is one no other idea responds to (counting
  every edge, including weak ones). Each idea's leaf children, when there are two
  or more, fold into one expandable entry, so ideas that drew responses stay
  visible and repetition alone earns no space. Folding is a single pass and
  never cascades up the graph.
  """

  alias ThreadMap.Counts
  alias ThreadMap.Types.{Edge, FoldedEntry, Idea, Thread}

  # placeholder: labels previewed per folded entry
  @preview_count 2

  @spec fold([Idea.t()], [Edge.t()], map(), Thread.t()) :: [FoldedEntry.t()]
  def fold(ideas, edges, counts, %Thread{} = thread) do
    ideas = Enum.sort_by(ideas, & &1.id)
    by_id = Map.new(ideas, &{&1.id, &1})
    leaves = leaf_ids(ideas, edges)

    under_entries =
      for target <- Enum.map(ideas, & &1.id),
          children = leaf_children(edges, leaves, target),
          length(children) >= 2,
          do: entry(target, children, by_id, counts, thread)

    connected = MapSet.new(Enum.flat_map(edges, &[&1.from, &1.to]))
    unconnected = for idea <- ideas, not MapSet.member?(connected, idea.id), do: idea.id

    unconnected_entries =
      if length(unconnected) >= 2,
        do: [entry(:unconnected, unconnected, by_id, counts, thread)],
        else: []

    under_entries ++ unconnected_entries
  end

  @doc """
  Ideas not drawn as nodes: every idea in some folded entry, except a leaf that
  is the only leaf child of some idea, which stays drawn there.
  """
  @spec hidden_ids([Idea.t()], [Edge.t()], [FoldedEntry.t()]) :: MapSet.t(pos_integer())
  def hidden_ids(ideas, edges, entries) do
    leaves = leaf_ids(ideas, edges)

    only_children =
      for idea <- ideas,
          [only] <- [leaf_children(edges, leaves, idea.id)],
          into: MapSet.new(),
          do: only

    entries
    |> Enum.flat_map(& &1.idea_ids)
    |> MapSet.new()
    |> MapSet.difference(only_children)
  end

  defp leaf_ids(ideas, edges) do
    has_incoming = MapSet.new(edges, & &1.to)
    for idea <- ideas, not MapSet.member?(has_incoming, idea.id), into: MapSet.new(), do: idea.id
  end

  defp leaf_children(edges, leaves, target) do
    for edge <- edges,
        edge.to == target,
        MapSet.member?(leaves, edge.from),
        uniq: true,
        do: edge.from
  end

  defp entry(under, idea_ids, by_id, counts, thread) do
    sorted =
      Enum.sort_by(idea_ids, fn id ->
        count = Map.get(counts, id, %{people: 0, comments: 0})
        {-count.people, -count.comments, id}
      end)

    comment_ids =
      sorted |> Enum.map(&by_id[&1].comment_ids) |> Enum.reduce(MapSet.new(), &MapSet.union/2)

    totals = Counts.totals(comment_ids, thread)

    %FoldedEntry{
      under: under,
      idea_ids: sorted,
      preview_ids: Enum.take(sorted, @preview_count),
      people: totals.people,
      comments: totals.comments
    }
  end
end
