defmodule ThreadMap.Models.Embedder do
  @moduledoc "Turns texts into vectors, used only for shortlisting candidates."
  @callback embed([String.t()]) :: {:ok, [[float()]]} | {:error, term()}
end
