# windows-setup

Setup scripts for Windows 11: configure a fresh Windows machine reproducibly (packages, dev tools, settings).

## Before you run

- Clone this repo and run `setup.ps1` from it — the script resolves `steps\` and `setup\` relative to itself.
- Internet access is required, except for `-Offline` runs.
- The run is interactive: some steps ask questions (install options, Developer Mode, python aliases) — Enter accepts the defaults shown.
- Machine-wide steps trigger UAC prompts; approve them when they appear.
- Downloads take a while — `vs_buildtools` alone fetches several GB.

## Usage

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1
```

| Parameter | Type | Description |
|---|---|---|
| `-DownloadOnly` | switch | Fetch installers into `setup/` without installing anything; only for apps that are missing or outdated (cached installers are reused). |
| `-Force` | switch | With `-DownloadOnly`: fetch the latest installer even for up-to-date apps (e.g. to build a complete offline bundle). Requires `-DownloadOnly`; without it the run warns and exits. |
| `-Exclude` | string[] | Step names to skip entirely — no install, no download (e.g. `-Exclude git,vscode`). Step file names without extension, comma- or space-separated; an unknown name aborts the run. |
| `-ExcludeMenu` | switch | Interactive multi-select of steps to skip: ↑/↓ move, Space toggles, `A` toggles all, Enter confirms, Esc aborts the run. Can be combined with `-Exclude`. |
| `-Offline` | switch | Install only from installers already staged in `setup/` (plus the `staged.json` manifest); never downloads. Steps whose files are missing warn and are skipped. Cannot be combined with `-DownloadOnly`. |

Valid `-Exclude` values are the step names — the step file names from the [Steps](#steps) table without extension:

`developer-mode`, `powershell7`, `python-aliases`, `7zip`, `vlc`, `notepadpp`, `git`, `uv`, `fnm`, `nodejs`, `vscode`, `neovim`, `cmake`, `ffmpeg`, `fzf`, `jq`, `bat`, `ripgrep`, `vs_buildtools`, `obsidian`, `opencode`, `llama-swap`, `powershell-modules`, `chrome`, `brave`, `github-cli`, `basemind`, `esptool`, `git-cliff`, `ruff`, `clang-format`, `rumdl`, `ryl`, `prek`, `shellcheck`, `emmylua-ls`, `stylua`, `selene`, `emmylua-check`, `emmylua-formatter`, `emmylua-doc-cli`, `markdown-oxide`, `mingw-gcc`, `tree-sitter`, `delta`, `tombi`

`-DownloadOnly` is useful for pre-staging or verifying downloads before committing; the cache is keyed by version, so re-runs reuse what they already fetched:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -DownloadOnly
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -DownloadOnly -Force
```

Steps that install through a package manager (nodejs, powershell-modules) stage no installer files — they download at install time only — so `-Force` has nothing to do for them.

Install from an air-gapped bundle with `-Offline`: stage everything on a networked machine (`-DownloadOnly -Force`), copy `setup/` — the installers plus the `staged.json` manifest — to the target machine, and run:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -Offline
```

Each step installs from its staged installer; a step whose files are missing warns and is skipped, and the run continues. The package-manager steps (nodejs, powershell-modules) always need the network and are skipped with a warning; `vs_buildtools` installs from the staged `setup/vs_buildtools_components` layout and skips without one. `-Offline` cannot be combined with `-DownloadOnly`.

To install only a few apps, run `-ExcludeMenu`, press `A` to exclude everything, then Space-toggle the keepers back on:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -Exclude git,vscode
powershell.exe -ExecutionPolicy Bypass -File .\setup.ps1 -ExcludeMenu
```

Steps are re-runnable: the run stops at the first failed step (the error is in `setup\logs\`) — fix the cause and re-run, and completed steps skip. Downloaded installers land in `setup/` (gitignored), and every run writes a timestamped log to `setup/logs/` (also gitignored). When the run completes, open a new terminal before using the installed tools — PATH changes only reach shells started after setup.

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
| 21 | `steps/opencode.ps1` | OpenCode CLI, latest release zip (native Windows build: x64 picks the AVX2 build or the baseline fallback for pre-AVX2 CPUs; ARM64 gets its own); single `opencode.exe` copied into `~\.local\bin` (no new PATH entry); npm-managed or other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 22 | `steps/llama-swap.ps1` | llama-swap, latest release zip (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); integer version tags (`v283`) handled with a digit-only version pattern | Per-user (`~\.local\bin`) | None |
| 23 | `steps/powershell-modules.ps1` | PowerShell 7 modules (Terminal-Icons, 7Zip4Powershell, PSFzf, PSTree), latest from PSGallery; re-invoked under pwsh 7 when setup runs on 5.1; PSReadLine left to the copy bundled with pwsh | Per-user (`~\Documents\PowerShell\Modules`) | None |
| 24 | `steps/chrome.ps1` | Chrome, latest stable (machine-wide enterprise MSI; version from the winget manifest, fixed per-arch MSI URL; Google Update keeps the browser current between runs) | Machine-wide (`Program Files\Google\Chrome`) | UAC |
| 25 | `steps/brave.ps1` | Brave, latest stable (machine-wide standalone exe from GitHub releases via the winget manifest, `/silent /install`; a per-user copy is flagged and left untouched) | Machine-wide (`Program Files\BraveSoftware`) | UAC |
| 26 | `steps/github-cli.ps1` | GitHub CLI (`gh`), latest release; `gh.exe` copied into `~\.local\bin`; other copies flagged in log | Per-user (`~\.local\bin`) | None |
| 27 | `steps/basemind.ps1` | basemind, latest release zip (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); full tree extracted to `~\.local\basemind` (the exe loads its sibling DLLs from beside itself), dir on PATH; installed version read from `basemind --version`; other copies flagged in log | Per-user (`~\.local\basemind`) | None |
| 28 | `steps/esptool.ps1` | esptool (Espressif), latest release zip — PyInstaller tree with four self-contained exes (`esptool`, `espefuse`, `espsecure`, `esp_rfc2217_server`); x64 only (no Windows arm64 asset — ARM64 runs it under emulation); full tree extracted to `~\.local\esptool`, dir on PATH; installed version tracked in a marker file (the CLI has no `--version`); other esptool copies flagged in log | Per-user (`~\.local\esptool`) | None |
| 29 | `steps/git-cliff.ps1` | git-cliff, latest release zip; single `git-cliff.exe` copied into `~\.local\bin` (native x64 and arm64 MSVC builds picked per architecture; the zip's completions/mangen generator exes stay behind) | Per-user (`~\.local\bin`) | None |
| 30 | `steps/ruff.ps1` | ruff, latest release zip; single `ruff.exe` copied into `~\.local\bin` (native x64 and arm64 MSVC builds picked per architecture; version from `ruff --version`, no marker file) | Per-user (`~\.local\bin`) | None |
| 31 | `steps/clang-format.ps1` | clang-format (LLVM), newest release whose assets include a Windows build for the architecture (the latest release sometimes lacks x64); `.tar.xz` archive extracted to TEMP, single `clang-format.exe` copied into `~\.local\bin`; version from `clang-format --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 32 | `steps/rumdl.ps1` | rumdl, latest release zip (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); single `rumdl.exe` copied into `~\.local\bin`; version from `rumdl --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 33 | `steps/ryl.ps1` | ryl, latest release zip (native x64 and arm64 MSVC builds picked per architecture; asset names carry no version, so the cache leaf gets one); single `ryl.exe` copied into `~\.local\bin`; version from `ryl --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 34 | `steps/prek.ps1` | prek, latest release zip (native x64 and arm64 MSVC builds picked per architecture; asset names carry no version, so the cache leaf gets one); single `prek.exe` copied into `~\.local\bin`; version from `prek --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 35 | `steps/shellcheck.ps1` | shellcheck, latest release zip (x64 only — the plain `.zip` is the sole Windows build, ARM64 runs it under emulation); single `shellcheck.exe` copied into `~\.local\bin`; version from `shellcheck --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 36 | `steps/emmylua-ls.ps1` | emmylua_ls (EmmyLuaLs/emmylua-analyzer-rust), latest release zip (native x64 and arm64 builds picked per architecture; the `emmylua_ls-` prefix pins the language server against the release's other binaries; asset names carry no version, so the cache leaf gets one); single `emmylua_ls.exe` copied into `~\.local\bin`; version from `emmylua_ls --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 37 | `steps/stylua.ps1` | stylua, latest release zip (native x64 and arm64 builds picked per architecture; asset names carry no version, so the cache leaf gets one); single `stylua.exe` copied into `~\.local\bin`; version from `stylua --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 38 | `steps/selene.ps1` | selene, latest release zip (x64 only — the `-light-` variant without Roblox support stays out, ARM64 runs it under emulation; asset name carries the version); single `selene.exe` copied into `~\.local\bin`; version from `selene --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 39 | `steps/emmylua-check.ps1` | emmylua_check (EmmyLuaLs/emmylua-analyzer-rust), latest release zip (native x64 and arm64 builds picked per architecture; the `emmylua_check-` prefix pins the static analyzer against the release's other binaries; asset names carry no version, so the cache leaf gets one; own staged key so the shared release's steps don't overwrite each other); single `emmylua_check.exe` copied into `~\.local\bin`; version from `emmylua_check --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 40 | `steps/emmylua-formatter.ps1` | emmylua_formatter (EmmyLuaLs/emmylua-analyzer-rust), latest release zip (upstream's formatter binary is `luafmt`; native x64 and arm64 builds picked per architecture from the `luafmt-*` assets; asset names carry no version, so the cache leaf gets one; own staged key so the shared release's steps don't overwrite each other); single `luafmt.exe` copied into `~\.local\bin`; version from `luafmt --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 41 | `steps/emmylua-doc-cli.ps1` | emmylua_doc_cli (EmmyLuaLs/emmylua-analyzer-rust), latest release zip (native x64 and arm64 builds picked per architecture; the `emmylua_doc_cli-` prefix pins the doc generator against the release's other binaries; asset names carry no version, so the cache leaf gets one; own staged key so the shared release's steps don't overwrite each other); single `emmylua_doc_cli.exe` copied into `~\.local\bin`; version from `emmylua_doc_cli --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 42 | `steps/markdown-oxide.ps1` | markdown-oxide (Feel-ix-343/markdown-oxide), latest release bare Windows exe (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation; asset name carries the version); single `markdown-oxide.exe` copied into `~\.local\bin`; version from `markdown-oxide --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 43 | `steps/mingw-gcc.ps1` | gcc (WinLibs MinGW-w64), latest release `.7z` (x86_64 posix-seh-ucrt build; x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); archive's `mingw64` tree extracted to `~\.local\mingw64`, `bin` on PATH; version tracked in a marker file (the full release tag — WinLibs rev re-cuts keep the same gcc version, which `gcc --version` cannot see); other gcc copies flagged in log | Per-user (`~\.local\mingw64`) | None |
| 44 | `steps/tree-sitter.ps1` | tree-sitter CLI (tree-sitter/tree-sitter), latest release zip (native x64 and arm64 builds picked per architecture; the daily `nightly` prerelease is never resolved; asset names carry no version, so the cache leaf gets one); single `tree-sitter.exe` copied into `~\.local\bin`; version from `tree-sitter --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 45 | `steps/delta.ps1` | delta (dandavison/delta), latest release zip (x64 only — upstream ships no Windows arm64 build, ARM64 runs it under emulation); single `delta.exe` copied into `~\.local\bin`; version from `delta --version`, no marker file | Per-user (`~\.local\bin`) | None |
| 46 | `steps/tombi.ps1` | tombi (tombi-toml/tombi), latest release zip (native x64 and arm64 MSVC builds picked per architecture); single `tombi.exe` copied into `~\.local\bin`; version from `tombi --version`, no marker file | Per-user (`~\.local\bin`) | None |

**Lua toolchain note:** if you use emmylua_ls's editor formatting alongside stylua, point `.emmyrc.json`'s `format.externalTool` at stylua so editor and CLI output agree.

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
