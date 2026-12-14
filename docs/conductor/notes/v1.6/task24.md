# v1.6 Task 24 — owner decisions

- **2026-12-14, owner:** add this task before the public launch. The `client replay` badge on the README and
  `docs/compatibility.md` must be green on launch day, and issue #211 closed.
- Scope is test tooling. Codex 0.177.4 already passes the edit task through babelgate, so users are not affected.
  Any change under `src/` is out of scope: STOP and escalate instead.
- The cause must come from Codex's own source or release notes, quoted with links. Do not patch around a cause
  that has not been found.
- Re-recorded Codex fixtures are an owner decision (D6): show the shape diff in the PR; the conductor commits the
  new fixture only after the owner approves it there.
