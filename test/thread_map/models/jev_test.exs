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

  test "classify_relation of a comeback adds the earlier comment and the comeback question" do
    test_pid = self()

    relation = %{
      "type" => "choice",
      "probabilities" => %{"rebuts" => 0.9, "supports" => 0.0, "extends" => 0.1, "asks" => 0.0}
    }

    stub(fn _ -> %{"relation" => relation} end, fn {_conn, body} ->
      send(test_pid, {:body, body})
    end)

    comeback = %{@context | earlier_own_text: "Juniors stall without seniors nearby."}
    assert {:ok, %{rebuts: 0.9}} = Jev.classify_relation(comeback)

    assert_received {:body, body}

    assert body["state"]["reply_authors_earlier_comment"] ==
             "Juniors stall without seniors nearby."

    assert body["state"]["facts"] != []
    assert body["questions"]["relation"] == ThreadMap.Models.Questions.comeback_relation()
    refute JSON.encode!(body["questions"]) =~ "Juniors stall"

    # any other reply is asked exactly as before, without the extra state
    assert {:ok, _} = Jev.classify_relation(@context)
    assert_received {:body, body}
    refute Map.has_key?(body["state"], "reply_authors_earlier_comment")
    assert body["questions"]["relation"] == ThreadMap.Models.Questions.relation()
  end

  test "classify_and_score asks the relation and every claim in one request" do
    test_pid = self()

    stub(
      fn body ->
        Map.new(body["questions"], fn
          {"relation", _} ->
            {"relation",
             %{
               "type" => "choice",
               "probabilities" => %{
                 "rebuts" => 0.7,
                 "supports" => 0.1,
                 "extends" => 0.1,
                 "asks" => 0.1
               }
             }}

          {key, _} ->
            {key, %{"type" => "noul", "noul" => if(key == "claim_1", do: 0.9, else: 0.1)}}
        end)
      end,
      fn {_conn, body} -> send(test_pid, {:body, body}) end
    )

    assert {:ok, {%{rebuts: 0.7}, [0.1, 0.9]}} = Jev.classify_and_score(@context, ["a", "b"])
    assert_received {:body, body}
    assert Map.keys(body["questions"]) |> Enum.sort() == ["claim_0", "claim_1", "relation"]
    assert body["state"] == Jev.reply_state(@context)
    refute_received {:body, _}
  end

  test "classify_and_score of a comeback keeps the earlier comment out of the same-idea request" do
    test_pid = self()

    stub(
      fn body ->
        if body["questions"]["relation"],
          do: %{"relation" => %{"type" => "choice", "probabilities" => %{"rebuts" => 1.0}}},
          else: %{"claim_0" => %{"type" => "noul", "noul" => 0.8}}
      end,
      fn {_conn, body} -> send(test_pid, {:body, body}) end
    )

    comeback = %{@context | earlier_own_text: "Earlier."}
    assert {:ok, {%{rebuts: 1.0}, [0.8]}} = Jev.classify_and_score(comeback, ["a"])
    assert_received {:body, %{"questions" => %{"relation" => _}}}
    assert_received {:body, %{"questions" => %{"claim_0" => _}, "state" => state}}
    refute Map.has_key?(state, "reply_authors_earlier_comment")
  end

  test "every answered request adds its input tokens to the daily budget" do
    stub(fn _ ->
      %{"relation" => %{"type" => "choice", "probabilities" => %{"rebuts" => 1.0}}}
    end)

    # The stub reports 1 input token; other tests may record too, so compare
    # before and after within this process's own call.
    before = ThreadMap.Budget.status().used
    assert {:ok, _} = Jev.classify_relation(@context)
    assert ThreadMap.Budget.status().used >= before + 1
  end

  test "same_idea never sees the earlier comment" do
    test_pid = self()

    stub(fn _ -> %{"claim_0" => %{"type" => "noul", "noul" => 0.5}} end, fn {_conn, body} ->
      send(test_pid, {:body, body})
    end)

    assert {:ok, 0.5} = Jev.same_idea(%{@context | earlier_own_text: "Earlier."}, "a claim")
    assert_received {:body, body}
    refute Map.has_key?(body["state"], "reply_authors_earlier_comment")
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

  describe "verbatim selection (ADR 0007)" do
    test "propose returns the chosen sentence verbatim, with sentences in state" do
      test_pid = self()

      stub(fn body ->
        send(test_pid, {:body, body})

        %{
          "makes_claim" => %{"type" => "noul", "noul" => 0.95},
          "main_claim" => %{
            "type" => "choice",
            "choice" => "s1",
            "confidence" => 0.9,
            "probabilities" => %{"s0" => 0.1, "s1" => 0.9}
          }
        }
      end)

      context = %Context{
        own_text:
          "I've managed remote teams for years. Juniors stall without someone nearby to ask.",
        title: "T"
      }

      assert {:ok, ["Juniors stall without someone nearby to ask."]} = Jev.propose(context)

      assert_received {:body, body}
      assert body["state"]["sentences"]["s1"] == "Juniors stall without someone nearby to ask."
      # sentence text never appears in the questions themselves
      refute JSON.encode!(body["questions"]) =~ "Juniors stall"
    end

    test "a comment judged to make no claim is :no_substance" do
      stub(fn _ -> %{"makes_claim" => %{"type" => "noul", "noul" => 0.05}} end)
      assert {:ok, :no_substance} = Jev.propose(%Context{own_text: "Exactly.", title: "T"})
    end

    test "an unsettled answer still proposes the comment's claim" do
      stub(fn _ -> %{"makes_claim" => %{"type" => "noul", "noul" => 0.5}} end)

      assert {:ok, ["Office rent is a rounding error next to salaries."]} =
               Jev.propose(%Context{
                 own_text: "Office rent is a rounding error next to salaries.",
                 title: "T"
               })
    end

    test "a choice outside the offered sentences is invalid output" do
      stub(fn _ ->
        %{
          "makes_claim" => %{"type" => "noul", "noul" => 0.9},
          "main_claim" => %{
            "type" => "choice",
            "choice" => "s9",
            "confidence" => 1.0,
            "probabilities" => %{}
          }
        }
      end)

      assert {:error, :invalid_output} =
               Jev.propose(%Context{
                 own_text: "First sentence has five words. Second sentence also has words.",
                 title: "T"
               })
    end

    test "label chooses one member sentence" do
      stub(fn body ->
        assert Map.has_key?(body["state"], "comments")

        %{
          "label" => %{
            "type" => "choice",
            "choice" => "s1",
            "confidence" => 0.5,
            "probabilities" => %{"s0" => 0.3, "s1" => 0.7}
          }
        }
      end)

      assert {:ok, "Startups can't afford downtown leases anymore."} =
               Jev.label([
                 "Office rent is a huge expense for us.",
                 "Startups can't afford downtown leases anymore."
               ])
    end

    test "rank_key_points scores each sentence in order from one request" do
      stub(fn body ->
        assert map_size(body["questions"]) == 3

        %{
          "s0" => %{"type" => "noul", "noul" => 0.9},
          "s1" => %{"type" => "noul", "noul" => 0.1},
          "s2" => %{"type" => "noul", "noul" => 0.6}
        }
      end)

      assert {:ok, [0.9, 0.1, 0.6]} = Jev.rank_key_points("idea", ["a", "b", "c"])
    end
  end
end
