defmodule ThreadMap.Types.Idea do
  @moduledoc "A group of comments making the same claim with the same stance."

  defstruct [
    # integer, assigned in creation order; stable within a run
    :id,
    # one-sentence claim, used as the label until cleanup
    :claim,
    # 5 to 10 words, written at cleanup
    :label,
    # nil until a reader opens the panel
    :summary,
    # list of floats, from the Embedder (embedding of the claim)
    :embedding,
    :created_in_wave,
    comment_ids: MapSet.new()
  ]

  @type t :: %__MODULE__{
          id: pos_integer(),
          claim: String.t(),
          label: String.t() | nil,
          summary: String.t() | nil,
          embedding: [float()] | nil,
          created_in_wave: non_neg_integer() | nil,
          comment_ids: MapSet.t(String.t())
        }

  @doc "The text a reader sees: the label once written, otherwise the claim."
  def display_text(%__MODULE__{label: nil, claim: claim}), do: claim
  def display_text(%__MODULE__{label: label}), do: label
end
