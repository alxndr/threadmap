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

  defp run_to_completion(view) do
    allow(view)
    render_hook(view, "cache_result", %{"payload" => nil})
    render_async(view)
    view |> form("#confirm-form", budget: "10") |> render_submit()
    assert_push_event(view, "graph:update", %{"final" => true, "ideas" => ideas}, 1_000)
    ideas
  end

  test "rejects an unsupported URL with a reason", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html =
      view |> form("#url-form", thread: %{url: "https://example.com/post/1"}) |> render_submit()

    assert html =~ "Only Hacker News thread links are supported"
  end

  test "asks the browser for a cached copy, then confirms, runs and shows progress", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    allow(view)

    view
    |> form("#url-form", thread: %{url: "https://news.ycombinator.com/item?id=100"})
    |> render_submit()

    assert_push_event(view, "cache:lookup", %{key: "threadmap:v1:hacker_news:100"})

    render_hook(view, "cache_result", %{"payload" => nil})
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
    {:ok, view, _html} = live(conn, ~p"/?id=100")

    payload = %{
      "thread" => %{
        "id" => "100",
        "platform" => "hacker_news",
        "title" => "Cached thread",
        "url" => "u",
        "fetchedAt" => "2026-11-26T12:00:00Z",
        "totalComments" => 2,
        "omitted" => 0,
        "failed" => 0
      },
      "ideas" => [
        %{
          "id" => 1,
          "label" => "Remote work hurts mentoring",
          "people" => 12,
          "comments" => 19,
          "repliesToDeleted" => 0,
          "visible" => true
        }
      ],
      "edges" => [],
      "folded" => [],
      "final" => true
    }

    html = render_hook(view, "cache_result", %{"payload" => payload})
    assert html =~ "Cached thread"
    assert html =~ "Refresh"
    refute has_element?(view, "#confirm-form")

    html = render_hook(view, "open_idea", %{"id" => 1})
    assert html =~ "12 people across 19 comments"
    assert html =~ "Refresh the thread to load its comments"
  end

  test "opening a node shows its key points and members", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/?id=100")
    ideas = run_to_completion(view)

    mentoring = Enum.find(ideas, &(&1["label"] =~ "mentoring"))
    render_hook(view, "open_idea", %{"id" => mentoring["id"]})
    html = render_async(view)

    assert html =~ "Key points, in commenters&#39; own words"
    assert html =~ "Remote work hurts mentoring."
    assert html =~ "alice"
    assert html =~ "https://news.ycombinator.com/item?id=101"
  end

  test "opening an edge lists its type breakdown and reply pairs", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/?id=100")
    ideas = run_to_completion(view)

    mentoring = Enum.find(ideas, &(&1["label"] =~ "mentoring"))
    juniors = Enum.find(ideas, &(&1["label"] =~ "juniors"))
    html = render_hook(view, "open_edge", %{"from" => juniors["id"], "to" => mentoring["id"]})

    assert html =~ "1 rebut"
    assert html =~ "carol"
  end

  test "clicking a circle opens its details in a popup that closes", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/?id=100")
    ideas = run_to_completion(view)
    refute has_element?(view, "#detail-popup")

    render_hook(view, "open_idea", %{"id" => hd(ideas)["id"]})
    assert has_element?(view, "#detail-popup [role=dialog][aria-labelledby=panel-title]")
    assert has_element?(view, "#detail-popup #panel-title")

    view |> element("#detail-popup button[aria-label=Close]") |> render_click()
    refute has_element?(view, "#detail-popup")
  end
end
