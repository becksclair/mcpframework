# Repository Guidelines

## Project Structure & Module Organization
- Source code lives in `src/`. Public API is exposed via `src/mcpframework.nim`; internal modules go under `src/mcpframework/` (e.g., `src/mcpframework/submodule.nim`).
- Tests live in `tests/`. The `tests/config.nims` adds `src/` to the path so tests can import the library.
- Package metadata is in `mcpframework.nimble` (Nimble package file).

## Build, Test, and Development Commands
- `nimble build` — Builds the library using Nimble.
- `nimble test` — Runs unit tests in `tests/` (files typically starting with `t`).
- `nimble develop` — Installs a symlinked dev version for local projects.
- `nimble check` — Type-checks the project without compiling.

## Coding Style & Naming Conventions
- Indentation: 2 spaces; no tabs.
- Naming: Types use `PascalCase` (e.g., `Submodule`); procs/vars use `camelCase` (e.g., `initSubmodule`, `add`); modules/files are lowercase (e.g., `submodule.nim`).
- Formatting: Use `nimpretty` (example: `nimpretty --indent:2 src`). Keep lines readable (<100 chars preferred).

## Testing Guidelines
- Framework: Nim’s `unittest` (see `tests/test1.nim`).
- Location: Place tests under `tests/`; name files starting with `t` (e.g., `tests/t_add.nim`).
- Running: `nimble test`. Write fast, deterministic tests that assert public API behavior.

## Commit & Pull Request Guidelines
- Commits: Write concise, present-tense summaries; prefer Conventional Commits when possible (e.g., `feat: add add() helper`, `fix: correct overflow in add`).
- Pull Requests: Include a clear description, linked issues (e.g., `Closes #123`), and any relevant output/screenshots for behavior changes. Keep PRs focused and small.
- CI Expectations: PRs should pass `nimble check` and `nimble test` locally before review.

## Security & Configuration Tips
- Toolchain: Use Nim `>= 2.2.4` (see `mcpframework.nimble`). Install/update via Nimble.
- Dependencies: Pin via Nimble; avoid introducing global state or unsafe `when defined(release)` shortcuts without justification.

## Contributor Notes
- Public API should be re-exported from `src/mcpframework.nim`.
- Add new modules under `src/mcpframework/` and corresponding tests under `tests/`.
