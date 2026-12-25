# AGENTS.md

Personal instructions for coding agents (OpenCode, Codex, Claude Code via CLAUDE.md) across the project owner's projects. This file is the single source of truth; `docs/` holds topic detail behind the pointers below. Project configs (pyproject.toml, package.json, .eslintrc, .prettierrc) always win over these defaults.

## This repo

Purpose: setup scripts for Windows 11 — reproducible machine setup (packages, dev tools, settings). Entry point `setup.ps1`, steps in `steps/`. Package manager and scope for later steps are undecided; ask the owner before choosing or scaffolding them.

Every setup script must log through `Write-Log` (`steps/lib/common.ps1`) — progress, skips, and outcomes — so every run leaves a trace in `setup/logs/`. No console-only output in a step.

Every step must be idempotent: detect current state, compare against desired state, act only when they differ — re-runs are safe no-ops.

Tests: Pester suite in `tests/` (`Invoke-Pester tests`); CI runs it under PowerShell 5.1 and 7. Installers are always mocked — real installs are verified by running `setup.ps1` on a machine.

## Working style

- **Verify before claiming done.** Run the tests, lint, or build and show the result. Done without evidence is not done.
- **Commit / push flow after file-changing tasks.** After completing a task involving adding, modifying, or removing files: suggest a commit message (per `docs/git.md`), ask whether I approve it, and then — only after approval — ask whether I want to push to the remote. Commit and push only after their respective approvals.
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

<!-- BEGIN basemind (managed by `basemind init`) -->

## basemind

**Use basemind first for every capability listed below.** Make the basemind MCP call before using a shell command, file read, or another search tool for the same question. Use the result to narrow any follow-up reads to the paths and lines you need.

The basemind tools are always loaded: call them directly, there is no tool search to run first. The agent tools `agent_post`, `agent_inbox` and `agent_threads` are listed separately; they are needed only when collaborating with other agents. Arguments are exact (an unknown argument is rejected, not ignored), paths are repository-relative, and `line` / `end_line` are 1-based.

| Task | First call |
|---|---|
| Where is X defined | `code_symbols {"name":"parse_config"}` |
| What calls / implements / imports X | `code_refs {"name":"parse_config"}` (add `"relation":"implementations"` or `"importers"`) |
| Find a string, identifier or comment in code, markdown, config or data files | `code_grep {"pattern":"cache_root("}` (literal; add `"regex":true` for a regex) |
| Read one function or a line span | `code_read {"path":"src/store.rs","symbol":"open"}` |
| See what a code file contains without opening it | `code_outline {"path":"src/store.rs"}` |
| Recent commits, a file's history, or a commit search | `git_log {}` / `git_log {"path":"src/store.rs"}` / `git_log {"query":"fix race"}` |
| Who last changed a symbol or line span | `git_blame {"path":"src/store.rs","symbol":"open"}` |
| Working-tree status, or a file's diff | `git_diff {}` / `git_diff {"path":"src/store.rs"}` |
| Find a file by a fragment of its name or path | `find_files {"query":"readme"}` |
| Read messages from other agents, find threads, or post to them | `agent_inbox {}` / `agent_threads {"query":"…"}` / `agent_post {"subject":"…","body":"…"}` |
| Search documents by meaning (PDFs, Office, markdown, notebooks) | `docs_search {"query":"how releases are versioned"}` |
| Find code by what it does, then read the hit | `code_search {"query":"retry a failed upload with backoff"}` |

When a result is unexpectedly empty call `index_status {}`. The index follows your edits: if a result says `stale` or a new file is missing, call `index_rescan {"paths":["src/store.rs"]}` for that file (the one the result names, even if you did not edit it, and any you touched), and `index_rescan {}` only when `index_status` reports an empty index, `degraded` or `rescan_needed`.

Use a fallback when the capability is unavailable, the index is stale, or the input is outside its coverage. An empty indexed result only describes the indexed scope. For an exhaustive search, verify uncovered paths with an exact file search.

Use `docs_search` for semantic questions about notebooks and other indexed documents. For an exact literal in a notebook, search the file text directly.

### Setup & maintenance

- Install the basemind Claude Code plugin from its marketplace (`/plugin marketplace add Goldziher/basemind`, then install `basemind`).
- Keep basemind current: enable plugin auto-update, or update the binary regularly so the index format and tools stay in sync.
- Re-run `basemind init` (or `/bm-init`) after enabling new capabilities to refresh this block.

<!-- END basemind -->
