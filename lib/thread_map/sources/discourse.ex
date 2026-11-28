defmodule ThreadMap.Sources.Discourse do
  @moduledoc """
  Fetches a topic from the King Gizzard community forum, forum.kglw.net, which
  runs Discourse, and normalizes it to a `Thread` (ADR 0014).

  The topic's opening post plays the part of a story: it is the thread's
  subject, not a comment. Every later post is a comment. A post that says
  which post it answers (`reply_to_post_number`) is that post's reply; any
  other post answers the topic. Most forum posts do not say, so forum graphs
  have many unconnected ideas.

  `/t/<id>.json` gives the first 20 posts and the IDs of all of them; the rest
  come from `/t/<id>/posts.json` in batches of 100, two requests at a time.
  Only this one forum is read, so a visitor's link never chooses which
  server ThreadMap contacts.
  """

  @behaviour ThreadMap.Source

  alias ThreadMap.Sources.Html
  alias ThreadMap.Types.{Comment, Thread}

  @host "forum.kglw.net"
  @base_url "https://" <> @host
  @batch_size 100
  @concurrency 2

  @impl true
  def platform, do: :kglw_forum

  @impl true
  def name, do: @host

  @impl true
  def example_url, do: "#{@base_url}/t/king-gizzard-heardle/685"

  @impl true
  def fetch_seconds(count), do: 1 + div(count, @batch_size * @concurrency)

  @impl true
  def thread_url(id), do: "#{@base_url}/t/#{id}"

  @doc "The topic ID in a topic link (`/t/<slug>/<id>`, `/t/<id>`, optionally ending in a post number)."
  @impl true
  def parse_url(%URI{host: @host, path: path}) do
    case Regex.run(~r{\A/t/(?:[^/]+/)?(\d+)(?:/\d+)?/?\z}, path || "") do
      [_, id] -> {:ok, id}
      nil -> :error
    end
  end

  def parse_url(_uri), do: :error

  @impl true
  def summary(id, opts \\ []) do
    with {:ok, topic} <- get_topic(req(opts), id) do
      {:ok,
       %{
         id: to_string(topic["id"]),
         title: topic["title"],
         url: topic_url(topic),
         total_count: max((topic["posts_count"] || 1) - 1, 0)
       }}
    end
  end

  @impl true
  @spec fetch(String.t(), keyword()) :: {:ok, Thread.t()} | {:error, term()}
  def fetch(id, opts \\ []) do
    req = req(opts)

    with {:ok, topic} <- get_topic(req, id),
         {:ok, rest} <- get_remaining_posts(req, topic) do
      {:ok, normalize(topic, get_in(topic, ["post_stream", "posts"]) ++ rest)}
    end
  end

  defp get_topic(req, id) do
    if Regex.match?(~r/\A\d+\z/, id) do
      case Req.get(req, url: "/t/#{id}.json") do
        {:ok, %{status: 200, body: %{"post_stream" => _} = topic}} -> {:ok, topic}
        {:ok, %{status: status}} when status in [403, 404] -> {:error, :not_found}
        {:ok, %{status: status}} -> {:error, {:http_status, status}}
        {:error, exception} -> {:error, exception}
      end
    else
      {:error, :not_found}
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

    case Req.get(req, url: "/t/#{topic_id}/posts.json", params: params) do
      {:ok, %{status: 200, body: %{"post_stream" => %{"posts" => posts}}}} -> {:ok, posts}
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, exception} -> {:error, exception}
    end
  end

  defp req(opts) do
    configured = Application.get_env(:thread_map, __MODULE__, [])

    Req.new(base_url: @base_url, receive_timeout: 15_000)
    |> Req.merge(Keyword.get(configured, :req_options, []))
    |> Req.merge(Keyword.get(opts, :req_options, []))
  end

  defp topic_url(topic), do: "#{@base_url}/t/#{topic["slug"]}/#{topic["id"]}"

  @doc """
  Normalizes a topic's JSON and its posts into a `Thread`. Post 1 is the
  topic itself; a reply to a post that is not in the list (deleted, or
  hidden from visitors) becomes a reply to a deleted placeholder.
  """
  @spec normalize(map(), [map()]) :: Thread.t()
  def normalize(topic, posts) do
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
      Enum.map(missing_parents, &{&1, nil, placeholder(topic, &1)}) ++
        Enum.map(posts, &{&1["post_number"], parent_number(&1), &1})

    # Posts only answer earlier posts, so in post-number order every parent
    # is placed before its replies.
    {comments, children} =
      entries
      |> Enum.sort_by(fn {number, _, _} -> number end)
      |> Enum.reduce({%{}, %{}}, fn {number, parent, post}, {comments, children} ->
        parent_id = if parent, do: Integer.to_string(parent)
        depth = if parent_id, do: comments[parent_id].depth + 1, else: 1
        comment = to_comment(topic, post, number, parent_id, depth)

        {Map.put(comments, comment.id, comment),
         Map.update(children, parent_id || :root, [comment.id], &[comment.id | &1])}
      end)

    %Thread{
      id: to_string(topic["id"]),
      title: topic["title"],
      url: topic_url(topic),
      platform: :kglw_forum,
      fetched_at: DateTime.utc_now() |> DateTime.truncate(:second),
      comments: comments,
      children: Map.new(children, fn {key, ids} -> {key, Enum.reverse(ids)} end),
      total_count: length(posts)
    }
  end

  defp parent_number(%{"reply_to_post_number" => parent}) when is_integer(parent) and parent > 1,
    do: parent

  defp parent_number(_post), do: nil

  defp placeholder(_topic, number), do: %{"post_number" => number, "deleted" => true}

  defp to_comment(topic, post, number, parent_id, depth) do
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
      permalink: "#{topic_url(topic)}/#{number}",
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
