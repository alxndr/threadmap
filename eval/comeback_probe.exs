# Probes how Jev classifies a "comeback": a reply to a comment that answered
# the replier's own earlier comment (A says X, B answers, A replies to B).
# Real HN comments, labelled by hand; fetched live from HN's Firebase API.
# Spends real API credit (two requests per case).
#
#     TYPESAFE_API_KEY=... mix run eval/comeback_probe.exs
#
# Variants:
#   current      today's state (parent + reply) and relation question
#   with_earlier state also holds the replier's earlier comment, and says who wrote it
#   named_case   with_earlier, asked with Questions.comeback_relation/0 (what the pipeline uses)
# Writes every request's state and answers to eval/results/comeback_probe-<timestamp>.json.

alias ThreadMap.Models.{Jev, Questions}
alias ThreadMap.Sources.HackerNews

Application.put_env(:thread_map, Jev,
  api_key: System.fetch_env!("TYPESAFE_API_KEY"),
  model: System.get_env("JEV_MODEL", "jev-1.14.0")
)

# {reply comment ID, expected relation to its parent}. Labelled as a reader would.
# 50652072 agrees, adds a point and ends "Do you have more information?":
# labelled asks, though extends is defensible too.
cases = [
  {50655944, :rebuts}, {50657249, :rebuts}, {50657202, :rebuts}, {50667043, :rebuts},
  {50657927, :rebuts}, {50661257, :rebuts}, {50661734, :rebuts}, {50667351, :asks},
  {50657229, :rebuts}, {50660121, :rebuts}, {50660345, :rebuts}, {50665464, :rebuts},
  {50656888, :rebuts}, {50653532, :rebuts}, {50652829, :supports}, {50651999, :rebuts},
  {50652139, :rebuts}, {50652755, :extends}, {50657861, :extends}, {50657981, :rebuts},
  {50659318, :extends}, {50651929, :rebuts}, {50651989, :rebuts}, {50652072, :asks},
  {50674624, :rebuts}, {50653662, :rebuts}, {50654881, :rebuts}, {50655079, :rebuts},
  {50663159, :asks}, {50655648, :rebuts}, {50668296, :rebuts}, {50657789, :rebuts},
  {50653730, :extends}
]

item = fn id ->
  Req.get!("https://hacker-news.firebaseio.com/v0/item/#{id}.json", retry: :transient).body
end

story_title = fn item_map ->
  Stream.iterate(item_map, &item.(&1["parent"]))
  |> Enum.find(&(&1["type"] == "story"))
  |> Map.get("title")
end

# Own words and ">" quotes kept apart, as the pipeline does.
split_quotes = fn html ->
  {quoted, own} =
    html |> HackerNews.html_to_paragraphs() |> Enum.split_with(&String.starts_with?(&1.text, ">"))

  {Enum.map_join(own, "\n\n", & &1.text),
   Enum.map(quoted, &(&1.text |> String.trim_leading(">") |> String.trim()))}
end

text = fn item_map -> item_map["text"] |> HackerNews.html_to_paragraphs() |> Enum.map_join("\n\n", & &1.text) end

named_case_relation = Questions.comeback_relation()

pushes_back = %{
  "type" => "noul",
  "instructions" => "Does `reply.own_words` push back on something `parent_comment` says?",
  "criteria" => %{
    "true" => "The reply says the parent comment is wrong, overstated or missing something that changes its conclusion, or holds to a point the parent comment objected to.",
    "false" => "The reply accepts what the parent comment says and only adds to it, agrees, or asks a question."
  }
}

drop_empty = fn map -> map |> Enum.reject(fn {_, v} -> v in [nil, "", []] end) |> Map.new() end

results =
  cases
  |> Task.async_stream(
    fn {reply_id, expected} ->
      reply = item.(reply_id)
      parent = item.(reply["parent"])
      earlier = item.(parent["parent"])
      ^earlier = if earlier["by"] == reply["by"], do: earlier, else: raise("#{reply_id} is not a comeback")
      {own, quoted} = split_quotes.(reply["text"])
      title = story_title.(earlier)

      current_state =
        drop_empty.(%{
          "post_title" => title,
          "parent_comment" => text.(parent),
          "reply" => drop_empty.(%{"own_words" => own, "quoted_text" => quoted})
        })

      earlier_state =
        current_state
        |> Map.put("reply_authors_earlier_comment", text.(earlier))
        |> Map.put("facts", [
          "The reply's author also wrote `reply_authors_earlier_comment`.",
          "`parent_comment` is a reply to `reply_authors_earlier_comment`."
        ])

      {:ok, current} = Jev.ask(current_state, %{"current" => Questions.relation(), "pushes_back" => pushes_back})

      {:ok, with_earlier} =
        Jev.ask(earlier_state, %{
          "with_earlier" => Questions.relation(),
          "named_case" => named_case_relation,
          "pushes_back_earlier" => pushes_back
        })

      answers = Map.merge(current, with_earlier)

      picks =
        Map.new(~w(current with_earlier named_case), fn variant ->
          probabilities = Map.new(answers[variant]["probabilities"], fn {k, v} -> {String.to_existing_atom(k), v} end)
          {variant, {ThreadMap.Matching.top_relation(probabilities), probabilities}}
        end)

      rule = fn variant, noul_key ->
        {got, probabilities} = picks[variant]
        pushback = answers[noul_key]["noul"]
        {if(got in [:extends, :supports] and pushback >= 0.7, do: :rebuts, else: got), Map.put(probabilities, :pushback, pushback)}
      end

      picks =
        picks
        |> Map.put("rule", rule.("current", "pushes_back"))
        |> Map.put("rule_earlier", rule.("with_earlier", "pushes_back_earlier"))

      %{id: reply_id, expected: expected, own: own, picks: picks,
        states: %{current: current_state, with_earlier: earlier_state}, answers: answers}
    end,
    max_concurrency: 6,
    timeout: 120_000
  )
  |> Enum.map(fn {:ok, result} -> result end)

for result <- results do
  marks =
    Enum.map_join(~w(current with_earlier named_case rule rule_earlier), " ", fn variant ->
      {got, _} = result.picks[variant]
      String.pad_trailing("#{if got == result.expected, do: "ok", else: "XX"}:#{got}", 16)
    end)

  IO.puts("#{result.id} expect #{String.pad_trailing(to_string(result.expected), 8)} #{marks} | #{String.slice(result.own, 0, 60)}")
end

IO.puts("")

for variant <- ~w(current with_earlier named_case rule rule_earlier) do
  right = Enum.count(results, fn r -> elem(r.picks[variant], 0) == r.expected end)
  rebut_cases = Enum.filter(results, &(&1.expected == :rebuts))
  other_cases = Enum.reject(results, &(&1.expected == :rebuts))
  rebuts_right = Enum.count(rebut_cases, &(elem(&1.picks[variant], 0) == :rebuts))
  others_right = Enum.count(other_cases, &(elem(&1.picks[variant], 0) == &1.expected))

  IO.puts("#{String.pad_trailing(variant, 13)} #{right}/#{length(results)} right; rebuts #{rebuts_right}/#{length(rebut_cases)}, others #{others_right}/#{length(other_cases)}")
end

File.mkdir_p!("eval/results")
stamp = DateTime.utc_now() |> DateTime.to_iso8601(:basic) |> String.replace(".", "")
path = "eval/results/comeback_probe-#{stamp}.json"
File.write!(path, JSON.encode!(Enum.map(results, &Map.update!(&1, :picks, fn picks -> Map.new(picks, fn {k, {got, probs}} -> {k, %{got: got, probabilities: probs}} end) end))))
IO.puts("wrote #{path}")
