# TokuBar Architecture

This document outlines the internal architecture, macOS Touch Bar integration, agent data readers, and release pipeline of **TokuBar**.

---

## 1. Module Overview

```text
Sources/
├── main.swift                   # Entry point + `--dump` diagnostic CLI mode
├── AppDelegate.swift            # Lifecycle, menu bar icon, polling loop, focus routing
├── Models.swift                 # AgentKind, TouchBarSection, TokenUsage, ModelNameFormatter, Preferences
├── Motion.swift                 # Custom easing curves, press scale, rubber-band friction, Reduced Motion
├── DFRBridge.swift              # Dynamic dlopen/ObjC runtime bridge to DFRFoundation & NSTouchBar
├── FileWatcher.swift            # Kernel kqueue (DispatchSourceFileSystemObject) active log watcher
├── ProcessAndRexMonitor.swift   # Process tree inspection, Rex descendant detection, desktop app focus
├── AgentUsageReader.swift       # Cached JSONL/SQLite parsers + async `agy usage --json` quota fetcher
├── AppUpdater.swift             # GitHub Releases API checker, CryptoKit SHA-256 verifier & DMG installer
├── TouchBarController.swift     # Reusable TokenDashboardView + real physical Touch Bar / Control Strip
├── TouchBarPreviewView.swift    # Interactive 2.5D MacBook Pro hardware deck + live OLED preview
├── DraggableSectionListView.swift # Grouped drag-to-reorder section list with pointer capture
└── MenuPopoverPanel.swift       # Native macOS Settings window (Layout, Agents, General, About)
```

---

## 2. Private Touch Bar Bridge (`DFRBridge.swift`)

AppKit's public `NSTouchBar` API only renders items when the owning app is frontmost. To display live agent metrics while **Rex**, **Antigravity**, **Codex**, or other tools are focused, `DFRBridge` resolves macOS private Touch Bar symbols dynamically at runtime without requiring private SDK headers:

- **`DFRFoundation.framework`** (`dlopen` + `dlsym`):
  - `DFRSystemModalShowsCloseBoxWhenFrontMost(_:)`
  - `DFRElementSetControlStripPresenceForIdentifier(_:_:)`
- **`NSTouchBar` / `NSTouchBarItem`** (`class_getClassMethod` + `method_getImplementation`):
  - `presentSystemModalTouchBar:placement:systemTrayItemIdentifier:` (`placement: 0` leaves the right-hand Control Strip visible)
  - `dismissSystemModalTouchBar:`
  - `addSystemTrayItem:` / `removeSystemTrayItem:`

If `DFRFoundation` or required selectors are unavailable (e.g., on non-Touch Bar Macs), `DFRBridge.isAvailable` gracefully returns `false` and TokuBar runs in **Preview Only** mode inside its native window.

---

## 3. Data Pipeline & Near Real-Time Updates

1. **Focus & Process Monitoring (`ProcessAndRexMonitor.swift`):**
   - Listens to `NSWorkspace.didActivateApplicationNotification` for immediate app-switch updates.
   - Runs `/bin/ps -axo pid=,ppid=,args=` on a background utility queue to identify active CLI/desktop agent processes, filtering out persistent background daemons (`codex app-server`, `opencode serve --service`).
   - Walks parent PIDs to flag agents running as descendants of `Rex.app` / `Rex Server`.
2. **Low-Latency File Watching (`FileWatcher.swift`):**
   - Attaches `DispatchSourceFileSystemObject` (`O_EVTONLY`, `.write | .extend | .attrib | .rename | .delete`) to every active agent log file (plus `opencode.db-wal` for OpenCode's WAL-mode SQLite database).
   - Debounces bursts by `60ms` before re-parsing only modified files (`mtime` + `size` cache in `AgentUsageReader`).
   - A 2-second fallback timer discovers brand-new sessions and newly started processes.
3. **Quota & Token Normalization (`AgentUsageReader.swift`):**
   - **`5H` & `7D` Quotas:** Normalized to **remaining %** (`0–100%`).
     - Antigravity runs `agy usage --json` synchronously once at startup and refreshes asynchronously every 30s, mapping the active model to either the `Gemini Models` or `Claude and GPT models` bucket.
     - Codex computes `100 - used_percent` from `event_msg` (`token_count.rate_limits`).
   - **Token Accounting:** Avoids double-counting cached tokens across providers with differing schemas:
     - Antigravity & OpenCode report uncached input and cache reads separately.
     - Codex & CommandCode include cached input inside `input_tokens` / `inputTokens`; TokuBar subtracts `cacheRead` to display clean uncached `IN` + `CACHE` + `OUT` = `TOT`.
     - Claude Code deduplicates streaming assistant chunks by `message.id`.

---

## 4. UI & Motion Architecture

- **Shared Strip Component:** Both the physical Touch Bar (`TouchBarController`) and the 2.5D MacBook Pro hardware illustration (`TouchBarPreviewView`) embed instances of `TokenDashboardView`, guaranteeing 1:1 visual parity when reordering or toggling sections.
- **Drag-and-Drop Pointer Capture:** `DraggableSectionListView` disables `mouseDownCanMoveWindow`, overrides `hitTest(_:)` on rows outside `NSSwitch`, and runs an explicit `window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], ...)` loop with `Motion.rubberBand(...)` boundary friction so dragging stays smooth inside a movable-by-background window.
- **Motion Curves (`Motion.swift`):** Uses strong custom cubic-bezier curves (`(0.23, 1, 0.32, 1)` ease-out for press/enter, `(0.77, 0, 0.175, 1)` ease-in-out for reordering), keeps UI transitions under `200ms`, and respects `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`.

---

## 5. Build & Release Pipeline

- `build.sh` compiles directly with `swiftc -O`, optionally cross-compiling both `arm64-apple-macos13.0` and `x86_64-apple-macos13.0` and combining them via `lipo -create` when `--universal` is passed.
- `scripts/create-dmg.sh` stages `TokuBar.app` alongside an `/Applications` symlink inside a compressed `UDZO` disk image and emits a matching `.sha256` file.
- `.github/workflows/release.yml` runs on `macos-15` whenever a `v*` tag is pushed, builds the universal DMG, and attaches it to a GitHub Release automatically.
