defmodule ThreadMap.Types.Edge do
  @moduledoc "An aggregate of real replies from comments in one idea to comments in another."

  @type relation_type :: :rebuts | :extends | :asks

  defstruct [
    # idea IDs; `from` responds to `to`
    :from,
    :to,
    # majority of by_type; ties go rebuts, then extends, then asks
    :type,
    reply_count: 0,
    by_type: %{rebuts: 0, extends: 0, asks: 0},
    # [{reply_comment_id, parent_comment_id}], sorted
    reply_pairs: []
  ]

  @type t :: %__MODULE__{
          from: pos_integer(),
          to: pos_integer(),
          type: relation_type(),
          reply_count: non_neg_integer(),
          by_type: %{relation_type() => non_neg_integer()},
          reply_pairs: [{String.t(), String.t()}]
        }
end
