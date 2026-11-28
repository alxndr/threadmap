defmodule ThreadMap.Fakes.Scripted do
  @moduledoc """
  Answers every model behaviour from a lookup table, so a whole thread runs
  deterministically. A missing entry raises, which catches calls a test did not
  expect, unless the script gives a default for that kind of call.

      Scripted.put(%{
        relations: %{"c3" => :rebuts},                         # or a probability map
        same_idea: %{{"c7", "Remote work hurts mentoring."} => 0.91},
        default_same_idea: 0.0,
        same_claim: %{{"claim a", "claim b"} => 0.8},           # order does not matter
        default_same_claim: 0.0,
        default_relation: :rebuts,
        default_proposal: :first_sentence,
        proposals: %{"c7" => ["Remote work hurts mentoring."], "c9" => :no_substance},
        failures: %{"c5" => :always, "c6" => 1},                # fail every call, or the first n
        labels: %{"first member text" => "A label"}             # or :fail
      })

  Embeddings default to a deterministic bag-of-words hash of the text, so texts
  that share words land near each other; `embeddings: %{text => vector}` overrides.
  The script belongs to the test process and is found from any task it starts.
  """

  @behaviour ThreadMap.Models.Embedder
  @behaviour ThreadMap.Models.Matcher
  @behaviour ThreadMap.Models.Proposer
  @behaviour ThreadMap.Models.Summarizer

  @table :thread_map_scripts
  @dimensions 64

  def put(script) do
    script = script |> Map.put(:owner, self()) |> Map.put_new(:counter, :counters.new(1, []))
    :ets.insert(@table, {self(), script})
    :ok
  end

  @doc "Lets another process (a LiveView under test, say) and its tasks use this test's script."
  def allow(pid) do
    [{_, script}] = :ets.lookup(@table, self())
    :ets.insert(@table, {pid, script})
    :ok
  end

  def script do
    callers = [self() | Process.get(:"$callers", [])]

    Enum.find_value(callers, fn pid ->
      case :ets.lookup(@table, pid) do
        [{^pid, script}] -> script
        [] -> nil
      end
    end) || raise "no Scripted fake script for this test process; call Scripted.put/1"
  end

  @doc "How many model calls the fakes have answered for this test."
  def call_count, do: :counters.get(script().counter, 1)

  defp count(script), do: :counters.add(script.counter, 1, 1)

  @impl ThreadMap.Models.Embedder
  def embed(texts) do
    script = script()
    count(script)
    overrides = Map.get(script, :embeddings, %{})
    {:ok, Enum.map(texts, &Map.get_lazy(overrides, &1, fn -> hash_embedding(&1) end))}
  end

  @impl ThreadMap.Models.Matcher
  def classify_relation(context) do
    script = script()
    count(script)

    with :ok <- maybe_fail(script, context.comment_id, :classify) do
      case Map.fetch(Map.get(script, :relations, %{}), context.comment_id) do
        {:ok, label} when is_atom(label) ->
          {:ok, Map.put(%{rebuts: 0.0, supports: 0.0, extends: 0.0, asks: 0.0}, label, 1.0)}

        {:ok, probabilities} when is_map(probabilities) ->
          {:ok, probabilities}

        :error ->
          case Map.fetch(script, :default_relation) do
            {:ok, label} ->
              {:ok, Map.put(%{rebuts: 0.0, supports: 0.0, extends: 0.0, asks: 0.0}, label, 1.0)}

            :error ->
              raise "Scripted: no relation for comment #{context.comment_id}"
          end
      end
    end
  end

  @impl ThreadMap.Models.Matcher
  def same_idea(context, claim) do
    script = script()
    count(script)

    with :ok <- maybe_fail(script, context.comment_id, {:same_idea, claim}) do
      case Map.fetch(Map.get(script, :same_idea, %{}), {context.comment_id, claim}) do
        {:ok, score} ->
          {:ok, score}

        :error ->
          default!(
            script,
            :default_same_idea,
            "same_idea for #{context.comment_id} vs #{inspect(claim)}"
          )
      end
    end
  end

  @doc """
  The relation and every claim's same-idea score in one call, as Jev answers
  them in one request; answered from the same script entries as
  `classify_relation/1` and `same_idea/2`.
  """
  def classify_and_score(context, claims) do
    with {:ok, probabilities} <- classify_relation(context) do
      Enum.reduce_while(claims, {:ok, []}, fn claim, {:ok, scores} ->
        case same_idea(context, claim) do
          {:ok, score} -> {:cont, {:ok, [score | scores]}}
          error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, scores} -> {:ok, {probabilities, Enum.reverse(scores)}}
        error -> error
      end
    end
  end

  @impl ThreadMap.Models.Matcher
  def same_claim(left, right) do
    script = script()
    count(script)
    pairs = Map.get(script, :same_claim, %{})

    case Map.get(pairs, {left, right}) || Map.get(pairs, {right, left}) do
      nil ->
        default!(
          script,
          :default_same_claim,
          "same_claim for #{inspect(left)} vs #{inspect(right)}"
        )

      score ->
        {:ok, score}
    end
  end

  @impl ThreadMap.Models.Proposer
  def propose(context) do
    script = script()
    count(script)

    with :ok <- maybe_fail(script, context.comment_id, :propose) do
      case Map.fetch(Map.get(script, :proposals, %{}), context.comment_id) do
        {:ok, :no_substance} ->
          {:ok, :no_substance}

        {:ok, claims} when is_list(claims) ->
          {:ok, claims}

        :error ->
          case Map.get(script, :default_proposal) do
            # the comment's first sentence stands in for its claim
            :first_sentence -> {:ok, [context.own_text |> String.split(~r/(?<=[.!?])\s/) |> hd()]}
            nil -> raise "Scripted: no proposal for comment #{context.comment_id}"
          end
      end
    end
  end

  @impl ThreadMap.Models.Summarizer
  def label(member_texts) do
    script = script()
    count(script)

    case Map.get(script, :labels) do
      :fail ->
        {:error, :scripted_failure}

      labels when is_map(labels) ->
        {:ok,
         Enum.find_value(member_texts, &Map.get(labels, &1)) || "Label: " <> hd(member_texts)}

      nil ->
        {:ok, "Label: " <> hd(member_texts)}
    end
  end

  defp default!(script, key, description) do
    case Map.fetch(script, key) do
      {:ok, score} -> {:ok, score}
      :error -> raise "Scripted: no answer for #{description}"
    end
  end

  # `failures: %{comment_id => :always | n}` fails that comment's calls; n counts
  # per distinct call, so a call retried after n failures then succeeds.
  defp maybe_fail(script, comment_id, call_key) do
    case Map.get(Map.get(script, :failures, %{}), comment_id) do
      nil ->
        :ok

      :always ->
        {:error, :scripted_failure}

      times when is_integer(times) ->
        key = {:failures_seen, script.owner, comment_id, call_key}
        seen = :ets.update_counter(@table, key, 1, {key, 0})
        if seen <= times, do: {:error, :scripted_failure}, else: :ok
    end
  end

  @doc "A deterministic unit vector from the text's lowercase words."
  def hash_embedding(text) do
    words = text |> String.downcase() |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)

    vector =
      Enum.reduce(words, List.duplicate(0.0, @dimensions), fn word, vector ->
        List.update_at(vector, :erlang.phash2(word, @dimensions), &(&1 + 1.0))
      end)

    norm = :math.sqrt(Enum.reduce(vector, 0.0, &(&1 * &1 + &2)))
    if norm == 0.0, do: vector, else: Enum.map(vector, &(&1 / norm))
  end
end
