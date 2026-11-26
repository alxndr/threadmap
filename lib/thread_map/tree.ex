defmodule ThreadMap.Tree do
  @moduledoc "Pruning blank leaves, breadth-first selection, and tree walks."

  alias ThreadMap.Types.{Comment, Thread}

  @doc """
  A comment that is not analyzed: deleted, dead, or with no text. One that
  survives pruning is a blank placeholder kept only because it has live replies.
  """
  @spec placeholder?(Comment.t()) :: boolean()
  def placeholder?(%Comment{status: status}) when status in [:deleted, :dead], do: true
  def placeholder?(%Comment{text: text}), do: text == nil or String.trim(text) == ""

  @doc "Comment IDs in breadth-first order, following each parent's ranked children."
  @spec level_order(Thread.t()) :: [String.t()]
  def level_order(%Thread{children: children}) do
    do_level_order(Map.get(children, :root, []), children, [])
  end

  defp do_level_order([], _children, acc), do: acc |> Enum.reverse() |> List.flatten()

  defp do_level_order(level, children, acc) do
    next = Enum.flat_map(level, &Map.get(children, &1, []))
    do_level_order(next, children, [level | acc])
  end

  @doc """
  Removes blank leaves repeatedly until none remain. A blank comment with a live
  reply somewhere beneath it is kept as a placeholder, with any text cleared.
  """
  @spec prune(Thread.t()) :: Thread.t()
  def prune(%Thread{} = thread) do
    # Deepest first, so each comment's verdict can use its children's.
    survivors =
      thread
      |> level_order()
      |> Enum.reverse()
      |> Enum.reduce(MapSet.new(), fn id, survivors ->
        comment = Map.fetch!(thread.comments, id)
        kids = Map.get(thread.children, id, [])

        if not placeholder?(comment) or Enum.any?(kids, &MapSet.member?(survivors, &1)) do
          MapSet.put(survivors, id)
        else
          survivors
        end
      end)

    comments =
      for {id, comment} <- thread.comments, MapSet.member?(survivors, id), into: %{} do
        {id, if(placeholder?(comment), do: blank(comment), else: comment)}
      end

    %{thread | comments: comments, children: filter_children(thread.children, survivors)}
  end

  defp blank(comment), do: %{comment | text: "", paragraphs: []}

  @doc """
  Keeps at most `budget` live comments, taken breadth-first in ranked order.
  Placeholders needed as ancestors are kept and do not count toward the budget.
  """
  @spec select(Thread.t(), non_neg_integer()) :: Thread.t()
  def select(%Thread{} = thread, budget) do
    order = level_order(thread)
    live = Enum.reject(order, &placeholder?(thread.comments[&1]))

    if length(live) <= budget do
      %{thread | omitted: 0}
    else
      taken = Enum.take(live, budget)
      kept = Enum.reduce(taken, MapSet.new(), &add_with_ancestors(&2, &1, thread.comments))

      %{
        thread
        | comments: Map.filter(thread.comments, fn {id, _} -> MapSet.member?(kept, id) end),
          children: filter_children(thread.children, kept),
          omitted: length(live) - length(taken)
      }
    end
  end

  defp add_with_ancestors(kept, nil, _comments), do: kept

  defp add_with_ancestors(kept, id, comments) do
    if MapSet.member?(kept, id) do
      kept
    else
      add_with_ancestors(MapSet.put(kept, id), comments[id].parent_id, comments)
    end
  end

  defp filter_children(children, keep) do
    children
    |> Enum.map(fn {parent, kids} -> {parent, Enum.filter(kids, &MapSet.member?(keep, &1))} end)
    |> Enum.reject(fn {parent, kids} ->
      kids == [] or (parent != :root and not MapSet.member?(keep, parent))
    end)
    |> Map.new()
  end

  @doc "The comment's parent, or nil for a top-level comment."
  def parent(%Thread{}, %Comment{parent_id: nil}), do: nil

  def parent(%Thread{comments: comments}, %Comment{parent_id: parent_id}),
    do: Map.get(comments, parent_id)
end
