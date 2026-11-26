defmodule ThreadMap.Models.JevTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Models.{Context, Jev}

  @context %Context{
    comment_id: "c2",
    own_text: "Our juniors ramped faster remotely.",
    parent_text: "Remote work hurts mentoring.",
    title: "Remote work and juniors",
    quotes: [%{text: "Remote work hurts mentoring.", source: :parent}]
  }

  defp stub(answers, inspect_body \\ fn _ -> :ok end) do
    Req.Test.stub(Jev, fn conn ->
      {:ok, raw, conn} = Plug.Conn.read_body(conn)
      body = JSON.decode!(raw)
      inspect_body.({conn, body})

      Req.Test.json(conn, %{
        "model" => "jev-1.14.0",
        "answers" => answers.(body),
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1}
      })
    end)
  end

  test "classify_relation sends one Choice over the reply state and returns probabilities" do
    test_pid = self()

    stub(
      fn _ ->
        %{
          "relation" => %{
            "type" => "choice",
            "choice" => "rebuts",
            "confidence" => 0.8,
            "probabilities" => %{
              "rebuts" => 0.8,
              "supports" => 0.05,
              "extends" => 0.1,
              "asks" => 0.05
            }
          }
        }
      end,
      fn {conn, body} -> send(test_pid, {:request, conn, body}) end
    )

    assert {:ok, %{rebuts: 0.8, supports: 0.05, extends: 0.1, asks: 0.05}} =
             Jev.classify_relation(@context)

    assert_received {:request, conn, body}
    assert conn.request_path == "/v1/systemone"
    assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer test-key"]
    assert body["model"] == "jev-1.14.0"
    assert body["state"]["reply"]["own_words"] == "Our juniors ramped faster remotely."
    assert body["state"]["reply"]["quoted_text"] == ["Remote work hurts mentoring."]
    assert body["questions"]["relation"]["type"] == "choice"
    # comment text is state, never part of a question
    refute JSON.encode!(body["questions"]) =~ "juniors ramped"
  end

  test "same_idea_many bundles one Noul per claim into a single request" do
    test_pid = self()

    stub(
      fn body ->
        Map.new(body["questions"], fn {key, _} ->
          {key, %{"type" => "noul", "noul" => if(key == "claim_1", do: 0.9, else: 0.2)}}
        end)
      end,
      fn {_conn, body} -> send(test_pid, {:questions, map_size(body["questions"])}) end
    )

    assert {:ok, [0.2, 0.9, 0.2]} = Jev.same_idea_many(@context, ["a", "b", "c"])
    assert_received {:questions, 3}
    refute_received {:questions, _}
  end

  test "same_claim puts both claims in state" do
    stub(fn body ->
      assert body["state"] == %{"claim_a" => "x", "claim_b" => "y"}
      %{"same" => %{"type" => "noul", "noul" => 0.7}}
    end)

    assert {:ok, 0.7} = Jev.same_claim("x", "y")
  end

  test "empty fields are left out of the state" do
    state =
      Jev.reply_state(%Context{own_text: "Words.", parent_text: nil, title: "T", quotes: []})

    assert state == %{"post_title" => "T", "reply" => %{"own_words" => "Words."}}
  end

  test "an out-of-range score is invalid output" do
    stub(fn _ -> %{"same" => %{"type" => "noul", "noul" => 1.5}} end)
    assert {:error, :invalid_output} = Jev.same_claim("x", "y")
  end

  test "a missing answer is invalid output" do
    stub(fn _ -> %{} end)
    assert {:error, :invalid_output} = Jev.same_idea(@context, "claim")
  end

  test "an HTTP error is an error, never an answer" do
    Req.Test.stub(Jev, fn conn ->
      conn |> Plug.Conn.put_status(422) |> Req.Test.json(%{"detail" => []})
    end)

    assert {:error, {:http_status, 422, _}} = Jev.same_claim("x", "y")
  end
end
