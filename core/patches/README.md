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

After editing the pinned Mihomo tree, regenerate the patch from the submodule
root with `git diff --binary --full-index`, reset the submodule, then run:

```sh
bash tool/apply_core_patches.sh
```

A patch that neither applies nor appears already applied is a hard build error;
this prevents an upstream submodule change from silently weakening the privacy
or size bounds.
