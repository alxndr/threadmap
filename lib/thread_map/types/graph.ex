defmodule ThreadMap.Types.Graph do
  @moduledoc "The result of a run, or of a run so far."

  alias ThreadMap.Types.{Assignment, Edge, FoldedEntry, Idea}

  defstruct ideas: [],
            assignments: %{},
            edges: [],
            counts: %{},
            folded: [],
            replies_to_deleted: %{},
            failed: 0

  @type t :: %__MODULE__{
          ideas: [Idea.t()],
          assignments: %{String.t() => Assignment.t()},
          edges: [Edge.t()],
          counts: %{pos_integer() => %{people: non_neg_integer(), comments: non_neg_integer()}},
          folded: [FoldedEntry.t()],
          replies_to_deleted: %{pos_integer() => non_neg_integer()},
          failed: non_neg_integer()
        }
end
