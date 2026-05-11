#!/usr/bin/env bash
# sandbox/entrypoint.sh — image ENTRYPOINT shim.
#
# Slice 2 scope: bare `exec "$@"` so `docker run --rm iso-agent-sandbox
# <cmd>` behaves like a transparent shell wrapper. Slice 5 extends this
# to install the mitmproxy CA before exec-ing the user command; Slice
# 12 extends it to read /run/secrets/* into env; Slice 20 wires the
# `--dangerously-skip-permissions` flag for `claude` invocations.
#
# Strict mode is non-negotiable — every shell script in this repo runs
# with errexit + nounset + pipefail. Fail loud, never silent.
set -euo pipefail

# `exec "$@"` replaces this shell with the user's command so PID 1 is
# the user process (clean signal delivery on `docker stop`, no shell
# layer between the engine and the workload). When no command is
# supplied, fall back to an interactive bash so `docker run -it
# iso-agent-sandbox` drops the operator into a shell rather than
# silently exiting.
if [[ $# -eq 0 ]]; then
    exec bash
fi
exec "$@"
