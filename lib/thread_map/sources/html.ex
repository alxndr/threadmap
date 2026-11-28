defmodule ThreadMap.Sources.Html do
  @moduledoc "Small HTML helpers shared by sources whose APIs return HTML."

  @named_entities %{
    "amp" => "&",
    "lt" => "<",
    "gt" => ">",
    "quot" => "\"",
    "apos" => "'",
    "nbsp" => " "
  }

  @doc "Decodes numeric entities and the common named ones; unknown ones are left as written."
  @spec decode_entities(String.t()) :: String.t()
  def decode_entities(text) do
    Regex.replace(~r/&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);/, text, fn whole, code ->
      case code do
        "#x" <> hex -> hex |> String.to_integer(16) |> codepoint_or(whole)
        "#" <> dec -> dec |> String.to_integer() |> codepoint_or(whole)
        name -> Map.get(@named_entities, name, whole)
      end
    end)
  end

  defp codepoint_or(codepoint, fallback) do
    <<codepoint::utf8>>
  rescue
    ArgumentError -> fallback
  end
end
