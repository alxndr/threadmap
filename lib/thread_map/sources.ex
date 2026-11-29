defmodule ThreadMap.Sources do
  @moduledoc "The sites ThreadMap reads threads from, and picking one from a link (ADR 0014)."

  alias ThreadMap.Sources.{Bluesky, Discourse, HackerNews, Lobsters}

  # Discourse reads /t/ links on any domain, so it is asked last.
  @sources [HackerNews, Lobsters, Bluesky, Discourse]

  @doc "Every supported source, in the order they are listed to readers."
  def all, do: @sources

  @doc "The source and thread ID for a thread link, or a reason readers can act on."
  @spec parse_url(String.t()) :: {:ok, module(), String.t()} | {:error, String.t()}
  def parse_url(url) when is_binary(url) do
    uri = url |> String.trim() |> ensure_scheme() |> URI.parse()

    Enum.find_value(@sources, {:error, unsupported_message()}, fn source ->
      case uri.host && source.parse_url(%{uri | host: String.downcase(uri.host)}) do
        {:ok, id} -> {:ok, source, id}
        _ -> nil
      end
    end)
  end

  @doc "The source whose platform name is `platform` (a string from a URL or the browser)."
  @spec by_platform(String.t()) :: {:ok, module()} | :error
  def by_platform(platform) when is_binary(platform) do
    case Enum.find(@sources, &(Atom.to_string(&1.platform()) == platform)) do
      nil -> :error
      source -> {:ok, source}
    end
  end

  @doc "The supported sites' names, for the input page."
  def names, do: Enum.map_join(@sources, ", ", & &1.name())

  defp unsupported_message do
    examples = Enum.map_join(@sources, " or ", & &1.example_url())
    "That link isn't a thread on a supported site (#{names()}). Try a link like #{examples}"
  end

  defp ensure_scheme("http" <> _ = url), do: url
  defp ensure_scheme(url), do: "https://" <> url
end
