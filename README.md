# windows-setup

Setup scripts for Windows 11: configure a fresh Windows machine reproducibly (packages, dev tools, settings).

## Usage

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
```

Add `-DownloadOnly` to fetch installers into `setup/` without running any install — useful for pre-staging or verifying downloads before committing. It fetches only apps that are missing or outdated; cached installers are reused (the cache is keyed by version). Add `-Force` to also fetch the latest installer for every up-to-date app — e.g. to build a complete offline bundle. `-Force` requires `-DownloadOnly`:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -DownloadOnly
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -DownloadOnly -Force
```

Steps that install through a package manager (nodejs, opencode, powershell-modules) stage no installer files — they download at install time only — so `-Force` has nothing to do for them.

Install from an air-gapped bundle with `-Offline`: stage everything on a networked machine (`-DownloadOnly -Force`), copy `setup/` — the installers plus the `staged.json` manifest — to the target machine, and run:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -Offline
```

Each step installs from its staged installer; a step whose files are missing warns and is skipped, and the run continues. The package-manager steps (nodejs, opencode, powershell-modules) always need the network and are skipped with a warning; `vs_buildtools` installs from the staged `setup/vs_buildtools_components` layout and skips without one. `-Offline` cannot be combined with `-DownloadOnly`.

Skip apps with `-Exclude` — pass step file names (without extension, e.g. `git`, `vs_buildtools`), comma- or space-separated — or `-ExcludeMenu` for an interactive multi-select list (↑/↓ move, Space toggles, `A` toggles all, Enter confirms, Esc aborts the run). To install only a few apps, press `A` in the menu to exclude everything, then Space-toggle the keepers back on. Excluded steps are skipped entirely, so nothing is installed or downloaded:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -Exclude git,vscode
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -ExcludeMenu
```

Steps are re-runnable and skip what is already installed. Downloaded installers land in `setup/` (gitignored), and every run writes a timestamped log to `setup/logs/` (also gitignored).

## Flow

One run of `setup.ps1`: guards and exclusions first, then every step in order. The step body below is the idempotent resolve → compare → download → install → verify cycle each step follows (the table under [Steps](#steps) lists what each one installs).

```mermaid
flowchart TD
    Start(["powershell.exe -File setup.ps1"]) --> Init["Set mode globals (-DownloadOnly / -Force / -Offline);<br/>open a timestamped log in setup\logs"]
    Init --> Guard{"-Force without -DownloadOnly,<br/>or -Offline with -DownloadOnly?"}
    Guard -- yes --> Abort(["WARN + exit 1"])
    Guard -- no --> Excl["Resolve-Exclusion:<br/>-Exclude names / -ExcludeMenu"]
    Excl -- "unknown name or cancelled" --> Abort
    Excl -- ok --> ReadIdx["Read-StagedIndex<br/>(setup\staged.json)"]
    ReadIdx --> Loop{"Next step, in order"}
    Loop -- excluded --> Loop
    Loop -- step --> Sync["Sync-SessionPath:<br/>registry PATH -> session PATH"]
    Sync --> StepBody
    subgraph StepBody ["Each step (idempotent)"]
        direction TB
        Current["Current state:<br/>installed version"] --> Desired["Desired state: latest release<br/>(GitHub API / winget manifest / .ver / redirect)<br/>Offline: staged index entry"]
        Desired --> UpToDate{"Up to date?"}
        UpToDate -- "yes, and no -Force" --> Nothing["nothing to do"]
        UpToDate -- "no, or -Force" --> Download["Invoke-SetupDownload<br/>version-keyed cache in the setup folder"]
        Download --> DlOnly{"-DownloadOnly?"}
        DlOnly -- yes --> Fetched["fetched, not installing"]
        DlOnly -- no --> Install["Install (MSI / exe / tree extract)"] --> Verify["Verify installed version"]
    end
    StepBody -- "offline: nothing staged (skip sentinel)" --> Loop
    StepBody -- success --> Loop
    StepBody -- error --> Fail["ERROR log + throw"]
    Loop -- "all steps done" --> Fin{"finally: -Offline?"}
    Fail --> Fin
    Fin -- no --> Persist["Write-StagedIndex +<br/>Clear-SetupCache: prune installers<br/>older than the staged release"]
    Fin -- yes --> Outcome
    Persist --> Outcome{"Step error?"}
    Outcome -- no --> Done(["Setup complete"])
    Outcome -- yes --> Err(["exit 1"])
```

## Steps

`setup.ps1` runs them in this order:

| # | Step | Installs / does | Scope | Elevation |
|---|------|-----------------|-------|-----------|
| 1 | `steps/developer-mode.ps1` | Windows Developer Mode via the `AllowDevelopmentWithoutDevLicense` registry value (un-elevated symlinks and unpackaged app deploys); Settings extras (SSH server, Device Portal) not provisioned | HKLM registry | UAC; skipped with a warning when not elevated |
| 2 | `steps/powershell7.ps1` | PowerShell 7, latest MSI release; prompts for install options | Machine-wide (`Program Files`) | UAC |
| 3 | `steps/python-aliases.ps1` | Disables `python.exe`/`python3.exe` Store aliases (per profile) | Per-user | None |
| 4 | `steps/7zip.ps1` | 7-Zip, latest release (MSI; arm64 exe fallback) | Machine-wide (`Program Files\7-Zip`) | UAC |
| 5 | `steps/vlc.ps1` | VLC, latest release (MSI; version from winget manifest) | Machine-wide (`Program Files\VideoLAN\VLC`) | UAC |
| 6 | `steps/notepadpp.ps1` | Notepad++, latest release (MSI; arm64 exe fallback) | Machine-wide (`Program Files\Notepad++`) | UAC |
| 7 | `steps/git.ps1` | Git for Windows, latest release; prompts for credential manager, branch, editor | Machine-wide (`Program Files\Git`) | UAC |
| 8 | `steps/uv.ps1` | uv, latest release; then latest Python as uv-managed default | Per-user (`~\.local\bin`) | None |
| 9 | `steps/fnm.ps1` | fnm, latest release; adds `fnm env` to both PowerShell profiles | Per-user (`~\.local\bin`) | None |
| 10 | `steps/nodejs.ps1` | Node.js latest LTS via fnm, set as fnm default; existing MSI Node left untouched (flagged in log) | Per-user (fnm-managed) | None |
| 11 | `steps/vscode.ps1` | VS Code, latest user installer (version from the `/latest` redirect); existing machine-wide copy flagged in log | Per-user (`%LOCALAPPDATA%\Programs\Microsoft VS Code`) | None |
| 12 | `steps/neovim.ps1` | Neovim, latest release; full tree extracted to `~\.local\nvim`, `bin` on PATH; existing machine-wide copy flagged in log | Per-user (`~\.local\nvim`) | None |
| 13 | `steps/cmake.ps1` | CMake, latest release; full tree extracted to `~\.local\cmake`, `bin` on PATH; existing CMake (e.g. VS-bundled) flagged in log | Per-user (`~\.local\cmake`) | None |
| 14 | `steps/ffmpeg.ps1` | FFmpeg, gyan.dev release-full (version from the `.ver` API; `.7z` extracted with Windows' `tar.exe`); full tree extracted to `~\.local\ffmpeg`, `bin` on PATH; existing FFmpeg (e.g. `C:\ffmpeg`) flagged in log | Per-user (`~\.local\ffmpeg`) | None |
| 15 | `steps/fzf.ps1` | fzf, latest release; `fzf.exe` copied into `~\.local\bin` (already on PATH); other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 16 | `steps/jq.ps1` | jq, latest release; `jq-windows-<arch>.exe` copied into `~\.local\bin` as `jq.exe` | Per-user (`~\.local\bin`) | None |
| 17 | `steps/bat.ps1` | bat, latest release; `bat.exe` copied into `~\.local\bin` | Per-user (`~\.local\bin`) | None |
| 18 | `steps/ripgrep.ps1` | ripgrep, latest release; `rg.exe` copied into `~\.local\bin`; other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 19 | `steps/vs_buildtools.ps1` | Visual Studio Build Tools, stable bootstrapper, MSVC x64/x86 workload only (`Microsoft.VisualStudio.Workload.VCTools`); components download into a `setup\vs_buildtools_components` layout first, then install offline from it (`--noweb`) — `-DownloadOnly` stops after the download; `vswhere` skips an existing install; pending reboot warned, not fatal | Machine-wide (`Program Files (x86)`) | UAC |
| 20 | `steps/obsidian.ps1` | Obsidian, latest NSIS `Obsidian-<ver>.exe` from `obsidianmd/obsidian-releases` (no arm64 asset — ARM64 runs the x64 build under emulation); installed version from the uninstall entry with the exe version resource as fallback | Per-user (`%LOCALAPPDATA%`) | None |
| 21 | `steps/opencode.ps1` | OpenCode CLI, latest npm release (`@opencode/cli`) installed via npm under the fnm Node (the documented Windows route; the postinstall picks the platform binary); version-compared against the npm registry; non-fnm copy flagged in log | Per-user (fnm-managed) | None |
| 22 | `steps/llama-swap.ps1` | llama-swap, latest release zip (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); integer version tags (`v283`) handled with a digit-only version pattern | Per-user (`~\.local\bin`) | None |
| 23 | `steps/powershell-modules.ps1` | PowerShell 7 modules (Terminal-Icons, 7Zip4Powershell, PSFzf, PSTree), latest from PSGallery; re-invoked under pwsh 7 when setup runs on 5.1; PSReadLine left to the copy bundled with pwsh | Per-user (`~\Documents\PowerShell\Modules`) | None |
| 24 | `steps/chrome.ps1` | Chrome, latest stable (machine-wide enterprise MSI; version from the winget manifest, fixed per-arch MSI URL; Google Update keeps the browser current between runs) | Machine-wide (`Program Files\Google\Chrome`) | UAC |
| 25 | `steps/brave.ps1` | Brave, latest stable (machine-wide standalone exe from GitHub releases via the winget manifest, `/silent /install`; a per-user copy is flagged and left untouched) | Machine-wide (`Program Files\BraveSoftware`) | UAC |
| 26 | `steps/github-cli.ps1` | GitHub CLI (`gh`), latest release; `gh.exe` copied into `~\.local\bin`; other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 27 | `steps/basemind.ps1` | basemind, latest release zip (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); full tree extracted to `~\.local\basemind` (the exe loads its sibling DLLs from beside itself), dir on PATH; installed version read from `basemind --version`; other copies flagged in log | Per-user (`~\.local\basemind`) | None |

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
