defmodule ThreadMap.UsageTest do
  use ExUnit.Case, async: true

  alias ThreadMap.Usage

  test "a line is the event and key=value fields, in order" do
    assert Usage.line("run.start", job: "abc", platform: :hacker_news, comments: 541) ==
             "usage run.start job=abc platform=hacker_news comments=541"
  end

  test "unknown values and values with spaces stay readable as one field each" do
    assert Usage.line("run.finish", tokens: nil, reason: "timed out") ==
             ~s(usage run.finish tokens=unknown reason="timed out")
  end

  test "times are ISO 8601" do
    assert Usage.line("run.refused", resets_at: ~U[2026-11-30 00:00:00Z]) ==
             "usage run.refused resets_at=2026-11-30T00:00:00Z"
  end
end
