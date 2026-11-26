defmodule ThreadMap.Counts do
  @moduledoc """
  People and comment counts per idea. People are distinct known authors, so one
  prolific commenter cannot make a view look bigger than it is.
  """

  alias ThreadMap.Types.{Idea, Thread}

  @spec compute([Idea.t()], Thread.t()) :: %{
          pos_integer() => %{people: non_neg_integer(), comments: non_neg_integer()}
        }
  def compute(ideas, %Thread{} = thread) do
    Map.new(ideas, fn idea -> {idea.id, totals(idea.comment_ids, thread)} end)
  end

  @doc "Distinct people and comments across a set of comment IDs."
  def totals(comment_ids, %Thread{comments: comments}) do
    people =
      comment_ids
      |> Enum.map(&get_in(comments, [&1, Access.key(:author)]))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> length()

    %{people: people, comments: Enum.count(comment_ids)}
  end
end
