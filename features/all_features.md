# All Features

<!-- Merged column convention: "—" while a feature is In Review; ISO date (YYYY-MM-DD) once merged. -->
<!-- Multi-slice features remain "In Review" until ALL slices have merged; per-slice progress lives in features/<feature>.checkpoint.md. -->

| Feature | Branch | Summary | Status | Merged |
|---------|--------|---------|--------|--------|
| claude-code-isolated-sandbox | feature/claude-code-isolated-sandbox | Local, isolated environment for running Claude Code with full auto-approved permissions, where the human controls entry points (FS + secrets + network triple isolation via Colima + mitmproxy). | In Review | — |
| ci-runners | feature/ci-runners | GitHub Actions CI workflow with three parallel jobs (lint via shellcheck, test-unit, test-integration) on pinned ubuntu-24.04, plus branch protection on main. | Merged | 2026-05-10 |
