defmodule ThreadMapWeb.AboutLiveTest do
  use ThreadMapWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "explains ThreadMap and links to GitHub Sponsors and the code", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/about")

    assert has_element?(view, "#about h1", "About ThreadMap")
    assert has_element?(view, "#sponsor-link[href='https://github.com/sponsors/alxndr']")
    assert has_element?(view, "#repo-link[href='https://github.com/alxndr/threadmap']")
    assert render(view) =~ "Bluesky"
    assert render(view) =~ "Any Discourse forum"
  end

  test "every page links to About from the header", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert {:ok, _about, html} =
             view |> element("#about-link") |> render_click() |> follow_redirect(conn)

    assert html =~ "About ThreadMap"
  end
end
