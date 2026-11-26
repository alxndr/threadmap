defmodule ThreadMapWeb.ThreadLive do
  @moduledoc """
  The whole ThreadMap flow on one page: URL input, a Confirm step, progress
  while waves run, and the graph with a detail panel. The graph itself is drawn
  by the `ThreadGraph` TypeScript hook from payloads pushed after every wave.
  """

  use ThreadMapWeb, :live_view

  alias ThreadMap.{Details, Jobs}
  alias ThreadMap.Sources.HackerNews
  alias ThreadMap.Types.Idea

  # PRD F1/F3: threads up to 10,000 comments are analyzed whole by default
  @max_budget 10_000
  # ADR 0004: a Firebase crawl fetched about 130 comments a second
  @fetch_rate_per_second 130
  @example_threads [
    {"8863", "My YC app: Dropbox - Throw away your USB drive"},
    {"13713480", "Announcing the first SHA-1 collision"},
    {"22918980", "Ask HN: I'm a software engineer going blind, how should I prepare?"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Map a comment thread",
       stage: :input,
       url_form: to_form(%{"url" => ""}, as: :thread),
       error: nil,
       story_id: nil,
       summary: nil,
       budget: nil,
       job_id: nil,
       progress: [],
       queue_position: nil,
       payload: nil,
       panel: nil,
       min_weight: 2,
       hidden_edges: 0,
       search: "",
       examples: @example_threads
     )}
  end

  @impl true
  def handle_params(%{"id" => story_id}, _uri, socket) when socket.assigns.story_id != story_id do
    {:noreply, begin_lookup(socket, story_id)}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  # -- Input and Confirm ------------------------------------------------------

  @impl true
  def handle_event("submit_url", %{"thread" => %{"url" => url}}, socket) do
    case HackerNews.parse_url(url) do
      {:ok, story_id} ->
        {:noreply, begin_lookup(socket, story_id)}

      {:error, reason} ->
        {:noreply, assign(socket, error: reason, url_form: to_form(%{"url" => url}, as: :thread))}
    end
  end

  def handle_event("try_example", %{"id" => story_id}, socket),
    do: {:noreply, begin_lookup(socket, story_id)}

  # The browser answers the cache lookup: a cached final result skips Confirm.
  def handle_event("cache_result", %{"payload" => nil}, socket), do: {:noreply, validate(socket)}

  def handle_event("cache_result", %{"payload" => payload}, socket) do
    {:noreply,
     socket
     |> assign(stage: :cached, payload: payload, page_title: payload["thread"]["title"])
     |> push_event("graph:update", payload)}
  end

  def handle_event("refresh", _params, socket), do: {:noreply, validate(socket)}

  def handle_event("start", %{"budget" => budget}, socket) do
    total = socket.assigns.summary.total_count
    budget = budget |> parse_budget(total) |> min(@max_budget)
    job_id = Jobs.new_id()
    Phoenix.PubSub.subscribe(ThreadMap.PubSub, Jobs.topic(job_id))

    {:ok, ^job_id, position} =
      Jobs.submit(socket.assigns.story_id, budget: budget, job_id: job_id)

    {:noreply,
     assign(socket,
       stage: :running,
       job_id: job_id,
       budget: budget,
       queue_position: if(position > 0, do: position),
       progress: [],
       payload: nil,
       panel: nil
     )}
  end

  def handle_event("start_over", _params, socket) do
    {:noreply,
     socket
     |> unsubscribe()
     |> assign(stage: :input, story_id: nil, payload: nil, panel: nil, error: nil)}
  end

  # -- Graph interaction ------------------------------------------------------

  def handle_event("graph_rendered", %{"hiddenEdges" => hidden}, socket),
    do: {:noreply, assign(socket, hidden_edges: hidden)}

  def handle_event("min_weight", %{"value" => value}, socket) do
    value = parse_budget(value, 2)

    {:noreply,
     socket |> assign(min_weight: value) |> push_event("graph:min_weight", %{value: value})}
  end

  def handle_event("search", %{"q" => query}, socket) do
    {:noreply,
     socket
     |> assign(search: query)
     |> push_event("graph:highlight", %{ids: search(socket, query)})}
  end

  def handle_event("reset_view", _params, socket) do
    {:noreply,
     socket
     |> assign(search: "")
     |> push_event("graph:highlight", %{ids: []})
     |> push_event("graph:reset", %{})}
  end

  def handle_event("open_idea", %{"id" => idea_id}, socket) do
    idea_id = to_integer(idea_id)

    case socket.assigns.job_id && Details.members(socket.assigns.job_id, idea_id) do
      {:ok, details} ->
        job_id = socket.assigns.job_id

        {:noreply,
         socket
         |> assign(panel: {:idea, Map.put(details, :excerpts, :loading)})
         |> start_async(:excerpts, fn -> {idea_id, Details.excerpts(job_id, idea_id)} end)}

      _ ->
        # A result from the browser cache: the server no longer holds its comments.
        {:noreply, assign(socket, panel: {:cached_idea, payload_idea(socket, idea_id)})}
    end
  end

  def handle_event("open_edge", %{"from" => from, "to" => to}, socket) do
    {:noreply,
     assign(socket, panel: {:edge, edge_details(socket, to_integer(from), to_integer(to))})}
  end

  def handle_event("open_folded", %{"under" => under}, socket) do
    entry =
      Enum.find(socket.assigns.payload["folded"], &(to_string(&1["under"]) == to_string(under)))

    {:noreply, assign(socket, panel: if(entry, do: {:folded, entry}))}
  end

  def handle_event("close_panel", _params, socket), do: {:noreply, assign(socket, panel: nil)}

  # -- Async results ----------------------------------------------------------

  @impl true
  def handle_async(:summary_lookup, {:ok, {:ok, summary}}, socket) do
    {:noreply,
     assign(socket,
       stage: :confirm,
       summary: summary,
       budget: min(summary.total_count, @max_budget),
       page_title: summary.title
     )}
  end

  def handle_async(:summary_lookup, {:ok, {:error, reason}}, socket),
    do: {:noreply, assign(socket, stage: :input, error: lookup_error(reason))}

  def handle_async(:summary_lookup, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, stage: :input, error: lookup_error(:unavailable))}

  def handle_async(key, {:ok, {idea_id, result}}, socket) when key in [:excerpts] do
    case socket.assigns.panel do
      {:idea, %{idea: %{id: ^idea_id}} = details} ->
        value =
          case result do
            {:ok, value} -> value
            {:error, _} -> :failed
          end

        {:noreply, assign(socket, panel: {:idea, Map.put(details, key, value)})}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_async(_key, _result, socket), do: {:noreply, socket}

  # -- Job progress -----------------------------------------------------------

  @impl true
  def handle_info({:queued, position}, socket),
    do: {:noreply, assign(socket, queue_position: position)}

  def handle_info({:started}, socket),
    do: {:noreply, assign(socket, queue_position: nil) |> add_progress("Fetching comments")}

  def handle_info({:fetched, count}, socket),
    do: {:noreply, add_progress(socket, "Fetched #{count} comments")}

  def handle_info({:wave_done, index, payload}, socket) do
    ideas = length(payload["ideas"])

    label =
      if index == 0,
        do: "Grouped top-level comments",
        else: "Grouped replies at depth #{index + 1}"

    {:noreply,
     socket
     |> assign(payload: payload)
     |> add_progress("#{label}: #{ideas} #{plural(ideas, "idea", "ideas")} so far")
     |> push_event("graph:update", payload)}
  end

  def handle_info({:cleanup_done, payload}, socket) do
    ideas = length(payload["ideas"])

    {:noreply,
     socket
     |> assign(stage: :done, payload: payload)
     |> add_progress(
       "Merged duplicates and wrote labels: #{ideas} #{plural(ideas, "idea", "ideas")}"
     )
     |> push_event("graph:update", payload)}
  end

  def handle_info({:failed, reason}, socket) do
    {:noreply, assign(socket, stage: :failed, error: failure_message(reason))}
  end

  # -- Helpers ----------------------------------------------------------------

  defp begin_lookup(socket, story_id) do
    socket
    |> unsubscribe()
    |> assign(
      stage: :checking,
      story_id: story_id,
      error: nil,
      payload: nil,
      panel: nil,
      job_id: nil
    )
    |> push_event("cache:lookup", %{key: "threadmap:v1:hacker_news:#{story_id}"})
  end

  defp validate(socket) do
    story_id = socket.assigns.story_id

    socket
    |> assign(stage: :validating, panel: nil)
    |> start_async(:summary_lookup, fn -> HackerNews.summary(story_id) end)
  end

  defp unsubscribe(%{assigns: %{job_id: job_id}} = socket) when is_binary(job_id) do
    Phoenix.PubSub.unsubscribe(ThreadMap.PubSub, Jobs.topic(job_id))
    socket
  end

  defp unsubscribe(socket), do: socket

  defp add_progress(socket, line), do: assign(socket, progress: socket.assigns.progress ++ [line])

  defp parse_budget(value, default) do
    case Integer.parse(to_string(value)) do
      {n, _} when n > 0 -> n
      _ -> default
    end
  end

  defp to_integer(value) when is_integer(value), do: value
  defp to_integer(value), do: String.to_integer(to_string(value))

  defp plural(1, singular, _plural), do: singular
  defp plural(_n, _singular, plural), do: plural

  defp lookup_error(:not_found), do: "That Hacker News item doesn't exist."

  defp lookup_error(:not_a_thread),
    do: "That link is a comment, not a thread. Paste the thread's link instead."

  defp lookup_error(_), do: "Couldn't reach Hacker News just now. Try again in a moment."

  defp failure_message(:crashed), do: "The analysis stopped unexpectedly. Try again."
  defp failure_message(reason), do: lookup_error(reason)

  defp payload_idea(socket, idea_id),
    do: Enum.find(socket.assigns.payload["ideas"], &(&1["id"] == idea_id))

  defp edge_details(socket, from, to) do
    labels = Map.new(socket.assigns.payload["ideas"], &{&1["id"], &1["label"]})

    directions =
      case socket.assigns.job_id && Jobs.result(socket.assigns.job_id) do
        {:ok, thread, graph} ->
          for edge <- graph.edges, {edge.from, edge.to} in [{from, to}, {to, from}] do
            %{
              from: edge.from,
              to: edge.to,
              by_type: Map.new(edge.by_type, fn {k, v} -> {to_string(k), v} end),
              pairs:
                for {reply_id, parent_id} <- Enum.take(edge.reply_pairs, 50) do
                  %{reply: thread.comments[reply_id], parent: thread.comments[parent_id]}
                end
            }
          end

        _ ->
          for edge <- socket.assigns.payload["edges"],
              {edge["from"], edge["to"]} in [{from, to}, {to, from}] do
            %{from: edge["from"], to: edge["to"], by_type: edge["byType"], pairs: []}
          end
      end

    %{labels: labels, directions: directions}
  end

  defp search(_socket, query) when byte_size(query) < 2, do: []

  defp search(socket, query) do
    needle = String.downcase(query)
    contains? = fn text -> is_binary(text) and String.contains?(String.downcase(text), needle) end

    case socket.assigns.job_id && Jobs.result(socket.assigns.job_id) do
      {:ok, thread, graph} ->
        for idea <- graph.ideas,
            contains?.(Idea.display_text(idea)) or
              Enum.any?(idea.comment_ids, &contains?.(thread.comments[&1].own_text)),
            do: idea.id

      _ ->
        for idea <- (socket.assigns.payload || %{})["ideas"] || [],
            contains?.(idea["label"]),
            do: idea["id"]
    end
  end

  def breakdown(by_type) do
    names = %{"rebuts" => "rebut", "extends" => "extend", "asks" => "ask"}

    ~w(rebuts extends asks)
    |> Enum.filter(&(Map.get(by_type, &1, 0) > 0))
    |> Enum.map_join(", ", &"#{by_type[&1]} #{names[&1]}")
  end

  defp fetch_estimate(count), do: max(1, div(count, @fetch_rate_per_second))

  defp format_time(nil), do: ""
  defp format_time(%DateTime{} = time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M UTC")

  # -- Rendering --------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <section
        :if={@stage in [:input, :checking, :validating]}
        class="mx-auto max-w-2xl space-y-6 pt-8"
      >
        <div class="space-y-2">
          <h1 class="text-3xl font-semibold tracking-tight">See the shape of a comment thread</h1>
          <p class="text-base-content/70">
            Paste a thread link. ThreadMap groups comments that make the same point and shows how the ideas answer each other.
          </p>
        </div>

        <.form for={@url_form} id="url-form" phx-submit="submit_url" class="flex gap-2">
          <div class="flex-1">
            <.input
              field={@url_form[:url]}
              type="text"
              placeholder="https://news.ycombinator.com/item?id=8863"
              autocomplete="off"
            />
          </div>
          <.button class="btn btn-primary" phx-disable-with="Checking...">Map it</.button>
        </.form>

        <p :if={@error} id="url-error" class="text-error text-sm">{@error}</p>
        <p :if={@stage in [:checking, :validating]} class="text-sm text-base-content/70">
          Checking the thread...
        </p>

        <div class="space-y-2 text-sm">
          <p class="text-base-content/70">Supported: Hacker News. Try one:</p>
          <ul class="space-y-1">
            <li :for={{id, title} <- @examples}>
              <button
                type="button"
                phx-click="try_example"
                phx-value-id={id}
                class="link link-hover text-left"
              >{title}</button>
            </li>
          </ul>
        </div>
      </section>

      <section :if={@stage == :confirm} id="confirm" class="mx-auto max-w-2xl space-y-4 pt-8">
        <h1 class="text-2xl font-semibold tracking-tight">{@summary.title}</h1>
        <p>
          <strong>{@summary.total_count}</strong> comments.
          Fetching takes about {fetch_estimate(@summary.total_count)} s; grouping time depends on how fast the model servers are.
        </p>
        <form id="confirm-form" phx-submit="start" class="flex items-end gap-3">
          <label class="space-y-1">
            <span class="block text-sm text-base-content/70">Comments to analyze (fewer is faster; filled breadth-first)</span>
            <input
              type="number"
              name="budget"
              value={@budget}
              min="1"
              max={min(@summary.total_count, 10_000)}
              class="input w-40"
            />
          </label>
          <.button class="btn btn-primary">Start</.button>
          <button type="button" phx-click="start_over" class="btn btn-ghost">Back</button>
        </form>
      </section>

      <section :if={@stage in [:running, :done, :failed, :cached]} class="space-y-3">
        <div class="flex flex-wrap items-baseline justify-between gap-2">
          <div>
            <h1 class="text-xl font-semibold tracking-tight">
              {(@payload && @payload["thread"]["title"]) || (@summary && @summary.title)}
            </h1>
            <p :if={@payload} class="text-sm text-base-content/70">
              Snapshot of {@payload["thread"]["totalComments"]} comments<span :if={
                @payload["thread"]["omitted"] > 0
              }>, {@payload["thread"]["omitted"]} left out by the comment limit</span><span :if={
                @payload["thread"]["failed"] > 0
              }>, {@payload["thread"]["failed"]} skipped after model errors</span>.
              <a href={@payload["thread"]["url"]} target="_blank" rel="noopener" class="link">Open on Hacker News</a>
            </p>
          </div>
          <div class="flex gap-2">
            <button
              :if={@stage in [:cached, :done]}
              type="button"
              phx-click="refresh"
              class="btn btn-sm"
            >Refresh</button>
            <button type="button" phx-click="start_over" class="btn btn-sm btn-ghost">New thread</button>
          </div>
        </div>

        <p :if={@stage == :cached} class="text-sm text-base-content/70">
          Showing the copy saved in this browser. Refresh to fetch the thread again and load its comments.
        </p>
        <p :if={@queue_position} id="queue-position" class="text-sm">
          Waiting for {@queue_position} {plural(@queue_position, "analysis", "analyses")} ahead of this one.
        </p>
        <ol
          :if={@progress != []}
          id="progress"
          class="flex flex-wrap gap-x-4 gap-y-1 text-sm text-base-content/70"
        >
          <li :for={line <- @progress} class="flex items-center gap-1">
            <.icon name="hero-check" class="size-4 text-success" /> {line}
          </li>
          <li :if={@stage == :running} class="flex items-center gap-1">
            <.icon name="hero-arrow-path" class="size-4 animate-spin" /> Working
          </li>
        </ol>
        <p :if={@stage == :failed} id="job-error" class="text-error">{@error}</p>

        <div class="flex flex-wrap items-center gap-4 text-sm">
          <form
            id="search-form"
            phx-change="search"
            phx-submit="search"
            class="flex items-center gap-2"
          >
            <input
              type="search"
              name="q"
              value={@search}
              placeholder="Search ideas and comments"
              class="input input-sm w-64"
              phx-debounce="300"
            />
          </form>
          <form id="min-weight-form" phx-change="min_weight" class="flex items-center gap-2">
            <label for="min-weight">Hide edges under</label>
            <input
              id="min-weight"
              type="range"
              name="value"
              min="1"
              max="10"
              value={@min_weight}
              class="range range-xs w-32"
            />
            <span>{@min_weight} {plural(@min_weight, "reply", "replies")}</span>
          </form>
          <span :if={@hidden_edges > 0} class="text-base-content/60">{@hidden_edges} weak {plural(
            @hidden_edges,
            "edge",
            "edges"
          )} hidden</span>
          <button type="button" phx-click="reset_view" class="btn btn-xs btn-ghost">Reset view</button>
          <span class="ml-auto flex gap-3 text-base-content/70">
            <span>── rebuts</span><span>- - extends</span><span>··· asks</span><span>arrow: responds to</span>
          </span>
        </div>
      </section>

      <%!-- Visibility is toggled on this wrapper, not on the hook element:
           LiveView patches only data-* attributes of a phx-update="ignore"
           element, so a class there would never change after mount. --%>
      <div
        id="graph-frame"
        class={["rounded-box border border-base-300", @payload == nil && "hidden"]}
      >
        <div id="thread-graph" phx-hook="ThreadGraph" phx-update="ignore" data-min-weight="2">
          <div data-canvas class="h-[70vh] w-full"></div>
        </div>
      </div>

      <%!-- Clicking or tapping a circle opens its details in this popup. --%>
      <div
        :if={@panel}
        id="detail-popup"
        class="fixed inset-0 z-50 flex items-end justify-center sm:items-center sm:p-6"
        phx-window-keydown="close_panel"
        phx-key="Escape"
      >
        <div class="absolute inset-0 bg-black/50" phx-click="close_panel" aria-hidden="true"></div>
        <div
          role="dialog"
          aria-modal="true"
          aria-labelledby="panel-title"
          class="relative w-full max-h-[85vh] overflow-y-auto rounded-t-box bg-base-100 p-5 shadow-xl sm:max-w-xl sm:rounded-box"
        >
          <button
            type="button"
            phx-click="close_panel"
            phx-mounted={JS.focus()}
            class="btn btn-sm btn-circle btn-ghost absolute right-3 top-3"
            aria-label="Close"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
          <div class="pr-8">
            <.idea_panel
              :if={match?({:idea, _}, @panel)}
              details={elem(@panel, 1)}
              payload={@payload}
            />
            <.cached_idea_panel :if={match?({:cached_idea, _}, @panel)} idea={elem(@panel, 1)} />
            <.edge_panel :if={match?({:edge, _}, @panel)} details={elem(@panel, 1)} />
            <.folded_panel
              :if={match?({:folded, _}, @panel)}
              entry={elem(@panel, 1)}
              payload={@payload}
            />
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :details, :map, required: true
  attr :payload, :map, required: true

  defp idea_panel(assigns) do
    idea = assigns.details.idea
    counts = Enum.find(assigns.payload["ideas"], &(&1["id"] == idea.id)) || %{}
    total = assigns.payload["thread"]["totalComments"]
    assigns = assign(assigns, idea: idea, counts: counts, total: total)

    ~H"""
    <div class="space-y-4" id={"idea-#{@idea.id}"}>
      <div>
        <h2 id="panel-title" class="text-lg font-semibold leading-snug">
          {Idea.display_text(@idea)}
        </h2>
        <p class="text-sm text-base-content/70">
          {@counts["people"]} {plural(@counts["people"] || 0, "person", "people")} across {@counts[
            "comments"
          ]} {plural(@counts["comments"] || 0, "comment", "comments")}<span :if={@total > 0}>, {Float.round(
            100 * (@counts["comments"] || 0) / @total,
            1
          )}% of the thread</span>
          <span :if={(@counts["repliesToDeleted"] || 0) > 0}>· {@counts["repliesToDeleted"]} replies to deleted comments</span>
        </p>
      </div>

      <%!-- Key points stand in for a written summary: verbatim sentences that
           Jev judged to make this idea's point, each linked to its comment (ADR 0007). --%>
      <div id="key-points">
        <h3 class="text-sm font-semibold">Key points, in commenters' own words</h3>
        <p :if={@details.excerpts == :loading} class="text-sm text-base-content/60">
          Choosing key points...
        </p>
        <p :if={@details.excerpts == :failed} class="text-sm text-base-content/60">
          Key points couldn't be chosen right now.
        </p>
        <p :if={@details.excerpts == []} class="text-sm text-base-content/60">
          No sentence clearly states this idea on its own; see the comments below.
        </p>
        <ul :if={is_list(@details.excerpts)} class="space-y-2">
          <li :for={excerpt <- @details.excerpts} class="text-sm border-l-2 border-base-300 pl-2">
            "{excerpt.text}"
            <a
              href={excerpt.permalink}
              target="_blank"
              rel="noopener"
              class="link text-base-content/70"
            >{excerpt.author || "[deleted]"}</a>
          </li>
        </ul>
      </div>

      <div
        :if={@details.edges.incoming != [] or @details.edges.outgoing != []}
        class="text-sm space-y-1"
      >
        <h3 class="font-semibold">Connections</h3>
        <p :for={edge <- @details.edges.incoming}>
          {relation_in(edge.type)}: {Idea.display_text(@details.ideas_by_id[edge.from])}, {edge.reply_count} {plural(
            edge.reply_count,
            "reply",
            "replies"
          )}
        </p>
        <p :for={edge <- @details.edges.outgoing}>
          {relation_out(edge.type)}: {Idea.display_text(@details.ideas_by_id[edge.to])}, {edge.reply_count} {plural(
            edge.reply_count,
            "reply",
            "replies"
          )}
        </p>
      </div>

      <details class="text-sm">
        <summary class="cursor-pointer font-semibold">
          {if length(@details.members) == 1,
            do: "The comment",
            else: "All #{length(@details.members)} comments"}
        </summary>
        <ul class="mt-2 space-y-2">
          <li :for={member <- @details.members}>
            <a href={member.permalink} target="_blank" rel="noopener" class="link">{member.author ||
              "[deleted]"}</a>
            <span class="text-base-content/60">{format_time(member.created_at)}</span>
            <p class="line-clamp-3 text-base-content/80">{member.text}</p>
          </li>
        </ul>
      </details>
    </div>
    """
  end

  defp relation_in(:rebuts), do: "Rebutted by"
  defp relation_in(:extends), do: "Extended by"
  defp relation_in(:asks), do: "Questioned by"
  defp relation_out(:rebuts), do: "Rebuts"
  defp relation_out(:extends), do: "Extends"
  defp relation_out(:asks), do: "Asks about"

  attr :idea, :map, required: true

  defp cached_idea_panel(assigns) do
    ~H"""
    <div class="space-y-2">
      <h2 id="panel-title" class="text-lg font-semibold leading-snug">{@idea["label"]}</h2>
      <p class="text-sm text-base-content/70">
        {@idea["people"]} people across {@idea["comments"]} comments
      </p>
      <p class="text-sm">
        This copy was saved in your browser. Refresh the thread to load its comments and key points.
      </p>
    </div>
    """
  end

  attr :details, :map, required: true

  defp edge_panel(assigns) do
    ~H"""
    <div class="space-y-4 text-sm">
      <h2 id="panel-title" class="text-lg font-semibold">Replies between these ideas</h2>
      <div :for={direction <- @details.directions} class="space-y-2">
        <h3 class="font-semibold leading-snug">
          {@details.labels[direction.from]} → {@details.labels[direction.to]}
        </h3>
        <p>{breakdown(direction.by_type)}</p>
        <ul :if={direction.pairs != []} class="space-y-1">
          <li :for={pair <- direction.pairs}>
            <a href={pair.reply.permalink} target="_blank" rel="noopener" class="link">{pair.reply.author ||
              "[deleted]"}</a>
            replying to
            <a href={pair.parent.permalink} target="_blank" rel="noopener" class="link">{pair.parent.author ||
              "[deleted]"}</a>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  attr :entry, :map, required: true
  attr :payload, :map, required: true

  defp folded_panel(assigns) do
    ideas = Map.new(assigns.payload["ideas"], &{&1["id"], &1})
    assigns = assign(assigns, ideas: ideas)

    ~H"""
    <div class="space-y-2 text-sm">
      <h2 id="panel-title" class="text-lg font-semibold">
        {if @entry["under"] == "unconnected",
          do: "Unconnected ideas",
          else: "Responses to #{@ideas[@entry["under"]]["label"]}"}
      </h2>
      <p class="text-base-content/70">
        {@entry["people"]} people across {@entry["comments"]} comments
      </p>
      <ul class="space-y-1">
        <li :for={id <- @entry["ideaIds"]}>
          <button
            type="button"
            phx-click="open_idea"
            phx-value-id={id}
            class="link link-hover text-left"
          >
            {@ideas[id]["label"]}
          </button>
          <span class="text-base-content/60">{@ideas[id]["people"]} / {@ideas[id]["comments"]}</span>
        </li>
      </ul>
    </div>
    """
  end
end
