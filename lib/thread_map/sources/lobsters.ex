defmodule ThreadMap.Sources.Lobsters do
  @moduledoc """
  Fetches a Lobsters story and its comments with one request to the site's
  public JSON (`https://lobste.rs/s/<id>.json`), and normalizes them to a
  `Thread` (ADR 0014).

  Each comment carries its parent's ID and comes in the site's ranked,
  threaded order. Text is taken from `comment_plain`, the Markdown the
  commenter wrote, where quotes are `>` lines as the quote marker expects.
  Deleted and moderated comments are placeholders, kept only while they have
  live replies.
  """

  @behaviour ThreadMap.Source

  alias ThreadMap.Types.{Comment, Thread}

  @base_url "https://lobste.rs"

  @impl true
  def platform, do: :lobsters

  @impl true
  def name, do: "Lobsters"

  @impl true
  def example_url, do: "https://lobste.rs/s/afxeri"

  # One request, whatever the size.
  @impl true
  def fetch_seconds(_count), do: 1

  @impl true
  def thread_url(id), do: "#{@base_url}/s/#{id}"

  @doc "The story ID in a Lobsters story link (`lobste.rs/s/<id>` or `lobste.rs/s/<id>/<title>`)."
  @impl true
  def parse_url(%URI{host: host, path: path}) when host in ["lobste.rs", "www.lobste.rs"] do
    case Regex.run(~r{\A/s/([a-z0-9]+)(?:/[^/]*)?/?\z}, path || "") do
      [_, id] -> {:ok, id}
      nil -> :error
    end
  end

  def parse_url(_uri), do: :error

  @impl true
  def summary(id, opts \\ []) do
    with {:ok, story} <- get_story(id, opts) do
      {:ok,
       %{
         id: story["short_id"],
         title: story["title"],
         url: story["url"],
         total_count: story["comment_count"] || 0
       }}
    end
  end

  @impl true
  @spec fetch(String.t(), keyword()) :: {:ok, Thread.t()} | {:error, term()}
  def fetch(id, opts \\ []) do
    with {:ok, story} <- get_story(id, opts), do: {:ok, normalize(story)}
  end

  defp get_story(id, opts) do
    if Regex.match?(~r/\A[a-z0-9]+\z/, id) do
      case Req.get(req(opts), url: "/s/#{id}.json") do
        {:ok, %{status: 200, body: %{"short_id" => _} = story}} -> {:ok, story}
        {:ok, %{status: 404}} -> {:error, :not_found}
        {:ok, %{status: status}} -> {:error, {:http_status, status}}
        {:error, exception} -> {:error, exception}
      end
    else
      {:error, :not_found}
    end
  end

  defp req(opts) do
    configured = Application.get_env(:thread_map, __MODULE__, [])

    # A missing story answers 500, not 404, so retry once rather than Req's
    # default three times before reporting it.
    Req.new(base_url: @base_url, receive_timeout: 15_000, max_retries: 1)
    |> Req.merge(Keyword.get(configured, :req_options, []))
    |> Req.merge(Keyword.get(opts, :req_options, []))
  end

  @doc "Normalizes a story's JSON, with its `comments` list, into a `Thread`."
  @spec normalize(map()) :: Thread.t()
  def normalize(story) do
    items = Map.get(story, "comments", [])
    known = MapSet.new(items, & &1["short_id"])

    {comments, children} =
      Enum.reduce(items, {%{}, %{}}, fn item, {comments, children} ->
        # A parent missing from the list is treated as the story itself.
        parent_id = if item["parent_comment"] in known, do: item["parent_comment"]
        comment = to_comment(item, parent_id)

        {Map.put(comments, comment.id, comment),
         Map.update(children, parent_id || :root, [comment.id], &[comment.id | &1])}
      end)

    %Thread{
      id: story["short_id"],
      title: story["title"],
      url: story["short_id_url"] || "#{@base_url}/s/#{story["short_id"]}",
      platform: :lobsters,
      fetched_at: DateTime.utc_now() |> DateTime.truncate(:second),
      comments: comments,
      # built newest-first above; the site's order is the list's order
      children: Map.new(children, fn {key, ids} -> {key, Enum.reverse(ids)} end),
      total_count: story["comment_count"] || 0
    }
  end

  defp to_comment(item, parent_id) do
    status =
      cond do
        item["is_deleted"] -> :deleted
        item["is_moderated"] -> :dead
        true -> :live
      end

    # Removed comments' text never enters the pipeline (PRD: Deleted and dead comments).
    paragraphs =
      if status == :live, do: markdown_to_paragraphs(item["comment_plain"] || ""), else: []

    %Comment{
      id: item["short_id"],
      parent_id: parent_id,
      author: if(status == :live, do: item["commenting_user"]),
      created_at: parse_time(item["created_at"]),
      text: Enum.map_join(paragraphs, "\n\n", & &1.text),
      paragraphs: paragraphs,
      permalink: item["short_id_url"],
      # the site counts from 0; threads count top-level comments as depth 1
      depth: (item["depth"] || 0) + 1,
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
  Splits a comment's Markdown into paragraphs of plain text: links keep their
  text, emphasis and code marks are dropped, and `>` quote lines are kept as
  they are, for the quote marker. A paragraph wholly in emphasis is italic.
  """
  @spec markdown_to_paragraphs(String.t()) :: [Comment.paragraph()]
  def markdown_to_paragraphs(markdown) do
    markdown
    |> String.replace("\r\n", "\n")
    |> String.split(~r/\n\s*\n/)
    |> Enum.map(&paragraph/1)
    |> Enum.reject(&(&1.text == ""))
  end

  defp paragraph(block) do
    block = String.trim(block)
    italic = Regex.match?(~r/\A([*_])(?!\1)[^*_]+\1\z/s, block)

    text =
      block
      # [text](url) -> text
      |> String.replace(~r/!?\[([^\]]*)\]\([^)]*\)/, "\\1")
      # **strong**, *em*, _em_, `code`
      |> String.replace(~r/(\*\*|__)(.+?)\1/s, "\\2")
      |> String.replace(~r/(?<![\w*])([*_])(?=\S)(.+?)(?<=\S)\1(?![\w*])/s, "\\2")
      |> String.replace(~r/`([^`]*)`/, "\\1")
      |> String.replace(~r/[ \t]+\n/, "\n")
      |> String.trim()

    %{text: text, italic: italic}
  end
end
