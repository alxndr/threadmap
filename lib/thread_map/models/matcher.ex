defmodule ThreadMap.Models.Matcher do
  @moduledoc "Decides relations and same-claim matches. Jev in production."
  alias ThreadMap.Models.Context

  @type relation_probabilities :: %{
          rebuts: float(),
          supports: float(),
          extends: float(),
          asks: float()
        }

  @doc "Relation of a reply to its parent, as probabilities that sum to about 1."
  @callback classify_relation(Context.t()) :: {:ok, relation_probabilities()} | {:error, term()}

  @doc "Does this comment express the same claim with the same position as this idea? 0.0 to 1.0"
  @callback same_idea(Context.t(), claim :: String.t()) :: {:ok, float()} | {:error, term()}

  @doc "The same question for two ideas, used in reconciliation and cleanup."
  @callback same_claim(String.t(), String.t()) :: {:ok, float()} | {:error, term()}
end
