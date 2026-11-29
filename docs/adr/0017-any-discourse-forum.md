# 0017. Read any public Discourse forum, with the server's fetches guarded

- Status: Accepted
- Date: 2026-11-28

## Context

ADR 0015 limited Discourse support to forum.kglw.net, because accepting any forum's link lets a visitor choose which server ThreadMap fetches from. Without guards, that is server-side request forgery: a link could point the server at itself, its private network, a cloud metadata service, or a third party it should not hammer. The Discourse code itself is general: every Discourse site has the same public JSON endpoints and post HTML.

Not every Discourse forum allows this. On 2026-11-28, forum.kglw.net and meta.discourse.org returned topics. elixirforum.com did not: it redirects `/t/<id>.json` to the HTML page and answers 406 to JSON requests. Forums that require signing in answer 403.

## Decision

Accept a `/t/<topic>` link on any domain name, and guard every fetch:

- **The link:** HTTPS only, on the default port, with no user info, and the host must be a domain name with an alphabetic top-level label. IP addresses, `localhost`, single-label names and `.local`/`.internal` names are refused before any lookup.
- **The address:** `ThreadMap.Sources.PublicAddress` resolves the name (A and AAAA). It refuses the host if *any* address is private, loopback, link-local, carrier-grade NAT, documentation, multicast or otherwise reserved, including IPv4 addresses inside IPv4-mapped and NAT64 IPv6 addresses.
- **The connection** goes to the address that was checked. The name is passed separately (Mint's `hostname`) for certificate checks, SNI and the `Host` header, so DNS cannot be re-pointed between the check and the request.
- **Redirects** are not followed: a redirect counts as "not a readable Discourse topic".
- **Size:** a response over 20 MB is abandoned while it is being read.
- **Idle connections:** each forum's connection pool closes after 60 seconds idle.
- **IDs:** a thread ID is `<host>/<topic id>`, and the platform is `discourse`. The Discourse source is asked last, after the sites with fixed hosts.
- **Errors:** visitors see distinct messages for a forum that needs a login, a site that isn't Discourse or blocks public access, a non-public address, and a topic that is too large.

ADR 0015's other decisions (the opening post as the subject, `reply_to_post_number` as the only parent, deleted placeholders, how HTML becomes text) still hold. Its restriction to one host is superseded.

## Consequences

Any public Discourse community can be mapped. Each forum's terms of use are not reviewed one by one, which the PRD's "Terms of storage and display" risk asks for. That review is left to whoever runs the deployment. The guards rest on DNS answers and on Mint's address handling: a bug in either could reopen the risk, and the tests check the address rules, not a live attack. Fetch speed and politeness are per-forum guesses (two requests at a time); a forum with strict rate limits may refuse a large topic.
