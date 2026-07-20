# SuperGrok for Zed — macOS final fix report

**Branch:** `feat/macos-menubar-app`  
**Date:** 2026-07-20

## Status: complete

All Critical + Important whole-branch review findings addressed, verified, and committed.

## Fixes

| ID | Finding | Resolution |
|----|---------|------------|
| C1 | Connector not in `.app` Resources (no Copy Bundle Resources) | Post-build script in `project.yml` copies `Resources/connector` → `$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/connector` with `cp -R -P` (symlinks preserved). Pre-build still runs `bundle-connector.sh`. |
| C2 | Non-relocatable uv venv (machine-local shebangs/symlinks) | `scripts/bundle-connector.sh` installs standalone CPython into `connector/python/`, creates relocatable venv, forces `bin/python` → relative `../python/bin/python3.12`. `ServiceController.bundledServeCommand` **prefers** `bin/python3 -m supergrok_zed serve`. |
| I3 | Start/stop race | `ServiceStore` uses `startGeneration` UUID; `stop()` invalidates; `start()` only sets `.connected`/`.error` if token still current. |
| I4 | `0.0.0.0` bind via Advanced UI | Host field removed; Advanced Settings locks host to `127.0.0.1` on save. Remote bind remains CLI-only (`SUPERGROK_ZED_ALLOW_REMOTE=1`). |
| I5 | Env file quoting | `writeEnvFile` writes `XAI_API_KEY='…'` with `'` → `'\''` bash-safe escaping. |

## Residual limitations (documented in README)

- Arch-specific native wheels / CPython (arm64 vs x86_64).
- First bundle needs network (uv download); `.app` then self-contained for that arch.
- `pyvenv.cfg` `home=` may be absolute from build tree; runtime uses relative `bin/python3`.

## Verification

```
uv run pytest -q          → 22 passed
xcodebuild test (macOS)   → 20 tests, 0 failures
xcodebuild build Debug    → BUILD SUCCEEDED
```

### Built app Resources/connector

```
…/SuperGrok for Zed.app/Contents/Resources/connector/bin/
  python  → ../python/bin/python3.12   (relative)
  python3 → python
  python3.12 → python
  supergrok-zed, uvicorn, …
```

Runtime check inside built app:

```
bin/python3 -c "import supergrok_zed; print(supergrok_zed.__version__)"  → 0.1.0
bin/python3 -m supergrok_zed --help  → ok
```

## Commits

See git log on this branch for the fix commits created after this report was drafted.
