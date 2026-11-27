defmodule ThreadMapWeb.SiteGateTest do
  # Changes application config, which every page request reads.
  use ThreadMapWeb.ConnCase, async: false

  alias ThreadMapWeb.SiteGate

  @password "correct-horse-battery-staple"

  defp with_auth(conn, username, password),
    do:
      put_req_header(conn, "authorization", Plug.BasicAuth.encode_basic_auth(username, password))

  describe "with a site password" do
    setup do
      Application.put_env(:thread_map, :site_password, @password)
      on_exit(fn -> Application.delete_env(:thread_map, :site_password) end)
    end

    test "asks for the password before serving a page", %{conn: conn} do
      conn = get(conn, ~p"/")
      assert conn.status == 401
      assert get_resp_header(conn, "www-authenticate") == [~s(Basic realm="ThreadMap")]
    end

    test "refuses a wrong password", %{conn: conn} do
      conn = conn |> with_auth(SiteGate.username(), "wrong") |> get(~p"/")
      assert conn.status == 401
    end

    test "refuses the right password with another user name", %{conn: conn} do
      conn = conn |> with_auth("someone", @password) |> get(~p"/")
      assert conn.status == 401
    end

    test "serves the page for the right password", %{conn: conn} do
      conn = conn |> with_auth(SiteGate.username(), @password) |> get(~p"/")
      html = html_response(conn, 200)
      assert html |> LazyHTML.from_document() |> LazyHTML.query("#url-form") |> Enum.count() == 1
    end
  end

  test "is open when no password is configured", %{conn: conn} do
    assert conn |> get(~p"/") |> html_response(200)
  end
end
