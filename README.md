# windows-setup

Setup scripts for Windows 11: configure a fresh Windows machine reproducibly (packages, dev tools, settings).

## Usage

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
```

Steps are re-runnable and skip what is already installed. Downloaded installers land in `setup/` (gitignored).

## Steps

- `steps/powershell7.ps1` — installs PowerShell 7 (latest MSI release) when `pwsh` is missing; prompts for install options first.

Package manager and scope for later steps are undecided.

Agent conventions: see [AGENTS.md](AGENTS.md), with topic detail in `docs/`.
