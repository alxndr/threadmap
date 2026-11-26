defmodule ThreadMap.Details do
  @moduledoc """
  The detail panel's content for one idea, loaded when a reader opens it:
  member comments and key points (verbatim, verified sentences that make the
  idea's point; they stand in for a written summary, ADR 0007).
  """

  alias ThreadMap.{Excerpts, Jobs, Models}
  alias ThreadMap.Types.Idea

  @spec members(String.t(), pos_integer()) :: {:ok, map()} | {:error, :not_found}
  def members(job_id, idea_id) do
    with {:ok, thread, graph} <- fetch(job_id),
         %Idea{} = idea <- Enum.find(graph.ideas, &(&1.id == idea_id)) || {:error, :not_found} do
      members =
        idea.comment_ids
        |> Enum.map(&thread.comments[&1])
        |> Enum.sort_by(&{&1.depth, &1.created_at && DateTime.to_unix(&1.created_at), &1.id})
        |> Enum.map(fn comment ->
          %{
            id: comment.id,
            author: comment.author,
            created_at: comment.created_at,
            permalink: comment.permalink,
            text: comment.own_text || comment.text
          }
        end)

      edges = %{
        incoming: for(edge <- graph.edges, edge.to == idea_id, do: edge),
        outgoing: for(edge <- graph.edges, edge.from == idea_id, do: edge)
      }

      {:ok,
       %{
         idea: idea,
         members: members,
         edges: edges,
         ideas_by_id: Map.new(graph.ideas, &{&1.id, &1})
       }}
    end
  end

  @spec excerpts(String.t(), pos_integer(), Models.t()) ::
          {:ok, [Excerpts.excerpt()]} | {:error, term()}
  def excerpts(job_id, idea_id, models \\ Models.config()) do
    with {:ok, thread, graph} <- fetch(job_id),
         %Idea{} = idea <- Enum.find(graph.ideas, &(&1.id == idea_id)) || {:error, :not_found} do
      Excerpts.pick(idea, thread, models)
    end
  end

  defp fetch(job_id) do
    case Jobs.result(job_id) do
      {:ok, thread, graph} -> {:ok, thread, graph}
      :error -> {:error, :not_found}
    end
  end
end
