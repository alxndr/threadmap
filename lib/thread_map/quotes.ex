defmodule ThreadMap.Quotes do
  @moduledoc """
  Splits a comment into its author's own words and the spans it quotes, so the
  matcher can see quotes labeled as "text this reply is responding to" and
  excerpts are never drawn from someone else's words.
  """

  alias ThreadMap.Types.Comment

  # placeholder: share of a quote's words that must appear, in order, in the parent
  @close_match_share 0.8

  @spec mark(Comment.t(), Comment.t() | nil) :: Comment.t()
  def mark(%Comment{} = comment, parent) do
    parent_text = if parent, do: parent.text || "", else: ""

    {own, quotes} =
      comment.paragraphs
      |> Enum.flat_map(&quote_lines/1)
      |> Enum.reduce({[], []}, fn paragraph, {own, quotes} ->
        case classify(paragraph, parent_text) do
          {:quote, span} -> {own, [span | quotes]}
          :own -> {[paragraph.text | own], quotes}
        end
      end)

    %{
      comment
      | own_text: own |> Enum.reverse() |> Enum.join("\n\n"),
        quotes: Enum.reverse(quotes)
    }
  end

  # HN keeps literal newlines inside a paragraph, so a `>` quote can be one line
  # of a larger paragraph. Split such paragraphs into runs of quoted and
  # unquoted lines, each treated as its own paragraph.
  defp quote_lines(%{text: text} = paragraph) do
    lines = String.split(text, "\n")

    if length(lines) > 1 and Enum.any?(lines, &String.starts_with?(String.trim_leading(&1), ">")) do
      lines
      |> Enum.chunk_by(&String.starts_with?(String.trim_leading(&1), ">"))
      |> Enum.flat_map(fn
        [first | _] = run ->
          if String.starts_with?(String.trim_leading(first), ">"),
            do: Enum.map(run, &%{text: String.trim_leading(&1), italic: false}),
            else: [%{text: run |> Enum.join("\n") |> String.trim(), italic: paragraph.italic}]
      end)
      |> Enum.reject(&(&1.text == ""))
    else
      [paragraph]
    end
  end

  defp classify(%{text: ">" <> rest}, parent_text) do
    text = String.trim(rest)
    {:quote, %{text: text, source: source(text, parent_text)}}
  end

  # An entirely italic paragraph is a quote only if it closely matches the
  # parent; otherwise the author is emphasizing their own words.
  defp classify(%{text: text, italic: true}, parent_text) do
    if parent_text != "" and close_match?(text, parent_text) do
      {:quote, %{text: text, source: :parent}}
    else
      :own
    end
  end

  defp classify(_paragraph, _parent_text), do: :own

  defp source(_text, ""), do: :external

  defp source(text, parent_text),
    do: if(close_match?(text, parent_text), do: :parent, else: :external)

  @doc "True when at least 80% of the quote's normalized words appear in order in the parent."
  @spec close_match?(String.t(), String.t()) :: boolean()
  def close_match?(quote_text, parent_text) do
    quote_words = normalized_words(quote_text)
    parent_words = normalized_words(parent_text)

    case quote_words do
      [] -> false
      _ -> lcs_length(quote_words, parent_words) / length(quote_words) >= @close_match_share
    end
  end

  defp normalized_words(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\s']/u, " ")
    |> String.split()
  end

  # Longest common subsequence length, one row at a time.
  defp lcs_length(quote_words, parent_words) do
    initial_row = List.duplicate(0, length(parent_words) + 1)

    quote_words
    |> Enum.reduce(initial_row, fn quote_word, previous_row ->
      {row, _} =
        parent_words
        |> Enum.zip(Enum.zip(previous_row, tl(previous_row)))
        |> Enum.reduce({[0], 0}, fn {parent_word, {diagonal, above}}, {row_reversed, left} ->
          value = if parent_word == quote_word, do: diagonal + 1, else: max(above, left)
          {[value | row_reversed], value}
        end)

      Enum.reverse(row)
    end)
    |> List.last()
  end
end
