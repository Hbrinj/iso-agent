#!/usr/bin/env bats
# Integration tests for the sandbox image build (Slice 2).
#
# Asserts:
#   - `make build-sandbox` exits 0
#   - The built image runs as the non-root `claude` user (UID 1000)
#   - The lean toolkit (Decision 7) is present: git, gh, curl, jq,
#     ripgrep, node, python3
#   - Claude Code is pinned via CLAUDE_CODE_VERSION and reachable
#   - The ENTRYPOINT shim execs arbitrary commands cleanly
#
# Requires: docker daemon reachable, Dockerfile.sandbox + .env present.
# Image is tagged `iso-agent-sandbox:latest`; no cleanup between tests so
# the build cache is warm for the assertions that follow.

bats_require_minimum_version 1.5.0

load '../lib-test'

setup_file() {
    REPO_ROOT="$(repo_root)"
    export REPO_ROOT
    if ! command -v docker >/dev/null 2>&1; then
        skip "docker CLI not available"
    fi
    if ! docker info >/dev/null 2>&1; then
        skip "docker daemon not reachable"
    fi
    # Resolve the pinned version from .env via `source` rather than
    # `grep | cut` so trailing comments / whitespace don't bite later
    # (e.g. `CLAUDE_CODE_VERSION=2.1.138  # bump`). The subshell isolates
    # the source so we don't pollute the bats env beyond what we export.
    PINNED_VERSION="$(set +u; . "${REPO_ROOT}/.env"; printf '%s' "${CLAUDE_CODE_VERSION}")"
    export PINNED_VERSION
}

setup() {
    cd "${REPO_ROOT}"
}

@test "make build-sandbox exits 0" {
    run make build-sandbox
    [ "${status}" -eq 0 ]
}

@test "image runs as user 'claude'" {
    run docker run --rm iso-agent-sandbox:latest whoami
    [ "${status}" -eq 0 ]
    [ "${output}" = "claude" ]
}

@test "image runs with UID 1000" {
    run docker run --rm iso-agent-sandbox:latest id -u
    [ "${status}" -eq 0 ]
    [ "${output}" = "1000" ]
}

@test "lean toolkit is installed (git, gh, curl, jq, rg, node, python3)" {
    # Collapsed from one container-spawn per tool — `docker run` startup
    # alone was ~1s × 7 binaries on a cold cache. One shell, one loop,
    # one assertion. Failure message names the missing binary.
    run docker run --rm iso-agent-sandbox:latest bash -c '
        set -e
        for t in git gh curl jq rg node python3; do
            command -v "$t" >/dev/null || { echo "missing: $t" >&2; exit 1; }
        done
    '
    [ "${status}" -eq 0 ]
}

@test "claude --version exits 0 and matches the pinned version" {
    run docker run --rm iso-agent-sandbox:latest claude --version
    [ "${status}" -eq 0 ]
    # `claude --version` prints e.g. `2.1.138 (Claude Code)` — accept any
    # output that starts with the pinned version string. Loose enough to
    # survive upstream output-format tweaks, strict enough to fail if the
    # pin drifts.
    [[ "${output}" == "${PINNED_VERSION}"* ]]
}

@test "WORKDIR is /work and owned by claude" {
    # /work must exist and be writable by claude — Slice 6 will mount a
    # tmpfs over it, but Slice 2 needs the dir itself to land with the
    # right ownership so non-tmpfs runs don't EPERM.
    run docker run --rm iso-agent-sandbox:latest bash -c 'pwd && touch /work/marker && ls /work/marker'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"/work"* ]]
    [[ "${output}" == *"/work/marker"* ]]
}

@test "entrypoint execs arbitrary commands via exec \"\$@\"" {
    # Confirms the shim is in place and doesn't swallow argv. If the
    # entrypoint were missing or broken, `echo from-entrypoint` would
    # either error or print something else.
    run docker run --rm iso-agent-sandbox:latest echo from-entrypoint
    [ "${status}" -eq 0 ]
    [ "${output}" = "from-entrypoint" ]
}
