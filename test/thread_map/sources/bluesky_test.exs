defmodule ThreadMap.Sources.BlueskyTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sources
  alias ThreadMap.Sources.Bluesky

  @did "did:plc:root"

  defp node(key, text, replies, attrs \\ %{}) do
    %{
      "$type" => "app.bsky.feed.defs#threadViewPost",
      "post" =>
        Map.merge(
          %{
            "uri" => "at://did:plc:#{key}/app.bsky.feed.post/#{key}",
            "author" => %{"handle" => "#{key}.bsky.social"},
            "record" => %{"text" => text, "createdAt" => "2026-11-26T12:00:00.000Z"},
            "replyCount" => length(replies)
          },
          attrs
        ),
      "replies" => replies
    }
  end

  defp uri(key), do: "at://did:plc:#{key}/app.bsky.feed.post/#{key}"

  defp tree do
    node("root", "Big announcement today.", [
      node("a", "Love it.\n\nCan't wait.", [node("b", "Same here.", [])]),
      %{
        "$type" => "app.bsky.feed.defs#notFoundPost",
        "uri" => "at://gone",
        "notFound" => true
      },
      node("c", "Spam.", [], %{"labels" => [%{"val" => "!hide"}]})
    ])
  end

  describe "parse_url via ThreadMap.Sources" do
    test "accepts post links by handle or DID" do
      assert Sources.parse_url("https://bsky.app/profile/bsky.app/post/3n2opitxdyc2j") ==
               {:ok, Bluesky, "bsky.app/3n2opitxdyc2j"}

      assert Sources.parse_url("bsky.app/profile/did:plc:z72i7hdynmk6r22z27h6tvur/post/3n2op") ==
               {:ok, Bluesky, "did:plc:z72i7hdynmk6r22z27h6tvur/3n2op"}
    end

    test "rejects profiles and other pages" do
      assert {:error, _} = Sources.parse_url("https://bsky.app/profile/bsky.app")
      assert {:error, _} = Sources.parse_url("https://bsky.app/profile/not a handle/post/abc")
    end
  end

  describe "normalize/2" do
    setup do: %{thread: Bluesky.normalize("root.bsky.social/root", tree())}

    test "the linked post is the subject; its replies at any depth are comments", %{
      thread: thread
    } do
      assert thread.platform == :bluesky
      assert thread.title == "@root.bsky.social: Big announcement today."
      assert thread.children[:root] == [uri("a"), uri("c")]
      assert thread.children[uri("a")] == [uri("b")]
      assert thread.comments[uri("b")].depth == 2
    end

    test "text splits into paragraphs and links point at each post", %{thread: thread} do
      assert thread.comments[uri("a")].text == "Love it.\n\nCan't wait."

      assert thread.comments[uri("a")].permalink ==
               "https://bsky.app/profile/a.bsky.social/post/a"
    end

    test "missing posts are skipped and hidden ones are dead", %{thread: thread} do
      refute Map.has_key?(thread.comments, "at://gone")
      assert %{status: :dead, text: "", author: nil} = thread.comments[uri("c")]
      assert thread.total_count == 2
    end
  end

  describe "against a stubbed API" do
    test "resolves the handle, fetches the thread and refills branches the API cut off" do
      cut = node("a", "Deep reply.", [])
      cut = put_in(cut, ["post", "replyCount"], 1)
      root = node("root", "Hello.", [cut])
      test_pid = self()

      Req.Test.stub(Bluesky, fn conn ->
        conn = Plug.Conn.fetch_query_params(conn)
        send(test_pid, {:path, conn.request_path, conn.query_params})

        case conn.request_path do
          "/xrpc/com.atproto.identity.resolveHandle" ->
            Req.Test.json(conn, %{"did" => @did})

          "/xrpc/app.bsky.feed.getPostThread" ->
            if conn.query_params["uri"] == uri("a"),
              do:
                Req.Test.json(conn, %{
                  "thread" => node("a", "Deep reply.", [node("d", "Deeper.", [])])
                }),
              else: Req.Test.json(conn, %{"thread" => root})
        end
      end)

      assert {:ok, thread} = Bluesky.fetch("root.bsky.social/abc")

      assert_received {:path, "/xrpc/com.atproto.identity.resolveHandle",
                       %{"handle" => "root.bsky.social"}}

      assert_received {:path, "/xrpc/app.bsky.feed.getPostThread",
                       %{"uri" => "at://did:plc:root/app.bsky.feed.post/abc"}}

      assert thread.comments[uri("d")].parent_id == uri("a")
    end

    test "an unknown handle is :not_found" do
      Req.Test.stub(Bluesky, fn conn ->
        conn |> Plug.Conn.put_status(400) |> Req.Test.json(%{"error" => "InvalidRequest"})
      end)

      assert Bluesky.fetch("nobody.example.com/abc") == {:error, :not_found}
    end
  end
end
