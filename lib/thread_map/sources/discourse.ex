defmodule ThreadMap.Sources.Discourse do
  @moduledoc """
  Fetches a topic from any public Discourse forum and normalizes it to a
  `Thread` (ADR 0014, ADR 0017).

  The topic's opening post plays the part of a story: it is the thread's
  subject, not a comment. Every later post is a comment. A post that says
  which post it answers (`reply_to_post_number`) is that post's reply; any
  other post answers the topic. Most forum posts do not say, so forum graphs
  have many unconnected ideas.

  `/t/<id>.json` gives the first 20 posts and the IDs of all of them; the rest
  come from `/t/<id>/posts.json` in batches of 100, two requests at a time.

  The forum is whatever host a visitor's link names, so every fetch is
  guarded: the host must be a plain domain name whose every address is
  public (`ThreadMap.Sources.PublicAddress`); the connection goes to the
  address that was checked, with the name used only for TLS and the `Host`
  header; redirects are not followed; and a response larger than
  #{div(20_000_000, 1_000_000)} MB is abandoned. A thread ID is `<host>/<topic id>`.
  """

  @behaviour ThreadMap.Source

  alias ThreadMap.Sources.{Html, PublicAddress}
  alias ThreadMap.Types.{Comment, Thread}

  @batch_size 100
  @concurrency 2
  @max_body_bytes 20_000_000

  @impl true
  def platform, do: :discourse

  @impl true
  def name, do: "Discourse forums"

  @impl true
  def example_url, do: "https://forum.kglw.net/t/king-gizzard-heardle/685"

  @impl true
  def fetch_seconds(count), do: 1 + div(count, @batch_size * @concurrency)

  @impl true
  def thread_url(id) do
    [host, topic_id] = String.split(id, "/", parts: 2)
    "https://#{host}/t/#{topic_id}"
  end

  @doc """
  `<host>/<topic id>` from a topic link (`/t/<slug>/<id>` or `/t/<id>`,
  optionally ending in a post number) on a plain domain name over HTTPS.
  IP addresses, `localhost`, other ports and user info are refused here,
  before any lookup.
  """
  @impl true
  def parse_url(%URI{scheme: "https", host: host, port: port, userinfo: nil, path: path})
      when port in [nil, 443] and is_binary(host) do
    with true <- domain_name?(host),
         [_, topic_id] <- Regex.run(~r{\A/t/(?:[^/]+/)?(\d+)(?:/\d+)?/?\z}, path || "") do
      {:ok, "#{host}/#{topic_id}"}
    else
      _ -> :error
    end
  end

  def parse_url(_uri), do: :error

  # At least two labels, the last one alphabetic: rules out IP literals,
  # "localhost" and bare internal names.
  defp domain_name?(host) do
    Regex.match?(~r/\A([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/, host) and
      host not in ["localhost"] and
      not String.ends_with?(host, [".localhost", ".local", ".internal"])
  end

  @impl true
  def summary(id, opts \\ []) do
    with {:ok, host, topic_id} <- split_id(id),
         {:ok, req} <- req(host, opts),
         {:ok, topic} <- get_topic(req, topic_id) do
      {:ok,
       %{
         id: id,
         title: topic["title"],
         url: topic_url(host, topic),
         total_count: max((topic["posts_count"] || 1) - 1, 0)
       }}
    end
  end

  @impl true
  @spec fetch(String.t(), keyword()) :: {:ok, Thread.t()} | {:error, term()}
  def fetch(id, opts \\ []) do
    with {:ok, host, topic_id} <- split_id(id),
         {:ok, req} <- req(host, opts),
         {:ok, topic} <- get_topic(req, topic_id),
         {:ok, rest} <- get_remaining_posts(req, topic) do
      {:ok, normalize(host, topic, get_in(topic, ["post_stream", "posts"]) ++ rest)}
    end
  end

  defp split_id(id) do
    with [host, topic_id] <- String.split(id, "/", parts: 2),
         true <- domain_name?(host) and Regex.match?(~r/\A\d+\z/, topic_id) do
      {:ok, host, topic_id}
    else
      _ -> {:error, :not_found}
    end
  end

  defp get_topic(req, topic_id) do
    case get_json(req, "/t/#{topic_id}.json", []) do
      {:ok, 200, %{"post_stream" => %{"posts" => _, "stream" => _}} = topic} ->
        {:ok, topic}

      {:ok, 200, _not_a_topic} ->
        {:error, :not_discourse}

      {:ok, status, %{"error_type" => "not_logged_in"}} when status in [403, 404] ->
        {:error, :login_required}

      {:ok, 403, _} ->
        {:error, :login_required}

      {:ok, 404, _} ->
        {:error, :not_found}

      {:ok, status, _} when status in 300..399 ->
        {:error, :not_discourse}

      {:ok, status, _} ->
        {:error, {:http_status, status}}

      {:error, _} = error ->
        error
    end
  end

  defp get_remaining_posts(req, topic) do
    loaded = MapSet.new(get_in(topic, ["post_stream", "posts"]), & &1["id"])

    topic
    |> get_in(["post_stream", "stream"])
    |> Enum.reject(&MapSet.member?(loaded, &1))
    |> Enum.chunk_every(@batch_size)
    |> Task.async_stream(&get_posts(req, topic["id"], &1),
      max_concurrency: @concurrency,
      ordered: true,
      timeout: :infinity
    )
    |> Enum.reduce_while({:ok, []}, fn
      {:ok, {:ok, posts}}, {:ok, all} -> {:cont, {:ok, [posts | all]}}
      {:ok, {:error, _} = error}, _ -> {:halt, error}
    end)
    |> case do
      {:ok, batches} -> {:ok, batches |> Enum.reverse() |> List.flatten()}
      error -> error
    end
  end

  defp get_posts(req, topic_id, post_ids) do
    params = Enum.map(post_ids, &{"post_ids[]", &1})

    case get_json(req, "/t/#{topic_id}/posts.json", params) do
      {:ok, 200, %{"post_stream" => %{"posts" => posts}}} when is_list(posts) -> {:ok, posts}
      {:ok, 200, _} -> {:error, :not_discourse}
      {:ok, status, _} -> {:error, {:http_status, status}}
      {:error, _} = error -> error
    end
  end

  # Reads the body ourselves, stopping past @max_body_bytes, then decodes it:
  # an unknown server must not be able to make ThreadMap buffer gigabytes.
  defp get_json(req, url, params) do
    collect = fn {:data, data}, {request, response} ->
      size = byte_size(response.body) + byte_size(data)

      if size > @max_body_bytes,
        do: {:halt, {request, %{response | body: :too_large}}},
        else: {:cont, {request, %{response | body: response.body <> data}}}
    end

    case Req.get(req, url: url, params: params, into: collect, decode_body: false) do
      {:ok, %{body: :too_large}} ->
        {:error, :too_large}

      {:ok, %{status: status, body: body}} ->
        case JSON.decode(body) do
          {:ok, decoded} -> {:ok, status, decoded}
          {:error, _} -> {:ok, status, :not_json}
        end

      {:error, exception} ->
        {:error, exception}
    end
  end

  # Connects to the address PublicAddress checked, keeping the host name for
  # certificate checks, SNI and the Host header.
  defp req(host, opts) do
    configured = Application.get_env(:thread_map, __MODULE__, [])

    with {:ok, address} <- PublicAddress.resolve(host) do
      {:ok,
       Req.new(
         base_url: "https://" <> PublicAddress.url_host(address),
         headers: [{"host", host}],
         connect_options: [hostname: host],
         redirect: false,
         receive_timeout: 15_000,
         # each forum gets its own connection pool; let idle ones close
         pool_max_idle_time: 60_000
       )
       |> Req.merge(Keyword.get(configured, :req_options, []))
       |> Req.merge(Keyword.get(opts, :req_options, []))}
    end
  end

  defp topic_url(host, topic), do: "https://#{host}/t/#{topic["slug"]}/#{topic["id"]}"

  @doc """
  Normalizes a topic's JSON and its posts into a `Thread`. Post 1 is the
  topic itself; a reply to a post that is not in the list (deleted, or
  hidden from visitors) becomes a reply to a deleted placeholder.
  """
  @spec normalize(String.t(), map(), [map()]) :: Thread.t()
  def normalize(host, topic, posts) do
    posts =
      posts
      |> Enum.filter(&(&1["post_type"] in [nil, 1] and &1["post_number"] > 1))
      |> Enum.uniq_by(& &1["post_number"])
      |> Enum.sort_by(& &1["post_number"])

    present = MapSet.new(posts, & &1["post_number"])

    missing_parents =
      for post <- posts,
          parent = post["reply_to_post_number"],
          is_integer(parent) and parent > 1 and not MapSet.member?(present, parent),
          uniq: true,
          do: parent

    entries =
      Enum.map(missing_parents, &{&1, nil, placeholder(&1)}) ++
        Enum.map(posts, &{&1["post_number"], parent_number(&1), &1})

    # Posts only answer earlier posts, so in post-number order every parent
    # is placed before its replies.
    {comments, children} =
      entries
      |> Enum.sort_by(fn {number, _, _} -> number end)
      |> Enum.reduce({%{}, %{}}, fn {number, parent, post}, {comments, children} ->
        parent_id = if parent, do: Integer.to_string(parent)
        depth = if parent_id, do: comments[parent_id].depth + 1, else: 1
        comment = to_comment(host, topic, post, number, parent_id, depth)

        {Map.put(comments, comment.id, comment),
         Map.update(children, parent_id || :root, [comment.id], &[comment.id | &1])}
      end)

    %Thread{
      id: "#{host}/#{topic["id"]}",
      title: topic["title"],
      url: topic_url(host, topic),
      platform: :discourse,
      fetched_at: DateTime.utc_now() |> DateTime.truncate(:second),
      comments: comments,
      children: Map.new(children, fn {key, ids} -> {key, Enum.reverse(ids)} end),
      total_count: length(posts)
    }
  end

  defp parent_number(%{"reply_to_post_number" => parent}) when is_integer(parent) and parent > 1,
    do: parent

  defp parent_number(_post), do: nil

  defp placeholder(number), do: %{"post_number" => number, "deleted" => true}

  defp to_comment(host, topic, post, number, parent_id, depth) do
    status =
      cond do
        post["deleted"] || post["deleted_at"] || post["user_deleted"] -> :deleted
        post["hidden"] -> :dead
        true -> :live
      end

    # Removed posts' text never enters the pipeline (PRD: Deleted and dead comments).
    paragraphs = if status == :live, do: html_to_paragraphs(post["cooked"] || ""), else: []

    %Comment{
      id: Integer.to_string(number),
      parent_id: parent_id,
      author: if(status == :live, do: post["username"]),
      created_at: parse_time(post["created_at"]),
      text: Enum.map_join(paragraphs, "\n\n", & &1.text),
      paragraphs: paragraphs,
      permalink: "#{topic_url(host, topic)}/#{number}",
      depth: depth,
      status: status
    }
  end

  defp parse_time(nil), do: nil

  defp parse_time(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, time, _offset} -> DateTime.truncate(time, :second)
      _ -> nil
    end
  end

  @doc """
  Converts a post's rendered HTML (`cooked`) to paragraphs of plain text.
  Quoted posts become `>` lines, as the quote marker expects; link previews
  become their link; images, embeds and the quote's "username said" header
  are dropped. A paragraph wholly in `<em>` or `<i>` is italic.
  """
  @spec html_to_paragraphs(String.t()) :: [Comment.paragraph()]
  def html_to_paragraphs(html) do
    html
    |> replace_innermost_asides()
    |> String.replace(~r{<div class="lightbox-wrapper">.*?</div>\s*</div>}is, "")
    |> String.replace(~r{<(iframe|video|audio|picture)\b.*?</\1>}is, "")
    |> String.replace(~r{<img\b[^>]*>}i, "")
    |> String.replace(~r{<br\s*/?>}i, "\n")
    |> String.replace(~r{</(p|li|h[1-6]|pre|blockquote|div|ul|ol|table|tr)>}i, "\\0\n\n")
    |> String.split(~r/\n\s*\n/)
    |> Enum.map(&paragraph/1)
    |> Enum.reject(&(&1.text == ""))
  end

  # Asides are quotes of other posts or link previews ("oneboxes"). Replacing
  # the innermost first handles a quote inside a quote.
  defp replace_innermost_asides(html) do
    replaced =
      Regex.replace(~r{<aside\b([^>]*)>((?:(?!<aside\b).)*?)</aside>}is, html, fn _whole,
                                                                                  attrs,
                                                                                  body ->
        cond do
          attrs =~ ~r/class="[^"]*\bquote\b/ -> quote_block(body)
          match = Regex.run(~r/data-onebox-src="([^"]*)"/, attrs) -> "<p>#{Enum.at(match, 1)}</p>"
          true -> ""
        end
      end)

    if replaced == html, do: html, else: replace_innermost_asides(replaced)
  end

  defp quote_block(body) do
    body
    |> String.replace(~r{<div class="title">.*?</div>}is, "")
    |> String.replace(~r{<br\s*/?>}i, "\n")
    |> String.replace(~r{</(p|li|blockquote)>}i, "\n")
    |> String.replace(~r{<[^>]+>}, "")
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map_join("\n", &("> " <> &1))
    |> then(&"<p>#{&1}</p>")
  end

  defp paragraph(fragment) do
    fragment = String.trim(fragment)
    inner = Regex.replace(~r{\A<(p|li)[^>]*>(.*)</\1>\z}is, fragment, "\\2") |> String.trim()
    italic = Regex.match?(~r{\A<(em|i)>((?!</\1>).)*</\1>\z}s, inner)

    text =
      fragment
      |> String.replace(~r{<[^>]+>}, "")
      |> Html.decode_entities()
      |> String.split("\n")
      |> Enum.map(&(&1 |> String.replace(~r/[ \t]+/, " ") |> String.trim()))
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("\n")

    %{text: text, italic: italic}
  end
end
