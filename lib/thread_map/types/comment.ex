defmodule ThreadMap.Types.Comment do
  @moduledoc "One comment, normalized from its platform."

  @type status :: :live | :deleted | :dead
  @type quote_span :: %{text: String.t(), source: :parent | :external}

  @enforce_keys [:id, :depth]
  defstruct [
    # platform comment ID, as a string
    :id,
    # nil for top-level comments
    :parent_id,
    # nil when deleted
    :author,
    # DateTime
    :created_at,
    # plain text, HTML removed; paragraphs joined by a blank line
    :text,
    # URL of the comment on its platform
    :permalink,
    # 1 = top-level
    :depth,
    status: :live,
    # Departure from the spec's struct: the normalizer also keeps the paragraphs
    # it split `text` into, with a flag for paragraphs that were entirely italic,
    # because quote detection needs italics and `text` itself carries no markup.
    paragraphs: [],
    # set by ThreadMap.Quotes: the author's own words only
    own_text: nil,
    quotes: []
  ]

  @type paragraph :: %{text: String.t(), italic: boolean()}

  @type t :: %__MODULE__{
          id: String.t(),
          parent_id: String.t() | nil,
          author: String.t() | nil,
          created_at: DateTime.t() | nil,
          text: String.t() | nil,
          permalink: String.t() | nil,
          depth: pos_integer(),
          status: status(),
          paragraphs: [paragraph()],
          own_text: String.t() | nil,
          quotes: [quote_span()]
        }
end
