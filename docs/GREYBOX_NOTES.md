# Greybox Prototype Notes — 刃響 — BLADE ECHO

## Purpose
Shape-only vertical slice (1 screen / 1 rule / 1 minute, per `godot-game-development` workflow §4 + `game-feel.md`)
to tune the core loop alongside the full game: read the enemy windup → parry (counter 1.5× + stagger) or dash i-frames
(見切り, next hit 1.5×) → punish with the light 3-hit chain / heavy → kill (60 HP) → instant respawn → repeat.
Files: `scenes/prototype/greybox.tscn` (root `Node2D` + script), `scripts/prototype/greybox.gd` (whole scene built in
code: inner classes `GreyPlayer`, `GreyEnemy`, `FxLayer`, `Backdrop`, `RectVis`), this note. Not shipped gameplay.
No sprites, no audio, no autoload references; the only external read is the optional project font
(`assets/fonts/DotGothic16-Regular.ttf`, for CJK labels; falls back to the default font if missing).

## How to run
- Play: open `scenes/prototype/greybox.tscn` in Godot 4.7.2 and press F6 (640×360 viewport, 1280×720 window override).
- Headless smoke (exit 0, no script errors):
  `& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://scenes/prototype/greybox.tscn --quit-after 120`

## Screen and controls
- 640×360, dark background, floor line at screen y=280 (node origins = feet), room bounds x∈[48, 592] as posts.
  Spawns: player (210, 280), enemy (440, 280). No camera: `shake()` offsets `World`; `HUD` (CanvasLayer 10) is unaffected.
- Keys (project actions): A/D or arrows move · Space jump · J / left click light · K / middle click heavy ·
  L / right click parry · Shift / mouse 5 dash · R reset (works any time, including on defeat).
- HUD: title, HP, 敵 HP, 撃破 count, buff ("カウンター / 見切り 1.5× 残り x.xs"), debug line
  `player:<state> enemy:<state> time_scale:<x>`, two hint lines (incl. "R:リセット"), defeat overlay 無念 + "R / リセットで再挑戦".
- Cues: enemy windup = yellow pulsing body + "!" mark + growing slash preview; active = red slash box; stagger = violet
  body/HP bar; player buff = gold (counter) or cyan (見切り) outline; hit spark + ring + floating damage number.

## Exported tuning (on the `Greybox` root, read live every frame)
| Group | Defaults |
|---|---|
| Movement | `run_speed 235`, `jump_velocity -520`, `gravity 1500`, `max_fall_speed 900`, `acceleration_ground 3200`, `acceleration_air 2200`, `ground_friction 2400`, `jump_cut_velocity -230`, `coyote_time 0.09`, `buffer_time 0.12` |
| Dash | `dash_speed 560`, `dash_duration 0.17`, `dash_cooldown 0.36`, `iframe_time 0.22` |
| Parry | `parry_total 0.34`, `parry_window 0.16`, `parry_cooldown 0.32`, `counter_window 1.4`, `counter_buff_mult 1.5`, `perfect_dodge_buff_time 1.5`, `perfect_dodge_buff_mult 1.5` |
| Player Hurt | `player_max_hp 100`, `post_hit_invuln 0.55`, `hurt_time 0.22`, `hurt_knockback (190, -170)` |
| Attacks | `light_swings` (Array[Dictionary] ×3), `heavy_swing` (startup/active/recover, range/height, damage, hitstop, shake, kb_x/kb_y, hitstun, lunge), `attack_buffer_time 0.40` |
| Enemy | `enemy_max_hp 60`, `enemy_damage 14`, `enemy_attack_interval 1.8`, `enemy_first_attack_delay 0.9`, `enemy_attack_range 80`, `enemy_approach_stop 58`, `enemy_walk_speed 60`, `enemy_windup 0.45`, `enemy_active 0.10`, `enemy_recover 0.55`, `enemy_slash_range 92`, `enemy_slash_height 60`, `enemy_knockback (210, -150)`, `enemy_stagger_time 0.95`, `enemy_stagger_damage_mult 1.3`, `enemy_knockback_friction 700`, `enemy_respawn_delay 0.6` |
| Feel | `hitstop_slow_scale 0.05`, `hitstop_counter_bonus 0.015`, `hitstop_player_hit 0.03`, `hitstop_parry 0.09`, `hitstop_dodge 0.035`, `parry_shake 4`, `player_hit_shake 5`, `kill_shake 4`, `shake_duration 0.16`, `max_shake 12`, `spark_life 0.20`, `ring_life 0.24`, `number_life 0.6` |

Attack tables (V2 §4; lunge = prototype addition): light1 0.06/0.08/0.13, r66×h62, dmg 12, hitstop 0.035, shake 2.2,
kb (60,0), hitstun 0.22, lunge 60 · light2 0.06/0.08/0.14, r70×h62, dmg 13, 0.04, 2.4, (75,-10), 0.24, lunge 70 ·
light3 0.09/0.10/0.20, r86×h62, dmg 20, 0.065, 4.5, (260,-80), 0.40, lunge 110 · heavy 0.20/0.10/0.22, r102×h68, dmg 26,
0.07, 5.5, (360,-110), 0.45, lunge 110.

## Design / tuning decisions
- Physics uses the project layer bits: player_body 1 (mask 2), world 2, enemy_body 4 (mask 2), enemy_hurtbox 8,
  player_hurtbox 16, player_attack 32 (mask 8), enemy_attack 64 (mask 16). The player hitbox is disabled and aligned at
  swing start, enabled on the first active frame, and overlaps resolve from the next physics frame (no analytic fallback).
  The enemy hitbox is aligned during windup (tracks facing) and queried only during the 0.10 s active window, once.
- Enemy cadence: cooldown resets to `enemy_attack_interval` (1.8 s) at windup start, so windups recur about every 1.8 s
  in range (1.1 s attack + ~0.7 s idle); first attack after 0.9 s. It walks in at 60 px/s to 58 px; windup starts at
  dist ≤ 80 px. Non-stagger hits interrupt the windup and apply hitstun; hits during STAGGER (0.95 s) deal ×1.3 and do
  not extend it. 60 HP dies to L1+L2+L3+heavy (71) or parry → counter heavy (50.7) plus one light.
- Parry succeeds only in the first 0.16 s of the 0.34 s stance; the last 0.18 s is vulnerable recovery. Success grants
  counter 1.5× for 1.4 s (next landed hit only; hitting clears it), 0.10 s invuln, and staggers the enemy. 見切り fires
  only while dashing (`dash_t ≤ iframe_time`); leftover dash invuln is "ignored" with no buff. A real hit deals 14,
  knocks back, gives 0.55 s invuln, and clears buff/combo buffer.
- Hitstop: single token in the root — `hitstop(sec)` bumps the token, sets `time_scale = 0.05`, awaits
  `create_timer(sec, true, false, true)`, and restores 1.0 only if the token is still current. `reset_all()` and
  `_exit_tree()` bump the token and force 1.0. Shake decays in real time (`delta / time_scale`), capped by `max_shake`.
  Squash/stretch and enemy target-shake touch only the `Visual` child (never the body, hitbox or hitbox alignment).
- Jump buffer is 0.12 s per the orchestrator spec (V2 lists 0.13 for the real Player). `attack_buffer_time 0.40`
  chains light→light→light and heavy after any swing; light pressed during light3 is ignored, heavy after light3 works.
- Reset is an in-place `reset_all()` (no scene reload): player, enemy, FX, kills, overlay and time_scale all restored.

## Verified behaviour (headless `--fixed-fps 60`; temporary self-check 46 PASS / 0 FAIL, deleted afterwards)
- Lands on floor: feet y=280, `is_on_floor()`, state `idle`. Right/left input moves x and sets facing. Jump leaves the
  floor (state `air`, vy<0) and lands back at y=280.
- Light1 input → enemy HP 60→48 six frames later (0.06 startup + 1–2 frames Area2D overlap latency); min time_scale
  0.05; back to 1.0 within ~3 frames. Buffered chain L1→L2→L3→heavy: HP 60→48→35→15→0, `kills=1`, enemy untargetable
  while dead, respawns at 60 HP 39 frames after death (0.6 s + hitstop), placed ≥110 px from the player.
- Parry pressed 22 frames after windup observed (~0.12–0.13 s before impact): HP stays 100, enemy `stagger`, counter
  buff 1.5× for 1.4 s, hitstop 0.09. Counter heavy on staggered enemy: 60→9.3 (50.7 dmg), buff consumed. Unguarded
  hit: 100→86, state `hurt`, invuln 0.55, no double hit. Dash on the active frame: HP 100, 見切り buff 1.5× for 1.5 s,
  enemy not staggered, dodge hitstop 0.035; dash ends after ~0.17 s.
- Lethal hit: HP 0, `dead`, 無念 overlay visible; `reset_all()` restores everything within 1–2 frames. Overlapping
  hitstops, reset-during-hitstop and freeing the root (`_exit_tree`) all return time_scale to 1.0.
- Windowed smoke render (2 frames, temp script deleted) confirmed dark bg, floor line, posts, HUD Japanese text, enemy
  windup telegraph ("!" + preview), slash box, flash, hit number and HP bars draw as intended.

## Limitations
- Not human-playtested yet: the 1-minute loop feel and the 0.16 s parry window vs 0.45 s windup still need a real session.
- No audio, sprites, heal, ultimate, stances, posture/BREAK, air-dash or dash-cancel; single enemy; no pause menu.
- `project.godot` binds both `heal` and `restart` to R; the greybox treats R as reset (no heal) — the real Input Map
  should resolve that overlap before `restart` is relied on in-stage.
