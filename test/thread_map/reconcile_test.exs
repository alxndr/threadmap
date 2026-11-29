defmodule ThreadMap.ReconcileTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ThreadMap.Fakes.Scripted
  alias ThreadMap.Reconcile
  alias ThreadMap.Types.{Assignment, Idea}

  @models ThreadMap.Models.config()

  describe "wave/3" do
    test "candidates A~B and B~C merge into one idea even if A and C never matched" do
      Scripted.put(%{
        same_claim: %{{"claim a", "claim b"} => 0.9, {"claim b", "claim c"} => 0.8},
        default_same_claim: 0.0
      })

      candidates = [
        %{comment_id: "c1", claim: "claim a"},
        %{comment_id: "c2", claim: "claim b"},
        %{comment_id: "c3", claim: "claim c"},
        %{comment_id: "c4", claim: "claim d"}
      ]

      assert {:ok, [merged, other], 3} = Reconcile.wave(candidates, @models, next_id: 1, wave: 0)
      assert merged.id == 1
      assert merged.claim == "claim a"
      assert merged.comment_ids == MapSet.new(["c1", "c2", "c3"])
      assert merged.embedding != nil
      assert other.id == 2
      assert other.claim == "claim d"
      assert other.created_in_wave == 0
    end

    test "a merged idea keeps the claim of its earliest comment in ranked order" do
      Scripted.put(%{
        same_claim: %{{"later wording", "earlier wording"} => 0.95},
        default_same_claim: 0.0
      })

      candidates = [
        %{comment_id: "c9", claim: "earlier wording"},
        %{comment_id: "c2", claim: "later wording"}
      ]

      assert {:ok, [idea], 6} = Reconcile.wave(candidates, @models, next_id: 5, wave: 1)
      assert idea.claim == "earlier wording"
    end

    test "the threshold is inclusive at 0.67" do
      Scripted.put(%{
        same_claim: %{{"x", "y"} => 0.67, {"y", "z"} => 0.669},
        default_same_claim: 0.0
      })

      candidates =
        for {claim, i} <- Enum.with_index(["x", "y", "z"]),
            do: %{comment_id: "c#{i}", claim: claim}

      assert {:ok, [first, second], _} = Reconcile.wave(candidates, @models, next_id: 1, wave: 0)
      assert first.comment_ids == MapSet.new(["c0", "c1"])
      assert second.comment_ids == MapSet.new(["c2"])
    end

    test "compares each candidate only with its nearest neighbors" do
      Scripted.put(%{default_same_claim: 0.0})

      candidates =
        for i <- 1..30,
            do: %{comment_id: "c#{i}", claim: "claim number #{i} about topic #{rem(i, 7)}"}

      {:ok, _ideas, _} = Reconcile.wave(candidates, @models, next_id: 1, wave: 0)
      # 1 embedding call plus at most 30 * 8 comparisons, not 30 * 29 / 2 = 435
      assert Scripted.call_count() <= 1 + 30 * 8
    end

    property "every candidate's comment belongs to a new idea" do
      check all claims <- list_of(member_of(["a b", "b c", "c d", "d e", "e f"]), max_length: 12),
                scores <- list_of(float(min: 0.0, max: 1.0), length: 25) do
        pairs =
          for {left, i} <- Enum.with_index(["a b", "b c", "c d", "d e", "e f"]),
              {right, j} <- Enum.with_index(["a b", "b c", "c d", "d e", "e f"]),
              into: %{},
              do: {{left, right}, Enum.at(scores, i * 5 + j)}

        Scripted.put(%{same_claim: pairs})

        candidates =
          for {claim, i} <- Enum.with_index(claims), do: %{comment_id: "c#{i}", claim: claim}

        {:ok, ideas, next_id} = Reconcile.wave(candidates, @models, next_id: 1, wave: 0)
        covered = ideas |> Enum.flat_map(&MapSet.to_list(&1.comment_ids)) |> MapSet.new()

        assert covered == MapSet.new(candidates, & &1.comment_id)
        assert next_id == length(ideas) + 1
      end
    end

    test "an embedding failure fails the wave's reconciliation" do
      Scripted.put(%{})
      models = %{@models | embedder: ThreadMap.Fakes.FailingEmbedder}

      assert {:error, _} =
               Reconcile.wave([%{comment_id: "c1", claim: "x"}], models, next_id: 1, wave: 0)
    end
  end

  describe "cleanup/3" do
    setup do
      ideas = [
        %Idea{
          id: 1,
          claim: "remote hurts mentoring",
          embedding: ThreadMap.Vectors.pack([1.0, 0.0]),
          comment_ids: MapSet.new(["c1", "c2"])
        },
        %Idea{
          id: 2,
          claim: "offices cost too much",
          embedding: ThreadMap.Vectors.pack([0.0, 1.0]),
          comment_ids: MapSet.new(["c3"])
        },
        %Idea{
          id: 3,
          claim: "remote work harms mentoring",
          embedding: ThreadMap.Vectors.pack([0.9, 0.1]),
          comment_ids: MapSet.new(["c4"])
        }
      ]

      assignments = %{
        "c1" => %Assignment{comment_id: "c1", relation: :top_level, idea_ids: [1]},
        "c2" => %Assignment{comment_id: "c2", relation: :supports, idea_ids: [1]},
        "c3" => %Assignment{comment_id: "c3", relation: :top_level, idea_ids: [2]},
        "c4" => %Assignment{comment_id: "c4", relation: :rebuts, idea_ids: [2, 3]}
      }

      texts = %{
        "c1" => "first text",
        "c2" => "second text",
        "c3" => "third text",
        "c4" => "fourth text"
      }

      %{ideas: ideas, assignments: assignments, texts: texts}
    end

    test "merges matching ideas, keeping the lowest ID and uniting comments", context do
      Scripted.put(%{
        same_claim: %{{"remote hurts mentoring", "remote work harms mentoring"} => 0.9},
        default_same_claim: 0.1
      })

      {ideas, assignments} =
        Reconcile.cleanup(context.ideas, context.assignments, @models,
          comment_texts: context.texts
        )

      assert Enum.map(ideas, & &1.id) == [1, 2]
      assert hd(ideas).comment_ids == MapSet.new(["c1", "c2", "c4"])
      assert assignments["c4"].idea_ids == [1, 2]
    end

    test "labels each surviving idea from its member texts", context do
      Scripted.put(%{
        default_same_claim: 0.0,
        labels: %{"first text" => "Remote hurts mentoring"}
      })

      {ideas, _} =
        Reconcile.cleanup(context.ideas, context.assignments, @models,
          comment_texts: context.texts
        )

      assert Enum.find(ideas, &(&1.id == 1)).label == "Remote hurts mentoring"
    end

    test "a failed label leaves the claim as the label and the run continues", context do
      Scripted.put(%{default_same_claim: 0.0, labels: :fail})

      {ideas, _} =
        Reconcile.cleanup(context.ideas, context.assignments, @models,
          comment_texts: context.texts
        )

      assert Enum.all?(ideas, &(&1.label == nil))
      assert Enum.map(ideas, &Idea.display_text/1) == Enum.map(context.ideas, & &1.claim)
    end
  end
end
