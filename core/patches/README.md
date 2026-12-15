# Mihomo Core patches

FlClash pins `core/Clash.Meta` as a clean Git submodule and carries the small
Core deltas it owns as deterministic patches in this directory. The setup build
hook, Android `:core:applyCorePatches` task and `tool/apply_core_patches.sh`
apply them idempotently before compiling or validating the Core. Android invokes
the same Dart helper as the desktop hook, before Gradle snapshots the Go inputs;
both paths share a blocking file lock. The shell helper serves the Go-only CI job.

`0001-passive-http-transaction-observer.patch` adds an opt-in, session-scoped
passive observer for bounded protocol metadata:

- the first plaintext HTTP/1 request method, query-stripped target, authority and header names on a connection;
- the corresponding first HTTP/1 response version, status and header names;
- TLS ClientHello SNI, ALPN, supported versions and ECH indication;
- response updates attached to the same connection tracker.

The observer never stores query strings, header values, cookies, request or
response bodies, certificates, TLS secrets, or decrypted TLS application data.
It remains disabled until the FlClash Core enables a fresh capture session.

For request diagnostics, `0002-capture-rule-match.patch` records the effective
table, position and policy in the matcher that actually selected the route.
FlClash attaches original YAML line numbers to rules while loading a profile
with its overlay. Requests retain those positions across reloads. Standard
numeric profile filenames can be identified without exposing directory paths.
Direct classical rule sets can also report the winning entry's parsed type
and payload from that evaluation. Compiled domain and IP sets expose only
membership, so those requests retain the provider name.

`0003-preview-routing-state.patch` exposes the published rules, rule-provider
strategies and manual selector choices to the offline preview. The preview
evaluates supported predicates against caller-supplied metadata and reuses the
match evidence format above. It stops at a rule or policy whose result needs
more information or live evaluation. The normal routing loop still owns live
connections.

`0004-preview-logical-operands.patch` gives the preview read-only access to
the operands of parsed logical rules and the table selected by a sub-rule.
This lets it explain short-circuit decisions and follow named tables in
evaluation order, using the same parsed rules as the router. A preview returns
at most 32 trace entries and flags a partial trace when a limit is reached.

`0005-http-local-response.patch` adds a callback to the HTTP proxy shared by
the HTTP and mixed listeners. It runs after authentication and the CONNECT and
Upgrade branches, before the proxy merges the two possible authorities or
contacts an upstream. Returning nil keeps the normal forwarding path.

The wrapper installs the callback once. Only bodyless GET and HEAD requests
from loopback to absolute HTTP URLs qualify. The request target and Host must
agree. The wrapper validates and atomically publishes two lists, each disabled
by sending an empty list. Both ignore the request query.

- `CoreOptions.http-url-rewrite` checks up to 64 rules in order. The first
  matching host, port and escaped path returns a 302 or 307 redirect with a
  fixed HTTP(S) origin, or a 403 rejection. A terminal path `*` captures the
  suffix for an optional final `$1` in the destination. A redirect exceeding
  4096 bytes after expansion returns 414 locally.
- If no rewrite matches, `CoreOptions.http-map-local` looks up the exact host,
  port and escaped path and returns an inline text response when present.

Responses carry fixed safety headers. The callback never follows a redirect,
opens local files or inspects tunnel or TLS payloads.

## Updating patches

When updating a patch, use an isolated checkout at the pinned Mihomo commit.
Stage the preceding patches in filename order, apply the patch being edited
to the worktree, and generate its replacement with `git diff --binary
--full-index` against that index. From a clean submodule, apply the series with:

```sh
bash tool/apply_core_patches.sh
```

A patch that neither applies nor appears already applied is a hard build error;
this prevents an upstream submodule change from silently weakening the privacy
or size bounds.
