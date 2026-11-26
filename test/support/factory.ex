defmodule ThreadMap.Factory do
  @moduledoc """
  Builds a `Thread` from an indented outline, so a test reads like the thread it models.

      c1 alice: Remote work hurts mentoring.
        c2 [deleted]
          c3 bob: Our juniors ramped faster remotely.
        c4 carol: > Remote work hurts mentoring.
                  Only without written docs.
      c5 [dead] spam

  Each comment line is `<id> <author>: <text>`, `<id> [deleted]` or `<id> [dead] <text>`,
  indented two spaces per level. A line that does not start a comment continues the
  comment above it as a new paragraph. A paragraph wrapped in `*...*` is entirely italic.
  Children keep the order they appear in, which stands in for the platform's ranking.
  """

  alias ThreadMap.Types.{Comment, Thread}

  @comment_line ~r/^(?<indent> *)(?<id>[\w-]+) (?:(?<flag>\[deleted\]|\[dead\])\s*(?<flag_text>.*)|(?<author>[\w-]+):(?<text>.*))$/

  def tree(outline, opts \\ []) do
    {comments_in_order, _stack} =
      outline
      |> String.split("\n")
      |> Enum.reject(&(String.trim(&1) == ""))
      |> Enum.reduce({[], []}, &parse_line/2)

    comments_in_order = Enum.reverse(comments_in_order)

    comments =
      Map.new(comments_in_order, fn comment ->
        paragraphs = Enum.reverse(comment.paragraphs)
        text = paragraphs |> Enum.map(& &1.text) |> Enum.join("\n\n")
        {comment.id, %{comment | paragraphs: paragraphs, text: text}}
      end)

    children =
      Enum.reduce(Enum.reverse(comments_in_order), %{}, fn comment, acc ->
        Map.update(acc, comment.parent_id || :root, [comment.id], &[comment.id | &1])
      end)

    live_count =
      Enum.count(comments, fn {_id, comment} ->
        comment.status == :live and String.trim(comment.text) != ""
      end)

    %Thread{
      id: Keyword.get(opts, :id, "t1"),
      title: Keyword.get(opts, :title, "Test thread"),
      url: "https://news.ycombinator.com/item?id=t1",
      platform: :hacker_news,
      fetched_at: ~U[2026-11-26 12:00:00Z],
      comments: comments,
      children: children,
      total_count: live_count
    }
  end

  defp parse_line(line, {comments, stack}) do
    case Regex.named_captures(@comment_line, line) do
      %{"indent" => indent, "id" => id} = captures ->
        depth = div(String.length(indent), 2) + 1
        stack = Enum.drop_while(stack, fn {stack_depth, _id} -> stack_depth >= depth end)

        parent_id =
          case stack do
            [{_depth, parent_id} | _] -> parent_id
            [] -> nil
          end

        comment = build_comment(id, depth, parent_id, captures)
        {[comment | comments], [{depth, id} | stack]}

      nil ->
        [current | rest] = comments
        {[add_paragraph(current, String.trim(line)) | rest], stack}
    end
  end

  defp build_comment(id, depth, parent_id, captures) do
    base = %Comment{
      id: id,
      depth: depth,
      parent_id: parent_id,
      created_at: DateTime.add(~U[2026-11-26 10:00:00Z], :erlang.phash2(id, 3600)),
      permalink: "https://news.ycombinator.com/item?id=#{id}",
      paragraphs: []
    }

    case captures do
      %{"flag" => "[deleted]"} ->
        %{base | status: :deleted}

      %{"flag" => "[dead]", "flag_text" => text} ->
        add_paragraph(%{base | status: :dead}, String.trim(text))

      %{"author" => author, "text" => text} ->
        add_paragraph(%{base | author: author}, String.trim(text))
    end
  end

  defp add_paragraph(comment, ""), do: comment

  defp add_paragraph(comment, text) do
    paragraph =
      case Regex.run(~r/^\*(.+)\*$/, text) do
        [_, inner] -> %{text: inner, italic: true}
        # inline italics are dropped, as the HN normalizer drops inline <i>
        nil -> %{text: String.replace(text, ~r/\*([^*]+)\*/, "\\1"), italic: false}
      end

    %{comment | paragraphs: [paragraph | comment.paragraphs]}
  end
end
