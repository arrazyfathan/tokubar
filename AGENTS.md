# AGENTS.md

Guidelines for contributors and coding agents working on **TokuBar** (`com.tokubar.app`), a native macOS Touch Bar and menu bar utility for monitoring AI coding agent token usage, context windows, and rate limits.

## Build & Verification

- Fast incremental UI dev watcher (auto-rebuilds & relaunches on save): `./scripts/dev.sh` (supports `--tab layout|agents|appearance|general|about`, `--focus`, `--clean`, `--once`)
- Build locally: `./build.sh --local`
- Build universal binary (`arm64` + `x86_64`): `./build.sh --local --universal`
- Verify parsers & Touch Bar bridge from CLI: `./build/TokuBar.app/Contents/MacOS/TokuBar --dump`
- Package installable DMG locally: `./scripts/create-dmg.sh`
- Keep zero third-party runtime dependencies; link only macOS system frameworks (`AppKit`, `Foundation`, `QuartzCore`, `sqlite3`).
- Avoid App Sandbox or Mac App Store-only assumptions; `DFRBridge.swift` dynamically loads private `DFRFoundation` / `NSTouchBar` selectors at runtime with safe availability checks.

## Commit Message Conventions

Follow Conventional Commits (`<type>(<optional scope>): <description>`):

- Allowed types:
  - `feat`: new user-facing feature or agent integration
  - `fix`: bug fix
  - `docs`: documentation-only changes
  - `style`: formatting or visual polish with no logic change
  - `refactor`: code restructuring without behavior change
  - `perf`: performance or memory improvement
  - `test`: adding or updating tests/verification scripts
  - `build`: build system, DMG packaging, or compiler flag changes
  - `ci`: GitHub Actions workflows or release automation
  - `chore`: maintenance tasks or initializing the repository.
- Scope is optional. When useful, name the affected feature or component, such as `touchbar`, `preview`, `layout`, `agents`, `codex`, `antigravity`, or `release`. Do not use issue identifiers as scopes.
- Description is required. Use imperative, present-tense wording, start with a lowercase letter, and omit the final period (for example, `fix(layout): prevent window dragging during section reorder`).
- An optional body explains the motivation and how behavior changes from before. Use imperative, present-tense wording.
- Use optional footers for issue references, such as `Closes #123` or `Fixes JIRA-456`.
- For breaking changes, add `!` immediately before the subject's colon and include a footer starting with `BREAKING CHANGE:`. Put a single-line explanation after a space, or separate a multiline explanation from the marker with a blank line.
- Use `chore: init` for an initial commit. Preserve Git's default merge subject (`Merge branch '<branch name>'`) and revert subject (`Revert "<reverted commit subject line>"`).
- When determining the next release version, increment the major version for breaking API/UI changes, the minor version for other `feat` changes, and the patch version otherwise. This convention does not authorize version bumps during unrelated work.

Examples:

```text
feat(touchbar): add draggable section ordering
fix(layout): soften divider hairline contrast in light mode
perf(watcher): debounce kqueue log updates to 60ms
docs: document commit message conventions
build: add universal binary and dmg packaging script
```

```text
feat(prefs)!: migrate preferences namespace to tokubar

Rename UserDefaults keys from agentbar.* to tokubar.* to match the new app identity.

Closes #123

BREAKING CHANGE: existing agentbar.* preferences are no longer read automatically
```

Reference: [Conventional Commits](https://www.conventionalcommits.org/). Adapted from [Bengt Brodersen's Conventional Commit Messages cheatsheet](https://gist.github.com/qoomon/5dfcdf8eec66a051ecd85625518cfd13), provided under the MIT License.
