defmodule ThreadMap.Types.Assignment do
  @moduledoc "One per comment: which ideas it joined and how it relates to its parent."

  @type relation :: :top_level | :rebuts | :supports | :extends | :asks | :parent_unknown

  defstruct [:comment_id, :relation, idea_ids: []]

  @type t :: %__MODULE__{
          comment_id: String.t(),
          relation: relation() | nil,
          idea_ids: [pos_integer()]
        }
end
