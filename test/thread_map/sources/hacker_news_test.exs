defmodule ThreadMap.Sources.HackerNewsTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sources.HackerNews
  alias ThreadMap.Types.Thread

  # Hand-written items in the shape the HN Firebase API returns them.
  # See ADR 0004 for why Firebase, not Algolia, is the source.
  @story %{
    "id" => 100,
    "type" => "story",
    "by" => "op",
    "title" => "Remote work and juniors",
    "url" => "https://example.com/article",
    "descendants" => 4,
    "score" => nil,
    "time" => 1_700_000_000,
    "kids" => [102, 101, 105]
  }

  @items %{
    101 => %{
      "id" => 101,
      "type" => "comment",
      "by" => "alice",
      "parent" => 100,
      "time" => 1_700_000_100,
      "text" => "Remote work hurts mentoring.<p>Juniors &gt; seniors &amp; &#x27;docs&#x27;.",
      "kids" => [103]
    },
    102 => %{
      "id" => 102,
      "type" => "comment",
      "by" => "bob",
      "parent" => 100,
      "time" => 1_700_000_200,
      "text" =>
        "<i>whole italic paragraph</i><p>See <a href=\"https:&#x2F;&#x2F;example.com&#x2F;long&#x2F;path\" rel=\"nofollow\">https:&#x2F;&#x2F;example.com&#x2F;lo...</a> and <i>this</i> word."
    },
    103 => %{
      "id" => 103,
      "type" => "comment",
      "deleted" => true,
      "parent" => 101,
      "time" => 1_700_000_300,
      "kids" => [104]
    },
    104 => %{
      "id" => 104,
      "type" => "comment",
      "by" => "carol",
      "parent" => 103,
      "time" => 1_700_000_400,
      "text" => "Replying to a deleted comment."
    },
    105 => %{
      "id" => 105,
      "type" => "comment",
      "by" => "dave",
      "dead" => true,
      "parent" => 100,
      "time" => 1_700_000_500,
      "text" => "[flagged spam]"
    }
  }

  setup do
    %{thread: HackerNews.normalize(@story, @items)}
  end

  test "converts the tree into comment and children maps, with depth 1 for top level", %{
    thread: thread
  } do
    assert %Thread{platform: :hacker_news, id: "100", title: "Remote work and juniors"} = thread
    assert thread.children[:root] == ["102", "101", "105"]
    assert thread.children["101"] == ["103"]
    assert thread.children["103"] == ["104"]
    assert thread.comments["101"].depth == 1
    assert thread.comments["103"].depth == 2
    assert thread.comments["104"].depth == 3
    assert thread.comments["104"].parent_id == "103"
    assert thread.comments["101"].parent_id == nil
  end

  test "orders children in HN's ranked kids order, not by time", %{thread: thread} do
    # 102 was posted after 101 but HN ranks it first
    assert thread.children[:root] == ["102", "101", "105"]
  end

  test "converts HTML to plain text with paragraph breaks and decoded entities", %{thread: thread} do
    assert thread.comments["101"].text ==
             "Remote work hurts mentoring.\n\nJuniors > seniors & 'docs'."
  end

  test "links keep their full URL, not HN's truncated link text", %{thread: thread} do
    assert thread.comments["102"].text =~ "See https://example.com/long/path and this word."
  end

  test "records entirely italic paragraphs for quote detection", %{thread: thread} do
    assert thread.comments["102"].paragraphs == [
             %{text: "whole italic paragraph", italic: true},
             %{text: "See https://example.com/long/path and this word.", italic: false}
           ]
  end

  test "sets the permalink", %{thread: thread} do
    assert thread.comments["104"].permalink == "https://news.ycombinator.com/item?id=104"
  end

  test "marks deleted and dead comments", %{thread: thread} do
    assert thread.comments["103"].status == :deleted
    assert thread.comments["103"].author == nil
    assert thread.comments["105"].status == :dead
  end

  test "dead comments never carry their text into the pipeline", %{thread: thread} do
    assert thread.comments["105"].text == ""
  end

  test "total_count is the story's live descendant count", %{thread: thread} do
    assert thread.total_count == 4
  end

  test "never fails on a missing score or a missing kids list" do
    story = Map.drop(@story, ["score", "kids", "descendants"])
    thread = HackerNews.normalize(story, %{})
    assert thread.comments == %{}
    assert thread.children == %{}
    assert thread.total_count == 0
  end

  test "created_at comes from the item's unix time", %{thread: thread} do
    assert thread.comments["101"].created_at == DateTime.from_unix!(1_700_000_100)
  end

  describe "parse_url via ThreadMap.Sources" do
    test "accepts HN item URLs" do
      assert ThreadMap.Sources.parse_url("https://news.ycombinator.com/item?id=8863") ==
               {:ok, HackerNews, "8863"}

      assert ThreadMap.Sources.parse_url("news.ycombinator.com/item?id=8863&p=2") ==
               {:ok, HackerNews, "8863"}
    end

    test "rejects other URLs with a reason naming the supported sites" do
      assert {:error, reason} = ThreadMap.Sources.parse_url("https://example.com/item?id=8863")
      assert reason =~ "Hacker News"
      assert {:error, _} = ThreadMap.Sources.parse_url("https://news.ycombinator.com/news")
    end
  end

  describe "fetch/2 against a stubbed Firebase API" do
    test "crawls the story and every descendant" do
      items = Map.put(@items, 100, @story)

      Req.Test.stub(HackerNews, fn conn ->
        [_, id] = Regex.run(~r{/v0/item/(\d+)\.json}, conn.request_path)
        Req.Test.json(conn, Map.fetch!(items, String.to_integer(id)))
      end)

      assert {:ok, thread} =
               HackerNews.fetch("100", req_options: [plug: {Req.Test, HackerNews}, retry: false])

      assert map_size(thread.comments) == 5
      assert thread.children[:root] == ["102", "101", "105"]
    end

    test "a story that does not exist is an error" do
      Req.Test.stub(HackerNews, fn conn -> Req.Test.json(conn, nil) end)

      assert {:error, :not_found} =
               HackerNews.fetch("999", req_options: [plug: {Req.Test, HackerNews}, retry: false])
    end

    test "summary/2 returns title and live comment count from one request" do
      Req.Test.stub(HackerNews, fn conn -> Req.Test.json(conn, @story) end)

      assert {:ok, %{title: "Remote work and juniors", total_count: 4, id: "100"}} =
               HackerNews.summary("100",
                 req_options: [plug: {Req.Test, HackerNews}, retry: false]
               )
    end
  end
end
