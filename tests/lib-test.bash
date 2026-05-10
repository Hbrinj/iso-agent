# tests/lib-test.bash — shared bats test helpers.
#
# Sourced by .bats files via `load '../lib-test'` (bats strips the .bash
# extension automatically). Slice 1 keeps this near-empty; later slices
# will add assert helpers, fixture-PATH setup, and stub-binary plumbing
# (per Decision 17: stub `dcli`, `security`, `gh`, `git`, `claude` from
# tests/fixtures/bin/ prepended to PATH).

# Resolve the repo root from any test file. Tests load this helper, so
# BATS_TEST_DIRNAME inside helpers expands to the loader's directory at
# call time. Wrap in a subshell so the cd cannot leak to callers if
# this is ever invoked outside command substitution.
repo_root() {
    ( cd "${BATS_TEST_DIRNAME}/.." && pwd )
}
