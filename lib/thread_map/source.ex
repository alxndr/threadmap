defmodule ThreadMap.Source do
  @moduledoc """
  A site ThreadMap can read threads from. Each source turns its own API's
  posts into a `ThreadMap.Types.Thread`, so the pipeline never sees a site's
  format. `ThreadMap.Sources` lists them and picks one from a URL (ADR 0014).
  """

  alias ThreadMap.Types.Thread

  @type summary :: %{
          id: String.t(),
          title: String.t(),
          url: String.t() | nil,
          total_count: non_neg_integer()
        }

  @doc "The atom stored on threads and used in browser cache keys, e.g. `:hacker_news`."
  @callback platform() :: atom()

  @doc "The site's name as readers know it, e.g. \"Hacker News\"."
  @callback name() :: String.t()

  @doc "An example thread link, shown when a link is not recognized."
  @callback example_url() :: String.t()

  @doc "The thread ID in a link to one of this site's threads, or `:error`."
  @callback parse_url(URI.t()) :: {:ok, String.t()} | :error

  @doc "The canonical link to a thread, which `parse_url/1` reads back to the same ID."
  @callback thread_url(id :: String.t()) :: String.t()

  @doc "Title and comment count, cheaply, for the Confirm step."
  @callback summary(id :: String.t(), opts :: keyword()) :: {:ok, summary()} | {:error, term()}

  @doc "Every comment of the thread, normalized."
  @callback fetch(id :: String.t(), opts :: keyword()) :: {:ok, Thread.t()} | {:error, term()}

  @doc "About how many seconds fetching this many comments takes."
  @callback fetch_seconds(comment_count :: non_neg_integer()) :: pos_integer()
end
