defmodule ThreadMapWeb.AboutLive do
  @moduledoc "What ThreadMap is, how it works, what happens to the data, and how to support it."

  use ThreadMapWeb, :live_view

  alias ThreadMap.Sources

  @repo_url "https://github.com/alxndr/threadmap"
  @sponsors_url "https://github.com/sponsors/alxndr"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "About",
       sites: Sources.names(),
       repo_url: @repo_url,
       sponsors_url: @sponsors_url
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <article id="about" class="mx-auto max-w-2xl space-y-8 pt-4 leading-relaxed">
        <header class="space-y-2">
          <h1 class="text-2xl font-semibold tracking-tight">About ThreadMap</h1>
          <p class="text-base-content/80">
            ThreadMap turns a long comment thread into a map of its ideas. Comments that make
            the same point become one circle, and lines show which ideas rebut, extend or
            question each other, so you can see a 500-comment discussion without reading
            500 comments.
          </p>
        </header>

        <section class="space-y-2">
          <h2 class="text-lg font-semibold">How it works</h2>
          <p>
            ThreadMap reads the thread from the site's public API, then works through it
            one level of replies at a time. For each comment, it asks
            <a href="https://typesafe.ai" class="link" target="_blank" rel="noopener">TypeSafe's Jev</a>
            whether the comment makes the same point as an idea already on the map, and how a
            reply relates to the comment it answers. Code decides what to do with each answer.
          </p>
          <p>
            Nothing on the map is written by AI. Every label and key point is a sentence a
            commenter wrote, chosen by Jev, and every circle links back to the comments behind it.
          </p>
          <p class="text-base-content/70">
            Supported sites: {@sites}. Any Discourse forum works if it lets visitors read
            its topics without signing in; some forums turn that off.
          </p>
        </section>

        <section class="space-y-2">
          <h2 class="text-lg font-semibold">Your data</h2>
          <p>
            While a thread is being mapped, its comments are sent to TypeSafe to be judged.
            The server keeps nothing once the map is finished: the map, with the comments it
            shows, is stored in your own browser and deleted after a week.
          </p>
        </section>

        <section class="space-y-2">
          <h2 class="text-lg font-semibold">Open source</h2>
          <p>
            The code, and the record of why it is built the way it is, are on <a
              id="repo-link"
              href={@repo_url}
              class="link"
              target="_blank"
              rel="noopener"
            >GitHub</a>.
          </p>
        </section>

        <section class="space-y-3 rounded-box border border-base-300 p-5">
          <h2 class="text-lg font-semibold">Support ThreadMap</h2>
          <p>
            Every map costs a little to make: each judgment is a paid call to Jev, and the
            server needs hosting. If ThreadMap is useful to you, sponsoring helps keep it running.
          </p>
          <a
            id="sponsor-link"
            href={@sponsors_url}
            class="btn btn-primary"
            target="_blank"
            rel="noopener"
          >
            <.icon name="hero-heart" class="size-4" /> Sponsor on GitHub
          </a>
        </section>
      </article>
    </Layouts.app>
    """
  end
end
