defmodule ThreadMap.Sources.HackerNews do
  @moduledoc """
  Fetches a Hacker News thread and normalizes it to a `Thread`.

  Uses the official Firebase API, one request per item, rather than the Algolia
  items endpoint the PRD names: Algolia drops deleted and dead comments together
  with their entire subtrees (12% of the live comments in the record thread), and
  orders replies by time instead of HN's ranking. See ADR 0004.
  """

  alias ThreadMap.Types.{Comment, Thread}

  @base_url "https://hacker-news.firebaseio.com/v0"
  @default_concurrency 32

  @doc "Extracts the item ID from an HN thread URL."
  @spec parse_url(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def parse_url(url) when is_binary(url) do
    uri = url |> String.trim() |> ensure_scheme() |> URI.parse()

    with host when host in ["news.ycombinator.com", "www.news.ycombinator.com"] <- uri.host,
         "/item" <- uri.path,
         %{"id" => id} <- URI.decode_query(uri.query || ""),
         true <- Regex.match?(~r/^\d+$/, id) do
      {:ok, id}
    else
      _ ->
        {:error,
         "Only Hacker News thread links are supported right now, like https://news.ycombinator.com/item?id=8863"}
    end
  end

  defp ensure_scheme("http" <> _ = url), do: url
  defp ensure_scheme(url), do: "https://" <> url

  @doc "Title and live comment count from a single request, for the Confirm step."
  def summary(story_id, opts \\ []) do
    with {:ok, story} <- get_item(req(opts), story_id),
         :ok <- ensure_story(story) do
      {:ok,
       %{
         id: to_string(story["id"]),
         title: story["title"],
         url: story["url"],
         total_count: story["descendants"] || 0
       }}
    end
  end

  @doc "Crawls the story and every descendant, then normalizes."
  @spec fetch(String.t(), keyword()) :: {:ok, Thread.t()} | {:error, term()}
  def fetch(story_id, opts \\ []) do
    req = req(opts)
    concurrency = Keyword.get(opts, :max_concurrency, @default_concurrency)

    with {:ok, story} <- get_item(req, story_id),
         :ok <- ensure_story(story),
         {:ok, items} <- crawl(req, Map.get(story, "kids", []), concurrency, %{}) do
      {:ok, normalize(story, items)}
    end
  end

  defp ensure_story(nil), do: {:error, :not_found}
  defp ensure_story(%{"type" => type}) when type in ["story", "poll", "job"], do: :ok
  defp ensure_story(%{"deleted" => true}), do: {:error, :not_found}
  defp ensure_story(_), do: {:error, :not_a_thread}

  # Breadth-first, one level at a time, so each level is fetched concurrently.
  defp crawl(_req, [], _concurrency, items), do: {:ok, items}

  defp crawl(req, ids, concurrency, items) do
    results =
      ids
      |> Task.async_stream(&get_item(req, &1),
        max_concurrency: concurrency,
        ordered: true,
        timeout: 30_000
      )
      |> Enum.map(fn
        {:ok, result} -> result
        {:exit, reason} -> {:error, reason}
      end)

    case Enum.find(results, &match?({:error, _}, &1)) do
      {:error, reason} ->
        {:error, reason}

      nil ->
        fetched = for {:ok, item} <- results, is_map(item), do: item
        items = Enum.reduce(fetched, items, &Map.put(&2, &1["id"], &1))
        crawl(req, Enum.flat_map(fetched, &Map.get(&1, "kids", [])), concurrency, items)
    end
  end

  defp get_item(req, id) do
    case Req.get(req, url: "/item/#{id}.json") do
      {:ok, %Req.Response{status: 200, body: body}} -> {:ok, body}
      {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
      {:error, exception} -> {:error, exception}
    end
  end

  defp req(opts) do
    configured = Application.get_env(:thread_map, __MODULE__, [])

    Req.new(base_url: @base_url, receive_timeout: 15_000)
    |> Req.merge(Keyword.get(configured, :req_options, []))
    |> Req.merge(Keyword.get(opts, :req_options, []))
  end

  @doc """
  Normalizes a story item and a map of its descendant items (keyed by integer ID,
  as the Firebase API returns them) into a `Thread`.
  """
  @spec normalize(map(), %{integer() => map()}) :: Thread.t()
  def normalize(story, items) do
    {comments, children} = walk(Map.get(story, "kids", []), nil, 1, items, {%{}, %{}})

    %Thread{
      id: to_string(story["id"]),
      title: story["title"],
      url: "https://news.ycombinator.com/item?id=#{story["id"]}",
      platform: :hacker_news,
      fetched_at: DateTime.utc_now() |> DateTime.truncate(:second),
      comments: comments,
      children: children,
      total_count: story["descendants"] || 0
    }
  end

  defp walk(kid_ids, parent_id, depth, items, acc) do
    kids = for id <- kid_ids, item = Map.get(items, id), is_map(item), do: item

    acc =
      case kids do
        [] -> acc
        _ -> put_children(acc, parent_id || :root, Enum.map(kids, &to_string(&1["id"])))
      end

    Enum.reduce(kids, acc, fn item, {comments, children} ->
      comment = to_comment(item, parent_id, depth)

      walk(
        Map.get(item, "kids", []),
        comment.id,
        depth + 1,
        items,
        {Map.put(comments, comment.id, comment), children}
      )
    end)
  end

  defp put_children({comments, children}, key, ids), do: {comments, Map.put(children, key, ids)}

  defp to_comment(item, parent_id, depth) do
    id = to_string(item["id"])

    status =
      cond do
        item["deleted"] -> :deleted
        item["dead"] -> :dead
        true -> :live
      end

    # Dead comments are excluded even when their text is available, following
    # HN's own moderation (PRD: Deleted and dead comments), so their text never
    # enters the pipeline.
    paragraphs = if status == :live, do: html_to_paragraphs(item["text"] || ""), else: []

    %Comment{
      id: id,
      parent_id: parent_id,
      author: if(status == :deleted, do: nil, else: item["by"]),
      created_at: item["time"] && DateTime.from_unix!(item["time"]),
      text: paragraphs |> Enum.map(& &1.text) |> Enum.join("\n\n"),
      paragraphs: paragraphs,
      permalink: "https://news.ycombinator.com/item?id=#{id}",
      depth: depth,
      status: status
    }
  end

  @doc """
  Converts HN comment HTML to paragraphs of plain text. HN's HTML is a small,
  fixed subset: `<p>` separators, `<i>`, `<a href>`, `<pre><code>` and entities.
  """
  @spec html_to_paragraphs(String.t()) :: [Comment.paragraph()]
  def html_to_paragraphs(html) do
    html
    |> String.split(~r{</?p>}i)
    |> Enum.map(&paragraph/1)
    |> Enum.reject(&(&1.text == ""))
  end

  defp paragraph(fragment) do
    fragment = String.trim(fragment)
    italic = Regex.match?(~r{\A<i>((?!</i>).)*</i>\z}s, fragment)

    text =
      fragment
      # HN truncates long link text; the href holds the full URL
      |> String.replace(~r{<a\s[^>]*href="([^"]*)"[^>]*>.*?</a>}is, "\\1")
      |> String.replace(~r{<[^>]+>}, "")
      |> decode_entities()
      |> String.trim()

    %{text: text, italic: italic}
  end

  @named_entities %{
    "amp" => "&",
    "lt" => "<",
    "gt" => ">",
    "quot" => "\"",
    "apos" => "'",
    "nbsp" => " "
  }

  defp decode_entities(text) do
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
