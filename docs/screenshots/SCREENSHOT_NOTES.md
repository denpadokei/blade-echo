# Screenshot & Visual QA Notes — 刃響 — BLADE ECHO (V2, real windowed render)

> **Update 2026-12-16:** all 8 Minor issues below were fixed in the visual-fix pass (production UI/FX code). The 23 screenshots were re-captured from the fixed build at 01:44 (`EXIT=0`, `23 saved, 0 problems`), but the two contact sheets were still dated 2026-12-15 23:39; they were regenerated from the latest 23 PNGs at 01:55 with unchanged dimensions/layout. See [Resolution status (2026-12-16)](#resolution-status-2026-12-16) at the end of this file. The original findings below are kept verbatim as the QA record; only status tags were added.

Visual QA pass on the real game (`res://scenes/main.tscn` → GameRoot). No production code,
scenes, resources or data were modified. Only `tools/capture_screens.gd`,
`tools/capture_screens.tscn` and files under `docs/screenshots/` were added.

## Command

```
& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tools/capture_screens.tscn
```

* Exit code `0`, wall time `35.0 s`, `23 saved, 0 problems`. No engine `ERROR` / `WARNING` lines.
* No extra flags were needed (no `--rendering-driver`, no `--resolution` override).

## Device / resolution

| Item | Value |
|---|---|
| Godot | 4.7.2-stable (official), GL Compatibility |
| GPU / driver | NVIDIA GeForce RTX 5080, OpenGL 3.3.0, NVIDIA 621.40 |
| Display | Windows, 3840×2160 primary screen, windowed (not headless) |
| Window | 1280×720 (project override; internal viewport 640×360 scaled 2×, stretch `canvas_items` / `keep`) |
| Captured image | `get_viewport().get_texture().get_image()` = **1280×720** for every shot |
| Audio | default driver; music/SFX play during captures (no audio errors logged) |

## How the runner works (`tools/capture_screens.gd`)

* Instantiates the real `res://scenes/main.tscn` (GameRoot) as a child and drives it only through real entry points:
  `show_title / show_story_select / show_upgrade / show_records / show_settings / start_stage / show_result`,
  `Input.action_press()` for move/attack, and a real `InputEventAction("pause")` for the pause overlay.
* **Save isolation**: `Game.save_path` is pointed at `user://capture_screens_tmp_save.json` before anything runs; the real
  `user://save.json` is backed up (exists / bytes) and restored in a `_cleanup()` that also runs from a 170 s watchdog.
  In this environment `user://save.json` did not exist before or after the run; the temp save (and `.tmp`) were removed.
  Log line: `save isolated: real save existed before=false, save_path restored=true, tmp removed=true`.
* Save data shown in menus is crafted per shot in the temp save only (e.g. 2 chapters unlocked, chapter 0 stages 0-2
  cleared S/A/S, chapter 1 stage 0 cleared B, 120 souls, mixed upgrade levels, 2 of 3 stances). Result screen 11/12 use
  hand-enriched dicts as specified; 11b / 14 / 15 use the **real** `Game.record_stage_clear()` / `record_defeat()` /
  `record_endless()` enrichment (real souls, unlock labels and achievement ids).
* Gameplay shots (06–10) are real play, not overlays: walk right with `move_right` until the encounter triggers, close on
  the nearest spawned enemy and tap `light_attack` (one physics-frame press per tap) until the combo reaches 2. For combat
  shots the runner waits until hitstop has ended and the HUD combo badge has faded in before grabbing the frame.
* Each shot waits 2 rendered frames + `RenderingServer.frame_post_draw` before reading the viewport.
* 04b–04d switch records tabs with `grab_focus()` on the tab button (same path as keyboard ←→), so the focus ring and the
  selected tab agree in the shots.

## Captured files (all 1280×720 PNG)

| File | Bytes | What it shows |
|---|---|---|
| `01_title.png` | 116,792 | Title, progress save: logo lockup 刃響 / 斬 seal / BLADE ECHO, tagline, "現在地 第二章 紅蓮の城門 解放中", 魂 120, 7-button menu (物語 focused), 百鬼夜行 enabled, title_bg + particles, footer hints + v1.0.0 |
| `01b_title_new.png` | 121,542 | Title, fresh save: 魂 0, "物語 第一章 竹林の月 より", 百鬼夜行 dimmed with 「第一章踏破で解放」 padlock tag |
| `02_story_select.png` | 191,460 | Story select, ch0 selected: 第一章 selected (cyan frame), 第二章 unlocked (orange accent), 第三〜五章 未開放; stage rows 01–03 踏破 with S/A/S badges, 04 青竹の待ち伏せ (強敵) selected/未踏破, 05 竹林の主 (宿敵・竹林の主・青嵐) 未開放; 常 focused, 修羅 disabled + 「章踏破で解放」, 基本報酬 魂 +185, 型：月読 line, 出撃/研鑽・型/記録/設定 |
| `02b_story_select_shura.png` | 189,185 | 修羅 unlocked state: ch0 card shows 修 seal + S badge, 第三章 unlocked (未踏破), 修羅 selected (crimson, focused) + 「敵強化・魂1.6倍」, 基本報酬 魂 +260, rows show 修羅 ranks (01 踏破 B, 05 踏破 A selected) |
| `02c_story_select_ch1.png` | 199,182 | ch1 selected: orange accent on detail panel, tagline/desc, rows 01 燃ゆる城外 踏破 B, 02 炎上する橋上 selected/未踏破, 03–05 未開放 |
| `03_upgrade.png` | 230,534 | Upgrade screen: 8 研鑽 rows with kanji seal, name, pips, description, cost and 鍛える button in mixed states (140/215/180 unaffordable+dim, 100 focused, 85/85 enabled, 薬籠・縮地 show 極 maxed); right column 型 cards: 疾風 (装備 button), 月読 (selected, ◆ 装備中), 剛剣 (locked, 「第二章踏破で解放」) |
| `04_records.png` | 132,339 | Records 戦績 tab: 戦歴 column (討伐数 184 … 総獲得魂 2,380) and 挑戦 column (所持魂 120, 最高到達波 第12波, 踏破舞台 4/25, 解放した章 2/5, 修羅踏破 0/5, 修羅の道 未解放, 解放した型 2/3, 実績 5/16) |
| `04b_records_chapters.png` | 149,001 | 章別成績 tab: 5 chapter rows × 5 stage cells with 常/修 badges; cleared ranks on ch0 (S/A/S) and ch1 (B), locked chapters dimmed; scrollbar on the right |
| `04c_records_achievements.png` | 168,034 | 実績 tab: 16 rows scrollable (8 visible), 5 達成 (gold bar + filled diamond) / 未達成 (dim + hollow diamond), footer 「達成 5 / 16」 |
| `04d_records_bestiary.png` | 155,251 | 妖怪図鑑 tab: 妖怪 2-column cells (足軽/浪人/弓兵/忍/剛力/僧兵/陰陽師) + 宿敵 header (「全5体」) at the bottom, scrollbar |
| `05_settings.png` | 92,667 | 設定: 音量 section (マスター音量 80% focused, 音楽音量 65%, 効果音量 80%) and 表示・演出 section with all 6 checkboxes (画面揺れ on, ダメージ表示 on, フルスクリーン off, 演出を控えめに off, パーティクル on, 振動 on), all inside the centre panel |
| `06_training.png` | 104,292 | Real training stage ~4.0 s in: dojo backdrop (moon, lanterns, bamboo), floor, player mid light-swing (slash arc) hitting the ashigaru dummy, hit spark, damage numbers, combo badge 「D / 2 連撃」, HUD player panel (月読, 薬×4, HP 130/130, 刃気 9), 修練場/道場 + timer, bottom-left 修練場 controls panel |
| `07_stage_ch0.png` | 132,767 | Story 1-1 (竹林の入口) mid-combat at 0:02.6: bamboo night parallax (moon, torii), floor, WAVE 1/2 chip, player + slash arc vs ashigaru (enemy attack tell ring visible), damage numbers 14/15, combo 「D / 2 連撃」, HUD (第一章 竹林の月 / 竹林の入口 / 常) |
| `08_stage_ch2_ice.png` | 88,110 | Story 3-1 (吹雪の入口) mid-combat at 0:01.9: ice theme (snow mountains, frozen lake, icicles, blue floor), shinobi hit + hit spark, archer idle at range, WAVE 1/2 chip (+ fading WAVE 1/2 toast), combo badge, HUD (第三章 氷刃の谷) |
| `09_boss.png` | 137,597 | Boss 1-5 at 0:06.8: boss 青嵐 (竹林の主・青嵐) in windup with cyan wind ring, player HP 99/130, boss bar 「相 I ◆◇ / 竹林の主・青嵐」 + crimson HP bar + 体勢 gauge, a cyan kamakaze projectile with trail near the left edge, bamboo/torii backdrop |
| `10b_endless_wave.png` | 145,434 | Endless wave 1 at 0:01.6: banner 「百鬼夜行 / 果てなき百鬼の夜」, WAVE 1 toast, WAVE 1 chip, 「百鬼夜行 / 常」 panel, two ashigaru materialising with spawn rings, pink gate pillars at both arena edges |
| `10_endless.png` | 133,113 | Endless wave 1 mid-combat at 0:02.2: player slashing a hit-flashed ashigaru, second ashigaru approaching, WAVE 1 chip, combo 「D / 2 連撃」, gates + bamboo backdrop |
| `11_result_victory.png` | 140,881 | Result (victory, 1-1, rank SSS, 96.4 s, +168 魂, 初踏破): 勝利, rank seal SSS, 戦績 panel, 解放・実績 (解放 型『月読』解放, 実績 初陣 + 無傷の剣 with descriptions), buttons 次の舞台へ (primary) / 再挑戦 / 章選択へ |
| `11b_result_boss_clear.png` | 148,024 | Result from real `record_stage_clear(0,4,0,…)`: 勝利 + 踏破 seal, SS seal, +462 魂, 初踏破 + 無傷 badges, notices 第二章 紅蓮の城門 解放 / 修羅の道 解放 / 型『月読』解放 / 実績 初陣 + 「他 2 件」 |
| `12_result_defeat.png` | 125,712 | Result (defeat, 1-3 月下の広場): 無念, no rank seal, broken-blade rule, 3 flavor lines, 戦績, 戦果 panel with 「次なる挑戦で、新たな力が目覚める。」, buttons 再挑戦 (primary) / 章選択へ / タイトルへ |
| `13_pause.png` | 83,950 | Pause overlay opened with a real `pause` action event during training: 一時停止 panel with 修練場 / 型 月読 / 経過 0:03.9, buttons 再開 (focused) / 最初から / タイトルへ, dimmed HUD + stage behind; `tree.paused=true`, resumed to `false` afterwards |
| `14_result_ending.png` | 159,787 | Ending result from real `record_stage_clear(4,4,0,…)`: 勝利 + 踏破, 第五章 鬼哭の天守 / 鬼哭の魔王, SS seal, +756 魂, 終幕 (3 ending lines + 「── 刃響 完 ──」), 解放 修羅の道 解放 + 「他 3 件」, buttons 章選択へ (primary) / 再挑戦 / タイトルへ |
| `15_result_endless.png` | 141,319 | Endless result from real `record_endless(12,…)`: 百鬼夜行 終了, 到達 / 第12波, 最高記録 第12波, +131 魂, 自己ベスト badge, 戦績 (到達波 第12波 …), 実績 夜行十波, buttons 再挑戦 (primary) / 章選択へ / タイトルへ |
| `grayscale_contact.png` | 352,834 | 2×3 grayscale (luminance) sheet at 50% (`1316×1206`) of 01_title, 02_story_select, 05_settings, 07_stage_ch0, 09_boss, 11_result_victory — legibility / colour-independence check; regenerated 01:55 from the latest PNGs |
| `contact_sheet.png` | 1,029,668 | All 23 captures at 25% (320×180, 4 columns, `1320×1256`) with labels; regenerated 01:55 from the latest PNGs |

Contact sheets were produced with a temporary Pillow script (Pillow 13.0.0, Python 3.11): grayscale sheet =
`Image.open(...).convert("L").resize((640,360))` of the six key shots laid out 2 columns with labels; colour sheet =
`convert("RGB").resize((320,180))` of every `[0-9]*.png`. Both were regenerated on 2026-12-16 01:55 from the 23
individual PNGs captured at 01:44 (the earlier sheets dated 2026-12-15 23:39 are superseded); dimensions and layout
are unchanged. No individual screenshot and no capture tool was modified.

## Overall verdict

The V2 build renders correctly in a real window. All backgrounds, sprites, fonts, UI theme, HUD, pause overlay and
result screens draw as designed; no missing textures, no empty/black screens, no placeholder fallbacks, no broken HUD
element, no screen-edge clipping of text, no crashes, no engine errors. Real gameplay flow (training, story encounter
trigger → gate → spawn → hits/combo, boss spawn → windup → boss bar, endless wave loop, pause → resume) works.

**Major issues found: none.**

## Minor issues (visual polish; none hide information)

1. **[Resolved 2026-12-16] Upgrade row description touches / is crossed by the row's bottom border** — `03_upgrade.png` (every one of the 8
   rows; clearest on 鉄身 / 刃磨 / 薬籠 / 縮地). The 12 px description is drawn with baseline `y = 28.0`
   (`scripts/ui/upgrade_screen.gd:334`) inside a `ROW_H = 30.0` row (`upgrade_screen.gd:15`) whose 1 px border sits at
   `y = 29.5` (`upgrade_screen.gd:303`), so glyph bottoms/descenders collide with the border line. Fix direction: raise the
   description to ~`y = 26.5` or grow `ROW_H`/`ROW_STEP` by 2 px. (Read-only finding — not changed.)
2. **[Resolved 2026-12-16] HP readout contrast over the HP fill** — `06_training.png`, `07_stage_ch0.png`, `08_stage_ch2_ice.png`,
   `09_boss.png`, `10_endless.png`, `10b_endless_wave.png`, `grayscale_contact.png`. `HP 130/130` is ivory `#f2ead7`
   over the healthy fill `Color(0.78, 0.92, 0.76)` (`scripts/ui/hud.gd:808-813`, text at `hud.gd:922`) and relies on a
   1 px dark shadow. In colour it is readable; in the grayscale sheet it is the least legible text in the HUD (≈1.1:1
   relative-luminance contrast between `#f2ead7` and the `0.78/0.92/0.76` fill, before the shadow). A dark inner plate behind the number, or a darker fill / dark text, would make it
   robust. (The low-HP crimson fill and the 危 tag were not exercised.)
3. **[Resolved 2026-12-16] Chained damage numbers overlap each other** — `07_stage_ch0.png` (14 over 15), `08_stage_ch2_ice.png` (15 over 15,
   reads as a smeared glyph), `10_endless.png`, less so in `06_training.png`. Each number lives 0.70 s and rises 34 px
   (`scripts/game/fx.gd:243`), so hits 0.15–0.25 s apart separate by only ~8–12 px while glyphs are 12 px + outline.
   Fanning successive numbers sideways or staggering their rise would fix it.
4. **[Resolved 2026-12-16] The WAVE label is shown twice at the same time** — `08_stage_ch2_ice.png` (chip `WAVE 1/2` at top-centre plus a
   fading `WAVE 1/2` toast right below the top-right panel), `10b_endless_wave.png` (chip `WAVE 1` + toast `WAVE 1` under
   the banner). `HUD._draw_wave_counter()` (`scripts/ui/hud.gd:1004-1037`) and `HUD._draw_wave_toast()`
   (`hud.gd:1240-1258`) both render the same `wave_label` set by `Stage._hud_wave()` (`scripts/game/stage.gd:1185`, `:1237`).
   Cosmetic redundancy; the toast could be suppressed when the persistent chip already shows the same text.
5. **[Resolved 2026-12-16] Result notice list hides items behind 「他 N 件」** — `11b_result_boss_clear.png` shows 3 unlocks + 初陣, then
   「他 2 件」 (chapter_1 and 無傷の剣 are not visible); `14_result_ending.png` shows the 3-line ending text plus one unlock
   and 「他 3 件」 (all three newly earned achievements — 第五章踏破 / 見切りの初歩 / 三つの型 — are collapsed). This is the
   designed overflow in `ResultScreen._draw_notice_list()` (`scripts/ui/result_screen.gd:588-609`), and nothing is clipped,
   but on the ending screen the newly unlocked achievements are never individually readable. Consider giving the ending
   block less height or listing achievements before unlocks.
6. **[Resolved 2026-12-16] Endless result left column is crowded** — `15_result_endless.png`: 「最高記録 第12波」 (baseline y = 198) sits
   directly above the 「獲得魂」 label (baseline y = 215), 17 px pitch for 11 px text, and the 自己ベスト badge follows
   right under 「+131 魂」. Sources: `_draw_endless_block()` (`scripts/ui/result_screen.gd:462-469`) vs the souls block
   (`result_screen.gd:435-440`). No overlap, but tighter than the victory layout.
7. **[Resolved 2026-12-16] Bestiary odd cell stretches to full width** — `04d_records_bestiary.png`: 陰陽師 (7th normal enemy) is drawn as one
   full-width cell instead of a half-width cell matching the rows above, because a single sketch gets
   `SIZE_EXPAND_FILL` in its HBoxContainer (`scripts/ui/records_screen.gd:399-402`). Purely cosmetic.
8. **[Resolved 2026-12-16] Story-select footer 型 line is tightly packed** — `02_story_select.png`, `02b_story_select_shura.png`,
   `02c_story_select_ch1.png`: 「型：月読 受け流しの型。…」 (baseline y = 318, `scripts/ui/story_select_screen.gd:464`) sits
   ~3 px under the 常/修羅 buttons and ~4 px above the footer plate's bottom border (`story_select_screen.gd:35-36`,
   `:451`). Not clipped, but the tightest text block on that screen.

## Low / cosmetic observations

* **[Resolved 2026-12-16] Settings section header spacing** — `05_settings.png`: the 「表示・演出」 header follows the 効果音量 row with no
  extra gap (`SECTION_H = 18`, `ROW_GAP = 1`, `scripts/ui/settings_screen.gd:21-24`, `:88-94`), whereas 「音量」 has the
  panel's top padding. Legible; grouping would read better with 2–3 px more space.
* **[Resolved 2026-12-16] Locked stance unlock note uses the same gold as interactive highlights** — `03_upgrade.png`, 剛剣 card:
  「第二章踏破で解放」 is `UiKit.GOLD.darkened(0.28)` (`scripts/ui/upgrade_screen.gd:392`) next to the 疾風 card's 装備
  button; it could be misread as an action at a glance. The card is otherwise visibly dimmed, so impact is low.
* **[Resolved 2026-12-16] Combo display hugs the right screen edge** — `06_training.png`, `07_stage_ch0.png`, `08_stage_ch2_ice.png`,
  `10_endless.png`: the combo numbers/連撃 are right-aligned at x ≈ 634–636 of 640 (`COMBO_BADGE` ends at 634,
  `scripts/ui/hud.gd:61`; 連撃 right edge 634, `hud.gd:1108-1109`), leaving a 2–3 logical px margin. Not clipped at 1–2
  digits; worth checking that 3-digit combos and the rank badge do not collide for long chains (not captured).
* **[Resolved 2026-12-16] 刃気 numeric value floats at the panel's right edge** — every HUD shot: the value rect is
  `Rect2(168, 49, 78, 14)` right-aligned (`scripts/ui/hud.gd:945-953`), so 「9」 / 「0」 sits ~78 px right of the resolve
  bar end. Reads as intended (value column), noted only for completeness.
* **Boss shot far-left FX** — `09_boss.png`: the cyan crescent + translucent after-images near the left edge are the
  boss's wind-blade projectile and trail (legit FX), not a stray sprite.

## Colour-independence check (`grayscale_contact.png`)

* Title / story select / settings / result: hierarchy, focus frames, locks (dimmed cards, padlock tag, 未開放),
  rank badges (letter S/A/SS/SSS), checked vs unchecked boxes (inner filled square), 踏破/初踏破 seals and the
  解放/実績 tags (text differs, not only colour) all remain readable in grayscale.
* HUD (`07_stage_ch0`): panels, WAVE chip, combo badge and timer read fine; the **HP number over the pale green fill is
  the one element that loses legibility** in grayscale (Minor #2). Player / enemy silhouettes and the slashing arc stay
  distinguishable from the background.
* Boss bar (`09_boss`): name, phase pips and bar border remain visible; the empty 体勢 gauge is faint but its label is
  readable.

## Not captured / limits of this pass

* No real end-to-end stage clear through `Stage.finish_stage → GameRoot._on_stage_finished → ResultScreen`: result
  screens were opened with `GameRoot.show_result()` (crafted enriched dicts for 11/12, real `Game.record_*` enrichment
  for 11b/14/15). The stage→result transition itself is not visually verified.
* Only three of the five parallax themes were rendered (dojo/training, bamboo ch0, ice ch2); castle (ch1), storm (ch3)
  and citadel (ch4) backgrounds were not captured. 修羅-difficulty gameplay and elite enemies were not played.
* Parry/perfect-dodge/counter/ultimate/heal feedback, the 「見切り」 popup, enemy death FX, low-HP 危 vignette, the
  title quit-confirm modal, upgrade purchase flash and 修羅 result variants were not captured.
* Combat frames come from real input but the exact frame depends on enemy AI timing: text overlays (damage numbers,
  hit flash, enemy attack tell) differ slightly run to run. Re-running the command regenerates all 23 PNGs.

## Resolution status (2026-12-16)

All 8 Minor issues and the Low/cosmetic notes above were fixed in production UI/FX code during the visual-fix pass
(7 files under `scripts/ui/` and `scripts/game/fx.gd`; no tests, scenes or resources touched). The capture command
above was re-run twice; the final run exited `0` with `23 saved, 0 problems` and no engine errors/warnings, and the
23 PNGs were regenerated from the fixed build at 01:44. The two contact sheets were not part of that re-capture and
remained dated 2026-12-15 23:39; on 2026-12-16 01:55 they were regenerated from the latest 23 PNGs with unchanged
dimensions/layout. No individual screenshot was modified by that sheet-only regeneration, and
`tools/capture_screens.gd` was not touched.

| Note | Status | Fix summary |
|---|---|---|
| Minor 1 upgrade row description vs border | Fixed | Row height/pitch adjusted (`ROW_H` 30→33) so the 12 px description clears the bottom border |
| Minor 2 HP readout contrast | Fixed | Darker HP fill ramp + 3 px ink outline behind the HP readout; legible in grayscale |
| Minor 3 chained damage numbers overlap | Fixed | Deterministic staggered offsets per successive number (resets after idle) |
| Minor 4 duplicate WAVE label | Fixed | Top chip suppressed while the WAVE toast is visible |
| Minor 5 result notices behind 「他 N 件」 | Fixed | Notice list chains 1-col → 2-col layouts before collapsing; compressed ending block |
| Minor 6 endless result crowding | Fixed | Souls block shifted down; best-record line/badge spaced |
| Minor 7 bestiary odd cell full width | Fixed | Expanding spacer keeps 陰陽師 in a half-width cell |
| Minor 8 story-select 型 line packed | Fixed | Row height / diff-button / footer plate / stance baseline re-spaced |
| Low settings section header spacing | Fixed | 4 px section gap, adjusted section height/panel height |
| Low locked stance unlock note gold | Fixed | Locked note uses muted colour + hollow-diamond lock marker |
| Low combo display hug right edge | Fixed | `COMBO_RIGHT` shifted 6 px left for badge/number/label/timer |
| Low 刃気 value floats at right edge | Fixed | Resolve value / 「Q 奥義」 anchored just left-aligned after the bar |
| Low boss shot far-left FX | Not an issue | Legit boss projectile + trail (no change) |
