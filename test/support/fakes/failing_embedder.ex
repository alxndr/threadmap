defmodule ThreadMap.Fakes.FailingEmbedder do
  @moduledoc "An embedder that always fails, for error-path tests."
  @behaviour ThreadMap.Models.Embedder
  @impl true
  def embed(_texts), do: {:error, :embedder_down}
end
