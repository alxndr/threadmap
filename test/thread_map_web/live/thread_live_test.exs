defmodule ThreadMapWeb.ThreadLiveTest do
  # Uses the application's single Jobs queue.
  use ThreadMapWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias ThreadMap.Fakes.Scripted
  alias ThreadMap.Sources.HackerNews

  @story %{
    "id" => 100,
    "type" => "story",
    "title" => "Remote work and juniors",
    "descendants" => 2,
    "kids" => [101, 102]
  }
  @items %{
    100 => @story,
    101 => %{
      "id" => 101,
      "type" => "comment",
      "by" => "alice",
      "parent" => 100,
      "time" => 1,
      "text" => "Remote work hurts mentoring.",
      "kids" => [103]
    },
    102 => %{
      "id" => 102,
      "type" => "comment",
      "by" => "bob",
      "parent" => 100,
      "time" => 2,
      "text" => "Offices cost too much."
    },
    103 => %{
      "id" => 103,
      "type" => "comment",
      "by" => "carol",
      "parent" => 101,
      "time" => 3,
      "text" => "No, juniors ramp faster remotely."
    }
  }

  setup do
    Req.Test.stub(HackerNews, fn conn ->
      [_, id] = Regex.run(~r{/item/(\d+)\.json}, conn.request_path)
      Req.Test.json(conn, Map.get(@items, String.to_integer(id)))
    end)

    Scripted.put(%{
      default_relation: :rebuts,
      default_proposal: :first_sentence,
      default_same_idea: 0.0,
      default_same_claim: 0.0
    })

    :ok
  end

  defp allow(view) do
    Req.Test.allow(HackerNews, self(), view.pid)
    Scripted.allow(view.pid)
  end

  defp thread_path(url), do: ~p"/?#{[url: url]}"

  describe "the thread link in the address" do
    test "pasting a link moves the address to ?url=, so it can be shared", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")

      view
      |> form("#url-form", thread: %{url: "news.ycombinator.com/item?id=100&p=2"})
      |> render_submit()

      assert_patch(view, thread_path("https://news.ycombinator.com/item?id=100"))
      assert_push_event(view, "cache:lookup", %{platform: "hacker_news", id: "100"})
    end

    test "opening a ?url= link looks the thread up", %{conn: conn} do
      {:ok, view, _html} = live(conn, thread_path("https://lobste.rs/s/abc123"))
      assert_push_event(view, "cache:lookup", %{platform: "lobsters", id: "abc123"})
    end

    test "a ?url= link to an unsupported site explains, with the link kept in the field",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, thread_path("https://example.com/post/1"))
      assert render(view) =~ "a supported site"
      assert has_element?(view, "#url-form input[value='https://example.com/post/1']")
    end

    test "links shared as ?id= move to ?url=", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: to}}} = live(conn, ~p"/?id=100")
      assert to == thread_path("https://news.ycombinator.com/item?id=100")

      assert {:error, {:live_redirect, %{to: to}}} = live(conn, ~p"/?site=lobsters&id=abc123")
      assert to == thread_path("https://lobste.rs/s/abc123")
    end

    test "New thread returns to the bare page and the input", %{conn: conn} do
      {:ok, view, _html} = live(conn, thread_path("https://news.ycombinator.com/item?id=100"))
      render_hook(view, "cache_result", %{"found" => true, "thread" => %{"title" => "T"}})
      view |> element("button", "New thread") |> render_click()
      assert_patch(view, ~p"/")
      assert has_element?(view, "#url-form")
    end
  end

  defp stub_hn(story) do
    Req.Test.stub(HackerNews, fn conn ->
      [_, id] = Regex.run(~r{/item/(\d+)\.json}, conn.request_path)
      item = if id == "100", do: story, else: Map.get(@items, String.to_integer(id))
      Req.Test.json(conn, item)
    end)
  end

  describe "the daily budget" do
    setup do
      previous = Application.get_env(:thread_map, :daily_token_budget)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:thread_map, :daily_token_budget, previous),
          else: Application.delete_env(:thread_map, :daily_token_budget)
      end)
    end

    test "Confirm offers at most 1,000 comments", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")
      allow(view)
      stub_hn(Map.put(@story, "descendants", 5_000))

      view
      |> form("#url-form", thread: %{url: "https://news.ycombinator.com/item?id=100"})
      |> render_submit()

      render_hook(view, "cache_result", %{"found" => false})
      render_async(view)
      assert has_element?(view, "#confirm-form input[name=budget][max='1000']")
    end

    test "when today's budget is spent, Confirm says when it resets instead of offering Start",
         %{conn: conn} do
      Application.put_env(:thread_map, :daily_token_budget, 0)
      {:ok, view, _html} = live(conn, ~p"/")
      allow(view)

      view
      |> form("#url-form", thread: %{url: "https://news.ycombinator.com/item?id=100"})
      |> render_submit()

      render_hook(view, "cache_result", %{"found" => false})
      render_async(view)
      assert has_element?(view, "#budget-exhausted")
      refute has_element?(view, "#confirm-form")
    end
  end

  test "rejects an unsupported URL with a reason", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view |> form("#url-form", thread: %{url: "https://example.com/post/1"}) |> render_submit()

    assert html =~ "a supported site"
  end

  test "a Lobsters link is looked up and confirmed through the Lobsters source", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    Req.Test.allow(ThreadMap.Sources.Lobsters, self(), view.pid)

    Req.Test.stub(ThreadMap.Sources.Lobsters, fn conn ->
      Req.Test.json(conn, %{
        "short_id" => "abc123",
        "title" => "Taking email back",
        "comment_count" => 12,
        "comments" => []
      })
    end)

    view
    |> form("#url-form", thread: %{url: "https://lobste.rs/s/abc123/taking_email_back"})
    |> render_submit()

    assert_push_event(view, "cache:lookup", %{platform: "lobsters", id: "abc123"})
    render_hook(view, "cache_result", %{"found" => false})
    assert render_async(view) =~ "Taking email back"
    assert has_element?(view, "#confirm-form")
  end

  test "asks the browser for a cached copy, then confirms, runs and shows progress", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    allow(view)

    view
    |> form("#url-form", thread: %{url: "https://news.ycombinator.com/item?id=100"})
    |> render_submit()

    assert_push_event(view, "cache:lookup", %{platform: "hacker_news", id: "100"})

    render_hook(view, "cache_result", %{"found" => false})
    assert render_async(view) =~ "Remote work and juniors"
    assert has_element?(view, "#confirm-form")

    view |> form("#confirm-form", budget: "10") |> render_submit()
    assert_push_event(view, "graph:update", %{"final" => false}, 1_000)
    assert_push_event(view, "graph:update", %{"final" => true, "ideas" => ideas}, 1_000)
    assert length(ideas) == 3

    # Regression: the graph must become visible. The toggle lives on a wrapper
    # because LiveView never patches classes on a phx-update="ignore" element.
    refute has_element?(view, "#graph-frame.hidden")
    refute has_element?(view, "#thread-graph[class]")

    html = render(view)
    assert html =~ "Fetched 2 comments"
    assert html =~ "3 ideas"
  end

  test "a cached result skips Confirm and opens with a refresh option", %{conn: conn} do
    {:ok, view, _html} = live(conn, thread_path("https://news.ycombinator.com/item?id=100"))

    thread = %{
      "id" => "100",
      "platform" => "hacker_news",
      "title" => "Cached thread",
      "url" => "u",
      "fetchedAt" => "2026-11-26T12:00:00Z",
      "totalComments" => 2,
      "omitted" => 0,
      "failed" => 0
    }

    Logger.put_module_level(ThreadMap.Usage, :info)
    on_exit(fn -> Logger.delete_module_level(ThreadMap.Usage) end)

    {html, log} =
      ExUnit.CaptureLog.with_log([level: :info], fn ->
        render_hook(view, "cache_result", %{"found" => true, "thread" => thread})
      end)

    assert log =~ "usage cache.open platform=hacker_news thread=100"
    assert html =~ "Cached thread"
    assert html =~ "Refresh"
    refute has_element?(view, "#confirm-form")
  end

  test "keeps only the thread header, not the comments, in server state", %{conn: conn} do
    {:ok, view, _html} = live(conn, thread_path("https://news.ycombinator.com/item?id=100"))
    allow(view)
    render_hook(view, "cache_result", %{"found" => false})
    render_async(view)
    view |> form("#confirm-form", budget: "10") |> render_submit()
    assert_push_event(view, "graph:update", %{"final" => true}, 1_000)

    state = :sys.get_state(view.pid)
    assigns = state.socket.assigns
    assert Map.keys(assigns.payload) == ["thread"]
    refute inspect(assigns) =~ "Remote work hurts mentoring."
  end

  test "the final payload carries the popups' data, and search goes to the browser", %{conn: conn} do
    {:ok, view, _html} = live(conn, thread_path("https://news.ycombinator.com/item?id=100"))
    allow(view)
    render_hook(view, "cache_result", %{"found" => false})
    render_async(view)
    view |> form("#confirm-form", budget: "10") |> render_submit()

    assert_push_event(view, "graph:update", %{"final" => true, "details" => details}, 1_000)
    assert details["comments"]["101"]["author"] == "alice"
    assert details["comments"]["101"]["permalink"] == "https://news.ycombinator.com/item?id=101"
    assert Enum.all?(details["ideas"], fn {_id, idea} -> idea["memberIds"] != [] end)

    view |> form("#search-form", q: "mentoring") |> render_change()
    assert_push_event(view, "graph:search", %{q: "mentoring"})
  end
end
