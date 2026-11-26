defmodule ThreadMap.UnionFind do
  @moduledoc """
  Disjoint sets over arbitrary keys, used to merge matching ideas transitively.
  The representative of a set is always its smallest member, so merges are
  deterministic whatever order pairs arrive in.
  """

  @opaque t :: %{optional(term()) => term()}

  def new(keys), do: Map.new(keys, &{&1, &1})

  def find(sets, key) do
    case Map.fetch!(sets, key) do
      ^key -> key
      parent -> find(sets, parent)
    end
  end

  def union(sets, left, right) do
    left_root = find(sets, left)
    right_root = find(sets, right)

    cond do
      left_root == right_root -> sets
      left_root < right_root -> Map.put(sets, right_root, left_root)
      true -> Map.put(sets, left_root, right_root)
    end
  end

  @doc "Groups as lists, each sorted, ordered by smallest member."
  def groups(sets) do
    sets
    |> Map.keys()
    |> Enum.group_by(&find(sets, &1))
    |> Map.values()
    |> Enum.map(&Enum.sort/1)
    |> Enum.sort()
  end
end
