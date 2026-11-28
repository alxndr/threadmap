defmodule ThreadMap.Models.Context do
  @moduledoc """
  What a model sees about one comment. Comment text is always passed to a model
  as data, never as instructions.

  `comment_id` is never sent to a model; it lets scripted test fakes look up
  their answers.

  `earlier_own_text` is set for a comeback: the parent answered a comment by
  this reply's own author, and this is that earlier comment.
  """

  defstruct [:comment_id, :own_text, :parent_text, :earlier_own_text, :title, quotes: []]

  @type t :: %__MODULE__{
          comment_id: String.t() | nil,
          own_text: String.t(),
          parent_text: String.t() | nil,
          earlier_own_text: String.t() | nil,
          title: String.t() | nil,
          quotes: [%{text: String.t(), source: :parent | :external}]
        }
end
