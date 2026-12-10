# Testing & builds

Read when verifying work or running tests, lint, or builds.

Definition of done: the project's tests pass, lint is clean, and the build succeeds — run them and show the output before claiming done.

## Where commands come from

The project's own scripts and configs are the source of truth: package.json scripts, pyproject.toml, Makefile, CI config. Read them first; this doc is the fallback when a project declares nothing.

## Python (uv)

- Tests: `uv run pytest` (or the runner the project declares)
- Lint/format: `ruff check .` + `ruff format --check .` (via `uvx ruff` when Ruff isn't a dev dep)
- Types: `mypy` or `pyright` only when the project configures them
- No test runner exists: say so; ask before adding one.

## TypeScript / Node (pnpm)

- `pnpm test`, `pnpm lint`, `pnpm build` — check package.json scripts first
- Types: `pnpm exec tsc --noEmit` when no script covers type checking

## ESP32 (Arduino Maker Workshop)

- The compile is the gate: build for the target board (FQBN in `.vscode/arduino.json`) and confirm it succeeds. Flashing and serial checks happen on real hardware — coordinate with the project owner before uploading.
- Extract pure logic (parsing, state machines, calculations) into host-testable functions where practical; ask before adding a test framework.

## Rules

- Run the smallest check covering the change; run the full suite before calling a multi-file change done.
- A test your change broke: fix it or report it. Deleting or skipping a test to get green is off the table.
