# tests/lib-test.bash — shared bats test helpers.
#
# Sourced by .bats files via `load '../lib-test'` (bats strips the .bash
# extension automatically). Slice 1 keeps this near-empty; later slices
# will add assert helpers, fixture-PATH setup, and stub-binary plumbing
# (per Decision 17: stub `dcli`, `security`, `gh`, `git`, `claude` from
# tests/fixtures/bin/ prepended to PATH).

# Resolve the repo root. Anchored to this helper's own location so it is
# correct regardless of which subdirectory the calling .bats file lives
# in (tests/unit, tests/integration, or future siblings). Subshell guard
# keeps the cd from leaking to callers.
repo_root() {
    ( cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd )
}
