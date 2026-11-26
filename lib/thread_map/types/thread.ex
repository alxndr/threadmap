defmodule ThreadMap.Types.Thread do
  @moduledoc "A whole thread: every comment by ID, plus each comment's children in ranked order."

  alias ThreadMap.Types.Comment

  defstruct [
    :id,
    :title,
    :url,
    :platform,
    :fetched_at,
    # %{comment_id => Comment}
    comments: %{},
    # %{comment_id | :root => [comment_id]} in the platform's ranked order
    children: %{},
    # live comments on the platform, before pruning or selection
    total_count: 0,
    # live comments left out by selection
    omitted: 0
  ]

  @type t :: %__MODULE__{
          id: String.t() | nil,
          title: String.t() | nil,
          url: String.t() | nil,
          platform: atom() | nil,
          fetched_at: DateTime.t() | nil,
          comments: %{String.t() => Comment.t()},
          children: %{(String.t() | :root) => [String.t()]},
          total_count: non_neg_integer(),
          omitted: non_neg_integer()
        }
end
