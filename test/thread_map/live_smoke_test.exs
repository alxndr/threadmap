defmodule ThreadMap.LiveSmokeTest do
  @moduledoc """
  One real call per external service. Excluded by default; run with

      TYPESAFE_API_KEY=... mix test --only live

  These send the sample text below to the real services and spend a little
  API credit. The local LLM and embedding servers must be running.
  """
  use ExUnit.Case, async: false

  @moduletag :live

  alias ThreadMap.Models.{Context, Jev, OpenAICompatible}
  alias ThreadMap.Sources.HackerNews

  setup_all do
    Application.put_env(:thread_map, Jev, api_key: System.fetch_env!("TYPESAFE_API_KEY"))

    Application.put_env(:thread_map, OpenAICompatible,
      llm_base_url: System.get_env("LLM_BASE_URL", "http://localhost:8080"),
      llm_model: System.get_env("LLM_MODEL", "local"),
      embedding_base_url: System.get_env("EMBEDDING_BASE_URL", "http://localhost:8081"),
      embedding_model: System.get_env("EMBEDDING_MODEL", "local")
    )
  end

  @context %Context{
    own_text: "No. Our juniors ramped up faster remotely because everything was written down.",
    parent_text: "Remote work hurts mentoring of junior engineers.",
    title: "Remote work and junior engineers"
  }

  test "Hacker News: fetches a small thread" do
    assert {:ok, %{title: "My YC app: Dropbox - Throw away your USB drive"}} =
             HackerNews.summary("8863")
  end

  test "Jev: classifies a rebuttal and scores a claim" do
    assert {:ok, probabilities} = Jev.classify_relation(@context)
    assert Enum.max_by(probabilities, &elem(&1, 1)) |> elem(0) == :rebuts

    assert {:ok, [same, opposite]} =
             Jev.same_idea_many(@context, [
               "Remote juniors can ramp up quickly",
               "Remote work hurts mentoring"
             ])

    assert same > opposite
  end

  test "local LLM: proposes a claim" do
    assert {:ok, [_ | _]} = OpenAICompatible.propose(@context)
  end

  test "embedder: embeds texts" do
    assert {:ok, [first, second]} = OpenAICompatible.embed(["remote work", "office work"])
    assert length(first) == length(second)
  end
end
