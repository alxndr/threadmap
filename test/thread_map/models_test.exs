defmodule ThreadMap.ModelsTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Models
  alias ThreadMap.Models.Gate

  describe "Gate" do
    test "never runs more than max callers at once" do
      name = :"gate_#{System.unique_integer([:positive])}"
      start_supervised!({Gate, name: name, max: 2})
      active = :counters.new(2, [])

      1..8
      |> Task.async_stream(
        fn _ ->
          Gate.run(name, fn ->
            :counters.add(active, 1, 1)
            now = :counters.get(active, 1)
            # track the highest concurrency seen
            if now > :counters.get(active, 2), do: :counters.put(active, 2, now)
            Process.sleep(10)
            :counters.sub(active, 1, 1)
          end)
        end,
        max_concurrency: 8
      )
      |> Stream.run()

      assert :counters.get(active, 2) == 2
    end

    test "a caller that crashes releases its slot" do
      name = :"gate_#{System.unique_integer([:positive])}"
      start_supervised!({Gate, name: name, max: 1})

      {pid, ref} = spawn_monitor(fn -> Gate.run(name, fn -> exit(:boom) end) end)
      assert_receive {:DOWN, ^ref, :process, ^pid, :boom}

      assert Gate.run(name, fn -> :ran end) == :ran
    end

    test "runs directly when no gate is registered" do
      assert Gate.run(:no_such_gate, fn -> :ran end) == :ran
    end
  end

  describe "call/3" do
    setup do
      %{
        models: %{
          embedder: nil,
          matcher: :unused,
          proposer: nil,
          summarizer: nil,
          retry_delays: [0, 0]
        }
      }
    end

    test "retries a failure and then succeeds", %{models: models} do
      attempts = :counters.new(1, [])

      result =
        Models.call(models, :matcher, fn _ ->
          :counters.add(attempts, 1, 1)
          if :counters.get(attempts, 1) < 2, do: {:error, :flaky}, else: {:ok, 0.5}
        end)

      assert result == {:ok, 0.5}
      assert :counters.get(attempts, 1) == 2
    end

    @tag capture_log: true
    test "gives up after the configured retries, treating a raise as a failure", %{models: models} do
      attempts = :counters.new(1, [])

      result =
        Models.call(models, :matcher, fn _ ->
          :counters.add(attempts, 1, 1)
          raise "boom"
        end)

      assert {:error, {:raised, %RuntimeError{}}} = result
      assert :counters.get(attempts, 1) == 3
    end
  end
end
