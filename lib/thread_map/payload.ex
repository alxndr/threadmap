defmodule ThreadMap.Payload do
  @moduledoc """
  Builds the JSON payload sent to the browser after every wave: the only
  contract between the Elixir and TypeScript halves (see `assets/ts/graph/types.ts`).

  One addition to the spec's payload: each idea carries `visible`, because
  which leaf ideas stay drawn depends on fold rules the server already applies.
  """

  alias ThreadMap.Fold
  alias ThreadMap.Types.{Graph, Idea, Thread}

  @spec build(Thread.t(), Graph.t(), boolean()) :: map()
  def build(%Thread{} = thread, %Graph{} = graph, final?) do
    hidden = Fold.hidden_ids(graph.ideas, graph.edges, graph.folded)

    %{
      "thread" => %{
        "id" => thread.id,
        "platform" => to_string(thread.platform),
        "title" => thread.title,
        "url" => thread.url,
        "fetchedAt" => thread.fetched_at && DateTime.to_iso8601(thread.fetched_at),
        "totalComments" => thread.total_count,
        "omitted" => thread.omitted,
        "failed" => graph.failed
      },
      "ideas" =>
        for idea <- graph.ideas do
          counts = Map.get(graph.counts, idea.id, %{people: 0, comments: 0})

          %{
            "id" => idea.id,
            "label" => Idea.display_text(idea),
            "people" => counts.people,
            "comments" => counts.comments,
            "repliesToDeleted" => Map.get(graph.replies_to_deleted, idea.id, 0),
            "visible" => not MapSet.member?(hidden, idea.id)
          }
        end,
      "edges" =>
        for edge <- graph.edges do
          %{
            "from" => edge.from,
            "to" => edge.to,
            "type" => to_string(edge.type),
            "replyCount" => edge.reply_count,
            "byType" => Map.new(edge.by_type, fn {type, count} -> {to_string(type), count} end)
          }
        end,
      "folded" =>
        for entry <- graph.folded do
          %{
            "under" => if(entry.under == :unconnected, do: "unconnected", else: entry.under),
            "ideaIds" => entry.idea_ids,
            "previewIds" => entry.preview_ids,
            "people" => entry.people,
            "comments" => entry.comments
          }
        end,
      "final" => final?
    }
  end
end
