defmodule ThreadMap.Types.FoldedEntry do
  @moduledoc "Several leaf ideas shown as one expandable entry."

  defstruct [
    # idea ID it folds beneath, or :unconnected
    :under,
    # sorted by people, then comments, descending, then by ID
    idea_ids: [],
    # first 2 of idea_ids (placeholder count)
    preview_ids: [],
    # distinct people and distinct comments across the entry's ideas
    people: 0,
    comments: 0
  ]

  @type t :: %__MODULE__{
          under: pos_integer() | :unconnected,
          idea_ids: [pos_integer()],
          preview_ids: [pos_integer()],
          people: non_neg_integer(),
          comments: non_neg_integer()
        }
end
