# Environment quirks

Read when a toolchain step fails in a way the code doesn't explain. Caches only what looking at the repo can't tell you.

## Windows (primary machine)

- PowerShell 7+ (`pwsh`) is the shell; write PowerShell, not bash. Quote paths containing spaces.
- File symlinks need Developer Mode or admin; directory junctions need neither. `install.ps1` handles the fallbacks.
- Git may rewrite CRLF to LF on checkout; settle it with `.gitattributes` when it matters, don't fight per-file.

## WSL & Linux (Ubuntu)

- Sometimes the same work happens inside WSL2 or on Ubuntu. Inside WSL use Linux paths (`/mnt/c/...`) and Linux tooling; don't call Windows binaries from WSL shells.
- System packages via apt; ask before installing anything system-wide.

## ESP32 — Arduino Maker Workshop (VS Code)

- The extension bundles its own arduino-cli; board and build settings live in `.vscode/arduino.json` (FQBN, output dir — default `build/` inside the sketch folder). Build profiles map to `--build-property` flags.
- IntelliSense marks everything undefined until the first successful compile — normal, not a broken setup.
- Board/library managers stale after external installs: run "Arduino Maker Workshop: Clear CLI Cache" from the command palette.
- Slow ESP32 tool downloads: enable `arduinoMakerWorkshop.arduinoCLI.networkConnectionTimeoutEnabled` (override defaults to 600s).
- The Windows serial port changes with the USB port; the FQBN must match the exact board variant, not just "ESP32".
- Multiple sketches in one repo: the first workspace folder is the active sketch; switch via "Add as Active Workspace Folder".
