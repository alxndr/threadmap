# Compares same-claim wordings side by side, each as its own question over the
# same state, on the probe's cases plus held-out cases not used while tuning.
#
#     TYPESAFE_API_KEY=... mix run eval/same_claim_variants.exs

alias ThreadMap.Models.Jev

Application.put_env(:thread_map, Jev, api_key: System.fetch_env!("TYPESAFE_API_KEY"))

variants = %{
  "current" => ThreadMap.Models.Questions.same_claim(),
  "candidate" => %{
    "type" => "noul",
    "instructions" => "Do `claim_a` and `claim_b` make the same point with the same position?",
    "criteria" => %{
      "true" => "A reader would count them as one point stated two ways, even if one is worded more generally.",
      "false" => "They take opposite sides, or make different points about the same topic."
    }
  }
}

cases = [
  # tuning cases (from jev_probe.exs)
  {"Remote work hurts junior mentoring", "Juniors learn less when working remotely", true, :tuning},
  {"Remote work hurts junior mentoring", "Remote work helps junior mentoring", false, :tuning},
  {"Remote work hurts junior mentoring", "Remote work hurts promotions for juniors", false, :tuning},
  {"Remote pair programming doesn't work well", "Pairing over video is frustrating", true, :tuning},
  {"Written documentation makes remote onboarding work", "Remote onboarding needs an in-person week", false, :tuning},
  # held out
  {"Rust's borrow checker slows down beginners", "The borrow checker has a steep learning curve", true, :held_out},
  {"Rust's borrow checker slows down beginners", "Rust's compile times are too slow", false, :held_out},
  {"Rust's borrow checker slows down beginners", "The borrow checker is easy once you get it", false, :held_out},
  {"Electric cars are too expensive", "EVs cost too much for most buyers", true, :held_out},
  {"Electric cars are too expensive", "Charging infrastructure is lacking", false, :held_out},
  {"Electric cars are too expensive", "Electric cars are expensive up front but cheaper to run", false, :held_out},
  {"The article's benchmark is flawed", "The benchmark in the post doesn't measure what it claims", true, :held_out}
]

results =
  cases
  |> Task.async_stream(fn {a, b, expected, set} ->
    {:ok, answers} = Jev.ask(%{"claim_a" => a, "claim_b" => b}, variants)
    {a, b, expected, set, Map.new(answers, fn {k, v} -> {k, v["noul"]} end)}
  end, max_concurrency: 8, timeout: 60_000)
  |> Enum.map(fn {:ok, r} -> r end)

for {a, b, expected, set, scores} <- results do
  marks = for name <- ["current", "candidate"], do: "#{name}=#{Float.round(scores[name], 2)}#{if (scores[name] >= 0.67) == expected, do: "", else: "✗"}"
  IO.puts("#{set} expected=#{expected} #{Enum.join(marks, " ")} | #{a} ~ #{b}")
end

for name <- ["current", "candidate"], set <- [:tuning, :held_out] do
  subset = Enum.filter(results, &(elem(&1, 3) == set))
  right = Enum.count(subset, fn {_, _, e, _, s} -> (s[name] >= 0.67) == e end)
  IO.puts("#{name} #{set}: #{right}/#{length(subset)}")
end
