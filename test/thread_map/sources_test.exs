defmodule ThreadMap.SourcesTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Sources
  alias ThreadMap.Sources.{Bluesky, Discourse, HackerNews, Lobsters}

  test "each site's canonical thread link reads back to the same thread" do
    for {source, id} <- [
          {HackerNews, "8863"},
          {Lobsters, "afxeri"},
          {Discourse, "forum.kglw.net/1133"},
          {Bluesky, "bsky.app/3n2opitxdyc2j"},
          {Bluesky, "did:plc:z72i7hdynmk6r22z27h6tvur/3n2opitxdyc2j"}
        ] do
      assert Sources.parse_url(source.thread_url(id)) == {:ok, source, id}
    end
  end

  test "platform names are looked up, never turned into atoms" do
    assert Sources.by_platform("lobsters") == {:ok, Lobsters}
    assert Sources.by_platform("not_a_site_#{System.unique_integer()}") == :error
  end
end
