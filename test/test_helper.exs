# One Mox mock per model behaviour, for precise single-call tests.
Mox.defmock(ThreadMap.EmbedderMock, for: ThreadMap.Models.Embedder)
Mox.defmock(ThreadMap.MatcherMock, for: ThreadMap.Models.Matcher)
Mox.defmock(ThreadMap.ProposerMock, for: ThreadMap.Models.Proposer)
Mox.defmock(ThreadMap.SummarizerMock, for: ThreadMap.Models.Summarizer)

# Scripts for ThreadMap.Fakes.Scripted, keyed by the test process that set them.
:ets.new(:thread_map_scripts, [:named_table, :public, :set, read_concurrency: true])

ExUnit.start(exclude: [:live, :recorded])
