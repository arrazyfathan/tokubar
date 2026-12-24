# TokuBar

**TokuBar** (*Token Usage Bar*) is a lightweight, zero-dependency native macOS Touch Bar and menu bar utility that displays live AI coding agent quotas, context window usage, and token counters whenever **Antigravity**, **Codex**, **Claude Code**, **OpenCode**, **CommandCode**, or **Rex** (with active agents) is focused.

- **Pure Swift + AppKit** — no Electron, no WebView, no external dependencies
- **~512 KB** universal binary (`arm64` + `x86_64`) — runs natively on both Apple Silicon and Intel Touch Bar MacBook Pros
- **Instant `<60ms` log watcher** via macOS kernel kqueue (`DispatchSourceFileSystemObject`)
- **Built by Ar Razy Fathan Rabbani**

---

## Features

### Live Physical Touch Bar & Control Strip
- **Auto-Show Focus Detection:** Automatically displays on the Touch Bar when focusing **Antigravity**, **Codex Desktop**, **Claude Desktop**, **OpenCode Desktop**, **CommandCode Desktop**, **Rex** (with active or recent agents), or other terminals (**Ghostty**, **iTerm2**, **Terminal**, **Warp**, **WezTerm**, **Kitty**) with a running agent CLI.
- **5-Hour & Weekly Remaining Quotas (`5H` / `7D`):** Live remaining quota bars for **Antigravity** (via `agy usage --json`) and **Codex** (via session `rate_limits`), color-coded green → orange (`≤25%`) → red (`≤10%`).
- **Context Window Gauge (`CTX`):** Live context window saturation based on the latest turn's prompt size vs. the active model's context window.
- **Human-Readable Model & Effort:** Formats raw slugs into clean labels such as `Gemini Neon · High`, `GPT-6.3 Astra · High`, and `DeepSeek V4.1 Flash Fast`.
- **Real Brand Icons:** Bundles crisp Retina icons for Antigravity, Codex, Claude, OpenCode, and CommandCode.
- **Horizontally Scrollable Strip:** Slide left/right on the Touch Bar whenever additional optional metrics (`IN`, `OUT`, `CACHE`, `TOT`, `$`) are enabled.
- **Control Strip Pill:** Optional compact pill pinned to the right-side Control Strip to toggle the full bar anytime.

### Native Settings Window (`Layout` · `Agents` · `Appearance` · `General` · `About`)
- **Realistic Interactive Touch Bar Preview:** 2.5D MacBook Pro aluminum keyboard deck + recessed OLED Touch Bar preview synced 1:1 with your physical Touch Bar.
- **Drag-to-Reorder Sections:** Drag any of the 9 sections (`Agent & Model`, `5H`, `7D`, `CTX`, `$`, `IN`, `OUT`, `CACHE`, `TOT`) to customize left-to-right order in real time, with per-section toggles and one-click reset.
- **Native Light / Dark Appearance:** Supports `System`, `Light`, and `Dark` themes with solid macOS surfaces (no washed-out glass blur).
- **One-Click In-App Updates:** Checks public GitHub Releases (`arrazyfathan/tokubar`), downloads the latest Universal DMG with live progress, verifies its SHA-256 checksum (`CryptoKit`) and code signature, swaps the app bundle, and relaunches automatically.
- **Minimal Optional Menu Bar Icon:** Clean icon-only menu bar trigger that can be hidden completely; reopen **TokuBar** from Spotlight or `/Applications` anytime to open the dedicated Settings window.

---

## Supported Agents

| Agent | Local Data Source | Metrics |
| --- | --- | --- |
| **Antigravity** (`agy` CLI & Desktop) | `~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl`, `~/.gemini/antigravity/brain/...`, `agy usage --json` | Model & Effort, `5H` & `7D` remaining, `CTX`, IN/OUT/CACHE/TOT |
| **Codex** (`codex` CLI & Desktop) | `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` | Model & Effort, `5H` & `7D` remaining, `CTX`, IN/OUT/CACHE/TOT |
| **Claude Code** (`claude` CLI & Desktop) | `~/.claude/projects/*/*.jsonl` (deduplicated by `message.id`) | Model, `CTX`, IN/OUT/CACHE/TOT |
| **OpenCode** (`opencode`) | `~/.local/share/opencode/opencode.db` (read-only SQLite3 + `-wal` watch) | Model & Effort, `CTX`, Cost, IN/OUT/CACHE/TOT |
| **CommandCode** (`commandcode`) | `~/.commandcode/projects/*/*.jsonl` + `.meta.json` | Model & Effort, `CTX`, Cost, IN/OUT/CACHE/TOT |

---

## Installation

### Option 1: Install from DMG Release
1. Download the latest `TokuBar-vX.Y.Z-universal.dmg` from **GitHub Releases**.
2. Open the DMG and drag **TokuBar.app** into **Applications**.
3. Launch **TokuBar** from Spotlight or `/Applications`.

> **Note on ad-hoc signed releases:** Since TokuBar uses macOS private Touch Bar APIs (`DFRFoundation.framework`) and is distributed outside the Mac App Store, macOS Gatekeeper may warn on first open. Right-click `TokuBar.app` → **Open**, or run `xattr -dr com.apple.quarantine /Applications/TokuBar.app`.

### Option 2: Build from Source

**Requirements:** macOS 13.0+ and Xcode Command Line Tools (`swiftc`).

```bash
chmod +x build.sh scripts/create-dmg.sh

# Build and install directly into /Applications/TokuBar.app
./build.sh
open /Applications/TokuBar.app

# Fast incremental UI watch mode (~0.8s warm reload on save, keeps editor focus)
./scripts/dev.sh                  # opens Layout tab by default
./scripts/dev.sh --tab agents     # or layout | agents | appearance | general | about

# Build locally into ./build/TokuBar.app without installing
./build.sh --local
open build/TokuBar.app

# Build a Universal (arm64 + x86_64) installable DMG into ./dist/
./scripts/create-dmg.sh
```

### CLI Diagnostics (`--dump`)

Inspect all 5 agent parsers, Rex process tree detection, and Touch Bar bridge availability directly in your terminal:

```bash
./build/TokuBar.app/Contents/MacOS/TokuBar --dump
```

---

## Automated Releases (GitHub Actions)

TokuBar ships with two GitHub Actions workflows:

- **CI** ([ci.yml](.github/workflows/ci.yml)): Compiles a universal binary on every push and pull request to `main`.
- **Auto Release** ([release.yml](.github/workflows/release.yml)): Triggered automatically when pushing a version tag (`v*`, e.g., `v1.0.0`) or via manual **Run workflow**:
  1. Stamps `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
  2. Compiles a Universal Binary (`arm64` + `x86_64`) on `macos-15`.
  3. Packages `TokuBar-<tag>-universal.dmg` (with `Applications` drag-to-install link) and a `.sha256` checksum.
  4. Publishes a GitHub Release with auto-generated release notes and attached DMG + SHA256 files.

To cut a release:

```bash
git tag v1.0.0
git push origin v1.0.0
```

---

## Architecture

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for details on the `DFRFoundation` Touch Bar bridge, kqueue file watcher, parser schemas, and motion/UI design principles.

## Author

Built by **Ar Razy Fathan Rabbani**.
