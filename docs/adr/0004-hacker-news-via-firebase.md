# 0004. Fetch Hacker News through the Firebase API, not Algolia

- Status: Accepted
- Date: 2026-11-26

## Context

The PRD names the HN Algolia `items/:id` endpoint as the launch source, because it returns a whole nested thread in one request, with the official Firebase API as backup. The spec asked to confirm how Algolia represents deleted and dead comments.

Measured on 2026-11-26 against the record thread (item 42057647, 9,274 live comments) by crawling every item through Firebase and comparing:

- Algolia omits every deleted or dead comment, and **its whole subtree**. 179 flagged comments had replies; 1,128 live comments (12% of the thread) are missing from Algolia's response.
- Algolia orders each comment's children by time posted. HN's ranked order exists only in Firebase's `kids` arrays.
- The story's Firebase `descendants` field equals the live comment count exactly (9,833 items, minus 559 deleted or dead, is 9,274).
- A full Firebase crawl, 48 requests at a time, took about 71 seconds for the record thread; a 500-comment thread takes a few seconds.

The PRD's rule for deleted comments with live replies (keep a blank placeholder, analyze the replies, draw no edge) cannot be implemented on Algolia data, and the spec's breadth-first selection depends on ranked order.

## Decision

`ThreadMap.Sources.HackerNews` crawls the Firebase API breadth-first, one level at a time, with up to 32 concurrent requests. The Confirm step reads only the story item (`title`, `descendants`). Algolia is not used.

## Consequences

Threads keep every live comment and HN's ranking. Fetching is N requests instead of one: roughly a minute for the largest threads, which pushes against the "first useful graph" target for huge threads. If that matters, a later optimization is to start wave 1 as soon as the top-level level arrives, since the crawl is already level by level. The PRD's Data ingestion section should be updated to match.
