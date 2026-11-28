defmodule ThreadMap.Sources.Bluesky do
  @moduledoc """
  Fetches a Bluesky post and its replies from Bluesky's public API
  (`public.api.bsky.app`, no login), and normalizes them to a `Thread`
  (ADR 0016).

  The linked post plays the part of a story; its replies, at any depth, are
  the comments. `getPostThread` returns the whole reply tree in one request
  but stops about 10 levels deep, so posts cut off there are fetched again
  from that post, up to 100 extra requests. Replies the API leaves out
  for other reasons (deleted, blocked, or hidden by the thread's author) are
  not shown.

  A thread ID is `<handle or DID>/<post key>`, as in the post's link; a
  handle is resolved to its DID before fetching.
  """

  @behaviour ThreadMap.Source

  alias ThreadMap.Types.{Comment, Thread}

  @base_url "https://public.api.bsky.app"
  @max_extra_requests 100
  @concurrency 4
  # Labels Bluesky's moderation uses to hide a post outright.
  @hiding_labels ["!hide", "!takedown"]

  @impl true
  def platform, do: :bluesky

  @impl true
  def name, do: "Bluesky"

  @impl true
  def example_url, do: "https://bsky.app/profile/bsky.app/post/3n2opitxdyc2j"

  @impl true
  def fetch_seconds(count), do: 2 + div(count, 500)

  @impl true
  def thread_url(id) do
    [actor, rkey] = String.split(id, "/", parts: 2)
    "https://bsky.app/profile/#{actor}/post/#{rkey}"
  end

  @doc "`<handle or DID>/<post key>` from a post link (`bsky.app/profile/<who>/post/<key>`)."
  @impl true
  def parse_url(%URI{host: host, path: path}) when host in ["bsky.app", "www.bsky.app"] do
    with [_, actor, rkey] <- Regex.run(~r{\A/profile/([^/]+)/post/([a-z0-9]+)/?\z}, path || ""),
         true <- valid_actor?(actor) do
      {:ok, "#{actor}/#{rkey}"}
    else
      _ -> :error
    end
  end

  def parse_url(_uri), do: :error

  defp valid_actor?(actor),
    do:
      Regex.match?(~r/\Adid:(plc|web):[a-zA-Z0-9._:%-]+\z/, actor) or
        Regex.match?(~r/\A([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}\z/, actor)

  @impl true
  def summary(id, opts \\ []) do
    with {:ok, thread} <- fetch(id, opts) do
      {:ok,
       %{id: thread.id, title: thread.title, url: thread.url, total_count: thread.total_count}}
    end
  end

  @impl true
  @spec fetch(String.t(), keyword()) :: {:ok, Thread.t()} | {:error, term()}
  def fetch(id, opts \\ []) do
    req = req(opts)

    with {:ok, actor, rkey} <- split_id(id),
         {:ok, did} <- resolve(req, actor),
         {:ok, root} <- get_thread(req, "at://#{did}/app.bsky.feed.post/#{rkey}"),
         {:ok, root} <- fill_cut_branches(req, root) do
      {:ok, normalize(id, root)}
    end
  end

  defp split_id(id) do
    case String.split(id, "/") do
      [actor, rkey] ->
        if valid_actor?(actor) and Regex.match?(~r/\A[a-z0-9]+\z/, rkey),
          do: {:ok, actor, rkey},
          else: {:error, :not_found}

      _ ->
        {:error, :not_found}
    end
  end

  defp resolve(_req, "did:" <> _ = did), do: {:ok, did}

  defp resolve(req, handle) do
    case Req.get(req, url: "/xrpc/com.atproto.identity.resolveHandle", params: [handle: handle]) do
      {:ok, %{status: 200, body: %{"did" => did}}} -> {:ok, did}
      {:ok, %{status: 400}} -> {:error, :not_found}
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, exception} -> {:error, exception}
    end
  end

  defp get_thread(req, uri) do
    params = [uri: uri, depth: 1000, parentHeight: 0]

    case Req.get(req, url: "/xrpc/app.bsky.feed.getPostThread", params: params) do
      {:ok, %{status: 200, body: %{"thread" => %{"post" => _} = thread}}} -> {:ok, thread}
      {:ok, %{status: 200}} -> {:error, :not_found}
      {:ok, %{status: status}} when status in [400, 404] -> {:error, :not_found}
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, exception} -> {:error, exception}
    end
  end

  # Posts that have replies but came back with none were cut off by the
  # API's depth limit; fetch each again from that post and graft its
  # replies in, repeating for branches cut again, within a request budget.
  # `tried` holds posts already asked for, so none is asked twice.
  defp fill_cut_branches(req, root, budget \\ @max_extra_requests, tried \\ MapSet.new()) do
    cut = root |> cut_posts() |> Enum.reject(&MapSet.member?(tried, &1)) |> Enum.take(budget)

    if cut == [] do
      {:ok, root}
    else
      fetched =
        cut
        |> Task.async_stream(&{&1, get_thread(req, &1)},
          max_concurrency: @concurrency,
          ordered: true
        )
        |> Enum.flat_map(fn
          {:ok, {uri, {:ok, %{"replies" => [_ | _] = replies}}}} -> [{uri, replies}]
          _ -> []
        end)
        |> Map.new()

      fill_cut_branches(
        req,
        graft(root, fetched),
        budget - length(cut),
        MapSet.union(tried, MapSet.new(cut))
      )
    end
  end

  defp cut_posts(node) do
    replies = Map.get(node, "replies") || []
    post = Map.get(node, "post", %{})
    own = if replies == [] and (post["replyCount"] || 0) > 0, do: [post["uri"]], else: []
    own ++ Enum.flat_map(replies, &cut_posts/1)
  end

  defp graft(node, fetched) do
    node =
      case Map.fetch(fetched, get_in(node, ["post", "uri"])) do
        {:ok, replies} -> Map.put(node, "replies", replies)
        :error -> node
      end

    Map.update(node, "replies", [], fn replies -> Enum.map(replies || [], &graft(&1, fetched)) end)
  end

  defp req(opts) do
    configured = Application.get_env(:thread_map, __MODULE__, [])

    Req.new(base_url: @base_url, receive_timeout: 15_000)
    |> Req.merge(Keyword.get(configured, :req_options, []))
    |> Req.merge(Keyword.get(opts, :req_options, []))
  end

  @doc "Normalizes a `getPostThread` tree, rooted at the linked post, into a `Thread`."
  @spec normalize(String.t(), map()) :: Thread.t()
  def normalize(id, root) do
    {comments, children} = walk(root["replies"] || [], nil, 1, {%{}, %{}})
    root_post = root["post"]

    %Thread{
      id: id,
      title: title(root_post),
      url: post_link(root_post),
      platform: :bluesky,
      fetched_at: DateTime.utc_now() |> DateTime.truncate(:second),
      comments: comments,
      children: children,
      total_count: Enum.count(comments, fn {_, comment} -> comment.status == :live end)
    }
  end

  defp walk(nodes, parent_id, depth, acc) do
    # Only posts are kept; "not found" and "blocked" entries carry no replies.
    posts = Enum.filter(nodes, &match?(%{"post" => %{"uri" => _}}, &1))

    acc =
      case posts do
        [] -> acc
        _ -> put_children(acc, parent_id || :root, Enum.map(posts, & &1["post"]["uri"]))
      end

    Enum.reduce(posts, acc, fn node, {comments, children} ->
      comment = to_comment(node["post"], parent_id, depth)

      walk(
        node["replies"] || [],
        comment.id,
        depth + 1,
        {Map.put(comments, comment.id, comment), children}
      )
    end)
  end

  defp put_children({comments, children}, key, ids), do: {comments, Map.put(children, key, ids)}

  defp to_comment(post, parent_id, depth) do
    hidden? = Enum.any?(post["labels"] || [], &(&1["val"] in @hiding_labels))
    status = if hidden?, do: :dead, else: :live
    # Hidden posts' text never enters the pipeline (PRD: Deleted and dead comments).
    paragraphs =
      if status == :live, do: text_to_paragraphs(get_in(post, ["record", "text"]) || ""), else: []

    %Comment{
      id: post["uri"],
      parent_id: parent_id,
      author: if(status == :live, do: get_in(post, ["author", "handle"])),
      created_at: parse_time(get_in(post, ["record", "createdAt"])),
      text: Enum.map_join(paragraphs, "\n\n", & &1.text),
      paragraphs: paragraphs,
      permalink: post_link(post),
      depth: depth,
      status: status
    }
  end

  defp title(post) do
    text =
      (get_in(post, ["record", "text"]) || "") |> String.replace(~r/\s+/, " ") |> String.trim()

    short = if String.length(text) > 100, do: String.slice(text, 0, 99) <> "…", else: text
    "@#{get_in(post, ["author", "handle"])}: #{short}"
  end

  defp post_link(post) do
    rkey = post["uri"] |> String.split("/") |> List.last()
    "https://bsky.app/profile/#{get_in(post, ["author", "handle"])}/post/#{rkey}"
  end

  defp parse_time(nil), do: nil

  defp parse_time(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, time, _offset} -> DateTime.truncate(time, :second)
      _ -> nil
    end
  end

  @doc "Splits a post's plain text into paragraphs at blank lines."
  @spec text_to_paragraphs(String.t()) :: [Comment.paragraph()]
  def text_to_paragraphs(text) do
    text
    |> String.split(~r/\n\s*\n/)
    |> Enum.map(&%{text: String.trim(&1), italic: false})
    |> Enum.reject(&(&1.text == ""))
  end
end
