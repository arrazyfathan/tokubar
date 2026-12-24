<div align="center">
  <a href="https://toku.arrazyfathan.com">
    <img src="docs/assets/appicon.png" alt="TokuBar app icon" width="88" height="88" />
  </a>

  <h1>TokuBar</h1>

  <p><strong>Token usage, right on your Touch Bar.</strong></p>

  <p>
    <em>Make Touch Bar great again.</em> Everyone wrote off Apple’s Touch Bar as a gimmick —<br />
    TokuBar turns that strip of glass into a live, <code>&lt;60 ms</code> HUD for your AI coding agents.
  </p>

  <p>
    <a href="https://toku.arrazyfathan.com"><strong>Website</strong></a> ·
    <a href="https://toku.arrazyfathan.com/#demo"><strong>Interactive Demo</strong></a> ·
    <a href="https://github.com/arrazyfathan/tokubar/releases/latest"><strong>Download Latest DMG</strong></a> ·
    <a href="docs/ARCHITECTURE.md"><strong>Architecture</strong></a>
  </p>

  <p>
    <a href="https://github.com/arrazyfathan/tokubar/releases/latest"><img src="https://img.shields.io/github/v/release/arrazyfathan/tokubar?style=flat-square&color=0071e3&label=release" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-1d1d1f?style=flat-square" alt="macOS 13.0+" />
    <img src="https://img.shields.io/badge/binary-512%20KB%20Universal-1d1d1f?style=flat-square" alt="512 KB Universal Binary" />
    <img src="https://img.shields.io/badge/stack-Pure%20Swift%20%2B%20AppKit-1d1d1f?style=flat-square" alt="Pure Swift and AppKit" />
    <img src="https://img.shields.io/badge/hardware-Touch%20Bar%20MacBook%20Pro-6e6e73?style=flat-square" alt="Touch Bar MacBook Pro" />
  </p>

  <br />

  <a href="https://toku.arrazyfathan.com">
    <img src="docs/assets/banner.png" alt="TokuBar — Token usage, right on your Touch Bar" width="100%" />
  </a>
</div>

<br />

> [!NOTE]
> **Hardware Requirement:** TokuBar is built specifically for **MacBook Pro models with a physical Touch Bar** (Apple Silicon M1/M2 13" and Intel Touch Bar models) running **macOS 13.0 or later**.

---

## Live on the Touch Bar

Real captures directly from a MacBook Pro Touch Bar running TokuBar across all five supported agents:

**Antigravity** — Model & effort, live `5H` & `7D` remaining quotas, `CTX` gauge, and total tokens
<img src="docs/assets/touchbar/antigravity.png" alt="TokuBar on Touch Bar showing Antigravity Gemini Neon High with 5H 37%, 7D 34%, CTX 15%, and 6.22M total tokens" width="100%" />

**Codex** — Color-coded quota alerts (red at `≤10%`), orange context warning (`82%`), and total tokens
<img src="docs/assets/touchbar/codex.png" alt="TokuBar on Touch Bar showing Codex GPT-6.3 Astra High with 5H 0%, 7D 0%, CTX 82%, and 43.26M total tokens" width="100%" />

**Claude Code** — Deduplicated message streaming, live `CTX` gauge, and total tokens
<img src="docs/assets/touchbar/claude.png" alt="TokuBar on Touch Bar showing Claude Code with CTX 19% and 47.9k total tokens" width="100%" />

**OpenCode** — Read-only SQLite + WAL watcher with live `CTX` and token counts
<img src="docs/assets/touchbar/opencode.png" alt="TokuBar on Touch Bar showing OpenCode with CTX 21% and 304.3k total tokens" width="100%" />

**CommandCode** — Live `CTX`, token counter, and `$` session cost
<img src="docs/assets/touchbar/commandcode.png" alt="TokuBar on Touch Bar showing CommandCode with CTX 20%, 51.9k tokens, and $0.003 session cost" width="100%" />

Want to try dragging sections, toggling metrics, and switching agents in your browser? Open the **[interactive demo on toku.arrazyfathan.com](https://toku.arrazyfathan.com/#demo)**.

---

## Highlights

- **Pure Swift + AppKit (~512 KB):** Zero third-party dependencies, no Electron, no WebView, no background bloat. Ships as a Universal binary (`arm64` + `x86_64`).
- **Instant `<60 ms` Log Watcher:** Uses macOS kernel `kqueue` (`DispatchSourceFileSystemObject`) to watch local session transcripts and SQLite WAL files directly — no polling loops, no wrappers, no config changes.
- **Auto-Show on Focus:** Automatically presents on the Touch Bar when focusing supported agent apps or terminals (**Ghostty**, **iTerm2**, **Terminal**, **Warp**, **WezTerm**, **Kitty**) with an active agent session.
- **Headroom & Context at a Glance:** Live `5H` and `7D` remaining quota gauges shift cleanly from green → orange (`≤25%`) → red (`≤10%`), paired with a live `CTX` prompt-saturation bar.
- **Nine Modular Sections, Your Order:** Drag-to-reorder and toggle `Agent & Model`, `5H`, `7D`, `CTX`, `$`, `IN`, `OUT`, `CACHE`, and `TOT` in real time from the native Settings window (`System` / `Light` / `Dark`). Swipe horizontally on the Touch Bar whenever extra metrics are enabled.
- **Control Strip Pill & Optional Menu Bar Icon:** Pin a compact toggle pill to the right-side Control Strip, keep a minimal menu bar trigger, or hide it completely and open TokuBar from Spotlight.
- **Private & Local by Design:** No accounts, no analytics, no cloud sync. Reads only the local files your coding agents already write to disk.
- **Verified In-App Updates:** Checks GitHub Releases, downloads the latest universal DMG, verifies its SHA-256 checksum (`CryptoKit`) and code signature, swaps itself in, and relaunches automatically.

---

## Supported Agents

| Agent | Local Data Source | Metrics |
| --- | --- | --- |
| **Antigravity** (`agy` CLI & Desktop) | `~/.gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl`, `agy usage --json` | Model & Effort, `5H` & `7D` remaining, `CTX`, `IN` / `OUT` / `CACHE` / `TOT` |
| **Codex** (`codex` CLI & Desktop) | `~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl` | Model & Effort, `5H` & `7D` remaining, `CTX`, `IN` / `OUT` / `CACHE` / `TOT` |
| **Claude Code** (`claude` CLI & Desktop) | `~/.claude/projects/*/*.jsonl` (deduplicated by `message.id`) | Model, `CTX`, `IN` / `OUT` / `CACHE` / `TOT` |
| **OpenCode** (`opencode`) | `~/.local/share/opencode/opencode.db` (read-only SQLite3 + `-wal` watch) | Model & Effort, `CTX`, Cost (`$`), `IN` / `OUT` / `CACHE` / `TOT` |
| **CommandCode** (`commandcode`) | `~/.commandcode/projects/*/*.jsonl` + `.meta.json` | Model & Effort, `CTX`, Cost (`$`), `IN` / `OUT` / `CACHE` / `TOT` |

---

## Installation

### Option 1: Download DMG Release

1. Download the latest `TokuBar-vX.Y.Z-universal.dmg` from **[GitHub Releases](https://github.com/arrazyfathan/tokubar/releases/latest)** or **[toku.arrazyfathan.com](https://toku.arrazyfathan.com/#download)**.
2. Open the DMG and drag **TokuBar.app** into **Applications**.
3. Launch **TokuBar** from Spotlight or `/Applications`, then focus any supported coding agent.

> [!TIP]
> **First-launch Gatekeeper note:** Because TokuBar uses private macOS Touch Bar APIs (`DFRFoundation.framework`) and is distributed outside the Mac App Store with an ad-hoc signature, macOS may warn on first open. Right-click `TokuBar.app` → **Open**, or run:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/TokuBar.app
> ```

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

Inspect all agent parsers and Touch Bar bridge availability directly in your terminal:

```bash
./build/TokuBar.app/Contents/MacOS/TokuBar --dump
```

---

## Automated Releases (GitHub Actions)

TokuBar ships with two GitHub Actions workflows:

- **CI** ([ci.yml](.github/workflows/ci.yml)): Compiles a universal binary on every push and pull request to `main`.
- **Auto Release** ([release.yml](.github/workflows/release.yml)): Triggered automatically on pushing a version tag (`v*`, e.g. `v1.3.0`) or via manual **Run workflow**:
  1. Stamps `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
  2. Compiles a Universal Binary (`arm64` + `x86_64`) on `macos-15`.
  3. Packages `TokuBar-<tag>-universal.dmg` and its `.sha256` checksum.
  4. Publishes a GitHub Release with auto-generated release notes and attached DMG + SHA-256 files.

```bash
git tag v1.3.1
git push origin v1.3.1
```

---

## Architecture

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for details on the `DFRFoundation` Touch Bar bridge, `kqueue` file watcher, parser schemas, and motion/UI design principles.

## Author

Built by **Ar Razy Fathan Rabbani** · [toku.arrazyfathan.com](https://toku.arrazyfathan.com)
