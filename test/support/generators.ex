defmodule ThreadMap.Generators do
  @moduledoc "StreamData generators for random comment trees."

  use ExUnitProperties

  alias ThreadMap.Types.{Comment, Thread}

  @words ~w(remote work hurts mentoring docs juniors faster data says otherwise cost overstated
            the a is not because we our team ramped written agree no yes maybe)
  @authors ~w(alice bob carol dave erin fay gus hal)

  @doc """
  A random thread: depth up to `max_depth`, up to `max_children` replies per comment,
  with random deleted, dead and empty comments.
  """
  def thread(opts \\ []) do
    max_depth = Keyword.get(opts, :max_depth, 8)
    max_children = Keyword.get(opts, :max_children, 5)

    gen all(seed <- integer(1..1_000_000_000), size <- integer(0..60)) do
      # Build the shape from a seeded :rand stream so trees can be deep without
      # StreamData having to generate a nested structure.
      state = :rand.seed_s(:exsss, {seed, seed + 1, seed + 2})

      {comments, children, _state, _next} =
        grow(:root, 1, size, max_depth, max_children, state, 1)

      %Thread{
        id: "gen",
        title: "Generated",
        platform: :hacker_news,
        fetched_at: ~U[2026-11-26 12:00:00Z],
        comments: comments,
        children: children,
        total_count:
          Enum.count(comments, fn {_, c} -> c.status == :live and String.trim(c.text) != "" end)
      }
    end
  end

  defp grow(_parent, _depth, budget, _max_depth, _max_children, state, next) when budget <= 0,
    do: {%{}, %{}, state, next}

  defp grow(_parent, depth, _budget, max_depth, _max_children, state, next)
       when depth > max_depth,
       do: {%{}, %{}, state, next}

  defp grow(parent, depth, budget, max_depth, max_children, state, next) do
    {child_count, state} = :rand.uniform_s(max_children + 1, state)
    child_count = min(child_count - 1, budget)

    Enum.reduce(1..child_count//1, {%{}, %{}, state, next}, fn _,
                                                               {comments, children, state, next} ->
      id = "c" <> String.pad_leading(Integer.to_string(next), 4, "0")
      {comment, state} = random_comment(id, parent, depth, state)
      {sub_budget, state} = :rand.uniform_s(max(budget, 1), state)

      {sub_comments, sub_children, state, next} =
        grow(id, depth + 1, sub_budget - 1, max_depth, max_children, state, next + 1)

      {
        comments |> Map.put(id, comment) |> Map.merge(sub_comments),
        children
        |> Map.update(parent, [id], &(&1 ++ [id]))
        |> Map.merge(sub_children),
        state,
        next
      }
    end)
  end

  defp random_comment(id, parent, depth, state) do
    {kind, state} = :rand.uniform_s(10, state)
    {word_count, state} = :rand.uniform_s(12, state)
    {words, state} = pick_words(word_count, state)
    {author_index, state} = :rand.uniform_s(length(@authors), state)
    author = Enum.at(@authors, author_index - 1)

    {status, author, text} =
      case kind do
        1 -> {:deleted, nil, ""}
        2 -> {:dead, author, ""}
        3 -> {:live, author, "  "}
        _ -> {:live, author, Enum.join(words, " ")}
      end

    comment = %Comment{
      id: id,
      parent_id: if(parent == :root, do: nil, else: parent),
      depth: depth,
      author: author,
      status: status,
      text: text,
      paragraphs: if(String.trim(text) == "", do: [], else: [%{text: text, italic: false}]),
      created_at: ~U[2026-11-26 10:00:00Z],
      permalink: "https://news.ycombinator.com/item?id=#{id}"
    }

    {comment, state}
  end

  defp pick_words(count, state) do
    Enum.map_reduce(1..count, state, fn _, state ->
      {index, state} = :rand.uniform_s(length(@words), state)
      {Enum.at(@words, index - 1), state}
    end)
  end

  @doc "A paragraph list made of plain, italic and `>` quote paragraphs."
  def paragraphs do
    paragraph =
      gen all(
            kind <- member_of([:plain, :plain, :italic, :quote]),
            words <- list_of(member_of(@words), min_length: 1, max_length: 10)
          ) do
        text = Enum.join(words, " ")

        case kind do
          :plain -> %{text: text, italic: false}
          :italic -> %{text: text, italic: true}
          :quote -> %{text: "> " <> text, italic: false}
          :quote_line -> %{text: "intro words\n> " <> text <> "\nafter words", italic: false}
        end
      end

    list_of(paragraph, max_length: 6)
  end
end
