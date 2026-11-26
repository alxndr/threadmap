defmodule ThreadMap.Models.Jev do
  @moduledoc """
  The matcher, backed by TypeSafe's Jev (`POST /v1/systemone`).

  Jev makes the judgments (relation probabilities, same-claim probabilities);
  the pipeline's code decides what to do with them. Questions about the same
  comment are bundled into one request, since the state is read once.

  Config (`config :thread_map, ThreadMap.Models.Jev, ...`):
    * `:api_key` - from `TYPESAFE_API_KEY`
    * `:model` - default `"jev-1.14.0"`, pinned because the match threshold is tuned against it
    * `:req_options` - merged into the Req request (tests use a stub plug)
  """

  @behaviour ThreadMap.Models.Matcher

  alias ThreadMap.Models.{Context, Questions}

  @base_url "https://api.typesafe.ai"
  @default_model "jev-1.14.0"
  @relations ~w(rebuts supports extends asks)

  @impl true
  def classify_relation(%Context{} = context) do
    with {:ok, answers} <- ask(reply_state(context), %{"relation" => Questions.relation()}),
         {:ok, probabilities} <- choice_probabilities(answers["relation"]) do
      {:ok, Map.new(@relations, &{String.to_existing_atom(&1), Map.get(probabilities, &1, 0.0)})}
    end
  end

  @impl true
  def same_idea(%Context{} = context, claim) do
    with {:ok, [score]} <- same_idea_many(context, [claim]), do: {:ok, score}
  end

  @doc "Scores one comment against several claims in a single request."
  def same_idea_many(%Context{} = context, claims) do
    questions =
      claims
      |> Enum.with_index()
      |> Map.new(fn {claim, index} -> {"claim_#{index}", Questions.same_idea(claim)} end)

    with {:ok, answers} <- ask(reply_state(context), questions) do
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
  end

  @impl true
  def same_claim(claim_a, claim_b) do
    with {:ok, answers} <-
           ask(%{"claim_a" => claim_a, "claim_b" => claim_b}, %{"same" => Questions.same_claim()}) do
      noul(answers["same"])
    end
  end

  @doc false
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
      {:ok, %Req.Response{status: 200, body: %{"answers" => answers}}} when is_map(answers) ->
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
