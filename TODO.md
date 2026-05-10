# TODO

Items deferred as out-of-scope from feature planning. Triage manually.

## From feature/claude-code-isolated-sandbox
| Item | Why deferred | Related decision | Added | Status |
|------|--------------|------------------|-------|--------|
| MCP server support inside sandbox | Own design problem (which servers, their network needs, secrets, lifecycle); blurs v1 boundary. Add when a concrete MCP need surfaces. | Decision 13 | 2026-05-10 | Open |
| Method-level / path-level allowlist scoping | v1 uses hostname-only matching; getting hostnames right is enough security work. Add if a real misuse pattern shows up. | Decision 11 | 2026-05-10 | Open |
| Multi-arch / x86 image support | Assumed Apple Silicon / linux/arm64 single-arch. Add if Colima is ever started with `--arch x86_64`. | Q16 default | 2026-05-10 | Open |
| CI / pre-push hooks running `make test` | Local-only project for v1; no GitHub Actions, no pre-commit hooks. | Q16 default | 2026-05-10 | Resolved (ci-runners) |
| Resource limits (`--cpus` / `--memory` caps) on the sandbox | None set in v1; add if a runaway Claude session ever pegs the host. | Q16 default | 2026-05-10 | Open |
| Init system inside container (`tini` / `dumb-init`) | Sessions are short-lived `compose run --rm`; PID 1 = entrypoint is fine. Add if zombies/signal-handling issues surface. | Q16 default | 2026-05-10 | Open |
| Image versioning beyond `:latest` | `:latest` tags for v1; switch to `:dev-<sha>` if reproducibility ever matters. | Q16 default | 2026-05-10 | Open |
