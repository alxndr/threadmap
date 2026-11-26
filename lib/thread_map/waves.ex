defmodule ThreadMap.Waves do
  @moduledoc "Plans the breadth-first waves the pipeline processes, one depth at a time."

  alias ThreadMap.Tree
  alias ThreadMap.Types.Thread

  # placeholder: comments per wave before a depth is split
  @default_chunk_size 250

  @spec plan(Thread.t(), pos_integer()) :: [[String.t()]]
  def plan(%Thread{} = thread, chunk_size \\ @default_chunk_size) do
    thread
    |> Tree.level_order()
    |> Enum.reject(&Tree.placeholder?(thread.comments[&1]))
    |> Enum.chunk_by(&thread.comments[&1].depth)
    |> Enum.flat_map(&Enum.chunk_every(&1, chunk_size))
  end
end
