# Code style

Read when writing or changing code. Project configs (pyproject.toml, tsconfig, .eslintrc, .prettierrc, .clang-format) are the source of truth and override this file.

## Shared

- Comments say why, code says what. Prefer one-line comments over paragraphs.
- Fail loudly at boundaries: raise or return errors instead of swallowing them; empty catch blocks and bare `except: pass` are bugs.
- Early returns over deep nesting; small functions over long ones.
- When editing existing code, match the file's local style even where it differs from this doc.

## Python (uv + Ruff)

- Tooling: uv for env, deps, and running (`uv add`, `uv sync`, `uv run ...`). Don't mix pip or poetry into a uv project.
- Lint + format: Ruff (`ruff check .`, `ruff format .`); config lives in pyproject.toml under `[tool.ruff]`.
- Type hints on public functions; `pathlib` over `os.path`; f-strings over `%` or concatenation.
- Follow the project's `requires-python`; don't bump it unasked.

## TypeScript / Node (pnpm + ESLint + Prettier)

- Tooling: pnpm (`pnpm add`, `pnpm run <script>`). Never npm or yarn in a pnpm project — one lockfile, one manager.
- `strict: true` in new tsconfigs; no `any` without a comment saying why — prefer `unknown` + narrowing.
- ESLint for lint, Prettier for format. Let Prettier own formatting; don't hand-format against it.
- Run the project's scripts (package.json) before inventing commands.

## C / ESP32 (Arduino Maker Workshop)

- Toolchain: Arduino Maker Workshop in VS Code, using its bundled arduino-cli. Board and build config live in `.vscode/arduino.json` (FQBN, output dir); build profiles pass `--build-property` flags. Quirks: `environment.md`.
- Prefer static allocation in long-running code (loops, tasks, ISRs); heap fragmentation on ESP32 is a real failure mode.
- Keep ISRs short: no blocking calls, no heavy allocation — set flags and do the work in the main loop or task.
- Match the framework's idioms: Arduino sketches are C++ on the Arduino API; don't drag ESP-IDF-style patterns into a sketch unless the project is IDF-based.
