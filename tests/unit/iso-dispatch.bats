#!/usr/bin/env bats
# Unit tests for bin/iso dispatcher.
#
# Slice 1 scope: the stub only validates argv. No-args -> usage to stderr;
# unknown entrypoint -> "unknown entrypoint" to stderr. Both must exit
# non-zero. Slice 21 will extend this file with real dispatch tests.

# `run --separate-stderr` requires bats-core 1.5+; assert before any load.
bats_require_minimum_version 1.5.0

load '../lib-test'

setup() {
    ISO="$(repo_root)/bin/iso"
}

@test "iso with no args exits non-zero" {
    run "${ISO}"
    [ "${status}" -ne 0 ]
}

@test "iso with no args prints Usage: to stderr" {
    run --separate-stderr "${ISO}"
    [ "${status}" -ne 0 ]
    [[ "${stderr}" == *"Usage:"* ]]
}

@test "iso with no args mentions <entrypoint> placeholder in usage" {
    run --separate-stderr "${ISO}"
    [ "${status}" -ne 0 ]
    [[ "${stderr}" == *"<entrypoint>"* ]]
}

@test "iso with unknown entrypoint exits non-zero" {
    run "${ISO}" unknown-thing
    [ "${status}" -ne 0 ]
}

@test "iso with unknown entrypoint reports 'unknown entrypoint' on stderr" {
    run --separate-stderr "${ISO}" unknown-thing
    [ "${status}" -ne 0 ]
    [[ "${stderr}" == *"unknown entrypoint"* ]]
}
