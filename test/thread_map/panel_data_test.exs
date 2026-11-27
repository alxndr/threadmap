defmodule ThreadMap.PanelDataTest do
  use ExUnit.Case, async: true

  alias ThreadMap.{Factory, PanelData, Pipeline, Tree}
  alias ThreadMap.Fakes.Scripted

  @models ThreadMap.Models.config()

  setup do
    Scripted.put(%{
      relations: %{"c2" => :rebuts},
      proposals: %{
        "c1" => ["Remote work hurts mentoring."],
        "c2" => ["Juniors ramp up faster remotely."],
        "c3" => ["Offices cost too much."]
      },
      default_same_idea: 0.0,
      default_same_claim: 0.0
    })

    thread =
      Factory.tree("""
      c1 alice: Remote work hurts mentoring. Juniors cannot overhear seniors at all.
        c2 bob: > Remote work hurts mentoring.
                Juniors ramp up faster remotely. Everything gets written down for them.
      c3 carol: Offices cost too much.
      """)
      |> Tree.prune()

    graph = Pipeline.analyze(thread, models: @models)
    %{thread: Pipeline.mark_quotes(thread), graph: graph}
  end

  test "holds every member comment once, with author, time, link and own words", %{
    thread: thread,
    graph: graph
  } do
    data = PanelData.build(thread, graph, @models)

    assert map_size(data["comments"]) == 3

    assert %{
             "author" => "bob",
             "permalink" => "https://news.ycombinator.com/item?id=c2",
             "createdAt" => created_at,
             "text" => "Juniors ramp up faster remotely. Everything gets written down for them."
           } = data["comments"]["c2"]

    assert is_binary(created_at)
    # quotes are never shown as the quoter's own words
    refute data["comments"]["c2"]["text"] =~ "Remote work hurts mentoring"
  end

  test "lists each idea's members and verbatim key points", %{thread: thread, graph: graph} do
    data = PanelData.build(thread, graph, @models)
    mentoring = Enum.find(graph.ideas, &(&1.claim == "Remote work hurts mentoring."))

    assert %{"memberIds" => ["c1"], "keyPoints" => key_points} =
             data["ideas"][to_string(mentoring.id)]

    assert key_points != []

    for point <- key_points do
      assert String.contains?(data["comments"][point["commentId"]]["text"], point["text"])
    end
  end

  test "carries the reply pairs behind each edge", %{thread: thread, graph: graph} do
    data = PanelData.build(thread, graph, @models)
    [edge] = graph.edges
    assert data["replyPairs"]["#{edge.from}->#{edge.to}"] == [["c2", "c1"]]
  end

  test "is plain JSON", %{thread: thread, graph: graph} do
    data = PanelData.build(thread, graph, @models)
    assert data == data |> JSON.encode!() |> JSON.decode!()
  end

  @tag capture_log: true
  test "an idea whose key points cannot be chosen still lists its members", %{
    thread: thread,
    graph: graph
  } do
    models = %{@models | embedder: ThreadMap.Fakes.FailingEmbedder}
    data = PanelData.build(thread, graph, models)

    assert Enum.all?(data["ideas"], fn {_id, idea} ->
             idea["keyPoints"] == [] and idea["memberIds"] != []
           end)
  end
end
