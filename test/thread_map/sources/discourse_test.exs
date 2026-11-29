defmodule ThreadMap.Sources.DiscourseTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sources
  alias ThreadMap.Sources.Discourse

  defp post(number, attrs \\ %{}) do
    Map.merge(
      %{
        "id" => 1000 + number,
        "post_number" => number,
        "post_type" => 1,
        "username" => "user#{number}",
        "created_at" => "2026-11-26T12:00:00.000Z",
        "reply_to_post_number" => nil,
        "cooked" => "<p>Post #{number} says something.</p>"
      },
      attrs
    )
  end

  @topic %{
    "id" => 685,
    "slug" => "heardle",
    "title" => "King Gizzard Heardle",
    "posts_count" => 6
  }

  describe "parse_url via ThreadMap.Sources" do
    test "accepts topic links on any domain, with or without slug and post number" do
      for {url, id} <- [
            {"https://forum.kglw.net/t/king-gizzard-heardle/685", "forum.kglw.net/685"},
            {"forum.kglw.net/t/king-gizzard-heardle/685/42", "forum.kglw.net/685"},
            {"https://meta.discourse.org/t/123", "meta.discourse.org/123"},
            {"https://Forum.Example.COM/t/topic/9", "forum.example.com/9"}
          ] do
        assert Sources.parse_url(url) == {:ok, Discourse, id}
      end
    end

    test "refuses IP addresses, local names, other ports, user info and plain HTTP" do
      for url <- [
            "https://127.0.0.1/t/topic/1",
            "https://[::1]/t/topic/1",
            "https://169.254.169.254/t/topic/1",
            "https://localhost/t/topic/1",
            "https://intranet/t/topic/1",
            "https://printer.local/t/topic/1",
            "https://forum.example.com:8443/t/topic/1",
            "https://user:pass@forum.example.com/t/topic/1",
            "http://forum.example.com/t/topic/1",
            "https://forum.kglw.net/latest"
          ] do
        assert {:error, _} = Sources.parse_url(url), url
      end
    end
  end

  describe "html_to_paragraphs/1" do
    test "quoted posts become > lines, without the 'user said' header" do
      html = """
      <aside class="quote no-group" data-username="bob" data-post="3" data-topic="685">
      <div class="title"><img src="/a.png"> bob:</div>
      <blockquote><p>Heavy music never comes up.</p><p>Second line.</p></blockquote>
      </aside>
      <p>It does &amp; often.</p>
      """

      assert Discourse.html_to_paragraphs(html) |> Enum.map(& &1.text) == [
               "> Heavy music never comes up.\n> Second line.",
               "It does & often."
             ]
    end

    test "link previews become their link; images and embeds are dropped" do
      html = """
      <p>Listen:<br><iframe src="https://youtube.com/embed/x"></iframe></p>
      <aside class="onebox allowlistedgeneric" data-onebox-src="https://heardle.kglw.net/"><header>Heardle</header></aside>
      <p><img class="emoji" alt=":smile:" src="/e.png"> nice</p>
      """

      assert Discourse.html_to_paragraphs(html) |> Enum.map(& &1.text) ==
               ["Listen:", "https://heardle.kglw.net/", "nice"]
    end

    test "a paragraph wholly in emphasis is italic" do
      assert [%{italic: true}, %{italic: false}] =
               Discourse.html_to_paragraphs("<p><em>an aside</em></p><p>plain</p>")
    end
  end

  describe "normalize/2" do
    setup do
      posts = [
        post(1, %{"cooked" => "<p>The topic itself.</p>"}),
        post(2),
        post(3, %{"reply_to_post_number" => 2}),
        post(4, %{"reply_to_post_number" => 1}),
        post(5, %{"post_type" => 3, "cooked" => "<p>closed the topic</p>"}),
        post(7, %{"reply_to_post_number" => 6})
      ]

      %{thread: Discourse.normalize("forum.kglw.net", @topic, posts)}
    end

    test "the opening post is the topic, not a comment", %{thread: thread} do
      refute Map.has_key?(thread.comments, "1")
      assert thread.title == "King Gizzard Heardle"
      assert thread.platform == :discourse
      assert thread.id == "forum.kglw.net/685"
    end

    test "replies follow reply_to_post_number; replies to the topic are top level", %{
      thread: thread
    } do
      assert thread.comments["3"].parent_id == "2"
      assert thread.comments["3"].depth == 2
      assert thread.comments["4"].parent_id == nil
      assert thread.children[:root] == ["2", "4", "6"]
      assert thread.children["2"] == ["3"]
    end

    test "staff notices are left out", %{thread: thread} do
      refute Map.has_key?(thread.comments, "5")
    end

    test "a reply to a missing post hangs from a deleted placeholder", %{thread: thread} do
      assert %{status: :deleted, text: "", author: nil} = thread.comments["6"]
      assert thread.comments["7"].parent_id == "6"
      assert thread.total_count == 4
    end

    test "links point at each post", %{thread: thread} do
      assert thread.comments["3"].permalink == "https://forum.kglw.net/t/heardle/685/3"
      assert thread.comments["3"].created_at == ~U[2026-11-26 12:00:00Z]
    end
  end

  describe "against a stubbed API" do
    test "fetch loads the posts the topic page left out, in batches" do
      first = for number <- 1..20, do: post(number)
      rest = for number <- 21..25, do: post(number)
      stream = Enum.map(first ++ rest, & &1["id"])
      test_pid = self()

      Req.Test.stub(Discourse, fn conn ->
        case conn.request_path do
          "/t/685.json" ->
            Req.Test.json(
              conn,
              Map.put(@topic, "post_stream", %{"posts" => first, "stream" => stream})
            )

          "/t/685/posts.json" ->
            ids =
              conn
              |> Plug.Conn.fetch_query_params()
              |> Map.get(:query_params)
              |> Map.get("post_ids")

            send(test_pid, {:asked_for, ids})
            Req.Test.json(conn, %{"post_stream" => %{"posts" => rest}})
        end
      end)

      assert {:ok, thread} = Discourse.fetch("forum.kglw.net/685")
      assert map_size(thread.comments) == 24
      assert_received {:asked_for, ids}
      assert ids == Enum.map(rest, &to_string(&1["id"]))
    end

    test "summary counts posts after the opening one" do
      Req.Test.stub(Discourse, fn conn ->
        Req.Test.json(conn, Map.put(@topic, "post_stream", %{"posts" => [], "stream" => []}))
      end)

      assert {:ok, %{title: "King Gizzard Heardle", total_count: 5}} =
               Discourse.summary("forum.kglw.net/685")
    end

    test "a missing topic is :not_found" do
      Req.Test.stub(Discourse, fn conn ->
        conn |> Plug.Conn.put_resp_content_type("text/plain") |> Plug.Conn.send_resp(404, "nope")
      end)

      assert Discourse.fetch("forum.kglw.net/999999") == {:error, :not_found}
    end

    test "a host with any private address is refused before any request" do
      Req.Test.stub(Discourse, fn _conn -> flunk("no request may be made") end)
      assert Discourse.fetch("internal.example.com/1") == {:error, :not_public}
      assert Discourse.fetch("nowhere.example.com/1") == {:error, :not_found}
    end

    test "a forum that requires signing in says so" do
      Req.Test.stub(Discourse, fn conn ->
        conn |> Plug.Conn.put_status(403) |> Req.Test.json(%{"error_type" => "not_logged_in"})
      end)

      assert Discourse.fetch("private.example.com/1") == {:error, :login_required}
    end

    test "a site that isn't Discourse, or redirects, is not read as one" do
      Req.Test.stub(Discourse, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("text/html")
        |> Plug.Conn.send_resp(200, "<html>hi</html>")
      end)

      assert Discourse.fetch("blog.example.com/1") == {:error, :not_discourse}

      Req.Test.stub(Discourse, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("location", "http://10.0.0.1/")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert Discourse.fetch("blog.example.com/1") == {:error, :not_discourse}
    end

    test "requests go to the checked address, naming the forum in the Host header" do
      test_pid = self()

      Req.Test.stub(Discourse, fn conn ->
        send(test_pid, {:host_header, Plug.Conn.get_req_header(conn, "host")})
        Req.Test.json(conn, Map.put(@topic, "post_stream", %{"posts" => [], "stream" => []}))
      end)

      assert {:ok, _} = Discourse.summary("forum.example.com/685")
      assert_received {:host_header, ["forum.example.com"]}
    end
  end
end
