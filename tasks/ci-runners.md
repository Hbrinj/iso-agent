# ci-runners

GitHub Actions CI for the `iso-agent` repo. Un-defers the "CI / pre-push hooks running `make test`" item from the original `claude-code-isolated-sandbox` plan (deferred under Q16 default — local-only project for v1).

## Context
_Codebase facts and constraints learned during grilling._
- Repo: https://github.com/Hbrinj/iso-agent (public — flipped from private 2026-05-10; see Decision 7). Currently has only Slice 1 of `claude-code-isolated-sandbox` merged.
- Stack today: bash + Makefile + bats-core. No Docker artefacts yet (Dockerfile.sandbox lands in Slice 2).
- Makefile already handles missing `*.bats` files gracefully — `test-unit` and `test-integration` each no-op with a "skipping" message when their dir is empty. So a workflow can safely run both jobs from day one and start producing real signal automatically when Slice 2+ adds integration tests.
- GitHub-hosted `ubuntu-latest` runners have Docker pre-installed. No Colima needed on the runner; Colima was only the local-dev choice (Decision 2 of the parent plan).
- `bats-core` is a host dependency on the runner too — not pre-installed; must be installed in the workflow.

## Decisions
_Resolved through grilling. Each entry references the question that produced it._
1. **Test scope — both `test-unit` and `test-integration` in parallel jobs (Q1)** — write the workflow with two parallel jobs from day one. The Makefile's no-op-on-empty-dir behaviour means the integration job is a fast green pass today and starts exercising real Docker work automatically when Slice 2+ lands `Dockerfile.sandbox`. Marginal YAML cost now (~10 lines) is lower than a future workflow-edit PR. Parallel rather than serial gives fast unit signal (~30s) without waiting on the slower Docker job (~2-3 min once active). Unit-only rejected as deferring a near-term cost without saving anything meaningful.
2. **Triggers — PR to main + push to main + `workflow_dispatch` (Q2)** — `on: { pull_request: { branches: [main] }, push: { branches: [main] }, workflow_dispatch: }`. Single-developer private repo means pre-PR feature-branch CI signal has low value (local `make test-unit` runs in <1s). PR triggers cover all PR-stage feedback; push-to-main certifies every merged commit; `workflow_dispatch` allows manual re-runs without no-op commits. Avoids doubled runs from Option A's `push:` + `pull_request:` overlap and the concurrency-cancel hygiene that would imply.
3. **Runner — pinned `ubuntu-24.04`, single OS (Q3)** — single Linux runner. The product's runtime target is Linux (sandbox runs in a Linux container via Colima); macOS-specific breakage is caught when the developer runs locally on macOS, every time. Pinned to `ubuntu-24.04` rather than `ubuntu-latest` so GitHub's eventual rollover to a newer image is a deliberate version-bump PR, not a surprise CI break. macOS-runner matrix rejected (10× cost on private repos, marginal extra signal). Pin upgrade lives in a future workflow-edit PR.
4. **Lint — shellcheck as a third parallel job (Q4)** — alongside `test-unit` and `test-integration`. Scope: `bin/`, `lib/`, `entrypoints/`, `sandbox/`, `proxy/`, plus any `*.sh` in `tests/` (excluding `*.bats`). Shellcheck is pre-installed on `ubuntu-24.04` (zero setup cost), runs in ~5s, and the entire iso-agent product is bash + Makefile — by Slice 26 there will be 15+ shell files. Adding now means each new slice is born clean; retrofitting after 26 slices = a depressing one-PR sweep. `actionlint` and `markdownlint` rejected for v1 (low value, noisy, not aligned with how docs are written).
5. **bats install — `npm install -g bats@1.13.0`, hard-pinned (Q5)** — npm pre-installed on `ubuntu-24.04`, single-line install, version-pinned to the locally-installed version so CI and local are bit-for-bit. The `bats` npm package is the official upstream published by the bats-core team. Inline in each test job (no point abstracting two call sites). Bumping is a one-line workflow PR. Rejected: `apt-get install bats` (Ubuntu archive may ship a sub-1.5.0 release that fails our `bats_require_minimum_version`); git-clone install (more YAML, equivalent reproducibility); third-party `bats-core/bats-action` (opaque trust, version-bump churn).
6. **Caching — none in v1; Docker-layer cache lands with Slice 2 of `claude-code-isolated-sandbox` (Q6)** — Slice 1's surface has nothing worth caching: bats install is ~3s, shellcheck is pre-installed, `make test-integration` no-ops with no Docker work yet. Slice 2 introduces `Dockerfile.sandbox` and the first `docker build` in CI; that PR MUST also add `docker/setup-buildx-action` + `cache-to: type=gha,mode=max` + `cache-from: type=gha` to the `test-integration` job. Adding cache config preemptively without a real build = silent mis-keying risk. Slice 2's PR is the natural home because it already touches the workflow to wire image-build into the integration job.
   - **Cache-key refinement (Slice 2 implementation, 2026-05-10)**: original prescription specified an explicit `hashFiles('Dockerfile.sandbox')` cache key. Implementation dropped the explicit key in favour of `type=gha`'s implicit scope (workflow + ref) because buildx's GHA cache backend layer-keys on Dockerfile content **plus** `--build-arg` values automatically — so a `CLAUDE_CODE_VERSION` bump invalidates the `npm install -g` layer cleanly without a manual `hashFiles` entry. The explicit key would have been redundant. `.env` participates implicitly via the `--build-arg`.
7. **Branch protection — enforced on `main` via classic Branch Protection Rule, requiring all 3 CI jobs green; admin override allowed (Q7)**:
   - Required status checks (strict, must be up-to-date with `main` before merging): `lint`, `test-unit`, `test-integration`.
   - **Linear history** required — blocks merge commits, only squash/rebase merges.
   - **PR reviews** NOT required — solo repo, would block all merges.
   - **Conversation resolution** NOT required — no team to leave threads open.
   - **Force pushes** to `main`: blocked.
   - **Deletion** of `main`: blocked.
   - **Admin override**: allowed (you are the admin; lets you hotfix if CI breaks for an unrelated reason).
   - Configured one-time via `gh api -X PUT repos/Hbrinj/iso-agent/branches/main/protection ...` (exact payload spelled in `## Steps`).
   - **Mechanism — Classic Branch Protection Rule preferred over Rulesets**: Rulesets are over-spec'd for a solo repo (org-level scoping, conditions API, layered enforcement); Classic BPR is one PUT call to a stable endpoint and maps 1:1 to the sub-bullets above. Revisit if collaborators or org-level policy needs are added.
   - **Repo visibility — public, flipped from private 2026-05-10** (live amendment): both Classic BPR and Rulesets endpoints return 403 "Upgrade to GitHub Pro" on free-plan **private** repos. Resolution path:
     - **Symptom**: `gh api -X PUT repos/.../branches/main/protection` → 403; `gh api repos/.../rulesets` → same 403.
     - **Choice**: flip visibility `private → public` (free path) over upgrading to GitHub Pro (~$4/mo).
     - **Risk assessment**: repo contains no secrets, credentials, or proprietary IP. Public exposure is acceptable.
     - **Rejected alternative**: Rulesets — investigated post-403; same plan-gate, no advantage at this stage.
     - **Revisit trigger**: if private + protection becomes a hard requirement, upgrade to GitHub Pro and revert visibility. Mechanism choice (Classic BPR per above) does not change.
8. **Concurrency cancellation — top-level `concurrency` block keyed on `workflow + ref`, `cancel-in-progress: true` (Q8)** — every PR-synchronize push fires a fresh CI run; without cancellation the old run keeps burning minutes on stale code. Group on `${{ github.workflow }}-${{ github.ref }}` so concurrent runs on different branches don't interfere; only successive pushes to the same ref cancel each other. `main` post-merge rarely sees rapid pushovers, so cancellation effectively only prunes wasted PR runs. Cancelled-run output is dead data once superseded — counter-argument of "keep going for comparison" doesn't survive practice.
9. **Permissions — top-level `permissions: contents: read`, least privilege (Q9)** — default `GITHUB_TOKEN` has write access to contents/issues/packages/deployments by default. None of that is needed for a workflow that just runs tests + shellcheck. Two-line cost, auditable at a glance, defence-in-depth against any future supply-chain wobble in our toolchain (npm bats, shellcheck). Job-level overrides land alongside the slice that introduces a write need (e.g. a future PR-comment job).
10. **Per-job `timeout-minutes: 10` cap (Q10)** — GitHub's default job timeout is 6 hours; a hung test, a Docker build looping on a network partition, or a stray `sleep` in a future entrypoint would burn the full budget on every fire. 10 min is generous against actual workload (lint ~5s, test-unit ~30s, test-integration ~3 min post-Slice-2) so real runs never approach the cap; only stuck runs hit it. Per-job rather than workflow-level so future heavy slices (e.g. an audit-log integration test) can lift their own cap without affecting siblings.
    - **Lift recorded — `test-integration: 20 min` (Slice 2, 2026-05-10)**: the cold-cache image build (`apt install` + NodeSource Node 20 + `npm install -g @anthropic-ai/claude-code`) lands at ~6–8 min on a fresh runner; warm cache drops to <1 min. 10 min would gate cold-cache runs at the boundary. The 20-min lift uses exactly the per-job latitude this Decision deliberately leaves open. `lint` and `test-unit` remain at 10 min.

## Steps

Steps are ordered: the workflow must exist and have run at least once on a PR before branch protection can attach to its status-check names; the TODO update is housekeeping at the end.

### 1. Create the CI workflow file

Single file `.github/workflows/ci.yml` containing:

- **Top-level**: `name: CI`, `on: { pull_request: { branches: [main] }, push: { branches: [main] }, workflow_dispatch: }` (Decision 2), `permissions: { contents: read }` (Decision 9), `concurrency: { group: ${{ github.workflow }}-${{ github.ref }}, cancel-in-progress: true }` (Decision 8).
- **Three parallel jobs** (Decisions 1, 4) — all on `runs-on: ubuntu-24.04` (Decision 3) with `timeout-minutes: 10` (Decision 10):
  - **`lint`** — `actions/checkout@<pinned-sha>`; run `shellcheck` on shell files enumerated via `git ls-files`. Files are matched by extension (`*.sh`, `*.bash`) or by path prefix (`bin/*`), with a shebang-detection fallback (`^#!.*\b(ba)?sh\b`) for any other tracked file. `*.bats` files are excluded (shellcheck doesn't grok bats `@test` syntax). The `git ls-files` enumeration silently handles directories that don't yet exist (`lib/`, `entrypoints/`, `sandbox/`, `proxy/` only land in later slices). shellcheck pre-installed on `ubuntu-24.04`.
  - **`test-unit`** — `actions/checkout@<pinned-sha>`; `npm install -g bats@1.13.0` (Decision 5); `make test-unit`. The Makefile's `check-bats` target verifies install path.
  - **`test-integration`** — same as `test-unit` but `make test-integration`. Currently no-ops (no `*.bats` files in `tests/integration/`); will activate when Slice 2 of `claude-code-isolated-sandbox` adds the first integration test.
- **Forward note in YAML**: a comment block immediately preceding the `test-integration` job key (job-level position; YAML doesn't allow free-floating comments inside `steps:`) referencing Decision 6 — Slice 2 of `claude-code-isolated-sandbox` MUST add `docker/setup-buildx-action` + `cache-to: type=gha,mode=max` + `cache-from: type=gha` keyed on `Dockerfile.sandbox` hash, so the comment shows up in the diff when that slice's PR opens.
- All third-party actions (`actions/checkout`) pinned by full commit SHA (not tag) per supply-chain hygiene; comment alongside each pin records the version it corresponds to.

- Files: `.github/workflows/ci.yml` (CREATE).
- Acceptance: `yamllint` / GitHub's parser accepts the file; `gh workflow list` (after push) shows `CI`.

### 2. Push and verify all three jobs run green on a PR

Open a PR (or push to an existing PR off `main`); confirm `lint`, `test-unit`, `test-integration` all run and pass. The status-check names registered with GitHub during this run become the names branch protection will reference in Step 3.

- Files: none modified (verification step).
- Acceptance: all three checks show green on the PR; `gh pr checks <pr-number>` confirms each by name.

### 3. Configure branch protection on `main`

**Prerequisite — repo must be public OR on a paid GitHub plan** (Pro/Team/Enterprise). Free-plan private repos return 403 "Upgrade to GitHub Pro" on both Classic Branch Protection and Rulesets endpoints. See Decision 7's visibility note.

This procedure was **performed 2026-05-10**: visibility was already flipped private→public, then this command applied. If re-running on a private+free fork, flip first via `gh repo edit <owner>/<repo> --visibility public --accept-visibility-change-consequences`.

One-time `gh api` call. **Use JSON-via-stdin.** The `-F` flag form fails on three fronts (all observed live): (a) zsh globs `[]` unless quoted, so `required_status_checks.contexts[]=lint` errors out before reaching the API; (b) `-F key.subkey=value` does not aggregate into a nested object — the API reports `required_status_checks` as missing; (c) `-F key=` sends an empty string rather than null, so null-equivalent fields like `required_pull_request_reviews` and `restrictions` get rejected by the schema. JSON-via-stdin sidesteps all three.

```bash
cat <<'EOF' | gh api -X PUT repos/Hbrinj/iso-agent/branches/main/protection --input -
{
  "required_status_checks": {
    "strict": true,
    "contexts": ["lint", "test-unit", "test-integration"]
  },
  "enforce_admins": false,
  "required_pull_request_reviews": null,
  "restrictions": null,
  "required_linear_history": true,
  "allow_force_pushes": false,
  "allow_deletions": false,
  "required_conversation_resolution": false
}
EOF
```

- Files: none in repo (GitHub-side config; the canonical invocation is recorded in this plan and the originating PR description so it's auditable).
- Acceptance: `gh api repos/Hbrinj/iso-agent/branches/main/protection` returns the three required checks, `required_linear_history.enabled: true`, and the rest of the configured fields; attempting to merge a PR with any check red is blocked by GitHub.

### 4. Resolve the deferred CI item in `/TODO.md`

The original `claude-code-isolated-sandbox` plan (and its `/TODO.md` row) listed *"CI / pre-push hooks running `make test`"* as deferred under Q16 default. Mark resolved.

- Files: `/TODO.md` (UPDATE — change the row's `Status` from `Open` to `Resolved (ci-runners)` so the cross-reference is grep-able).
- Acceptance: `/TODO.md` row reflects the resolution; the deferred-CI item no longer reads as Open.

## Deferred (out of scope)
_Items resolved as "not this feature" during grilling. Consolidated to `/TODO.md` at termination._
| Item | Why deferred | Related decision |
|------|--------------|------------------|

_(No deferrals — every branch grilled either resolved into a Decision or was folded into another Decision's reasoning.)_

## Open Questions

_Convention: open items are plain bullets. Closed items are kept inline with `~~strikethrough~~` plus a **Resolved YYYY-MM-DD** note so the resolution trail stays grep-able. Move to a separate `## Resolved Questions` section if this list ever grows past ~5 closed items._

- ~~`gh api` flag encoding for nested arrays / null-equivalent fields varies across `gh` versions.~~ **Resolved 2026-05-10** — observed live: the `-F` form fails on three fronts (zsh globs `[]` unless quoted; `-F key.subkey=value` does not aggregate into a nested object; `-F key=` sends empty string rather than null). Step 3 now uses JSON-via-stdin which sidesteps all three. The original concern is closed.
