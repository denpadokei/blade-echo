# 刃響 — BLADE ECHO — Export / Distribution Record

Last updated: 2026-12-16 01:42 (Export/Distribution lane; rebuilt after final remediation). No commits, no publishing/uploading performed.

**Rebuild note (2026-12-16 01:41):** Final remediation code changes landed up to 01:38:50 (`scripts/core/game.gd` latest). This export lane then:
1. Added `include_filter="assets/fonts/OFL.txt"` to all three presets so the SIL OFL license text ships inside the PCK/exe and Web PCK.
2. Extended `exclude_filter` with `scenes/prototype/*, scripts/prototype/*` to drop the greybox prototype from shipping builds.
3. Re-exported Windows Release, Windows Debug, and Web (all exit 0), overwriting `builds/`, and copied `OFL.txt` beside the executables and into `builds/web/`.

All sizes, hashes, scan counts, and launch evidence below are from this rebuilt output (the earlier pre-remediation builds are superseded).

## 1. Environment

| Item | Value |
|---|---|
| Godot | `4.7.2.stable.official.ed1daf0bf` |
| Console binary | `E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe` |
| Export templates | `%APPDATA%\Godot\export_templates\4.7.2.stable\` (`version.txt`) |
| Templates used | `windows_release_x86_64.exe`, `windows_debug_x86_64.exe`, `web_nothreads_release.zip` |
| Project | `E:\OpenCode\workspace\2026-12-15_blade-echo` (`config/name="刃響 — BLADE ECHO"`, `config/version="1.0.0"`, main scene `res://scenes/main.tscn`) |
| Renderer | GL Compatibility (`gl_compatibility`), 640×360 internal / 1280×720 window |

Plugin/addon exports are not used; the project has no external plugins.

## 2. Files owned / created by this lane

| Path | Notes |
|---|---|
| `export_presets.cfg` | 3 presets: `Windows Desktop`, `Windows Desktop (Debug)`, `Web` |
| `icon.ico` | 9,872 bytes; sizes 16, 24, 32, 48, 64, 128, 256 (PNG-in-ICO, RGBA) |
| `tools/generate_icon.py` | Deterministic Pillow generator for `icon.ico` (no randomness); `python tools/generate_icon.py` |
| `README.md` | User-facing Japanese README |
| `docs/EXPORT.md` | This record |
| `builds/**` | Ignored outputs (not tracked) |

`project.godot`, gameplay/UI scripts, scenes, resources, tests, and other docs were **not** edited. `--headless --import` was run before exporting (exit 0); it refreshes the `.godot/` cache and the `.import` files it manages. (Note: `--import` also created stray `builds/web/*.png.import` sidecar files because the ignored `builds/` folder was scanned; those `.import` sidecars were deleted from `builds/web/` before the final file listing.)

## 3. Presets (`export_presets.cfg`)

All presets use:
- `export_filter="all_resources"`
- `include_filter="assets/fonts/OFL.txt"`
- `exclude_filter="tests/*, tools/*, docs/*, builds/*, scenes/prototype/*, scripts/prototype/*"`
- `script_export_mode=2`

| # | Name | Platform | runnable | Export path | Build | Notes |
|---|---|---|---|---|---|---|
| 0 | `Windows Desktop` | `Windows Desktop` | true | `builds/windows/BladeEcho.exe` | Release | `binary_format/architecture="x86_64"`, `binary_format/embed_pck=true` |
| 1 | `Windows Desktop (Debug)` | `Windows Desktop` | false | `builds/windows/debug/BladeEchoDebug.exe` | Debug | Same icon/filter/architecture/embed; console wrapper enabled |
| 2 | `Web` | `Web` | false | `builds/web/index.html` | Release (when invoked with `--export-release`) | `variant/thread_support=false`, `variant/extensions_support=false`, `html/canvas_resize_policy=2` |

Shared Windows resource options (both Windows presets):
- `application/modify_resources=true`, `application/icon="res://icon.ico"`, `application/icon_interpolation=4`
- `application/product_name="刃響 - BLADE ECHO"` (Debug: `刃響 - BLADE ECHO (Debug)`)
- `application/file_description` = same as product name
- `application/file_version="1.0.0.0"`, `application/product_version="1.0.0.0"`, `application/company_name="BLADE ECHO"`
- `application/copyright="BLADE ECHO project. DotGothic16 font under SIL OFL 1.1."`
- Main scene is not hardcoded in the preset; Godot uses `application/run/main_scene` from `project.godot` (`res://scenes/main.tscn`).

Note: the project's `config/name` uses an em dash (`刃響 — BLADE ECHO`, also the `%APPDATA%` user dir name), while the Windows exe ProductName/FileDescription uses a plain hyphen (`刃響 - BLADE ECHO`) as specified by the export task.

## 4. Icon

- Source: `tools/generate_icon.py` draws each size natively with hard pixel edges (no anti-aliasing, flat palette) to keep the pixel-art look.
- Palette/motifs follow `icon.svg`: indigo field `#0b0e1a`, border `#1b2238`, crimson moon `#e23b4e` with ring `#ff6b78`, pale-gold diagonal slash `#f2d28a`/`#fff6dc`/`#b98a3a` with a faint echo trail, white slash marks (`#f2ead7`).
- Verification: Pillow `Image.open("icon.ico")` -> format ICO, sizes `[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)]`, each mode RGBA, loads cleanly. Extracted icon from the built exe via `System.Drawing.Icon.ExtractAssociatedIcon` (48×48) on the rebuilt exes.

## 5. Export commands and results (rebuilt 2026-12-16 01:41)

```powershell
$g = "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
$p = "E:\OpenCode\workspace\2026-12-15_blade-echo"

& $g --headless --path $p --import
& $g --headless --path $p --export-release "Windows Desktop" "builds/windows/BladeEcho.exe"
& $g --headless --path $p --export-debug   "Windows Desktop (Debug)" "builds/windows/debug/BladeEchoDebug.exe"
& $g --headless --path $p --export-release "Web" "builds/web/index.html"

Copy-Item "$p\assets\fonts\OFL.txt" "$p\builds\windows\OFL.txt" -Force
Copy-Item "$p\assets\fonts\OFL.txt" "$p\builds\windows\debug\OFL.txt" -Force
Copy-Item "$p\assets\fonts\OFL.txt" "$p\builds\web\OFL.txt" -Force
```

| Step | Exit code | Output |
|---|---:|---|
| `--import` | 0 | Reimport finished (`DONE`), no errors |
| Windows Release | 0 | `builds/windows/BladeEcho.exe` — **114,366,672 bytes**, mtime 2026-12-16 01:41:14 |
| Windows Debug | 0 | `builds/windows/debug/BladeEchoDebug.exe` — **108,274,896 bytes**; `BladeEchoDebug.console.exe` — 57,856 bytes, mtime 2026-12-16 01:41:33 |
| Web Release | 0 | `builds/web/` — 10 files (incl. `OFL.txt`), **45,097,378 bytes**, mtime 2026-12-16 01:41:36–37 |

Hashes:
- `BladeEcho.exe` SHA-256: `9619DF3EAC9A81C84327F1E397BE4C55A1A444A74AF7C4CF545A62B9A9B50645`
- `BladeEchoDebug.exe` SHA-256: `57F2C83FEDB8A5F8219EA0ACFFFDC3E23FBB7A6BEB59585982EC4D75725BF058`
- `assets/fonts/OFL.txt` and the three copies (`builds/windows/OFL.txt`, `builds/windows/debug/OFL.txt`, `builds/web/OFL.txt`): 4,492 bytes each, MD5 `62713C1AE9C71C97C42F00F56DDB3FD0` (all identical).

Export logs confirmed `savepack | ファイルの保存中: res://assets/fonts/OFL.txt` for all three targets, and no `greybox`/`prototype` entries. The release exe is ~34.5 KB smaller than the pre-remediation build even after adding `OFL.txt`, consistent with the greybox scene/script being dropped. (Release build has no console wrapper file; Debug build produced `BladeEchoDebug.console.exe`.)

Web output (`builds/web/`): `index.html` 5,452 B, `index.js` 279,815 B, `index.wasm` 39,514,754 B, `index.pck` 5,231,300 B, `index.audio.worklet.js` 7,298 B, `index.audio.position.worklet.js` 2,973 B, `index.png` 21,443 B, `index.icon.png` 9,785 B, `index.apple-touch-icon.png` 20,066 B, `OFL.txt` 4,492 B. `index.html` contains `GODOT_THREADS_ENABLED = false` and references `index.js` / `index.wasm` / `index.pck`.

## 6. Clean-folder launch tests (rebuilt release)

Test copies (outside the project tree):
- `C:\Users\denpadokei\AppData\Local\Temp\opencode\blade_echo_clean\BladeEcho.exe` (release exe only, 114,366,672 bytes, no other project files)
- `C:\Users\denpadokei\AppData\Local\Temp\opencode\blade_echo_clean_debug\BladeEchoDebug.exe` (debug exe only)

| Test | Command | Result |
|---|---|---|
| Release, headless | `BladeEcho.exe --headless --quit-after 120` (clean folder) | Exited within timeout, **exit 0**. stdout: Godot banner only. stderr: `WARNING: 2 ObjectDB instances were leaked at exit` (known shutdown cache warning, same family as dev/test runs). No script/asset/OFL errors. |
| Release, windowed | `BladeEcho.exe --quit-after 120` (clean folder, hidden window) | **exit 0 in 1,360 ms**. stdout: Godot banner + `OpenGL API 3.3.0 NVIDIA 621.40 - Compatibility - Using Device: NVIDIA - NVIDIA GeForce RTX 5080`. stderr: same `2 ObjectDB instances were leaked at exit` warning only. |
| Debug, headless | `BladeEchoDebug.exe --headless --quit-after 120` (clean folder) | **exit 0**. Same banner and same `2 ObjectDB instances were leaked at exit` warning. |
| Leftover processes | `Get-Process -Name BladeEcho*` after tests | None. Windows were terminated via `--quit-after`. |

Observations:
- The release exe booted and rendered (GL Compatibility context created) with only the exe in the working folder, so assets/fonts/scenes/scripts are served from the embedded PCK and there is no dependency on the dev folder. Boot also succeeded after the greybox prototype was excluded from the PCK.
- `--quit-after N` counts main-loop iterations (windowed 120 frames ≈ 1.4 s wall). The windowed run was hidden and no script/input was attached; it was not a human play session, so no interaction, audio listening, or screenshot was taken from the exported build.
- User data: the game uses `user://save.json` -> `%APPDATA%\Godot\app_userdata\刃響 — BLADE ECHO\`. After the rebuilt launch only `logs/godot.log` was updated; `save.json` does not exist there (boot does not write a save). Existing harness save files in that directory were not modified or deleted.

## 7. Bundled content verification (OFL license, prototype exclusion, excludes)

Godot 4.7.2 writes PCK format version 4 (string-table layout, not a plain `res://` file list), so packages were inspected by byte-level raw substring scans (Python `bytes.count`) of each artifact; the full `OFL.txt` blob comparison is an exact byte-for-byte match of the 4,492-byte source file.

| Needle | `BladeEcho.exe` (114,366,672 B) | `BladeEchoDebug.exe` (108,274,896 B) | `builds/web/index.pck` (5,231,300 B) |
|---|---:|---:|---:|
| `OFL.txt` | 1 | 1 | 1 |
| `SIL OPEN FONT LICENSE` | 1 | 1 | 1 |
| `Version 1.1` | 2 | 2 | 2 |
| `Copyright` | 69 (engine/template strings included) | 69 | 6 |
| full `OFL.txt` (4,492 B) present byte-identical | **yes** | **yes** | **yes** |
| `DotGothic16` | 7 | 7 | 7 |
| `greybox` | 0 | 0 | 0 |
| `scenes/prototype` / `scripts/prototype` | 0 / 0 | 0 / 0 | 0 / 0 |
| `prototype/` | 0 | 0 | 0 |
| `tests/`, `tools/`, `docs/`, `builds/` | 0 each | 0 each | 0 each |
| `test_runner`, `playtest_runner`, `generate_assets`, `capture_screens` | 0 each | 0 each | 0 each |

Note on plain `prototype`: the exes contain 8 occurrences of the bare word `prototype` **all inside the Godot Windows template binary section** (before the embedded PCK start; e.g. GLSL compiler strings "function prototype", engine credits/AUTHORS text), none inside the PCK region. `builds/web/index.pck` contains 0 occurrences. The `blade_echo_clean` release exe with no project files booted fine, confirming nothing in the game depends on the excluded greybox scene/script.

Copies beside deliverables (identical MD5 `62713C1AE9C71C97C42F00F56DDB3FD0` to `assets/fonts/OFL.txt`): `builds/windows/OFL.txt`, `builds/windows/debug/OFL.txt`, `builds/web/OFL.txt`.

Exe resource metadata (PowerShell `FileVersionInfo`, rebuilt exes):
- `BladeEcho.exe`: ProductName `刃響 - BLADE ECHO`, FileDescription `刃響 - BLADE ECHO`, FileVersion `1.0.0.0`, ProductVersion `1.0.0.0`, CompanyName `BLADE ECHO` (icon extractable, 48×48).
- `BladeEchoDebug.exe`: ProductName/FileDescription `刃響 - BLADE ECHO (Debug)`, same versions.

## 8. Verification checklist (mapped to skill `references/export.md`)

| Checklist item | Status | Where verified |
|---|---|---|
| Export target Godot version matches project (4.7.2 stable) | PASS | Export succeeded with `4.7.2.stable` templates; `--version` output matches `project.godot` features (`4.7`). |
| Release vs Debug not confused | PASS | Release exe has no debug console wrapper; Debug exe is `BladeEchoDebug.exe` + console wrapper, exported via `--export-debug`. Both booted as expected. |
| Exe copied to another folder boots | PASS | Clean-folder tests §6 (headless exit 0; windowed exit 0 with OpenGL context). |
| Embedded PCK / no dev-folder dependency | PASS | Release exe alone in temp folder booted and initialized renderer; PCK scan §7. |
| License bundled (OFL) | PASS | Full `OFL.txt` byte-identical in release exe, debug exe, web PCK, plus copies beside executables and in `builds/web/` (§7). |
| Greybox prototype excluded | PASS | `greybox`, `prototype/`, `scenes/prototype`, `scripts/prototype` count 0 in all three PCKs (§7). |
| Save written to `user://` (write succeeds) | NOT VERIFIED in exported build — verified in dev/QA | QA regression suite and gameplay tests exercise `user://save.json` read/write/atomic save using isolated test paths; exported boot did not trigger a save (no `save.json` created). The exported build resolves `user://` to `%APPDATA%\Godot\app_userdata\刃響 — BLADE ECHO\` (log written there during clean runs). |
| Audio plays (no template/codec problem) | NOT VERIFIED by listening in exported build — verified in dev/QA | Audio streams ship inside the PCK; QA tests check Audio autoload/SFX/BGM playback in dev. No human listening test was done on an exported build. |
| Japanese displays (Windows native; Web needs ICU) | PASS for Windows source/font shipping; visual font rendering verified in dev screenshots | Font `DotGothic16-Regular.ttf` is in the PCK and loaded through `GameData.font()`; Visual QA screenshots (windowed, dev run) show Japanese rendering. Exported-build window was hidden, so no exported-build screenshot was captured. Web Japanese display is NOT VERIFIED. |
| Resolution / window mode as intended | PASS (config) | `project.godot`: 640×360 viewport, 1280×720 window override, `canvas_items`/`keep`; settings include fullscreen toggle (dev/QA). Not visually measured in the exported build. |
| Restart from game over | PASS in dev/QA, not re-run in exported build | QA suite covers result-screen `restart` action / retry routing in dev. |

## 9. Web preset status

- Preset `Web` is present and `--export-release "Web" "builds/web/index.html"` exited 0, producing the 10 files listed in §5 using the installed `web_nothreads_*` templates (`variant/thread_support=false`; no SharedArrayBuffer/COOP-COEP headers required by the build). `OFL.txt` is embedded in `index.pck` and also copied to `builds/web/OFL.txt`.
- **Not verified**: serving over HTTP, opening in a browser, input, audio, save behaviour in IndexedDB, Japanese font rendering (ICU is built into the web template, but not tested). Not published.
- `builds/web/` is ignored via `.gitignore`.

## 10. `.gitignore` / repository hygiene

- `.gitignore` already ignores `/builds/` (plus `/build/`, `/exports/`). `git status --short --ignored` shows `!! builds/` and `!! .godot/` while the source files (`export_presets.cfg`, `icon.ico`, `README.md`, `docs/EXPORT.md`, `tools/generate_icon.py`) appear as untracked.
- No commit was made by this lane; nothing was uploaded or published. No production/game code was edited by this lane.

## 11. Remaining unverified items

- Human playthrough on the exported Windows build (interaction, audio listening, gamepad, save round-trip in the exported process, fullscreen toggle in exported process).
- Exported-build screenshots (window run was hidden).
- Full playthrough of all 25 stages in the exported build (QA/playtest coverage was on the dev project; the exported PCK contains the same scripts/resources).
- Any environment other than this Windows machine (no clean VM test, no other GPU driver).
- Web browser launch and runtime behaviour.
- Code signing / SmartScreen reputation (not signed; `codesign/enable=false`).
