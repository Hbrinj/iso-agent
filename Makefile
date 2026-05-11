# iso-agent Makefile
#
# Slice 1 wired the test runners; Slice 2 adds `build-sandbox`. Build
# (combined) / upgrade-claude / rotate-ca / prune-sessions /
# list-sessions / wipe-claude-state targets land in later slices
# (Decision 16, slice list in tasks/claude-code-isolated-sandbox.md).
#
# `bats-core` is a host dependency (Decision 17). Install via:
#   brew install bats-core
# or pin via asdf.

SHELL := /usr/bin/env bash
.SHELLFLAGS := -eu -o pipefail -c

# Pinned build-time versions live in .env (single source of truth, also
# consumed by compose.yml in Slice 4). `-include` (soft include) so a
# missing .env doesn't break unrelated targets like `make test-unit` on
# a fresh clone — the `build-sandbox` recipe asserts non-empty
# CLAUDE_CODE_VERSION itself.
-include .env
export

BATS ?= bats
TESTS_DIR := tests
UNIT_DIR := $(TESTS_DIR)/unit
INTEGRATION_DIR := $(TESTS_DIR)/integration

SANDBOX_IMAGE ?= iso-agent-sandbox:latest

.PHONY: test test-unit test-integration check-bats build-sandbox

test: test-unit test-integration

check-bats:
	@command -v $(BATS) >/dev/null 2>&1 || { \
		echo "error: '$(BATS)' not found on PATH. Install bats-core: brew install bats-core" >&2; \
		exit 127; \
	}

test-unit: check-bats
	@if compgen -G "$(UNIT_DIR)/*.bats" >/dev/null; then \
		$(BATS) $(UNIT_DIR); \
	else \
		echo "no unit tests found in $(UNIT_DIR) — skipping"; \
	fi

test-integration: check-bats
	@if compgen -G "$(INTEGRATION_DIR)/*.bats" >/dev/null; then \
		$(BATS) $(INTEGRATION_DIR); \
	else \
		echo "no integration tests found in $(INTEGRATION_DIR) — skipping"; \
	fi

# build-sandbox — produce iso-agent-sandbox:latest from Dockerfile.sandbox.
#
# CLAUDE_CODE_VERSION arrives via the `include .env` above. We assert
# non-empty here so a corrupted or missing .env fails the build with a
# clearer message than Docker would.
build-sandbox:
	@if [ -z "$(CLAUDE_CODE_VERSION)" ]; then \
		echo "error: CLAUDE_CODE_VERSION is unset; check .env" >&2; \
		exit 1; \
	fi
	docker build \
		--build-arg CLAUDE_CODE_VERSION=$(CLAUDE_CODE_VERSION) \
		-t $(SANDBOX_IMAGE) \
		-f Dockerfile.sandbox \
		.
