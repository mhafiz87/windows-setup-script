# windows-setup

Setup scripts for Windows 11: configure a fresh Windows machine reproducibly (packages, dev tools, settings).

## Usage

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
```

Steps are re-runnable and skip what is already installed. Downloaded installers land in `setup/` (gitignored), and every run writes a timestamped log to `setup/logs/` (also gitignored).

## Steps

- `steps/powershell7.ps1` — installs PowerShell 7 (latest MSI release) when `pwsh` is missing; prompts for install options first.
- `steps/python-aliases.ps1` — disables the `python.exe`/`python3.exe` Store aliases so a real Python install resolves cleanly. Per-user: run once per profile.

Package manager and scope for later steps are undecided.

Agent conventions: see [AGENTS.md](AGENTS.md), with topic detail in `docs/`.
