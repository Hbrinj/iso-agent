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
    # `command -v docker` is the cheap probe; daemon liveness comes from
    # the build itself failing fast if the engine is down.
    if ! command -v docker >/dev/null 2>&1; then
        skip "docker not available"
    fi
    # Resolve the pinned version from .env so version-match assertions
    # don't hard-code a string and drift on every upgrade.
    # `-f2-` (not `-f2`) preserves any future values that contain `=`
    # — semver doesn't, but the parsing helper should be stable.
    PINNED_VERSION="$(grep -E '^CLAUDE_CODE_VERSION=' "${REPO_ROOT}/.env" | cut -d= -f2-)"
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

@test "git is installed" {
    run docker run --rm iso-agent-sandbox:latest git --version
    [ "${status}" -eq 0 ]
}

@test "gh is installed" {
    run docker run --rm iso-agent-sandbox:latest gh --version
    [ "${status}" -eq 0 ]
}

@test "curl is installed" {
    run docker run --rm iso-agent-sandbox:latest curl --version
    [ "${status}" -eq 0 ]
}

@test "jq is installed" {
    run docker run --rm iso-agent-sandbox:latest jq --version
    [ "${status}" -eq 0 ]
}

@test "ripgrep (rg) is installed" {
    run docker run --rm iso-agent-sandbox:latest rg --version
    [ "${status}" -eq 0 ]
}

@test "node is installed" {
    run docker run --rm iso-agent-sandbox:latest node --version
    [ "${status}" -eq 0 ]
}

@test "python3 is installed" {
    run docker run --rm iso-agent-sandbox:latest python3 --version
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
