# iso-agent Makefile
#
# Slice 1 wires only the test runners. Build / upgrade-claude / rotate-ca
# / prune-sessions / list-sessions / wipe-claude-state targets land in
# later slices (Decision 16, slice list in tasks/claude-code-isolated-sandbox.md).
#
# `bats-core` is a host dependency (Decision 17). Install via:
#   brew install bats-core
# or pin via asdf.

SHELL := /usr/bin/env bash
.SHELLFLAGS := -eu -o pipefail -c

BATS ?= bats
TESTS_DIR := tests
UNIT_DIR := $(TESTS_DIR)/unit
INTEGRATION_DIR := $(TESTS_DIR)/integration

.PHONY: test test-unit test-integration

test: test-unit test-integration

test-unit:
	@command -v $(BATS) >/dev/null 2>&1 || { \
		echo "error: '$(BATS)' not found on PATH. Install bats-core: brew install bats-core" >&2; \
		exit 127; \
	}
	@if compgen -G "$(UNIT_DIR)/*.bats" >/dev/null; then \
		$(BATS) $(UNIT_DIR); \
	else \
		echo "no unit tests found in $(UNIT_DIR) — skipping"; \
	fi

test-integration:
	@command -v $(BATS) >/dev/null 2>&1 || { \
		echo "error: '$(BATS)' not found on PATH. Install bats-core: brew install bats-core" >&2; \
		exit 127; \
	}
	@if compgen -G "$(INTEGRATION_DIR)/*.bats" >/dev/null; then \
		$(BATS) $(INTEGRATION_DIR); \
	else \
		echo "no integration tests found in $(INTEGRATION_DIR) — skipping"; \
	fi
