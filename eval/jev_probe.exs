# Probes Jev's question wording against hand-written cases with known answers.
# Spends real API credit (roughly 100 requests per run).
#
#     TYPESAFE_API_KEY=... mix run eval/jev_probe.exs
#
# Writes every request's inputs and answers to eval/results/jev_probe-<timestamp>.json
# so any case can be rerun. Cases are written for this probe, not real comments.

alias ThreadMap.Models.{Context, Jev, Questions}

Application.put_env(:thread_map, Jev, api_key: System.fetch_env!("TYPESAFE_API_KEY"), model: System.get_env("JEV_MODEL", "jev-1.14.0"))

title = "Ask HN: Is remote work bad for junior engineers?"

relation_cases = [
  # {parent, reply, expected}
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "No. Our juniors ramped up faster remotely because everything got written down.", :rebuts},
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "Exactly this.", :supports},
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "Agreed. I learned more in one month of sitting next to my lead than in a year on Slack.", :supports},
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "Agreed, and it also hurts promotions: managers promote the people they see.", :extends},
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "Do you have any data on that, or is it a feeling?", :asks},
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "Sure, because nobody ever learned anything from a pull request review.", :rebuts},
  {"Remote work hurts mentoring because juniors can't overhear seniors.", "Oh yes, great plan, let's all commute two hours to overhear someone's lunch order.", :rebuts},
  {"Offices are too expensive for startups.", "Coworking spaces cost $300 a seat. Is that really too expensive?", :asks},
  {"Offices are too expensive for startups.", "True, and the hidden cost is the commute time you stop paying people for.", :extends},
  {"Offices are too expensive for startups.", "Wrong.", :rebuts},
  {"Pair programming over video works fine.", "It works, but only with good audio. Cheap headsets make it miserable.", :extends},
  {"Pair programming over video works fine.", "What tools do you use for it?", :asks},
  {"Pair programming over video works fine.", "Hard disagree, the latency kills the flow.", :rebuts},
  {"Pair programming over video works fine.", "+1", :supports},
  {"We went fully remote in 2020 and never looked back.", "How did you handle onboarding new hires?", :asks},
  {"We went fully remote in 2020 and never looked back.", "Same here. Best decision we made.", :supports},
  {"We went fully remote in 2020 and never looked back.", "Survivorship bias. The companies where it failed aren't posting about it.", :rebuts},
  {"We went fully remote in 2020 and never looked back.", "We did the same, and found that a yearly in-person week fixed most of the culture issues.", :extends}
]

same_idea_cases = [
  # {reply, claim, expected_match?}
  {"In my experience juniors stall without someone nearby to ask quick questions.", "Remote work hurts junior mentoring", true},
  {"Remote juniors on my team learned faster thanks to written docs.", "Remote work hurts junior mentoring", false},
  {"Mentoring is a topic I think about a lot.", "Remote work hurts junior mentoring", false},
  {"Being in the office lets new hires absorb knowledge just by listening.", "Remote work hurts junior mentoring", true},
  {"Offices cost a fortune in rent.", "Offices are too expensive for small companies", true},
  {"Office rent is a rounding error compared to salaries.", "Offices are too expensive for small companies", false},
  {"Offices cost a fortune in rent.", "Remote work hurts junior mentoring", false},
  {"Video calls add enough latency to ruin pairing.", "Remote pair programming doesn't work well", true},
  {"We pair over video every day and it's great.", "Remote pair programming doesn't work well", false},
  {"Sure, remote pairing is SO productive when the audio cuts out every minute.", "Remote pair programming doesn't work well", true},
  {"The companies where remote failed aren't the ones posting about it.", "Success stories about remote work suffer from survivorship bias", true},
  {"Our yearly offsite fixed culture issues.", "Remote work hurts junior mentoring", false}
]

same_claim_cases = [
  {"Remote work hurts junior mentoring", "Juniors learn less when working remotely", true},
  {"Remote work hurts junior mentoring", "Remote work helps junior mentoring", false},
  {"Remote work hurts junior mentoring", "Remote work hurts promotions for juniors", false},
  {"Offices are too expensive for startups", "Startups can't afford office space", true},
  {"Offices are too expensive for startups", "Office costs are small next to salaries", false},
  {"Remote pair programming doesn't work well", "Pairing over video is frustrating", true},
  {"Written documentation makes remote onboarding work", "Good docs let new hires ramp up remotely", true},
  {"Written documentation makes remote onboarding work", "Remote onboarding needs an in-person week", false}
]

# "Select instead of generate": can Jev pick a comment's main-claim sentence,
# and tell when a comment makes no claim, so no LLM has to write claims?
selection_cases = [
  # {comment, expected_sentence_index | nil for no claim}
  {"I've managed remote teams for ten years. Juniors stall without someone nearby to ask quick questions. Seniors don't notice because they're heads-down.", 1},
  {"Exactly.", nil},
  {"lol", nil},
  {"Our startup tried it. Office rent turned out to be a rounding error compared to salaries. We kept the office.", 1},
  {"Hard disagree. Pairing over video kills the flow because of the latency.", 1},
  {"Survivorship bias. The companies where remote failed aren't the ones posting about it.", 0}
]

ctx = fn parent, reply -> %Context{own_text: reply, parent_text: parent, title: title, quotes: []} end
log = :ets.new(:log, [:bag, :public])

record = fn kind, input, output -> :ets.insert(log, {kind, input, output}) end

IO.puts("\n== Relation (Choice) ==")

relation_results =
  relation_cases
  |> Task.async_stream(fn {parent, reply, expected} ->
    {:ok, probs} = Jev.classify_relation(ctx.(parent, reply))
    got = ThreadMap.Matching.top_relation(probs)
    record.(:relation, %{parent: parent, reply: reply, expected: expected}, probs)
    {reply, expected, got, probs}
  end, max_concurrency: 8, timeout: 60_000)
  |> Enum.map(fn {:ok, r} -> r end)

for {reply, expected, got, probs} <- relation_results do
  mark = if got == expected, do: "ok ", else: "XX "
  IO.puts("#{mark} expected #{expected}, got #{got} #{inspect(Map.new(probs, fn {k, v} -> {k, Float.round(v, 2)} end))}  | #{String.slice(reply, 0, 70)}")
end

IO.puts("\n== Same idea (Noul, bundled per reply) ==")

same_idea_results =
  same_idea_cases
  |> Task.async_stream(fn {reply, claim, expected} ->
    {:ok, [score]} = Jev.same_idea_many(ctx.("", reply), [claim])
    record.(:same_idea, %{reply: reply, claim: claim, expected: expected}, score)
    {reply, claim, expected, score}
  end, max_concurrency: 8, timeout: 60_000)
  |> Enum.map(fn {:ok, r} -> r end)

for {reply, claim, expected, score} <- same_idea_results do
  got = score >= 0.67
  mark = if got == expected, do: "ok ", else: "XX "
  IO.puts("#{mark} #{Float.round(score, 2)} expected #{expected}  | #{String.slice(reply, 0, 55)} ~ #{claim}")
end

IO.puts("\n== Same claim (Noul) ==")

same_claim_results =
  same_claim_cases
  |> Task.async_stream(fn {a, b, expected} ->
    {:ok, score} = Jev.same_claim(a, b)
    record.(:same_claim, %{a: a, b: b, expected: expected}, score)
    {a, b, expected, score}
  end, max_concurrency: 8, timeout: 60_000)
  |> Enum.map(fn {:ok, r} -> r end)

for {a, b, expected, score} <- same_claim_results do
  mark = if (score >= 0.67) == expected, do: "ok ", else: "XX "
  IO.puts("#{mark} #{Float.round(score, 2)} expected #{expected}  | #{a} ~ #{b}")
end

IO.puts("\n== Claim selection (Choice + Noul, one request per comment) ==")

selection_results =
  selection_cases
  |> Task.async_stream(fn {comment, expected} ->
    sentences = String.split(comment, ~r/(?<=[.!?])\s+/u, trim: true)
    options = sentences |> Enum.with_index() |> Map.new(fn {s, i} -> {"sentence_#{i}", s} end)

    questions = %{
      "makes_claim" => %{
        "type" => "noul",
        "instructions" => "Does `comment` state a claim or argument of its own?",
        "criteria" => %{
          "true" => "The comment asserts something that could be agreed or disagreed with.",
          "false" => "The comment only agrees, only disagrees, jokes, or reacts, without saying what or why."
        }
      },
      "main_claim" => %{
        "type" => "choice",
        "instructions" => "Which sentence of `comment` states its main claim?",
        "criteria" => options
      }
    }

    {:ok, answers} = Jev.ask(%{"post_title" => title, "comment" => comment}, questions)
    record.(:selection, %{comment: comment, expected: expected}, answers)
    {comment, expected, answers}
  end, max_concurrency: 8, timeout: 60_000)
  |> Enum.map(fn {:ok, r} -> r end)

selection_ok =
  for {comment, expected, answers} <- selection_results do
    claim_p = answers["makes_claim"]["noul"]
    pick = answers["main_claim"]["choice"]

    ok =
      case expected do
        nil -> claim_p < 0.5
        index -> claim_p >= 0.5 and pick == "sentence_#{index}"
      end

    IO.puts("#{if ok, do: "ok ", else: "XX "} makes_claim=#{Float.round(claim_p, 2)} pick=#{pick} expected=#{inspect(expected)}  | #{String.slice(comment, 0, 60)}")
    ok
  end

score = fn results, correct? -> "#{Enum.count(results, correct?)}/#{length(results)}" end

IO.puts("""

== Summary ==
relation:   #{score.(relation_results, fn {_, e, g, _} -> e == g end)}
same_idea:  #{score.(same_idea_results, fn {_, _, e, s} -> (s >= 0.67) == e end)}
same_claim: #{score.(same_claim_results, fn {_, _, e, s} -> (s >= 0.67) == e end)}
selection:  #{Enum.count(selection_ok, & &1)}/#{length(selection_ok)}
""")

stamp = DateTime.utc_now() |> DateTime.to_iso8601(:basic) |> String.replace(~r/[^0-9TZ]/, "")
path = "eval/results/jev_probe-#{stamp}.json"

entries =
  for {kind, input, output} <- :ets.tab2list(log) do
    %{kind: kind, input: Map.new(input, fn {k, v} -> {k, if(is_atom(v), do: to_string(v), else: v)} end), output: output}
  end

File.write!(path, JSON.encode!(%{model: System.get_env("JEV_MODEL", "jev-1.14.0"), questions: %{relation: Questions.relation(), same_idea: Questions.same_idea("<claim>"), same_claim: Questions.same_claim()}, entries: entries}))
IO.puts("wrote #{path}")
