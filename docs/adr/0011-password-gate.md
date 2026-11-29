# 0011. One shared password gates the deployed site

- Status: Superseded by 0019
- Date: 2026-11-27

## Context

The deployed site runs every analysis on the owner's TypeSafe key (ADR 0010), so anyone who finds the URL spends the owner's credit. Visitors bringing their own key is planned for a later version. The options for now were per-visitor and daily usage limits, a login page with a session, or HTTP Basic Auth with one shared password.

## Decision

In production, every page asks for a password with HTTP Basic Auth (`ThreadMapWeb.SiteGate`, using `Plug.BasicAuth`). The user name is `threadmap`. The password is the GitHub secret `SITE_PASSWORD`, which the deploy job copies into the app's Gigalixir config. The app refuses to start in production if the password is missing or shorter than 16 characters, because nothing limits guessing. Development and tests run with no password.

Only page requests are gated. The LiveView WebSocket accepts a connection only with the signed session token embedded in a page, so it cannot be used without passing the gate. Static assets (JS, CSS) are public; they hold no secrets.

## Consequences

Only people given the password can run analyses, so usage limits can wait. It is one shared password: removing someone's access means changing it for everyone. Browsers show their own plain login box, offer no log out, and password managers handle it less well than a form. When visitors can bring their own key, this gate can be removed or kept only for analyses on the owner's key.
