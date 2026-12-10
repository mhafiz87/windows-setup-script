# Git

Read when committing, staging, branching, or checking repo hygiene.

## Conventional Commits — scope required

Format: `type(scope): subject`

- **Types**: `feat`, `fix`, `chore`, `docs`, `refactor`, `test`, `style`, `perf`, `build`, `ci`
- **Scope**: required. Name the part touched — module, package, or area: `feat(esp32):`, `fix(api):`. Single-module repos: use the module or repo name.
- **Subject**: imperative mood, 50 chars or less, no trailing period.
- **Body**: optional; use it when the subject can't carry the why.
- **Breaking changes**: `feat(api)!: drop v1 endpoints` plus a `BREAKING CHANGE:` footer.

Examples:

```
feat(auth): rotate refresh tokens on reuse
fix(esp32): stop watchdog reset during wifi reconnect
```

## When to commit

- Commit only when the project owner asks. No auto-commits, no amending, no rebasing pushed history.
- When asked: stage only the files this task touched (a blanket `git add .` pulls in unrelated work), write the message above, and show the result (`git status` or `git log --oneline -3`) as evidence.

## Branches

- Name branches `type/short-slug`: `feat/login-retry`, `fix/esp32-wifi`, `chore/deps-bump`.
- One concern per branch; don't mix unrelated fixes into a feature branch.

## Keep out of commits

- Secrets, tokens, `.env`, credentials
- `node_modules/`, `.venv/`, `build/`, `dist/`, `__pycache__/`, `.pio/`
- Generated artifacts unless the project deliberately tracks them

## Repo hygiene

Suggest once per project, never nag: raise each missing item a single time, and if the project owner declines, drop it for good.

- **No `.gitignore`** → suggest creating one covering the *Keep out of commits* list above plus stack entries (Python: `.venv/`, `__pycache__/`; TS: `node_modules/`, `dist/`; ESP32: `build/`, `.pio/`).
- **No `.gitattributes`** → suggest the cross-platform baseline:

  ```
  * text=auto eol=lf
  *.bat eol=crlf
  *.cmd eol=crlf
  ```

- **Hook runner** → if `prek --version` succeeds and the project has no hook config, suggest initializing prek: a config matching the project's lint/format tools (see `code-style.md`) plus `prek install`. If prek isn't installed but hooks are worth having, mention install paths (Scoop, Winget, standalone installer, or `uv tool install prek`). Installing prek or hooks is the project owner's call — suggest, don't install.
