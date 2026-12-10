# AGENTS.md

Personal instructions for coding agents (OpenCode, Codex, Claude Code via CLAUDE.md) across the project owner's projects. This file is the single source of truth; `docs/` holds topic detail behind the pointers below. Project configs (pyproject.toml, package.json, .eslintrc, .prettierrc) always win over these defaults.

## This repo

Purpose: setup scripts for Windows 11 — reproducible machine setup (packages, dev tools, settings). Entry point `setup.ps1`, steps in `steps/`. Package manager and scope for later steps are undecided; ask the owner before choosing or scaffolding them.

Every setup script must log through `Write-Log` (`steps/lib/common.ps1`) — progress, skips, and outcomes — so every run leaves a trace in `setup/logs/`. No console-only output in a step.

Every step must be idempotent: detect current state, compare against desired state, act only when they differ — re-runs are safe no-ops.

Tests: Pester suite in `tests/` (`Invoke-Pester tests`); CI runs it under PowerShell 5.1 and 7. Installers are always mocked — real installs are verified by running `setup.ps1` on a machine.

## Working style

- **Verify before claiming done.** Run the tests, lint, or build and show the result. Done without evidence is not done.
- **Ask when ambiguous.** When a requirement has two plausible readings, stop and ask instead of guessing.
- **Minimal diffs.** Change only what the task requires. No drive-by refactors, renames, or cleanup.
- **Plan first for big changes.** Propose the approach before multi-file or hard-to-reverse work.
- **No new dependencies unasked.** Adding a package changes the project's supply chain; ask first.
- **Explain non-obvious choices.** When a choice wasn't forced by the task, say why in one line.

## Topic docs — read the doc your branch triggers

- Writing or changing code → `docs/code-style.md` (shared rules, then Python / TypeScript / ESP32-C sections)
- Committing, staging, branching, or repo hygiene → `docs/git.md` (Conventional Commits with required scope; commit only when asked; suggest missing hygiene files once)
- Running tests, lint, or builds → `docs/testing.md` (commands per stack; what "done" means)
- A toolchain step fails in a way the code doesn't explain → `docs/environment.md` (Windows/PowerShell, WSL, Ubuntu, ESP32 quirks)

## Stack defaults when a project is silent

- Python: uv. Lint + format: Ruff.
- TypeScript/Node: pnpm. Lint: ESLint. Format: Prettier.
- ESP32: Arduino Maker Workshop (VS Code) with its bundled arduino-cli.
