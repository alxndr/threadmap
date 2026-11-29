defmodule ThreadMap.Models.Jev do
  @moduledoc """
  Matcher, proposer and labeler, backed by TypeSafe's Jev (`POST /v1/systemone`).

  Jev makes judgments and chooses among sentences commenters wrote; it never
  writes text, so every claim, label and key point shown is verbatim (ADR 0007).
  Code decides what to do with each answer. Questions about the same comment
  are bundled into one request, since the state is read once.

  Config (`config :thread_map, ThreadMap.Models.Jev, ...`):
    * `:api_key` - from `TYPESAFE_API_KEY`
    * `:model` - default `"jev-1.14.0"`, pinned because the match threshold is tuned against it
    * `:req_options` - merged into the Req request (tests use a stub plug)
  """

  @behaviour ThreadMap.Models.Matcher
  @behaviour ThreadMap.Models.Proposer
  @behaviour ThreadMap.Models.Summarizer

  alias ThreadMap.Models.{Context, Questions}
  alias ThreadMap.Sentences

  # Below this, a comment is read as making no claim of its own. Between this
  # and 0.7 the answer is unsettled; such a comment still gets an idea, since
  # dropping a real point is worse than one extra node.
  @no_claim_below 0.3
  # Member comments whose sentences are offered as label candidates.
  @label_source_comments 10

  @base_url "https://api.typesafe.ai"
  @default_model "jev-1.14.0"
  @relations ~w(rebuts supports extends asks)

  @impl true
  def classify_relation(%Context{} = context) do
    with {:ok, answers} <-
           ask(relation_state(context), %{"relation" => relation_question(context)}) do
      relation_probabilities(answers["relation"])
    end
  end

  @doc """
  The relation and the same-idea score for each claim, from one request when
  the reply is not a comeback (the questions share the reply's state). A
  comeback's relation question needs the earlier comment, which the same-idea
  questions must not see, so it takes two requests.
  """
  def classify_and_score(%Context{earlier_own_text: nil} = context, claims) do
    questions =
      claims
      |> claim_questions()
      |> Map.put("relation", Questions.relation())

    with {:ok, answers} <- ask(reply_state(context), questions),
         {:ok, probabilities} <- relation_probabilities(answers["relation"]),
         {:ok, scores} <- claim_scores(answers, claims) do
      {:ok, {probabilities, scores}}
    end
  end

  def classify_and_score(%Context{} = context, claims) do
    with {:ok, probabilities} <- classify_relation(context),
         {:ok, scores} <- if(claims == [], do: {:ok, []}, else: same_idea_many(context, claims)) do
      {:ok, {probabilities, scores}}
    end
  end

  @impl true
  def same_idea(%Context{} = context, claim) do
    with {:ok, [score]} <- same_idea_many(context, [claim]), do: {:ok, score}
  end

  @doc "Scores one comment against several claims in a single request."
  def same_idea_many(%Context{} = context, claims) do
    with {:ok, answers} <- ask(reply_state(context), claim_questions(claims)) do
      claim_scores(answers, claims)
    end
  end

  defp claim_questions(claims) do
    claims
    |> Enum.with_index()
    |> Map.new(fn {claim, index} -> {"claim_#{index}", Questions.same_idea(claim)} end)
  end

  defp claim_scores(answers, claims) do
    claims
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {_claim, index}, {:ok, scores} ->
      case noul(answers["claim_#{index}"]) do
        {:ok, score} -> {:cont, {:ok, [score | scores]}}
        error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, scores} -> {:ok, Enum.reverse(scores)}
      error -> error
    end)
  end

  defp relation_probabilities(answer) do
    with {:ok, probabilities} <- choice_probabilities(answer) do
      {:ok, Map.new(@relations, &{String.to_existing_atom(&1), Map.get(probabilities, &1, 0.0)})}
    end
  end

  @impl true
  def same_claim(claim_a, claim_b) do
    with {:ok, answers} <-
           ask(%{"claim_a" => claim_a, "claim_b" => claim_b}, %{"same" => Questions.same_claim()}) do
      noul(answers["same"])
    end
  end

  @impl ThreadMap.Models.Proposer
  def propose(%Context{} = context) do
    case Sentences.claim_candidates(context.own_text) do
      [] ->
        {:ok, :no_substance}

      sentences ->
        keys = sentence_keys(sentences)

        state =
          %{
            "post_title" => context.title,
            "parent_comment" => context.parent_text,
            "comment" => context.own_text,
            "sentences" => Map.new(Enum.zip(keys, sentences))
          }
          |> drop_empty()

        questions = %{"makes_claim" => Questions.makes_claim()}

        questions =
          if length(sentences) > 1,
            do: Map.put(questions, "main_claim", Questions.main_claim(keys)),
            else: questions

        with {:ok, answers} <- ask(state, questions),
             {:ok, claim_probability} <- noul(answers["makes_claim"]),
             {:ok, sentence} <- chosen_sentence(answers["main_claim"], keys, sentences) do
          if claim_probability < @no_claim_below,
            do: {:ok, :no_substance},
            else: {:ok, [sentence]}
        end
    end
  end

  @impl ThreadMap.Models.Summarizer
  def label(member_texts) do
    sentences =
      member_texts
      |> Enum.take(@label_source_comments)
      |> Enum.flat_map(&Sentences.claim_candidates/1)
      |> Enum.uniq()
      |> Enum.take(Sentences.max_candidates())

    case sentences do
      [] ->
        {:error, :no_sentences}

      [only] ->
        {:ok, only}

      _ ->
        keys = sentence_keys(sentences)
        state = %{"comments" => member_texts, "sentences" => Map.new(Enum.zip(keys, sentences))}

        with {:ok, answers} <- ask(state, %{"label" => Questions.label(keys)}) do
          chosen_sentence(answers["label"], keys, sentences)
        end
    end
  end

  @doc """
  How strongly each sentence expresses the idea's point, 0.0 to 1.0, in input
  order, from one request. Used to choose the panel's key points.
  """
  def rank_key_points(idea_text, sentences) do
    sentences = Enum.take(sentences, Sentences.max_candidates())
    keys = sentence_keys(sentences)
    state = %{"idea" => idea_text, "sentences" => Map.new(Enum.zip(keys, sentences))}

    with {:ok, answers} <- ask(state, Map.new(keys, &{&1, Questions.key_point(&1)})) do
      Enum.reduce_while(Enum.reverse(keys), {:ok, []}, fn key, {:ok, scores} ->
        case noul(answers[key]) do
          {:ok, score} -> {:cont, {:ok, [score | scores]}}
          error -> {:halt, error}
        end
      end)
    end
  end

  @doc "Every Jev call shares one concurrency gate, whatever role it serves."
  def gate(_role), do: ThreadMap.Models.Gate.Matcher

  defp sentence_keys(sentences),
    do: for({_, index} <- Enum.with_index(sentences), do: "s#{index}")

  # With one sentence there is nothing to choose.
  defp chosen_sentence(nil, [_key], [sentence]), do: {:ok, sentence}

  defp chosen_sentence(%{"type" => "choice", "choice" => key}, keys, sentences)
       when is_binary(key) do
    case Enum.find_index(keys, &(&1 == key)) do
      nil -> {:error, :invalid_output}
      index -> {:ok, Enum.at(sentences, index)}
    end
  end

  defp chosen_sentence(_answer, _keys, _sentences), do: {:error, :invalid_output}

  @doc false
  # Only the relation question sees the earlier comment: it is what tells a
  # comeback's defence from an extension, and other questions do not need it.
  defp relation_question(%Context{earlier_own_text: nil}), do: Questions.relation()
  defp relation_question(%Context{}), do: Questions.comeback_relation()

  defp relation_state(%Context{earlier_own_text: nil} = context), do: reply_state(context)

  defp relation_state(%Context{} = context) do
    context
    |> reply_state()
    |> Map.merge(%{
      "reply_authors_earlier_comment" => context.earlier_own_text,
      "facts" => [
        "The reply's author also wrote `reply_authors_earlier_comment`.",
        "`parent_comment` is a reply to `reply_authors_earlier_comment`."
      ]
    })
  end

  def reply_state(%Context{} = context) do
    %{
      "post_title" => context.title,
      "parent_comment" => context.parent_text,
      "reply" => %{
        "own_words" => context.own_text,
        "quoted_text" => for(quote_span <- context.quotes, do: quote_span.text)
      }
    }
    |> drop_empty()
  end

  # An empty field can read as a signal to the model, so leave it out.
  defp drop_empty(map) do
    map
    |> Enum.reject(fn {_key, value} -> value in [nil, "", []] end)
    |> Map.new(fn
      {key, value} when is_map(value) -> {key, drop_empty(value)}
      pair -> pair
    end)
  end

  @doc false
  # Public for evaluation scripts (eval/); the pipeline uses the callbacks above.
  def ask(state, questions) do
    config = Application.get_env(:thread_map, __MODULE__, [])

    body = %{
      "model" => Keyword.get(config, :model, @default_model),
      "state" => state,
      "questions" => questions
    }

    request =
      Req.new(base_url: @base_url, receive_timeout: 30_000, retry: :transient)
      |> Req.merge(auth: {:bearer, Keyword.get(config, :api_key) || ""}, json: body)
      |> Req.merge(Keyword.get(config, :req_options, []))

    case Req.post(request, url: "/v1/systemone") do
      {:ok, %Req.Response{status: 200, body: %{"answers" => answers} = body}}
      when is_map(answers) ->
        # Jev bills input tokens; the daily budget counts them (ADR 0018).
        ThreadMap.Budget.record(get_in(body, ["usage", "input_tokens"]))
        {:ok, answers}

      {:ok, %Req.Response{status: 200}} ->
        {:error, :invalid_output}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:http_status, status, body}}

      {:error, exception} ->
        {:error, exception}
    end
  end

  defp noul(%{"type" => "noul", "noul" => score})
       when is_number(score) and score >= 0 and score <= 1,
       do: {:ok, score / 1}

  defp noul(_answer), do: {:error, :invalid_output}

  defp choice_probabilities(%{"type" => "choice", "probabilities" => probabilities})
       when is_map(probabilities) do
    if Enum.all?(probabilities, fn {key, value} ->
         key in @relations and is_number(value) and value >= 0 and value <= 1
       end),
       do: {:ok, probabilities},
       else: {:error, :invalid_output}
  end

  defp choice_probabilities(_answer), do: {:error, :invalid_output}
end
