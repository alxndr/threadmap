defmodule ThreadMap.PanelData do
  @moduledoc """
  Everything the browser's popups need, sent once with the final result so the
  server keeps nothing after a run (ADR 0009): each idea's member comments and
  verbatim key points, and the reply pairs behind each edge.

  Comment text is each author's own words only; quoted text is never shown as
  the quoter's (PRD: Quoted text).
  """

  require Logger

  alias ThreadMap.{Excerpts, Models}
  alias ThreadMap.Types.{Graph, Thread}

  # placeholder: reply pairs listed per edge in its popup
  @max_pairs_per_edge 50

  @spec build(Thread.t(), Graph.t(), Models.t()) :: map()
  def build(%Thread{} = thread, %Graph{} = graph, models) do
    key_points = key_points(graph.ideas, thread, models)

    member_ids =
      Map.new(graph.ideas, fn idea ->
        {idea.id,
         idea.comment_ids
         |> Enum.map(&thread.comments[&1])
         |> Enum.sort_by(&order_key/1)
         |> Enum.map(& &1.id)}
      end)

    pairs =
      Map.new(graph.edges, fn edge ->
        {"#{edge.from}->#{edge.to}",
         edge.reply_pairs |> Enum.take(@max_pairs_per_edge) |> Enum.map(&Tuple.to_list/1)}
      end)

    shown_ids =
      (Map.values(member_ids) ++ Enum.flat_map(Map.values(pairs), &List.flatten/1))
      |> List.flatten()
      |> Enum.uniq()

    %{
      "comments" => Map.new(shown_ids, &{&1, comment(thread.comments[&1])}),
      "ideas" =>
        Map.new(graph.ideas, fn idea ->
          {to_string(idea.id),
           %{"memberIds" => member_ids[idea.id], "keyPoints" => Map.fetch!(key_points, idea.id)}}
        end),
      "replyPairs" => pairs
    }
  end

  defp comment(comment) do
    %{
      "author" => comment.author,
      "createdAt" => comment.created_at && DateTime.to_iso8601(comment.created_at),
      "permalink" => comment.permalink,
      "text" => comment.own_text || comment.text || ""
    }
  end

  defp order_key(comment),
    do: {comment.depth, comment.created_at && DateTime.to_unix(comment.created_at), comment.id}

  # Chosen for every idea at the end of the run (one Jev request per idea),
  # instead of on demand, so no request is needed when a popup opens.
  defp key_points(ideas, thread, models) do
    ideas
    |> Task.async_stream(
      fn idea ->
        case Excerpts.pick(idea, thread, models) do
          {:ok, excerpts} ->
            {idea.id, Enum.map(excerpts, &%{"commentId" => &1.comment_id, "text" => &1.text})}

          {:error, reason} ->
            Logger.warning("key points not chosen", idea_id: idea.id, reason: inspect(reason))
            {idea.id, []}
        end
      end,
      max_concurrency: 16,
      ordered: true,
      timeout: :infinity
    )
    |> Map.new(fn {:ok, result} -> result end)
  end
end
