defmodule ThreadMapWeb.ThreadLive do
  @moduledoc """
  The whole ThreadMap flow on one page: URL input, a Confirm step, progress
  while waves run, and the graph. The `ThreadGraph` TypeScript hook draws the
  graph from payloads pushed after every wave and, from the final payload,
  renders the popups, search and highlighting in the browser; the server keeps
  nothing after a run (ADR 0009).
  """

  use ThreadMapWeb, :live_view

  alias ThreadMap.Jobs
  alias ThreadMap.Sources

  # At most this many comments per run, so one run's Jev cost stays small
  # (about $0.25 at ADR 0018's measured rate); larger threads are filled
  # breadth-first up to it.
  @max_budget 1_000

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Map a comment thread",
       stage: :input,
       url_form: to_form(%{"url" => ""}, as: :thread),
       error: nil,
       source: nil,
       story_id: nil,
       summary: nil,
       capacity: 0,
       budget_resets_at: nil,
       budget: nil,
       job_id: nil,
       progress: [],
       queue_position: nil,
       payload: nil,
       min_weight: 2,
       hidden_edges: 0,
       search: ""
     )}
  end

  # The page's own address names the thread (`/?url=<thread link>`), so it can
  # be shared: whoever opens it gets the cached map, or Confirm when their
  # browser has none. Pasting a link moves the address there, and every
  # lookup starts here.
  @impl true
  def handle_params(%{"url" => url}, _uri, socket) do
    case Sources.parse_url(url) do
      {:ok, source, story_id} ->
        if {source, story_id} == {socket.assigns.source, socket.assigns.story_id},
          do: {:noreply, socket},
          else: {:noreply, begin_lookup(socket, source, story_id)}

      {:error, reason} ->
        {:noreply,
         socket
         |> reset()
         |> assign(error: reason, url_form: to_form(%{"url" => url}, as: :thread))}
    end
  end

  # Links shared before `?url=`: `?id=<thread id>`, plus `&site=<platform>`
  # for sites other than Hacker News.
  def handle_params(%{"id" => story_id} = params, _uri, socket) do
    case Sources.by_platform(Map.get(params, "site", "hacker_news")) do
      {:ok, source} ->
        {:noreply, push_patch(socket, to: thread_path(source, story_id), replace: true)}

      :error ->
        {:noreply, reset(socket)}
    end
  end

  # No thread in the address (the bare page, or Back from a thread): the input.
  def handle_params(_params, _uri, socket), do: {:noreply, reset(socket)}

  # -- Input and Confirm ------------------------------------------------------

  @impl true
  def handle_event("submit_url", %{"thread" => %{"url" => url}}, socket) do
    case Sources.parse_url(url) do
      {:ok, source, story_id} ->
        {:noreply, push_patch(socket, to: thread_path(source, story_id))}

      {:error, reason} ->
        {:noreply, assign(socket, error: reason, url_form: to_form(%{"url" => url}, as: :thread))}
    end
  end

  # The browser answers the cache lookup. A cached result skips Confirm: the
  # hook draws it straight from the browser's store and sends only its header.
  def handle_event("cache_result", %{"found" => false}, socket), do: {:noreply, validate(socket)}

  def handle_event("cache_result", %{"found" => true, "thread" => thread}, socket) do
    ThreadMap.Usage.log("cache.open",
      platform: socket.assigns.source.platform(),
      thread: socket.assigns.story_id
    )

    {:noreply,
     assign(socket, stage: :cached, payload: thread_header(thread), page_title: thread["title"])}
  end

  def handle_event("refresh", _params, socket), do: {:noreply, validate(socket)}

  def handle_event("start", %{"budget" => budget}, socket) do
    total = socket.assigns.summary.total_count
    budget = budget |> parse_budget(total) |> min(capacity())
    job_id = Jobs.new_id()
    Phoenix.PubSub.subscribe(ThreadMap.PubSub, Jobs.topic(job_id))

    # Bound first, so the closure holds only the module, not the socket.
    source = socket.assigns.source

    case Jobs.submit(socket.assigns.story_id,
           budget: budget,
           job_id: job_id,
           platform: source.platform(),
           fetch: &source.fetch(&1, [])
         ) do
      {:ok, ^job_id, position} ->
        {:noreply,
         assign(socket,
           stage: :running,
           job_id: job_id,
           budget: budget,
           queue_position: if(position > 0, do: position),
           progress: [],
           payload: nil
         )}

      {:error, {:exhausted, resets_at}} ->
        Phoenix.PubSub.unsubscribe(ThreadMap.PubSub, Jobs.topic(job_id))
        {:noreply, assign(socket, capacity: capacity(), budget_resets_at: resets_at)}
    end
  end

  def handle_event("start_over", _params, socket),
    do: {:noreply, push_patch(socket, to: ~p"/")}

  # -- Graph interaction ------------------------------------------------------

  def handle_event("graph_rendered", %{"hiddenEdges" => hidden}, socket),
    do: {:noreply, assign(socket, hidden_edges: hidden)}

  def handle_event("min_weight", %{"value" => value}, socket) do
    value = parse_budget(value, 2)

    {:noreply,
     socket |> assign(min_weight: value) |> push_event("graph:min_weight", %{value: value})}
  end

  # The browser holds the comments, so it does the searching.
  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, socket |> assign(search: query) |> push_event("graph:search", %{q: query})}
  end

  def handle_event("reset_view", _params, socket) do
    {:noreply,
     socket
     |> assign(search: "")
     |> push_event("graph:search", %{q: ""})
     |> push_event("graph:reset", %{})}
  end

  # -- Async results ----------------------------------------------------------

  @impl true
  def handle_async(:summary_lookup, {:ok, {:ok, summary}}, socket) do
    {:noreply,
     assign(socket,
       stage: :confirm,
       summary: summary,
       capacity: capacity(),
       budget_resets_at: ThreadMap.Budget.resets_at(),
       budget: min(summary.total_count, capacity()),
       page_title: summary.title
     )}
  end

  def handle_async(:summary_lookup, {:ok, {:error, reason}}, socket),
    do:
      {:noreply,
       assign(socket, stage: :input, error: lookup_error(reason, socket.assigns.source))}

  def handle_async(:summary_lookup, {:exit, _reason}, socket),
    do:
      {:noreply,
       assign(socket, stage: :input, error: lookup_error(:unavailable, socket.assigns.source))}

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
     |> assign(payload: thread_header(payload["thread"]))
     |> add_progress("#{label}: #{ideas} #{plural(ideas, "idea", "ideas")} so far")
     |> push_event("graph:update", payload)}
  end

  def handle_info({:cleanup_done, payload}, socket) do
    ideas = length(payload["ideas"])

    {:noreply,
     socket
     |> assign(stage: :done, payload: thread_header(payload["thread"]))
     |> add_progress(
       "Merged duplicates and wrote labels: #{ideas} #{plural(ideas, "idea", "ideas")}"
     )
     |> push_event("graph:update", payload)}
  end

  def handle_info({:failed, reason}, socket) do
    {:noreply,
     assign(socket, stage: :failed, error: failure_message(reason, socket.assigns.source))}
  end

  # -- Helpers ----------------------------------------------------------------

  defp thread_path(source, story_id), do: ~p"/?#{[url: source.thread_url(story_id)]}"

  defp reset(socket) do
    socket
    |> unsubscribe()
    |> assign(
      stage: :input,
      source: nil,
      story_id: nil,
      payload: nil,
      error: nil,
      page_title: "Map a comment thread"
    )
  end

  defp begin_lookup(socket, source, story_id) do
    socket
    |> unsubscribe()
    |> assign(
      stage: :checking,
      source: source,
      story_id: story_id,
      error: nil,
      payload: nil,
      job_id: nil
    )
    |> push_event("cache:lookup", %{platform: Atom.to_string(source.platform()), id: story_id})
  end

  defp validate(socket) do
    %{source: source, story_id: story_id} = socket.assigns

    socket
    |> assign(stage: :validating)
    |> start_async(:summary_lookup, fn -> source.summary(story_id, []) end)
  end

  defp unsubscribe(%{assigns: %{job_id: job_id}} = socket) when is_binary(job_id) do
    Phoenix.PubSub.unsubscribe(ThreadMap.PubSub, Jobs.topic(job_id))
    socket
  end

  defp unsubscribe(socket), do: socket

  # Only the thread header is kept in the LiveView's state; the payload itself,
  # comment text included, goes straight to the browser (ADR 0009).
  defp thread_header(thread), do: %{"thread" => thread}

  defp add_progress(socket, line), do: assign(socket, progress: socket.assigns.progress ++ [line])

  defp parse_budget(value, default) do
    case Integer.parse(to_string(value)) do
      {n, _} when n > 0 -> n
      _ -> default
    end
  end

  defp plural(1, singular, _plural), do: singular
  defp plural(_n, _singular, plural), do: plural

  # Comments one run may analyze now: the per-run cap, or what is left of
  # today's budget if that is less (ADR 0018).
  defp capacity, do: min(@max_budget, ThreadMap.Budget.affordable_comments())

  defp hours_until(time),
    do: max(1, div(DateTime.diff(time, DateTime.utc_now(), :minute) + 59, 60))

  defp lookup_error(:not_found, _source), do: "That thread doesn't exist, or isn't public."

  defp lookup_error(:login_required, _source),
    do: "That forum only lets signed-in members read its topics, so ThreadMap can't map it."

  defp lookup_error(:not_public, _source),
    do: "ThreadMap only reads forums on the public internet."

  defp lookup_error(:not_discourse, _source),
    do:
      "That site doesn't share its topics in a way ThreadMap can read: it may not run Discourse, or it may turn off public access to its data."

  defp lookup_error(:too_large, _source), do: "That topic is too large for ThreadMap to load."

  defp lookup_error(:not_a_thread, _source),
    do: "That link is a comment, not a thread. Paste the thread's link instead."

  defp lookup_error(_reason, source),
    do:
      "Couldn't load that thread from #{source.name()} just now. Check the link, or try again in a moment."

  defp failure_message(:crashed, _source), do: "The analysis stopped unexpectedly. Try again."
  defp failure_message(reason, source), do: lookup_error(reason, source)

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
          <p class="text-base-content/70">Supported: {Sources.names()}.</p>
        </div>
      </section>

      <section :if={@stage == :confirm} id="confirm" class="mx-auto max-w-2xl space-y-4 pt-8">
        <h1 class="text-2xl font-semibold tracking-tight">{@summary.title}</h1>
        <p>
          <strong>{@summary.total_count}</strong> comments.
          Fetching takes about {@source.fetch_seconds(@summary.total_count)} s; grouping time depends on how fast the model servers are.
        </p>
        <p :if={@capacity == 0} id="budget-exhausted" class="text-warning">
          Today's analysis capacity is used up. It resets in about {hours_until(@budget_resets_at)} {plural(
            hours_until(@budget_resets_at),
            "hour",
            "hours"
          )}, at midnight UTC.
          Maps you have already made still open.
        </p>
        <form :if={@capacity > 0} id="confirm-form" phx-submit="start" class="flex items-end gap-3">
          <label class="space-y-1">
            <span class="block text-sm text-base-content/70">
              Comments to analyze (up to {min(@summary.total_count, @capacity)}; fewer is faster; filled breadth-first)
            </span>
            <input
              type="number"
              name="budget"
              value={@budget}
              min="1"
              max={min(@summary.total_count, @capacity)}
              class="input w-40"
            />
          </label>
          <.button class="btn btn-primary">Start</.button>
          <button type="button" phx-click="start_over" class="btn btn-ghost">Back</button>
        </form>
        <button :if={@capacity == 0} type="button" phx-click="start_over" class="btn btn-ghost">Back</button>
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
              <a href={@payload["thread"]["url"]} target="_blank" rel="noopener" class="link">Open the original thread</a>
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
          Showing the copy saved in this browser. Refresh to fetch the thread again.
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
           element, so a class there would never change after mount.
           Clicking a circle opens a popup the hook renders inside it. --%>
      <div
        id="graph-frame"
        class={["rounded-box border border-base-300", @payload == nil && "hidden"]}
      >
        <div id="thread-graph" phx-hook="ThreadGraph" phx-update="ignore" data-min-weight="2">
          <div data-canvas class="h-[70vh] w-full"></div>
        </div>
      </div>
    </Layouts.app>
    """
  end
end
