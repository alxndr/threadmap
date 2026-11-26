defmodule ThreadMap.Models.Proposer do
  @moduledoc "Writes a comment's main idea(s) as one-sentence claims."
  alias ThreadMap.Models.Context

  @doc "One or more one-sentence claims, or :no_substance for a comment with nothing to propose."
  @callback propose(Context.t()) :: {:ok, [String.t()]} | {:ok, :no_substance} | {:error, term()}
end
