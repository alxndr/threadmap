defmodule ThreadMap.Sources.LobstersTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sources
  alias ThreadMap.Sources.Lobsters

  @story %{
    "short_id" => "abc123",
    "short_id_url" => "https://lobste.rs/s/abc123",
    "title" => "Taking email back",
    "url" => "https://example.com/email",
    "comment_count" => 4,
    "comments" => [
      %{
        "short_id" => "c1",
        "parent_comment" => nil,
        "depth" => 0,
        "commenting_user" => "alice",
        "created_at" => "2026-11-26T17:35:37.331-06:00",
        "is_deleted" => false,
        "is_moderated" => false,
        "short_id_url" => "https://lobste.rs/c/c1",
        "comment_plain" =>
          "Self-hosting mail is **hard** now.\r\n\r\nSee [the RFC](https://example.com/rfc) and `postfix`."
      },
      %{
        "short_id" => "c2",
        "parent_comment" => "c1",
        "depth" => 1,
        "commenting_user" => "bob",
        "created_at" => "2026-11-26T18:00:00.000-06:00",
        "is_deleted" => false,
        "is_moderated" => false,
        "short_id_url" => "https://lobste.rs/c/c2",
        "comment_plain" => "> Self-hosting mail is hard now.\r\n\r\nNot with a relay."
      },
      %{
        "short_id" => "c3",
        "parent_comment" => nil,
        "depth" => 0,
        "commenting_user" => "carol",
        "created_at" => "2026-11-26T19:00:00.000-06:00",
        "is_deleted" => true,
        "is_moderated" => false,
        "short_id_url" => "https://lobste.rs/c/c3",
        "comment_plain" => "Comment removed by author"
      },
      %{
        "short_id" => "c4",
        "parent_comment" => "c3",
        "depth" => 1,
        "commenting_user" => "dave",
        "created_at" => "2026-11-26T20:00:00.000-06:00",
        "is_deleted" => false,
        "is_moderated" => false,
        "short_id_url" => "https://lobste.rs/c/c4",
        "comment_plain" => "*Replying to a deleted comment.*"
      }
    ]
  }

  describe "parse_url via ThreadMap.Sources" do
    test "accepts story links, with or without the title slug" do
      for url <- [
            "https://lobste.rs/s/abc123",
            "lobste.rs/s/abc123/taking_email_back",
            "https://lobste.rs/s/abc123/taking_email_back/"
          ] do
        assert Sources.parse_url(url) == {:ok, Lobsters, "abc123"}
      end
    end

    test "rejects other Lobsters pages" do
      assert {:error, _} = Sources.parse_url("https://lobste.rs/t/email")
      assert {:error, _} = Sources.parse_url("https://lobste.rs/")
    end
  end

  describe "normalize/1" do
    setup do: %{thread: Lobsters.normalize(@story)}

    test "keeps the site's threading and order", %{thread: thread} do
      assert thread.platform == :lobsters
      assert thread.children == %{:root => ["c1", "c3"], "c1" => ["c2"], "c3" => ["c4"]}
      assert thread.comments["c2"].parent_id == "c1"
      assert thread.comments["c1"].depth == 1
      assert thread.comments["c2"].depth == 2
      assert thread.total_count == 4
    end

    test "turns Markdown into plain paragraphs and keeps quote lines", %{thread: thread} do
      assert thread.comments["c1"].text ==
               "Self-hosting mail is hard now.\n\nSee the RFC and postfix."

      assert thread.comments["c2"].text == "> Self-hosting mail is hard now.\n\nNot with a relay."
      assert [%{italic: true}] = thread.comments["c4"].paragraphs
    end

    test "deleted comments are placeholders with no text or author", %{thread: thread} do
      assert %{status: :deleted, text: "", author: nil} = thread.comments["c3"]
    end

    test "times and links come from the site", %{thread: thread} do
      assert thread.comments["c1"].created_at == ~U[2026-11-26 23:35:37Z]
      assert thread.comments["c1"].permalink == "https://lobste.rs/c/c1"
    end
  end

  describe "against a stubbed API" do
    test "summary and fetch read the story JSON" do
      Req.Test.stub(Lobsters, fn conn ->
        assert conn.request_path == "/s/abc123.json"
        Req.Test.json(conn, @story)
      end)

      assert {:ok, %{title: "Taking email back", total_count: 4}} = Lobsters.summary("abc123")
      assert {:ok, %{comments: comments}} = Lobsters.fetch("abc123")
      assert map_size(comments) == 4
    end

    test "a missing story is :not_found" do
      Req.Test.stub(Lobsters, fn conn ->
        conn
        |> Plug.Conn.put_resp_content_type("text/plain")
        |> Plug.Conn.send_resp(404, "not found")
      end)

      assert Lobsters.fetch("zzz999") == {:error, :not_found}
    end
  end
end
