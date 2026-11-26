defmodule ThreadMap.Models.Summarizer do
  @moduledoc """
  Labels ideas at cleanup. With Jev this chooses a member's sentence verbatim;
  the panel's key points come from `ThreadMap.Excerpts` (ADR 0007).
  """
  @callback label(member_texts :: [String.t()]) :: {:ok, String.t()} | {:error, term()}
end
