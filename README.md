# windows-setup

Setup scripts for Windows 11: configure a fresh Windows machine reproducibly (packages, dev tools, settings).

## Usage

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
```

Add `-DownloadOnly` to fetch every installer into `setup/` without running any install — useful for pre-staging or verifying downloads before committing:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -DownloadOnly
```

Steps are re-runnable and skip what is already installed. Downloaded installers land in `setup/` (gitignored), and every run writes a timestamped log to `setup/logs/` (also gitignored).

## Steps

`setup.ps1` runs them in this order:

| # | Step | Installs / does | Scope | Elevation |
|---|------|-----------------|-------|-----------|
| 1 | `steps/powershell7.ps1` | PowerShell 7, latest MSI release; prompts for install options | Machine-wide (`Program Files`) | UAC |
| 2 | `steps/python-aliases.ps1` | Disables `python.exe`/`python3.exe` Store aliases (per profile) | Per-user | None |
| 3 | `steps/7zip.ps1` | 7-Zip, latest release (MSI; arm64 exe fallback) | Machine-wide (`Program Files\7-Zip`) | UAC |
| 4 | `steps/vlc.ps1` | VLC, latest release (MSI; version from winget manifest) | Machine-wide (`Program Files\VideoLAN\VLC`) | UAC |
| 5 | `steps/notepadpp.ps1` | Notepad++, latest release (MSI; arm64 exe fallback) | Machine-wide (`Program Files\Notepad++`) | UAC |
| 6 | `steps/git.ps1` | Git for Windows, latest release; prompts for credential manager, branch, editor | Machine-wide (`Program Files\Git`) | UAC |
| 7 | `steps/uv.ps1` | uv, latest release; then latest Python as uv-managed default | Per-user (`~\.local\bin`) | None |
| 8 | `steps/fnm.ps1` | fnm, latest release; adds `fnm env` to both PowerShell profiles | Per-user (`~\.local\bin`) | None |
| 9 | `steps/nodejs.ps1` | Node.js latest LTS via fnm, set as fnm default; existing MSI Node left untouched (flagged in log) | Per-user (fnm-managed) | None |
| 10 | `steps/vscode.ps1` | VS Code, latest user installer (version from the `/latest` redirect); existing machine-wide copy flagged in log | Per-user (`%LOCALAPPDATA%\Programs\Microsoft VS Code`) | None |
| 11 | `steps/neovim.ps1` | Neovim, latest release; full tree extracted to `~\.local\nvim`, `bin` on PATH; existing machine-wide copy flagged in log | Per-user (`~\.local\nvim`) | None |
| 12 | `steps/cmake.ps1` | CMake, latest release; full tree extracted to `~\.local\cmake`, `bin` on PATH; existing CMake (e.g. VS-bundled) flagged in log | Per-user (`~\.local\cmake`) | None |
| 13 | `steps/ffmpeg.ps1` | FFmpeg, gyan.dev release-full (version from the `.ver` API; `.7z` extracted with Windows' `tar.exe`); full tree extracted to `~\.local\ffmpeg`, `bin` on PATH; existing FFmpeg (e.g. `C:\ffmpeg`) flagged in log | Per-user (`~\.local\ffmpeg`) | None |
| 14 | `steps/fzf.ps1` | fzf, latest release; `fzf.exe` copied into `~\.local\bin` (already on PATH); other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 15 | `steps/jq.ps1` | jq, latest release; `jq-windows-<arch>.exe` copied into `~\.local\bin` as `jq.exe` | Per-user (`~\.local\bin`) | None |
| 16 | `steps/bat.ps1` | bat, latest release; `bat.exe` copied into `~\.local\bin` | Per-user (`~\.local\bin`) | None |
| 17 | `steps/ripgrep.ps1` | ripgrep, latest release; `rg.exe` copied into `~\.local\bin`; other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 18 | `steps/vs_buildtools.ps1` | Visual Studio Build Tools, stable bootstrapper, MSVC x64/x86 workload only (`Microsoft.VisualStudio.Workload.VCTools`); `vswhere` skips an existing install; pending reboot warned, not fatal | Machine-wide (`Program Files (x86)`) | UAC |
| 19 | `steps/obsidian.ps1` | Obsidian, latest NSIS `Obsidian-<ver>.exe` from `obsidianmd/obsidian-releases` (no arm64 asset — ARM64 runs the x64 build under emulation); installed version from the uninstall entry with the exe version resource as fallback | Per-user (`%LOCALAPPDATA%`) | None |

## Tests

Pester suite in `tests/` — logging, prompts, release resolution, and each step's idempotent skip paths, with installers mocked (CI never installs anything). GitHub Actions runs it under Windows PowerShell 5.1 and 7. Intentional lint deviations are documented in `analysis-settings.psd1`.

```powershell
Invoke-Pester tests
```

Real installs are verified by running `setup.ps1` on a Windows machine.

Package manager and scope for later steps are undecided.

Agent conventions: see [AGENTS.md](AGENTS.md), with topic detail in `docs/`.

## License

Released under the MIT License — see [LICENSE](LICENSE).
