# windows-setup

Setup scripts for Windows 11: configure a fresh Windows machine reproducibly (packages, dev tools, settings).

## Usage

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
```

Steps are re-runnable and skip what is already installed. Downloaded installers land in `setup/` (gitignored), and every run writes a timestamped log to `setup/logs/` (also gitignored).

## Steps

- `steps/powershell7.ps1` — installs or upgrades to the latest PowerShell 7 MSI release; prompts for install options first, skips when already up to date.
- `steps/python-aliases.ps1` — disables the `python.exe`/`python3.exe` Store aliases so a real Python install resolves cleanly. Per-user: run once per profile.
- `steps/git.ps1` — installs or upgrades Git for Windows (latest GitHub release); prompts for credential manager, default branch, and editor.
- `steps/uv.ps1` — installs or upgrades uv (latest GitHub release), then ensures the latest Python is the uv-managed default (`uv python install --default`).
- `steps/nodejs.ps1` — installs or upgrades Node.js to the latest LTS release from nodejs.org (silent MSI; npm included).

## Tests

Pester suite in `tests/` — logging, prompts, release resolution, and each step's idempotent skip paths, with installers mocked (CI never installs anything). GitHub Actions runs it under Windows PowerShell 5.1 and 7. Intentional lint deviations are documented in `analysis-settings.psd1`.

```powershell
Invoke-Pester tests
```

Real installs are verified by running `setup.ps1` on a Windows machine.

Package manager and scope for later steps are undecided.

Agent conventions: see [AGENTS.md](AGENTS.md), with topic detail in `docs/`.
