defmodule ThreadMap.Edges do
  @moduledoc """
  Builds typed, weighted edges between ideas from the thread's real reply
  structure. Direction always means "responds to".
  """

  alias ThreadMap.Tree
  alias ThreadMap.Types.{Assignment, Edge, Thread}

  @edge_relations [:rebuts, :extends, :asks]
  # Tie order for an edge's type.
  @type_order [:rebuts, :extends, :asks]

  @doc """
  A reply relating by rebuts, extends or asks adds one reply to the edge from
  each of its ideas to each of its parent's ideas, skipping any pair where the
  two are the same idea. No weight threshold is applied; hiding weak edges is a
  display setting.
  """
  @spec build(Thread.t(), %{String.t() => Assignment.t()}) :: [Edge.t()]
  def build(%Thread{} = thread, assignments) do
    assignments
    |> Enum.sort_by(fn {comment_id, _} -> comment_id end)
    |> Enum.flat_map(fn {comment_id, assignment} ->
      reply_contributions(thread, assignments, comment_id, assignment)
    end)
    |> Enum.group_by(fn {from, to, _relation, _pair} -> {from, to} end)
    |> Enum.map(fn {{from, to}, contributions} -> to_edge(from, to, contributions) end)
    |> Enum.sort_by(&{&1.from, &1.to})
  end

  defp reply_contributions(thread, assignments, comment_id, %Assignment{
         relation: relation,
         idea_ids: idea_ids
       })
       when relation in @edge_relations do
    parent_id = thread.comments[comment_id].parent_id

    parent_ideas =
      case Map.get(assignments, parent_id) do
        %Assignment{idea_ids: ids} -> ids
        nil -> []
      end

    for from <- idea_ids,
        to <- parent_ideas,
        from != to,
        do: {from, to, relation, {comment_id, parent_id}}
  end

  defp reply_contributions(_thread, _assignments, _comment_id, _assignment), do: []

  defp to_edge(from, to, contributions) do
    by_type =
      Enum.reduce(contributions, %{rebuts: 0, extends: 0, asks: 0}, fn {_, _, relation, _},
                                                                       counts ->
        Map.update!(counts, relation, &(&1 + 1))
      end)

    %Edge{
      from: from,
      to: to,
      type: majority(by_type),
      reply_count: length(contributions),
      by_type: by_type,
      reply_pairs: contributions |> Enum.map(fn {_, _, _, pair} -> pair end) |> Enum.sort()
    }
  end

  defp majority(by_type) do
    @type_order
    |> Enum.with_index()
    |> Enum.max_by(fn {type, index} -> {by_type[type], -index} end)
    |> elem(0)
  end

  @doc """
  Per idea, how many of its comments reply to a deleted or dead placeholder.
  Those replies join ideas but draw no edge, because what they answered is unknown.
  """
  @spec replies_to_deleted(Thread.t(), %{String.t() => Assignment.t()}) :: %{
          pos_integer() => pos_integer()
        }
  def replies_to_deleted(%Thread{} = thread, assignments) do
    for {comment_id, %Assignment{idea_ids: idea_ids}} <- assignments,
        parent_id = thread.comments[comment_id].parent_id,
        parent_id != nil,
        Tree.placeholder?(thread.comments[parent_id]),
        idea_id <- idea_ids,
        reduce: %{} do
      counts -> Map.update(counts, idea_id, 1, &(&1 + 1))
    end
  end
end
