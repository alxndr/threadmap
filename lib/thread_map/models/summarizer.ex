defmodule ThreadMap.Models.Summarizer do
  @moduledoc "Writes node labels at cleanup, and summaries on demand."
  @callback label(member_texts :: [String.t()]) :: {:ok, String.t()} | {:error, term()}
  @callback summarize(member_texts :: [String.t()]) :: {:ok, String.t()} | {:error, term()}
end
