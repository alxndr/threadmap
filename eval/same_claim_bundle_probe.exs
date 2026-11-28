# Checks that bundling same-claim questions (one claim against several others,
# one request) agrees with asking each pair on its own. Input: pairs captured
# from a real run, as JSON [{"a", "b", "score"}], where score is the pairwise
# answer from that run.
#
#     TYPESAFE_API_KEY=... mix run eval/same_claim_bundle_probe.exs pairs.json
#
# Re-asks pairwise the pairs near or above the threshold plus a sample below
# it, to measure run-to-run noise, and asks every pair bundled by claim.
#
# Result (2026-11-28, 1,991 pairs from HN 50651117): bundling cut requests
# about tenfold but flipped the merge decision on 23 of 300 checked pairs,
# against 5 for plain re-asking, mostly toward false merges: each answer is
# swayed by the other claims in the shared state. Not adopted.

alias ThreadMap.Models.{Jev, Questions}

Application.put_env(:thread_map, Jev, api_key: System.fetch_env!("TYPESAFE_API_KEY"))
[path] = System.argv()

# One claim against several others in one request, each other claim referred
# to by path so commenters' text stays in state.
same_claim_many = fn claim, others ->
  keys = for {_, index} <- Enum.with_index(others), do: "c#{index}"
  state = %{"claim" => claim, "other_claims" => Map.new(Enum.zip(keys, others))}

  questions =
    Map.new(keys, fn key ->
      {key, %{Questions.same_claim() | "instructions" => "Do `claim` and `other_claims.#{key}` make the same point with the same position?"}}
    end)

  with {:ok, answers} <- Jev.ask(state, questions),
       do: {:ok, Enum.map(keys, &answers[&1]["noul"])}
end
pairs = path |> File.read!() |> JSON.decode!()
threshold = ThreadMap.Matching.threshold()

near = Enum.filter(pairs, &(&1["score"] >= 0.4))
far = pairs |> Enum.filter(&(&1["score"] < 0.4)) |> Enum.sort_by(&:erlang.phash2({&1["a"], &1["b"]})) |> Enum.take(150)
checked = near ++ far

repeat =
  checked
  |> Task.async_stream(fn pair -> {pair, Jev.same_claim(pair["a"], pair["b"])} end, max_concurrency: 16, timeout: 120_000)
  |> Map.new(fn {:ok, {pair, {:ok, score}}} -> {{pair["a"], pair["b"]}, score} end)

bundled =
  pairs
  |> Enum.group_by(& &1["a"], & &1["b"])
  |> Task.async_stream(fn {claim, others} -> {claim, others, same_claim_many.(claim, others)} end, max_concurrency: 16, timeout: 120_000)
  |> Enum.flat_map(fn {:ok, {claim, others, {:ok, scores}}} -> Enum.zip_with(others, scores, &{{claim, &1}, &2}) end)
  |> Map.new()

merge? = &(&1 >= threshold)

report = fn name, scores ->
  flips = Enum.filter(checked, &(merge?.(&1["score"]) != merge?.(scores[{&1["a"], &1["b"]}])))
  diff = Enum.map(checked, &abs(&1["score"] - scores[{&1["a"], &1["b"]}]))
  IO.puts("#{String.pad_trailing(name, 9)} merge decision differs on #{length(flips)}/#{length(checked)}; mean |diff| #{Float.round(Enum.sum(diff) / length(diff), 3)}")
  flips
end

IO.puts("#{length(pairs)} pairs, #{length(checked)} checked (#{length(near)} scoring 0.4 or more), merges in the original run: #{Enum.count(checked, &merge?.(&1["score"]))}")
report.("pairwise", repeat)
flips = report.("bundled", bundled)
all_flips = Enum.count(pairs, &(merge?.(&1["score"]) != merge?.(bundled[{&1["a"], &1["b"]}])))
IO.puts("bundled, over all #{length(pairs)} pairs: decision differs on #{all_flips}; requests #{map_size(Enum.group_by(pairs, & &1["a"]))} instead of #{length(pairs)}")

for pair <- flips do
  IO.puts("  #{Float.round(pair["score"], 2)} -> #{Float.round(bundled[{pair["a"], pair["b"]}], 2)} (pairwise again #{Float.round(repeat[{pair["a"], pair["b"]}], 2)}) | #{String.slice(pair["a"], 0, 60)} || #{String.slice(pair["b"], 0, 60)}")
end
