# claude-code-isolated-sandbox

A local, isolated environment for running Claude Code with full (auto-approved) permissions, where the human controls the entry points into the sandbox.

## Context
_Codebase facts and constraints learned during grilling._
- Project directory `/Users/geekair/development/iso-agent/` is a blank slate as of 2026-05-10 — empty, not a git repo, no prior Dockerfiles, devcontainer configs, or `.claude/` settings to reconcile with.
- Host is macOS (Darwin 25.4.0).
- Host has the official Dashlane CLI (`dcli`) installed and working — confirmed during grilling.
- Container engine target: Colima (open source, MIT). Image-based Linux containers.

### Target file tree

```
iso-agent/
├── README.md
├── Makefile                        # build / upgrade-claude / rotate-ca / prune-sessions / list-sessions / wipe-claude-state / test
├── compose.yml                     # sandbox + mitmproxy services, internal network, named volumes, secrets block
├── iso-agent.toml                  # global config: auth_mode = "anthropic" | "bedrock", default provider order
├── Dockerfile.sandbox              # debian-slim + claude code (pinned) + lean kit + non-root claude UID 1000
├── Dockerfile.proxy                # mitmproxy + allowlist addon
│
├── bin/
│   └── iso                         # thin dispatcher: `iso <entrypoint> [args]` → entrypoints/<entrypoint>.sh
│
├── entrypoints/
│   ├── scratch.sh                  # generic ad-hoc, RO $PWD → /source, tmpfs /work, base allowlist only
│   ├── refactor.sh                 # example: git-clone target repo, RW push branch back, +github.com allowlist
│   └── review-pr.sh                # example: read-only PAT, +github.com, no push
│
├── lib/
│   ├── sandbox.sh                  # the docker compose run plumbing: build args, merge allowlist, attach secrets
│   ├── secrets.sh                  # resolve_secret <name> <provider:ref>...
│   └── secrets/
│       ├── dashlane.sh             # `dcli password ...`
│       ├── keychain.sh             # `security find-generic-password ...`
│       ├── file.sh                 # parse ~/.config/iso-agent/credentials.env
│       ├── env.sh                  # opt-in passthrough
│       └── bedrock-settings.sh     # parse ~/.config/iso-agent/bedrock.toml → AWS env vars
│
├── allowlist/
│   ├── base.anthropic.txt          # api.anthropic.com + tooling registries
│   └── base.bedrock.txt            # bedrock-runtime.*.amazonaws.com + sts + tooling registries
│
├── proxy/
│   ├── allowlist_addon.py          # mitmproxy addon: load $BASE_ALLOWLIST + $EXTRA_ALLOWLIST, deny by default
│   └── entrypoint.sh               # start mitmdump with addon
│
├── sandbox/
│   ├── settings.json               # baked into image: defaultMode bypassPermissions + allow:["*"]
│   ├── trust-mitm-ca.sh            # idempotent CA install at container start
│   └── entrypoint.sh               # trust CA → load /run/secrets/* into env → exec "$@"
│
├── tests/
│   ├── lib-test.sh                 # tiny assert helpers
│   ├── unit/                       # no docker required
│   │   ├── test-secrets-resolver.sh
│   │   ├── test-secrets-providers.sh
│   │   └── test-allowlist-merge.sh
│   └── integration/                # docker daemon required
│       ├── test-build.sh
│       ├── test-tls-trust.sh
│       ├── test-allowlist-enforcement.sh
│       ├── test-fs-isolation.sh
│       └── test-scratch-entrypoint.sh
│
└── tasks/
    └── claude-code-isolated-sandbox.md
```

## Decisions
_Resolved through grilling. Each entry references the question that produced it._
1. **Threat model — full isolation (a+b+c+d)** — sandbox must protect (a) host filesystem from destructive writes, (b) network from exfiltration / arbitrary egress, (c) host-side secrets (`~/.ssh`, `~/.aws`, env vars, browser state, password managers) from being read, all at once. Implementation will be ordered FS → secrets → network across slices, since FS isolation is highest-leverage and network allowlisting is operationally hardest.
2. **Isolation primitive — Linux container via Docker, engine: Colima** — image-based containers give a clean known starting state per run, first-class bind-mounts and network policies, and one-line `docker run` entry points. Engine is **Colima** (open source, MIT) over OrbStack to keep the stack FOSS and portable to non-personal machines / CI without licensing constraints. Apple `container`, full VMs, and `sandbox-exec` rejected (immature ecosystem, heavier, deprecated/brittle respectively).
3. **Entry-point shape — hybrid named shell scripts + scratch generic** — `entrypoints/` directory holds one shell script per named task (e.g. `refactor.sh`, `review-pr.sh`, `dotfiles-edit.sh`); each script is itself the policy (declares mounts, allowlist additions, seed prompt, interactivity) and sources a shared `lib/sandbox.sh` helper that encapsulates the `docker run` plumbing. A `scratch.sh` generic entry point covers ad-hoc work with a deliberately tight default policy (read-only mount of named cwd, no extra network beyond base allowlist). Rejected: single generic wrapper (no per-task control surface), pure YAML/declarative (loses flexibility for per-task pre-flight like `op read`-ing a credential, requires a parser), directory-convention profiles (added complexity without flexibility gain).
4. **Network egress chokepoint — MITM HTTPS proxy sidecar** — sandbox container has no direct internet route; all egress is forced through a proxy sidecar container that performs HTTPS interception (TLS bumping) so allowlisting can be done by hostname, not by IP. Required because target hosts (Anthropic API, GitHub, package registries) are CDN-fronted with shared/rotating IPs that can't be allowlisted at L4. The sandbox image trusts the proxy's CA cert; the host does not. Per-entry-point allowlist composes a base allowlist with per-script additions.
5. **MITM proxy tool — `mitmproxy` (`mitmdump` headless mode) as a sidecar container** — Python addons make per-entry-point allowlists trivial (`def request(flow): ...`), built-in flow logging gives a free audit log of every host Claude contacted, and a Docker network with two services (sandbox + proxy) on the same internal bridge — only the proxy has internet egress — is the right lifecycle boundary. `squid` rejected (SSL-bump config too painful, ACL ergonomics dated for an evolving allowlist), SNI-only proxies (`tinyproxy`, HAProxy) rejected (lose body inspection), host-side proxy rejected (breaks the "sandbox is self-contained" property and adds host lifecycle baggage).
6. **Filesystem strategy — tmpfs `/work` + named cache volumes + per-entry-point source-acquisition choice + tight `scratch` default**:
   - **Claude's workspace `/work` is a fresh tmpfs every run** (clean known starting state preserved; no accumulated damage).
   - **Named Docker volumes only for non-source caches** (`claude-sandbox-npm`, `claude-sandbox-cargo`, `claude-sandbox-pip`, etc.) — survive between runs to avoid redownloads; corruption recoverable by `docker volume rm`.
   - **Per-entry-point chooses how source enters `/work`**: (b1) `git clone <remote>` at start with `git push` of a branch as artifact return (preferred for repo-edit tasks — auditable, Claude literally cannot overwrite host working tree); (b2) RO bind-mount of host dir to `/source` + copy/overlay into tmpfs `/work`, artifact return as explicit copy-out or surfaced diff; (b3) RW host bind-mount to `/work` only when consciously opted into via a named entry-point script for narrow declared host paths (e.g. a dotfiles-edit script).
   - **`scratch` generic entry point defaults to RO `$PWD → /source` + tmpfs `/work`** — never hands `--dangerously-skip-permissions` Claude a writable host bind-mount; RW host access requires writing a named entry-point script.
7. **Image design — Debian-slim + pinned Claude Code + non-root + lean toolkit**:
   - **Base**: `debian:bookworm-slim` (~80 MB, glibc, no musl footguns for Node/Python prebuilt binaries Claude will reach for under `--dangerously-skip-permissions`).
   - **Claude Code install**: `npm install -g @anthropic-ai/claude-code@<pinned-version>` baked into image; pin lives in a single variable (`CLAUDE_CODE_VERSION`) consumed by the Dockerfile and surfaced via a `make upgrade-claude` workflow that bumps the pin and rebuilds. Reproducibility > convenience.
   - **User**: non-root `claude` with fixed UID 1000; defense-in-depth against `--dangerously-skip-permissions` + container-escape combos. UID alignment matters only for RW bind-mount entry points, which are rare by Q5.
   - **Preinstalled tooling (lean kit)**: `git`, `gh`, `curl`, `ca-certificates`, `jq`, `ripgrep`, `node`, `python3`. Anything else the entry-point script or Claude itself installs at runtime, with named cache volumes (Q5) absorbing repeat-cost.
8. **Orchestration — `docker compose run --rm` per entry-point invocation** — single `compose.yml` declares both services (sandbox + mitmproxy sidecar), the internal-only Docker network, and named cache volumes. Entry-point scripts are thin wrappers around `docker compose -f <repo>/compose.yml run --rm -e <vars...> -v <mounts...> sandbox <cmd>`. `--rm` on the sandbox + ephemeral proxy means each session has a fresh, fully-disposable pair — no long-running daemon to worry about restart-on-reboot, log rotation, or stale allowlist state. Hand-rolled `docker network` + `docker run` rejected (reinvents compose, cleanup-on-failure is fiddly); long-running proxy daemon rejected (operational complexity not justified by ~1s saved per launch on Colima).
9. **Secrets — pluggable resolver with provider order `dashlane → keychain → file`, plus dedicated `bedrock-settings` provider; in-container delivery via compose `secrets:`**:
   - **Resolver shape**: `lib/secrets.sh` exposes `resolve_secret <name> <provider:ref>...`. Each entry-point script declares a secret with an ordered provider list; resolver tries each in order and returns the first hit. Providers live in `lib/secrets/` as one-function-per-file shims so adding a backend never touches entry-point scripts.
   - **Providers**: `dashlane` (uses official `dcli` CLI — confirmed installed on this host), `keychain` (macOS `security find-generic-password`), `file` (`~/.config/iso-agent/credentials.env`), `env` (caller's exported env, opt-in escape hatch), `bedrock-settings` (reads `~/.config/iso-agent/bedrock.toml` and resolves AWS creds + Bedrock env vars).
   - **Auth mode toggle**: top-level `iso-agent.toml` (or per-entry-point override) sets `auth_mode = "anthropic" | "bedrock"`. In `anthropic` mode resolver injects `ANTHROPIC_API_KEY`; in `bedrock` mode it injects AWS creds and `CLAUDE_CODE_USE_BEDROCK=1`. The MITM allowlist's base set differs accordingly: `api.anthropic.com` for direct, `bedrock-runtime.<region>.amazonaws.com` (+ `sts.amazonaws.com` if assume-role) for Bedrock.
   - **In-container delivery**: all resolved secrets land via compose `secrets:` block at `/run/secrets/<name>` (tmpfs, not in `docker inspect`, not in container env unless explicitly read). A small image entrypoint shim exports them to env where Claude Code expects them.
   - **Per-task creds (PATs etc.)**: each entry-point script declares only the credentials it needs, scoped narrowly (e.g. read-only PAT for review scripts, repo-write PAT for refactor scripts). Different scripts, different blast radii — extends "I determine the entry points" to credential surface.
10. **TLS trust — shared named Docker volume `mitmproxy-ca` (RW in proxy, RO in sandbox)** — proxy populates the volume on first compose run; sandbox image's entrypoint shim (`trust-mitm-ca.sh`) idempotently copies the cert into `/usr/local/share/ca-certificates/` and runs `update-ca-certificates` before exec-ing the user command. CA persists across sessions, never lives in any image layer (image stays generic and shareable), never reaches the host. Rotation via `make rotate-ca` (wipes the volume; next session regenerates). Bake-into-image rejected (leak surface in shared images, build/runtime CA mismatch); per-session fresh CA rejected (per-launch cost not justified by limited blast radius); host-bind-mount rejected in favour of named volume to keep host filesystem cleaner.
11. **Allowlist — plain-text host list, array-in-script merged with base by `lib/sandbox.sh`, hostname-only matching for v1**:
    - **Format**: plain text, one host per line, `*.example.com` suffix wildcard (a1). No YAML/TOML, no Python addon-as-config. mitmproxy addon (a small `.py` file shipped with the proxy image) loads files via env, deny-by-default, blocked requests logged.
    - **Composition**: each entry-point script declares an array `EXTRA_ALLOWLIST=(host1 host2 ...)`; `lib/sandbox.sh` merges with `lib/allowlist/base.txt` into a tmp file, mounted into the proxy as the addon's input. Scripts can compute hosts from args (e.g. derive `github.com` from a passed-in repo URL) — the merge is a one-line library call so scripts stay readable.
    - **Match semantics (v1)**: exact-host + suffix-wildcard only. Method-level and path-level scoping deferred (any method/path on an allowlisted host is allowed). Default-deny: anything not in the merged list is blocked and logged by the addon.
    - **Base allowlist contents**: `api.anthropic.com` (anthropic mode) OR `bedrock-runtime.*.amazonaws.com` + `sts.amazonaws.com` (bedrock mode), plus tooling registries `registry.npmjs.org` / `*.npmjs.org`, `deb.debian.org`, `security.debian.org`, `pypi.org`, `files.pythonhosted.org`. Source hosts (`github.com`, `*.githubusercontent.com`) are deliberately NOT in base — entry-point-scoped so `scratch.sh` doesn't get freebie GitHub access.
12. **"Full permissions" inside sandbox — CLI flag `--dangerously-skip-permissions` AND baked-in `settings.json`** — flag on every entry-point launch is the readable source of truth (visible to anyone grepping `entrypoints/*.sh`); settings.json shipped in the image (`"defaultMode": "bypassPermissions"`, `"permissions": { "allow": ["*"] }`) is belt-and-braces insurance for sub-process / sub-agent edge cases that don't propagate the flag. Env-var alternative rejected (less discoverable in scripts).
13. **MCP servers — deferred entirely for v1** — sandbox image ships with no MCP servers; entry-point scripts cannot opt-in. MCP support is its own design problem (which servers, their network needs, their secrets, their lifecycle) and bolting it onto v1 blurs the boundary. Add as a follow-on plan once a concrete MCP need surfaces.
14. **Audit logging — host-side per-session dir, manual prune, flows + denied + transcript + index**:
    - **Location**: `~/.local/state/iso-agent/sessions/<YYYY-MM-DD-HHMMSS>-<entrypoint>/` per session (XDG-correct, outside repo, easy to inspect with native tools).
    - **Contents per session**: `flows.bin` (mitmproxy stream, replayable via `mitmproxy --rfile`), `allowlist.frozen.txt` (snapshot of merged allowlist at session start), `denied.log` (plain-text blocked-request log, grep-friendly), `claude-stdout.log` (session transcript captured via `script` or `tee`), `index.json` (entrypoint name, args, start/end time, exit code, allowed/denied counts).
    - **Retention**: manual via `make prune-sessions` (deletes sessions older than N days, default 30). Auto-rotate rejected — silently deleting forensic evidence is a footgun for "did Claude do something weird last Tuesday?" investigations.
    - **Listing**: a `make list-sessions` target reads `index.json` files for a quick recent-sessions table without grepping binary flow files.
15. **Claude config persistence — opt-in per-script via `PERSIST_CLAUDE_STATE=true`, default ephemeral**:
    - **Default**: `/home/claude/.claude/` is tmpfs; vanishes with `--rm`. Cold start every session, consistent with the project's "clean known starting state" spine (Q5, Q8, Q10).
    - **Opt-in**: entry-point scripts that benefit from conversation continuity (e.g. a long-running `refactor.sh` against the same repo across days) set `PERSIST_CLAUDE_STATE=true`; `lib/sandbox.sh` then attaches a named volume `claude-config-<entrypoint-name>` (volume name derived from the script's basename, no extra config surface).
    - **Cleanup**: `make wipe-claude-state <name>` removes a specific volume. Deliberate, named action — no auto-rotation.
    - Rejected: shared persistent volume across all entry points (cross-contamination), per-entry-point volume by default (commits unwanted storage and surface area), fully ephemeral with no opt-in path (too restrictive).
16. **Repo layout — flat, two Dockerfiles, scripts-as-config, no language project skeleton** — see file tree in `## Context`. Two Dockerfiles (`Dockerfile.sandbox`, `Dockerfile.proxy`) for distinct bases and package needs; `bin/iso` thin PATH-friendly dispatcher; `allowlist/` data dir distinct from `lib/` code; `lib/secrets/<provider>.sh` one file per provider so add/remove is a clean file-level operation; tests follow `agents/shell-developer.md` conventions; no `.devcontainer/`, no `src/`, no language scaffolding (this is shell + Dockerfiles + a small mitmproxy addon).
17. **Testing — `bats-core` + unit/integration split + `claude` binary stub for entrypoint tests**:
    - **Framework**: `bats-core` (Bash Automated Testing System). User-confirmed acceptance of the brew/asdf dependency; gives setup/teardown blocks, expectations, and tidier output than hand-rolled asserts.
    - **Layout**: `tests/unit/*.bats` (no Docker) for resolver dispatch, providers (with stubbed CLIs in PATH), allowlist merge, `bin/iso` dispatch, TOML parsing; `tests/integration/*.bats` (Docker required) for image builds, TLS trust, allowlist enforcement, FS isolation, end-to-end entry-point flows; `make test-unit`, `make test-integration`, `make test` (both); `make smoke` for one tiny end-to-end against stubbed `claude`.
    - **Claude binary stub**: image accepts `CLAUDE_BIN` env override (default `/usr/local/bin/claude`); tests set `CLAUDE_BIN` to a small bash stub that records argv and prints predictable output. Real Claude is never invoked from tests — avoids API spend and nondeterminism. Production launches use the real binary.
    - Per-test mocking pattern: stub binaries (`dcli`, `security`, `gh`, `git`, `claude`) live in `tests/fixtures/bin/` and are prepended to `PATH` for the duration of a test.

## Slices

Each slice is one Red → Green → Refactor TDD cycle. Slice ordering: foundations first (the image + compose stack must exist before anything else), then features in the priority set by Decision 1 (filesystem → secrets → network), then audit/state, dispatch, entry points, polish.

### Slice 1 — Test harness, Makefile, `bin/iso` usage stub
**Outcome:** `make test` runs `bats tests/` and exits 0 (no real tests yet); `bin/iso` exists and prints usage on bad/empty args.
**Test (Red):** `tests/unit/iso-dispatch.bats` — `iso` with no args exits non-zero and writes usage containing `Usage:` and `<entrypoint>` to stderr; `iso unknown-thing` exits non-zero and writes `unknown entrypoint`. File: `tests/unit/iso-dispatch.bats`.
**Implementation (Green):** `bin/iso` (5-line dispatcher checking `entrypoints/$1.sh`), `Makefile` with `test`, `test-unit`, `test-integration` targets shelling out to `bats`, `tests/lib-test.bash` (helper), `.gitignore`. Files: `bin/iso`, `Makefile`, `tests/lib-test.bash`, `.gitignore`.
**Refactor:** none expected.
**Acceptance:** `make test-unit` exits 0; `bin/iso` returns non-zero with usage on no/unknown args.

### Slice 2 — Sandbox image builds with non-root `claude` and lean toolkit
**Outcome:** `make build-sandbox` produces `iso-agent-sandbox:latest` running as `claude` UID 1000 with the lean toolkit (Decision 7) and Claude Code pinned via `CLAUDE_CODE_VERSION` build arg.
**Test (Red):** `tests/integration/build.bats` — `make build-sandbox` exits 0; `docker run --rm iso-agent-sandbox whoami` prints `claude`; `id -u` prints `1000`; `git --version`, `node --version`, `python3 --version`, `jq --version`, `rg --version`, `gh --version` all exit 0; `claude --version` exits 0 and matches the pinned version. File: `tests/integration/build.bats`.
**Implementation (Green):** `Dockerfile.sandbox` (debian:bookworm-slim base, `apt-get install` lean kit, `npm install -g @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}`, `useradd claude` UID 1000, `WORKDIR /work`, default `CMD bash`), `sandbox/entrypoint.sh` (just `exec "$@"` for now), `Makefile` `build-sandbox` target. Files: `Dockerfile.sandbox`, `sandbox/entrypoint.sh`, `Makefile`.
**Refactor:** extract pinned version to a top-level `.env` file consumed by both `Makefile` and `compose.yml`.
**Acceptance:** integration test passes against a fresh build cache.

### Slice 3 — Proxy image builds with allow-all stub addon
**Outcome:** `make build-proxy` produces `iso-agent-proxy:latest` running `mitmdump` with a stub addon that allows everything (real allowlist comes in Slice 14).
**Test (Red):** `tests/integration/build.bats` — `make build-proxy` exits 0; `docker run --rm iso-agent-proxy mitmdump --version` prints a version; running the image briefly with `mitmdump -s /addons/allowlist_addon.py` does not error.
**Implementation (Green):** `Dockerfile.proxy` (mitmproxy/mitmproxy base or python+pip install mitmproxy), `proxy/allowlist_addon.py` (allow-all stub: `def request(flow): pass`), `proxy/entrypoint.sh` (start mitmdump on 8080 with addon), `Makefile` `build-proxy` target.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 4 — Compose stack with internal-only network and forced proxy egress
**Outcome:** `compose.yml` declares both services on an internal-only network; sandbox has `HTTPS_PROXY=http://proxy:8080` and no other route to internet.
**Test (Red):** `tests/integration/network.bats` — `docker compose run --rm sandbox curl -sS --max-time 5 https://example.com` fails (no direct egress); `docker compose run --rm sandbox curl -sS --max-time 10 -k -x http://proxy:8080 https://example.com` succeeds (proxy is allow-all stub from Slice 3 and `-k` skips trust until Slice 5).
**Implementation (Green):** `compose.yml` (services `sandbox`, `proxy`; networks `internal: { internal: true }` plus a separate `egress` network only on `proxy`; env `HTTPS_PROXY` and `HTTP_PROXY` on sandbox; `depends_on: proxy` on sandbox).
**Refactor:** extract image names to compose env.
**Acceptance:** direct curl from sandbox times out / errors; proxied curl returns a response.

### Slice 5 — TLS trust via shared `mitmproxy-ca` volume + entrypoint shim
**Outcome:** Sandbox trusts the mitmproxy CA at container start; HTTPS through proxy succeeds without `-k`.
**Test (Red):** `tests/integration/tls-trust.bats` — first run after `make rotate-ca`: `docker compose run --rm sandbox curl -sS --max-time 10 https://example.com` succeeds (no `-k`, TLS validation passes). Without the trust shim wired, the same call fails with cert error.
**Implementation (Green):** named volume `mitmproxy-ca` mounted RW in proxy, RO in sandbox; `sandbox/trust-mitm-ca.sh` (idempotent: copies cert to `/usr/local/share/ca-certificates/mitmproxy.crt`, runs `update-ca-certificates`); `sandbox/entrypoint.sh` updated to call the shim before `exec "$@"`. `Makefile` `rotate-ca` target (`docker volume rm iso-agent_mitmproxy-ca`).
**Refactor:** make the shim no-op fast on subsequent runs (skip if already installed).
**Acceptance:** integration test passes.

### Slice 6 — `lib/sandbox.sh` mounts tmpfs `/work` + RO `/source` bind
**Outcome:** Sandbox launches with `/work` as tmpfs and `/source` as RO bind of a host-supplied path; writes to `/source` fail; writes to `/work` succeed and vanish on `--rm`.
**Test (Red):** `tests/integration/fs-isolation.bats` — given `SOURCE=$(mktemp -d) && echo X >$SOURCE/probe.txt && lib/sandbox.sh run -- bash -c 'touch /source/written 2>&1; touch /work/inside; ls /work; ls /source'`: stderr contains `Read-only file system`; `/source/written` does not exist on host post-run; `/work/inside` does not exist on host (was tmpfs).
**Implementation (Green):** `lib/sandbox.sh` (initial version) wraps `docker compose run --rm` with `--tmpfs /work` and `-v "$SOURCE":/source:ro` flags from a `SOURCE` env or arg.
**Refactor:** extract argument parsing into a small function.
**Acceptance:** integration test passes.

### Slice 7 — Named cache volumes for npm/cargo/pip
**Outcome:** Sandbox runs reuse cache volumes `claude-sandbox-npm`, `claude-sandbox-cargo`, `claude-sandbox-pip` across sessions; npm install of a small package is faster on second run (or at minimum: the volume contents persist).
**Test (Red):** `tests/integration/cache-volumes.bats` — first run installs a tiny npm package (`is-odd`) inside sandbox; second run finds it already in `~/.npm`.
**Implementation (Green):** add `volumes:` entries to `compose.yml` mapping `~/.npm`, `~/.cargo`, `~/.cache/pip` to named volumes; ensure `claude` user owns those paths.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 8 — `lib/secrets.sh` resolver dispatch order
**Outcome:** `resolve_secret <name> <provider:ref>...` tries providers left-to-right, returns first success; errors loudly on all-fail.
**Test (Red):** `tests/unit/secrets-resolver.bats` — with stub provider files in `lib/secrets/` returning controlled outcomes via env-driven flags, assert: first-success-wins, all-fail returns non-zero with diagnostic naming the secret, malformed `provider:ref` exits with usage.
**Implementation (Green):** `lib/secrets.sh` (dispatcher: split on `:`, source `lib/secrets/$provider.sh`, call `provider_${provider}_get "$ref"`).
**Refactor:** none expected.
**Acceptance:** unit tests pass with stubbed providers.

### Slice 9 — Dashlane provider (`dcli`)
**Outcome:** `provider_dashlane_get <ref>` shells out to `dcli` and returns the value; missing/erroring `dcli` returns non-zero so resolver advances.
**Test (Red):** `tests/unit/secrets-providers.bats::dashlane` — with `dcli` stub on PATH (in `tests/fixtures/bin/`) returning a known value or simulated error, assert success path returns the value, failure path returns non-zero with no stdout.
**Implementation (Green):** `lib/secrets/dashlane.sh` (`dcli password "$ref"` with stderr suppressed, exit-status check).
**Refactor:** factor a small `_quiet_run` helper if other providers will reuse it.
**Acceptance:** unit test passes.

### Slice 10 — Keychain + file + env providers
**Outcome:** Three sibling providers — `keychain` (macOS `security`), `file` (parses `~/.config/iso-agent/credentials.env`), `env` (reads named env var). Each follows the same contract as dashlane.
**Test (Red):** `tests/unit/secrets-providers.bats` — three new test cases, each with appropriate stub/fixture: `security` stub on PATH for keychain; tmp `credentials.env` for file; pre-set env var for env. Each asserts hit and miss behaviour.
**Implementation (Green):** `lib/secrets/keychain.sh`, `lib/secrets/file.sh`, `lib/secrets/env.sh`.
**Refactor:** if a `_quiet_run` helper emerged in Slice 9, reuse it.
**Acceptance:** all three new tests pass.

### Slice 11 — Bedrock-settings provider (TOML → AWS env vars)
**Outcome:** `provider_bedrock-settings_get <ref>` reads `~/.config/iso-agent/bedrock.toml` and resolves a comma-keyed bundle (`access_key_id,secret_access_key,session_token,region,model_id`); missing file or fields returns non-zero.
**Test (Red):** `tests/unit/secrets-providers.bats::bedrock-settings` — with a fixture `bedrock.toml`, assert each named field returns the expected value; missing field returns non-zero.
**Implementation (Green):** `lib/secrets/bedrock-settings.sh` using a tiny pure-bash TOML key reader (or `python3 -c "import tomllib; ..."` since python3 is in the lean kit).
**Refactor:** none expected.
**Acceptance:** unit test passes.

### Slice 12 — Compose secrets injection at `/run/secrets/<name>`
**Outcome:** Resolved secrets land at `/run/secrets/<name>` inside the sandbox (not in env, not in `docker inspect`); a small env shim in `sandbox/entrypoint.sh` exports them to the env names Claude expects (e.g. `ANTHROPIC_API_KEY`).
**Test (Red):** `tests/integration/secret-injection.bats` — `lib/sandbox.sh run -- bash -c 'echo "$ANTHROPIC_API_KEY"'` (with stubbed dashlane returning `test-key`) prints `test-key`; `docker inspect` of the running container does NOT contain `test-key`; `/run/secrets/anthropic_api_key` exists with the value.
**Implementation (Green):** `compose.yml` adds `secrets:` block; `lib/sandbox.sh` writes resolved secrets to a per-run tmp file and references it via `--secret`; `sandbox/entrypoint.sh` extended to read `/run/secrets/*` into env per a small mapping table.
**Refactor:** ensure tmp file is cleaned on exit (trap).
**Acceptance:** integration test passes; `docker inspect` audit clean.

### Slice 13 — `iso-agent.toml` and `auth_mode` toggle
**Outcome:** `iso-agent.toml` parsed by `lib/sandbox.sh`; `auth_mode = "anthropic"` injects `ANTHROPIC_API_KEY` and uses `allowlist/base.anthropic.txt`; `auth_mode = "bedrock"` injects AWS env vars and uses `allowlist/base.bedrock.txt`.
**Test (Red):** `tests/integration/auth-mode.bats` — with two fixture `iso-agent.toml` files, run `lib/sandbox.sh run -- env` and assert: anthropic mode shows `ANTHROPIC_API_KEY` set and not `AWS_*`; bedrock mode shows `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION`, `CLAUDE_CODE_USE_BEDROCK=1` set.
**Implementation (Green):** `iso-agent.toml` template; `lib/sandbox.sh` reads `auth_mode` (via `python3 -c "import tomllib; ..."`); branches to choose base allowlist file path and secret resolution list.
**Refactor:** factor TOML reading into `lib/config.sh` if it gets reused.
**Acceptance:** integration test passes.

### Slice 14 — `allowlist_addon.py` deny-by-default with hostname + suffix-wildcard match
**Outcome:** Proxy reads `BASE_ALLOWLIST` and `EXTRA_ALLOWLIST` env-pointed files at start; allowed hosts pass through, denied hosts return synthetic 403 and are appended to `denied.log`.
**Test (Red):** `tests/integration/allowlist-enforcement.bats` — with allowlist containing `example.com`: `curl https://example.com` returns 200; `curl https://blocked.test` returns 403 from the proxy and `denied.log` contains a `blocked.test` line. With wildcard `*.amazonaws.com`: `curl https://sts.amazonaws.com` allowed, `curl https://amazonaws.com` denied.
**Implementation (Green):** `proxy/allowlist_addon.py` with `def request(flow)` performing exact + suffix-wildcard match, synthetic 403 response on miss, `denied.log` append. `proxy/entrypoint.sh` reads `BASE_ALLOWLIST_FILE` / `EXTRA_ALLOWLIST_FILE` paths from env.
**Refactor:** lift match function so it can be unit-tested in Slice 15.
**Acceptance:** integration test passes.

### Slice 15 — `lib/sandbox.sh` allowlist merge
**Outcome:** Given `auth_mode` and an entry-point's `EXTRA_ALLOWLIST=(host1 host2)` array, `lib/sandbox.sh` writes a merged tmp file and mounts it as the proxy's `EXTRA_ALLOWLIST_FILE`. Output is unioned, deduplicated, wildcards preserved.
**Test (Red):** `tests/unit/allowlist-merge.bats` — call merge function with sample inputs, assert tmp file contains expected lines (sorted, deduped), wildcards preserved verbatim.
**Implementation (Green):** `merge_allowlist` function in `lib/sandbox.sh`; consumed in the run path.
**Refactor:** none expected.
**Acceptance:** unit test passes.

### Slice 16 — End-to-end allowlist enforcement via `lib/sandbox.sh`
**Outcome:** `lib/sandbox.sh run` with an `EXTRA_ALLOWLIST=(github.com)` invocation: `curl https://api.github.com` succeeds, `curl https://blocked.test` returns 403.
**Test (Red):** `tests/integration/allowlist-end-to-end.bats` exercises the full library path (compose run + addon + merged file) rather than addon in isolation.
**Implementation (Green):** mostly wiring already in place from Slices 14/15; this slice closes the gap.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 17 — Per-session audit log directory + `index.json`
**Outcome:** Every `lib/sandbox.sh run` produces `~/.local/state/iso-agent/sessions/<YYYY-MM-DD-HHMMSS>-<entrypoint>/` containing `flows.bin`, `allowlist.frozen.txt`, `denied.log`, `claude-stdout.log`, `index.json` (entrypoint name, args, start/end ISO timestamps, exit code, allowed/denied counts).
**Test (Red):** `tests/integration/audit-log.bats` — run a no-op invocation; assert dir exists with all five files; `jq` on `index.json` returns expected keys; `denied.log` matches denied-request count from a controlled scenario.
**Implementation (Green):** `lib/sandbox.sh` derives session dir, sets it as a bind-mount in the proxy (for flows + denied) and sandbox (for transcript), writes `index.json` post-run.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 18 — `make list-sessions` and `make prune-sessions`
**Outcome:** `make list-sessions` reads `index.json` files into a tab-delimited table; `make prune-sessions DAYS=30` deletes sessions older than N days (default 30).
**Test (Red):** `tests/unit/make-targets.bats::list-sessions` and `::prune-sessions` — with seeded session dirs (some old, some new via `touch -d`), assert list output format and prune deletes only old ones.
**Implementation (Green):** small bash scripts in `lib/sessions.sh` invoked by Make targets.
**Refactor:** none expected.
**Acceptance:** unit tests pass.

### Slice 19 — Claude config persistence opt-in (`PERSIST_CLAUDE_STATE=true`)
**Outcome:** Default: `/home/claude/.claude/` is tmpfs. With `PERSIST_CLAUDE_STATE=true`, `lib/sandbox.sh` attaches a named volume `claude-config-<entrypoint-name>`.
**Test (Red):** `tests/integration/claude-state.bats` — without flag: `touch /home/claude/.claude/marker` in run 1, run 2 does not see it; with flag: run 2 does see it; `make wipe-claude-state <name>` removes it.
**Implementation (Green):** `lib/sandbox.sh` conditional volume; `Makefile` `wipe-claude-state` target.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 20 — `settings.json` baked + `--dangerously-skip-permissions` in entrypoint shim
**Outcome:** Image ships `/home/claude/.claude/settings.json` with `defaultMode: bypassPermissions` and `permissions.allow: ["*"]`; `sandbox/entrypoint.sh` adds `--dangerously-skip-permissions` when invoking `claude`.
**Test (Red):** `tests/integration/permissions.bats` — `cat /home/claude/.claude/settings.json` shows expected fields; with `CLAUDE_BIN` pointing at a stub recording argv, run prints argv containing `--dangerously-skip-permissions`.
**Implementation (Green):** `sandbox/settings.json` file + `Dockerfile.sandbox` `COPY` line; entrypoint flag injection only when invoked command starts with `claude`.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 21 — `bin/iso` dispatcher routes to `entrypoints/<name>.sh`
**Outcome:** `iso refactor foo bar` → `entrypoints/refactor.sh foo bar`; unknown subcommand lists available entry points and exits non-zero.
**Test (Red):** `tests/unit/iso-dispatch.bats` extended — with fixture `entrypoints/probe.sh` (echoes its args), `iso probe a b` prints `a b`; `iso missing` lists available and exits non-zero.
**Implementation (Green):** flesh out `bin/iso` from Slice 1's stub.
**Refactor:** none expected.
**Acceptance:** unit test passes.

### Slice 22 — `entrypoints/scratch.sh` end-to-end
**Outcome:** `iso scratch <dir>` starts a sandbox session with RO `<dir> → /source`, tmpfs `/work`, base allowlist only, `--dangerously-skip-permissions`, stubbed claude binary in tests.
**Test (Red):** `tests/integration/scratch-entrypoint.bats` — with `CLAUDE_BIN` stub, run `iso scratch $(pwd)`; assert: stub was invoked with `--dangerously-skip-permissions`; `/source` was RO; a probe denied host (e.g. `blocked.test`) was blocked; allowed host (e.g. `api.anthropic.com`) was reachable; session dir was created.
**Implementation (Green):** `entrypoints/scratch.sh` — reads `$1` as the source path, calls `lib/sandbox.sh run` with no `EXTRA_ALLOWLIST`.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 23 — `entrypoints/refactor.sh` (git clone + push pattern)
**Outcome:** `iso refactor <git-url>` clones the repo into `/work`, runs claude, pushes a branch back. Uses Dashlane-resolved repo-write PAT. Test uses a local bare repo as the remote.
**Test (Red):** `tests/integration/refactor-entrypoint.bats` — with local bare repo as remote and stubbed `claude` that writes a marker commit, run `iso refactor file:///path/to/bare`; assert: bare repo has a new branch with the marker commit; `EXTRA_ALLOWLIST` included `github.com` (frozen in `allowlist.frozen.txt`).
**Implementation (Green):** `entrypoints/refactor.sh` — `EXTRA_ALLOWLIST=(github.com api.github.com)`, secret resolution for repo-write PAT, pre-flight `git clone`, post-run `git push`.
**Refactor:** none expected.
**Acceptance:** integration test passes against local bare repo.

### Slice 24 — `entrypoints/review-pr.sh` (read-only PAT path)
**Outcome:** `iso review-pr <pr-url>` fetches PR via `gh` with a read-only PAT; pushes are not possible (PAT scope) and not attempted.
**Test (Red):** `tests/integration/review-pr-entrypoint.bats` — with stubbed `gh` returning a known PR diff and stubbed `claude`, run `iso review-pr https://github.com/foo/bar/pull/1`; assert: `gh` was invoked with the right PAT env, claude saw the diff, no push was attempted.
**Implementation (Green):** `entrypoints/review-pr.sh` — `EXTRA_ALLOWLIST=(github.com api.github.com)`, read-only PAT resolved, `gh pr view`-style pre-flight.
**Refactor:** none expected.
**Acceptance:** integration test passes.

### Slice 25 — Remaining Make targets (`build`, `upgrade-claude`)
**Outcome:** `make build` builds both images; `make upgrade-claude VERSION=X.Y.Z` rewrites the pin in `.env` and rebuilds.
**Test (Red):** `tests/unit/make-targets.bats::build` and `::upgrade-claude` — `make build` exits 0 (mocked docker via PATH stub); `make upgrade-claude VERSION=9.9.9` mutates `.env` and shells `make build`.
**Implementation (Green):** Makefile targets.
**Refactor:** none expected.
**Acceptance:** unit tests pass.

### Slice 26 — README documenting setup, security model, writing entry points
**Outcome:** `README.md` covers: prerequisites (Colima, Dashlane CLI, bats), `make build` first-run, security model (FS, secrets, network triple isolation per Decision 1), how to write a new entry point (example skeleton + how to declare allowlist additions and required secrets), how to inspect sessions (`make list-sessions`, `mitmproxy --rfile`), troubleshooting (CA rotation, cache wipe).
**Test (Red):** `tests/unit/readme.bats` — assert README contains required section headings; assert all referenced Make targets exist; assert example skeleton for a new entry point is syntactically valid bash (`bash -n`).
**Implementation (Green):** `README.md`.
**Refactor:** none expected.
**Acceptance:** unit test passes; README readable and complete.

## Deferred (out of scope)
| Item | Why deferred | Related decision |
|------|--------------|------------------|
| MCP server support inside sandbox | Own design problem (which servers, their network needs, secrets, lifecycle); blurs v1 boundary. Add when a concrete MCP need surfaces. | Decision 13 |
| Method-level / path-level allowlist scoping | v1 uses hostname-only matching; getting hostnames right is enough security work. Add if a real misuse pattern shows up. | Decision 11 |
| Multi-arch / x86 image support | Assumed Apple Silicon / linux/arm64 single-arch. Add if Colima is ever started with `--arch x86_64`. | Q16 default |
| CI / pre-push hooks running `make test` | Local-only project for v1; no GitHub Actions, no pre-commit hooks. | Q16 default |
| Resource limits (`--cpus` / `--memory` caps) on the sandbox | None set in v1; add if a runaway Claude session ever pegs the host. | Q16 default |
| Init system inside container (`tini` / `dumb-init`) | Sessions are short-lived `compose run --rm`; PID 1 = entrypoint is fine. Add if zombies/signal-handling issues surface. | Q16 default |
| Image versioning beyond `:latest` | `:latest` tags for v1; switch to `:dev-<sha>` if reproducibility ever matters. | Q16 default |

## Open Questions
- None. All grilled branches resolved into Decisions or Deferred. If something surprising surfaces during Slice 1–5 (e.g. Colima networking quirks with `internal: true` and `compose run` lifecycle, or `dcli` non-interactive auth requiring an unlock step the resolver doesn't handle), capture it as a new Decision via a follow-up grilling round before continuing.
