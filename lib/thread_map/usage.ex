defmodule ThreadMap.Usage do
  @moduledoc """
  One log line per usage event, so `gigalixir logs` shows who is using the
  site and how each run eats into the daily budget (`ThreadMap.Budget`).

  Lines start with `usage` and the event name, then `key=value` fields, so
  they can be picked out with `grep usage`:

      usage run.start job=… platform=hacker_news thread=50660180 comments=541 estimate=3246000 used=1200000 reserved=3246000 limit=25000000
      usage run.finish job=… outcome=ok comments=541 tokens=2950000 tokens_per_comment=5453 seconds=212 used=4150000 limit=25000000
      usage run.refused platform=… thread=… comments=1000 estimate=6000000 remaining=2000000 resets_at=2026-11-30T00:00:00Z
      usage cache.open platform=… thread=…

  The fields are in the message, not Logger metadata, so they show with any
  log format. No IP addresses or visitor identifiers are logged; thread IDs
  name public threads.
  """

  require Logger

  @doc "Logs a usage event with its fields, in the order given."
  @spec log(String.t(), keyword()) :: :ok
  def log(event, fields) do
    Logger.info(fn -> line(event, fields) end)
  end

  @doc "The text of a usage line, for `log/2` and tests."
  @spec line(String.t(), keyword()) :: String.t()
  def line(event, fields) do
    Enum.join(["usage", event | Enum.map(fields, &field/1)], " ")
  end

  defp field({key, value}), do: "#{key}=#{format(value)}"

  defp format(nil), do: "unknown"
  defp format(value) when is_integer(value) or is_atom(value), do: to_string(value)
  defp format(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 1)
  defp format(%DateTime{} = value), do: DateTime.to_iso8601(value)

  # Quoted only when it would otherwise break the key=value layout.
  defp format(value) when is_binary(value) do
    if value =~ ~r/[\s"=]/, do: inspect(value), else: value
  end

  defp format(value), do: inspect(value)
end
