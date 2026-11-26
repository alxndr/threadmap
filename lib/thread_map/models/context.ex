defmodule ThreadMap.Models.Context do
  @moduledoc """
  What a model sees about one comment. Comment text is always passed to a model
  as data, never as instructions.

  `comment_id` is never sent to a model; it lets scripted test fakes look up
  their answers.
  """

  defstruct [:comment_id, :own_text, :parent_text, :title, quotes: []]

  @type t :: %__MODULE__{
          comment_id: String.t() | nil,
          own_text: String.t(),
          parent_text: String.t() | nil,
          title: String.t() | nil,
          quotes: [%{text: String.t(), source: :parent | :external}]
        }
end
