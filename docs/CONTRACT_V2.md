# 刃響 — BLADE ECHO — Contract V2 (Addendum)

Version: 2.0.0 (2026-12-15)
Status: **Authoritative addendum.** `docs/CONTRACT_V2.md` supersedes `docs/CONTRACT.md` wherever they conflict. Everything in `CONTRACT.md` that is not overridden here remains in force (names, keys, signatures, data tables, Game/Audio APIs, result dict, rank, flows). Every lane reads this file first.

---

## 1. Scope and supersession

The skill-driven reimplementation (V2) conforms to `godot-game-development`: Godot physics bodies/triggers, `@export` tuning on scene scripts, enum state machine for Player, data-driven `EnemyData` Resources, Theme + Containers in UI, new accessibility settings, single-owner FX, and a scene/resource file layout.

**Superseded `CONTRACT.md` clauses** (V1 wording is void where listed):
- §6.2/6.4/6.5 node bases `Node2D` → `CharacterBody2D` (Player/Enemy/Boss) and `Area2D` (Projectile/Zone).
- §6.2 `state: String` → enum `Player.State` (see §5). `get_hurt_rect()` remains for UI/targeting but hit resolution is Area2D overlap (§3).
- §7 "all screens code-built (no `.tscn`, no Theme)" → screens are `.tscn` + `resources/theme/blade_echo_theme.tres` (§8).
- §6.6 `hitstop_active` flag with entities skipping physics → `Engine.time_scale` hitstop owned by Stage (§6.3). `hitstop_active` remains only as a deprecated compatibility bool, always `false`.
- §6.2 heal (0.45 s, charge consumed at commit) → §5.1 here (0.6 s, charge consumed on press, HP at 0.30 s, uncancelable).
- §6.6.4 training bounds `[56, 1224]` + fixed ronin dummy → §7.1.
- §6.6.5 endless scaling (none in V1) → §7.2.
- §9 FX/SFX ownership list → §6.2 single-ownership table.
- Slash FX doubled (sprite arc + `fx.slash`) → §6.4.

---

## 2. File layout (target)

| Path | Root / notes |
|---|---|
| `scenes/main.tscn` | root `GameRoot` (script `res://scripts/game/game_root.gd`) |
| `scenes/player.tscn` | `CharacterBody2D` named `Player`, script `res://scripts/game/player.gd` |
| `scenes/player_tuning.tres` | **optional**; do NOT require it. Scene-root `@export` values are the source of truth. |
| `scenes/stage.tscn` | `Node2D` named `Stage`, script `res://scripts/game/stage.gd` |
| `scenes/enemies/enemy.tscn` | `CharacterBody2D` named `Enemy` |
| `scenes/enemies/boss.tscn` | `CharacterBody2D` named `Boss` (script extends enemy script) |
| `scenes/enemies/projectile.tscn` | `Area2D` named `Projectile` |
| `scenes/enemies/zone.tscn` | `Area2D` named `Zone` (script `res://scripts/game/zone.gd`, no `class_name`) |
| `scenes/ui/hud.tscn` | `CanvasLayer` named `HUD` |
| `scenes/ui/title_screen.tscn`, `story_select_screen.tscn`, `upgrade_screen.tscn`, `records_screen.tscn`, `settings_screen.tscn`, `result_screen.tscn` | `Control` roots with scripts in `res://scripts/ui/` |
| `scenes/prototype/greybox.tscn` + `scripts/prototype/greybox.gd` | Step 1 greybox (not shipped gameplay) |
| `resources/shaders/hit_flash.gdshader` | hit-flash shader used by Enemy/Boss/Player visuals |
| `resources/enemies/<key>.tres` | 12 files for all 7 normal + 5 boss keys, each a `res://scripts/core/enemy_data.gd` (`class_name EnemyData extends Resource`) |
| `resources/theme/blade_echo_theme.tres` | Theme (§10.1) |
| `scripts/tuning/*.gd` | optional; not required. Direct `@export` on scene roots is required. |
| `tests/**` | QA lane (`tests/test_runner.tscn`) |
| `export_presets.cfg`, `README.md`, `.ico` | export lane |

Scripts owned as in V1 §1.3 (Core/Enemy/Stage/UI) plus: `scripts/core/enemy_data.gd` (Enemy lane), `scripts/game/zone.gd` (Stage lane), `resources/**` per owning lane. Directory placeholders use `.gitkeep`; lane agents create their own real files.

**Instantiation:** `GameRoot` loads the Stage and every UI screen from its `.tscn` (preload/`load` + `.instantiate()`, setting `root`, `result`, etc. before `add_child`). `Stage` instantiates Player, Enemy, Boss, HUD, Projectile and Zone from their `.tscn` scenes (`preload("res://scenes/...")` + `.instantiate()`). Scripts may build additional child visuals in code, but the contract nodes above live in the scenes.

**UI `.tscn` scope (accepted conformance decision):** the six menu/result UI `.tscn` files are root-only shells — a themed `Control` root with its script attached. Screen-level static and dynamic controls are built in code with `Container`s / anchors / explicit positioning to preserve the 640×360 pixel layout (§8). `player.tscn`, `enemy.tscn`, `boss.tscn`, `projectile.tscn` and `zone.tscn` still hold their physics nodes (`CharacterBody2D`/`Area2D`, hurtbox/attack areas), and `hud.tscn` holds the `CanvasLayer` root. This is a deliberate architecture decision, not a runtime gap.

---

## 3. Physics layers and collision contract

`project.godot` `[layer_names]` (exact) and `[physics] common/physics_ticks_per_second=60`. Do not change the project gravity setting; scripts use their exported `gravity`. Bit values: layer N = `1 << (N-1)`.

| # | Name | Used by | `collision_layer` | `collision_mask` | Shape / rules |
|---|---|---|---|---|---|
| 1 | `player_body` | Player `CharacterBody2D` | 1 | 2 | rect/capsule ≈24×54 centred at feet `y=-27` (bottom at `y=0`). |
| 2 | `world` | Stage `Floor` `StaticBody2D` | 2 | 0 | rectangle centred `(stage_width/2, 60)`, size `(stage_width+800, 120)` → top surface `y=0`. Stage creates the Floor **before** adding Player/enemies. Player origin is at feet, so `is_on_floor()` works. |
| 3 | `enemy_body` | Enemy/Boss `CharacterBody2D` | 4 | 2 | body ≈24–60 wide × 42–84 high, feet at origin. Walking/knockback use `move_and_slide()` with gravity. Dashes/leaps/teleports clamp to bounds and land on floor. Enemy body never blocks the player (player mask = 2 only). |
| 4 | `enemy_hurtbox` | Enemy/Boss child `Area2D` | 8 | 0 | `monitoring=false`, `monitorable=true`; rectangle mirrors `get_hurt_rect()`; `set_meta("enemy", self)`. |
| 5 | `player_hurtbox` | Player child `Area2D` | 16 | 0 | `monitoring=false`, `monitorable=true`; rectangle 24×48 centred `y=-27`; `set_meta("player", self)`. |
| 6 | `player_attack` | Player child `Area2D` | 0 | 8 | `monitoring=true`, `monitorable=false`; rectangle aligned during swings (enabled/positioned at swing start so overlaps are valid by active frames). On active frames query `get_overlapping_areas()`, map `area.get_meta("enemy")`; each enemy hit at most once per swing. |
| 7 | `enemy_attack` | Enemy/Boss child `Area2D` | 0 | 16 | `monitoring=true`, `monitorable=false`; rectangle aligned during windup+active. Active frames query `get_overlapping_areas()` for the player hurtbox and call `player.take_hit(attack_dict)` once per hit. Analytic checks may only exist as fallback and must never double-hit. |
| 8 | `enemy_projectile` | Projectile (enemy-owned) `Area2D` | 128 | 16 | `CircleShape2D` radius. Queries overlaps with player hurtbox → `player.take_hit(attack)`. On reflect: `set_deferred` to layer 256 / mask 8, move 48 px toward target, wait ≥1 physics frame before checking enemy hurtboxes. |
| 9 | `player_projectile` | Projectile (reflected) `Area2D` | 256 | 8 | Overlaps enemy hurtboxes. |
| 10 | `hazard_zone` | Zone `Area2D` | 0 | 16 | `CircleShape2D`; telegraph position/size centred at `y = -20` so a high jump dodges. At detonation/tick query player hurtbox overlaps. |

- `get_hurt_rect()` stays on Player/Enemy (world-space rect from position/shape) for UI/targeting/zone/misc; `get_center()` stays. Hit resolution uses Area2D overlaps.
- Hurtbox rects are kept in sync with the body each physics frame (Player dash rect may shrink as in V1).
- Overlap lists are valid only after at least one physics frame (deferred updates); new attacks/projectiles check from the next physics frame.

---

## 4. `@export` tuning requirement

At least 15 exported tuning values across Player/Enemy/Boss/FX/Stage. Defaults preserve V1 behaviour unless V2 overrides. `const` copies of these values must not shadow the exported vars.

**Player** (`@export_group`d):
- Movement: `run_speed 235.0`, `jump_velocity -520.0`, `gravity 1500.0`, `acceleration_ground 3200.0`, `acceleration_air 2200.0`, `jump_cut_velocity -230.0`, `coyote_time 0.09`, `buffer_time 0.13`
- Dash: `dash_speed 560.0`, `dash_duration 0.17`, `dash_cooldown 0.36`, `base_iframes 0.22`, `iframe_per_level 0.02`
- Parry: `parry_total 0.34`, `parry_cooldown 0.32`, `counter_window 1.4`, `parry_resolve 12.0`
- Heal: `heal_time 0.6`, `heal_commit_time 0.30`, `heal_amount 45.0`
- Hurt: `post_hit_invuln 0.55`, `hurt_time 0.22`
- Ultimate: `ultimate_cost 100.0`, `ultimate_duration 0.7`, `ultimate_radius 190.0`, `ultimate_damage 70.0`, `ultimate_posture 50.0`
- Attacks: `@export var light_swings: Array[Dictionary]` and `@export var heavy_swing: Dictionary` with defaults identical to V1 `LIGHT_SWINGS`/`HEAVY_SWING`:

| swing | state | startup | active | recover | range | height | damage | posture | resolve | hitstop | shake | knockback (forward, up) | hitstun | fx_scale |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| light1 | light1 | 0.06 | 0.08 | 0.13 | 66 | 62 | 12 | 10 | 3.5 | 0.035 | 2.2 | (60, 0) | 0.22 | 0.95 |
| light2 | light2 | 0.06 | 0.08 | 0.14 | 70 | 62 | 13 | 10 | 3.5 | 0.04 | 2.4 | (75, -10) | 0.24 | 1.02 |
| light3 | light3 | 0.09 | 0.10 | 0.20 | 86 | 62 | 20 | 22 | 3.5 | 0.065 | 4.5 | (260, -80) | 0.40 | 1.28 |
| heavy | heavy | 0.20 | 0.10 | 0.22 | 102 | 68 | 26 | 30 | 6.0 | 0.07 | 5.5 | (360, -110) | 0.45 | 1.45 |

  Each dict also has `"kind": "light"|"heavy"`. `knockback.x` is forward (multiplied by facing at hit time). Startup/active/recover are scaled by `1.0 / stance.speed_mult`. `sprites.json` animations may add optional `"hit_frame"`; the Player uses the active-window timing as authority.
- Other exported timings with V1 values: `perfect_dodge_resolve 8.0`, `perfect_dodge_hitstop 0.035`, `perfect_dodge_buff_time 1.5`, `perfect_dodge_buff_mult 1.5`, `parry_hitstop 0.09`, `parry_shake 4.0`, `ultimate_tick_times [0.10, 0.24, 0.38, 0.54]`.

**Enemy:** `spawn_duration` (V1 ~0.35), `walk_speed_mult 1.0`, `attack_cooldown_mult 1.0`, `hitstun_mult 1.0`, `knockback_resist 1.0`, and per-archetype tuning as `@export var tuning: Dictionary` (defaults preserve current V1 behaviour). `EnemyData` Resource holds static identity/base behaviour data (id, name, boss, archetype params); stats still come from `GameData.enemy_stats`.

**Boss:** `@export var break_duration: float = 1.6`, `phase_speed_scales` (per-phase multipliers matching V1), `parry_posture_pcts` (per-boss/attack parry posture, matching V1), parryable defaults matching V1. **Superseded by `docs/BALANCE_PASS.md`:** the current default is `break_duration = 1.2` (and the broken-state damage multiplier is 1.35, originally 1.5); boss base HP is 860/1080/1170/1320/1680. `Boss.setup` also reads `base_params.break_duration` / `base_params.hit_posture_mult` from the `boss_*.tres`, and `Enemy.setup` reads `base_params.max_posture_mult`; values fall back to the exported defaults when absent.

**FXLayer:** `flash_duration` (~0.2), shake/max-shake caps, particle budgets (per-burst max) exported; defaults preserve V1 look.

**Stage:** `hitstop_slow_scale 0.05`, `max_shake 12.0`, `camera_smooth 8.0`, `camera_y -72.0`, `wave_gap 0.6`, `endless_hp_growth 0.075`, `endless_damage_growth 0.03`, `endless_speed_growth 0.008`, `endless_speed_cap 0.20`.

---

## 5. Player state enum

```gdscript
enum State { IDLE, RUN, AIR, LIGHT1, LIGHT2, LIGHT3, HEAVY, DASH, PARRY, HURT, HEAL, ULTIMATE, DEAD }
var state: State = State.IDLE
func get_state_name() -> String   # returns the enum key in lower-case, e.g. "idle", "run", "air", "light1", "heavy", "dash", "parry", "hurt", "heal", "ultimate", "dead"
```

- Internal transitions use `State.*`; tests/debug read `get_state_name()`. `AIR` replaces separate jump/fall states (animation picks `jump` or `fall` from `velocity.y`).
- HUD/Stage must not depend on `state` being a `String` (use `get_state_name()` if needed).
- All other V1 §6.2 public fields, signals and methods remain (`facing`, `velocity`, `hp`, `max_hp`, `resolve`, `heal_charges`, `max_heal_charges`, `stance`, `is_dead`, `invuln_left`, `hp_changed`, `resolve_changed`, `heal_changed`, `setup`, `get_hurt_rect`, `take_hit`, `is_invulnerable`, `add_resolve`, `reset_for_stage`, `get_buff_mult`).

### 5.1 Heal fix (F-H2)

- Pressing `heal` when grounded, not hurt/dead, `hp < max_hp`, `heal_charges > 0`, and not already healing: **immediately** decrement `heal_charges` by 1 and emit `heal_changed`; enter `State.HEAL`.
- `State.HEAL` lasts `heal_time` (0.6 s). Movement speed is 0 (no horizontal input, no jump); the player is a vulnerable commitment. HP is restored **once** at `heal_commit_time` (0.30 s): `hp = minf(max_hp, hp + heal_amount)`; play `sfx_heal` / `fx.heal_effect` at commit; emit `hp_changed`.
- HEAL cannot be canceled by dash, parry, jump, attack or ultimate (buffered inputs are ignored or dropped, not executed mid-heal). It can only end by: (a) completing `heal_time`, or (b) taking a hit → heal interrupted, HP **not** restored, the charge stays spent, enter `State.HURT` (normal hurt rules), or death.
- Being hit while healing consumes the charge without healing. `reset_for_stage()` still refills charges to `max_heal_charges`.

---

## 6. Feedback ownership and bookkeeping

### 6.1 Parry / perfect dodge / player hit
- **Player owns all feedback**:
  - Parry: `fx.parry_flash`, `stage.hitstop(0.09)`, `stage.shake(4.0)`, `Audio.play_sfx("sfx_parry")`, resolve gain `parry_resolve` (+ stance/upgrade scaling as V1), counter buff (`counter_window`), `Audio.duck_music()`, face the attacker, call `attacker.on_parried(self)`.
  - Perfect dodge: resolve gain, buff, `stage.hitstop(0.035)`, `fx.text_popup(pos, "見切り", ...)`, `Audio.play_sfx("sfx_dodge")`, `fx.dodge_ghost` as V1.
  - Player hit received (melee, projectile or zone): target/hit flash, spark on the contact side, damage number (if enabled), `sfx_hurt`, `stage.hitstop(0.03)`, `stage.shake(5.0)`, haptics (§6.5).
- **Stage bookkeeping only** (no FX/audio/hitstop/shake/flash):
  - `on_player_parry()`: `parries += 1`; if `combo > 0`: `combo_timer = maxf(combo_timer, 1.2)`; may notify HUD.
  - `on_player_perfect_dodge()`: `perfect_dodges += 1`; if `combo > 0`: `combo_timer = maxf(combo_timer, 1.2)`.
  - `on_player_hit(damage)`: `damage_taken += maxf(0.0, damage)`; `reset_combo()`; may notify HUD.
- Combo `+1` on parry/perfect dodge is added by the Player via `stage.add_combo(1)` (V1 behaviour kept), after which the Stage refresh above keeps the timer from being shortened.

### 6.2 FX single-ownership table

| Event | Owner | Must emit (exactly once unless noted) | Must NOT emit |
|---|---|---|---|
| Damaging hit on enemy (melee / ultimate / reflected projectile) | **Attacker** (for reflected projectiles: the Projectile) | `hit_spark` at contact point, `damage_number` (if `damage_numbers`), `stage.hitstop`, `stage.shake`, hit SFX, `stage.add_combo(1)`, resolve gain, `Audio.duck_music()` on heavy/counter/ultimate | Enemy must not emit spark/number/sfx |
| Enemy takes hit / dies (Enemy/Boss itself) | Enemy/Boss | hit-flash shader, target-shake visual offset (sprite/visual child only, not node/hitbox), knockback, hurt reaction, `state = death`, fade; then callbacks | `hit_spark`, `damage_number`, `spark_burst`, `death_burst`, `shockwave`, `screen_flash`, `sfx_enemy_die`, `sfx_boss_die` |
| Enemy death (incl. summons killed by boss cleanup) | **Stage** `on_enemy_died` | `death_burst` (`big=true` for elite/boss), `sfx_enemy_die` (normal) or `sfx_boss_die` (boss), kills++, wave flow | extra flash/shockwave for normal deaths |
| Boss death extras | **Stage** `on_boss_died` | one each: `shockwave`, `screen_flash`, `shake`, `hitstop`; cleanup summons; music | repeated per-frame |
| Boss phase change, BREAK | **Boss** | phase anim, `screen_flash`/shockwave/shake as V1; BREAK: `text_popup("BREAK")`, `sfx_break`, `shake(6.0)`, `hitstop(0.12)`, haptics. BREAK deals **no damage** | duplicate BREAK popup/sfx from Stage/Player |
| Enemy hits Player (melee / projectile / zone) | **Player** | all feedback (§6.1) | Stage/Enemy/Projectile/Zone feedback |
| Contact point | — | centre of the intersection of the attack overlap region and target hurt rect; fallback: target hurt rect edge facing attacker at chest height. Reflected projectile: projectile position at impact. Never feet origin. | — |

### 6.3 Hitstop (F-M7)

- Stage `func hitstop(seconds: float) -> void`: if `seconds <= 0.0` return. Increment `_hitstop_token`; set `Engine.time_scale = hitstop_slow_scale` (0.05); `await get_tree().create_timer(seconds, true, false, true).timeout` (`process_always=true`, `process_ignore_time_scale=true`); restore `Engine.time_scale = 1.0` only if the token is still current (a newer hitstop owns the restore). Also restore `Engine.time_scale = 1.0` in `finish_stage()` and `_exit_tree()`; on retry/abandon the root also ensures `get_tree().paused = false` and `Engine.time_scale = 1.0`.
- `hitstop_active: bool` remains for compatibility but is always `false` (deprecated). Entities/Projectile/Zone must **not** early-return or skip physics when it is set; `_hitstop_left` is removed/unused.
- Camera shake decays in unscaled real time (`delta / maxf(Engine.time_scale, 0.001)`) so shake still animates during hitstop. Shake is a no-op when `screen_shake == false` or `reduce_motion == true`.
- Stage `elapsed` and combo timers slow under `Engine.time_scale` (accepted).

### 6.4 Slash visuals and animation sync (F-M2)

- Player light/heavy arcs drawn in the sprite sheets are the primary visible slash. **Remove the duplicate `FXLayer.slash` call for player light/heavy**; keep sprite arcs (an optional single glint at active start is allowed, at most one). Parry, dodge, ultimate, counter and boss attacks may still use `fx.slash` / rings.
- Fire active-window visuals/hit tests when the swing enters its active window (at/after `startup`).
- Attack/dash/parry/heal/hurt/ultimate/death player animations are driven by state progress (startup/active/recover mapped onto the full animation duration), not free-running fps. Idle/run/jump/fall use metadata `fps`; idle loop must feel calm (~1.5–2.0 s per loop).

### 6.5 Haptics and audio

- Haptics helper (local function in Player/Boss or `FXLayer.rumble`) is a no-op unless `Input.get_connected_joypads().size() > 0` and `Game.save_data.settings.get("vibration", true)` is true. Required calls (`Input.start_joy_vibration(0, weak, strong, duration)`):
  - parry: `(0, 0.35, 0.75, 0.12)` — Player
  - heavy hit: `(0, 0.25, 0.5, 0.08)`; counter hit: `(0, 0.25, 0.5, 0.08)`; ultimate hit: `(0, 0.4, 0.9, 0.25)` — Player (attacker). Reflected projectile hit: counter-hit values `(0, 0.25, 0.5, 0.08)` — Projectile (attacker), plus `player.add_resolve(3.5)`.
  - player hurt: `(0, 0.3, 0.6, 0.15)` — Player
  - boss BREAK: `(0, 0.5, 0.9, 0.2)` — Boss
- Audio: `play_sfx` applies automatic pitch jitter ±4% (UI sfx may use ±5%). `Audio.duck_music(amount_db: float = -3.0, hold: float = 0.10, release: float = 0.25) -> void` lowers the `Music` bus by `amount_db` for `hold` then restores over `release`; called on heavy/counter/ultimate hits, parry, and boss BREAK.

---

## 7. Stage rules

### 7.1 Training bounds (F-H1) and dummy
- Training: world width 1280, fixed camera x = 640; **player bounds `Vector2(356.0, 924.0)`**, **enemy bounds `Vector2(356.0, 924.0)`**. Player starts at x = 440. Dummy spawns at x = 760 with `{"passive": true}`.
- Dummy respawn 0.8 s after death cycles enemy types in this order: `ronin → ashigaru → brute → sohei → shinobi → onmyoji → archer → ronin ...` (all passive). This supersedes V1's fixed-ronin wording.
- Training player is invincible (`take_hit` → `"ignored"`), heal charges refill to max every 5 s, resolve does not decay; no results recorded.

### 7.2 Endless scaling (F-L11)
- Endless bounds are the same `[356.0, 924.0]` (camera fixed 640, width 1280); player starts at 440. `chapter = 0`, `difficulty = 0` for scaling.
- For every endless spawn (normal, elite, boss, adds), Stage passes scaling opts to `spawn_enemy`:
  - `hp_mult = 1.0 + 0.075 * (wave - 1)`
  - `damage_mult = 1.0 + 0.03 * (wave - 1)`
  - `speed_mult = 1.0 + minf(0.20, 0.008 * (wave - 1))`
  - `souls_mult = 1.0 + 0.05 * (wave - 1)`
- `Enemy.setup` / `Boss.setup` accept optional `opts.hp_mult`, `opts.damage_mult`, `opts.speed_mult`, `opts.souls_mult` (default `1.0`): `max_hp = hp = max_hp * hp_mult`; every outgoing damage × `damage_mult`; movement speed × `speed_mult` (cooldowns/dash lengths unaffected; deterministic). `souls` stored × `souls_mult` if used. `GameData.enemy_stats` is unchanged.

### 7.3 Settings and accessibility (new keys)
- `Game` default settings: `master_volume 0.8`, `music_volume 0.65`, `sfx_volume 0.8`, `screen_shake true`, `damage_numbers true`, `fullscreen false`, **`reduce_motion false`, `particles true`, `vibration true`**. Validation accepts bool for the 6 bool keys and float 0..1 for volumes. `set_setting(key, value)` accepts every key in `settings`. Helper `Game.get_setting(key: String, default = null)` returns `save_data.settings.get(key, default)`.
- Effects:
  - `screen_shake == false`: `Stage.shake` (camera shake) is a no-op. This toggle controls camera shake only; the other presentation effects below are not disabled by it.
  - `reduce_motion == true`: target-shake and squash-stretch disabled; FX screen flash strength reduced/skipped; combo/banner pop animations and button hover/press scale tweens disabled; menu backdrop particles skipped and ambient backdrop motion (procedural/twinkle/drift) frozen at `t = 0`; title logo drift / seal pulse held static; ResultScreen seal pop and souls count-up set to their final values immediately (rank seal stays visible). Static background art/decorations remain and short screen fades may remain.
  - `particles == false`: Stage ambient particles, `fx.spark_burst` / ambient particles, and menu backdrop particles (`UiKit.draw_backdrop`) skipped (core slash, spark, ring, hit flash, damage number still render).
  - `vibration == false`: no `Input.start_joy_vibration`.

---

## 8. UI V2 requirements

- **Theme:** `resources/theme/blade_echo_theme.tres` — `Theme` with default font DotGothic16 (`GameData.font()`/font file), default font sizes, and styles for `Button`, `CheckBox`, `HSlider`, `ScrollBar`, `PanelContainer`/`Panel`, `Label`, `LineEdit` (if used) etc. Applied at the root of every screen scene and the HUD's controls. UI `.tscn` scenes provide the themed root only; screen-level static and dynamic controls are built in code with `Container`s / anchors to preserve the pixel layout (§2).
- **Layout:** use `Container` nodes / anchors for at least: settings rows, pause menu buttons, HUD action/heal/status groups, result buttons, menu button lists. Explicit `focus_neighbor_*` remain. Focus grab on open as in V1.
- **Button feel:** hover scale 1.05, press 0.95, release 1.0 (short tween on the button visual; skipped when `reduce_motion == true`).
- **Settings screen:** add rows for `演出を控えめに` (`reduce_motion`), `パーティクル` (`particles`), `振動` (`vibration`) alongside the existing 3 sliders and 3 checkboxes.
- **Font floors** (logical px at 640×360): HUD numeric/critical labels ≥ 12; HUD main values 13–16; boss name ≥ 14; menu button text ≥ 15–16; body copy ≥ 12 (prefer 13+); section labels ≥ 11. Document these as the floor and verify readability at 25% scale. Dense HUD labels are not required to be 18 px.
- **Palette:** raise `BORDER` to ≥ 3:1 contrast on `PANEL` (e.g. `#55618a`); do not use `CRIMSON` for small text on `PANEL` (use `#ff9aa3` for small danger text). Add a low-HP cue: pulsing screen-edge cue plus a text/shape cue (pulse disabled under `reduce_motion`).
- **Combo rank colors:** unify with `UiKit.rank_color(rank)` semantics (same letter → same color in HUD and Result screens; SSS may be gold-on-crimson).
- **HUD:** connect to Player signals (`hp_changed`, `resolve_changed`, `heal_changed`) in `bind`/setup where practical; keep polling fallback for continuous values (combo timer, wave label, boss bars). Pause overlay uses the Theme. ResultScreen additionally accepts the `restart` action (bound to R / joypad Back) as retry on non-training results.
- All other V1 §7 screen labels, flows and button rules remain.

---

## 9. Tests and commands

- Test scene: `res://tests/test_runner.tscn`, run with
  `& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/test_runner.tscn`
  Tests print `PASS`/`FAIL` and quit with code 0/1.
- Boot check (headless, no window — do not run windowed builds in automated checks):
  `& "<godot_console>" --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" --quit-after 30`
- Import/class cache refresh after adding `class_name` scripts/assets:
  `& "<godot_console>" --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" --import`
- V1 §8 notes on `--check-only` limitations, `user://` test saves, and headless behaviour still apply. New tests should cover: project physics layers/input map (`restart`), Player enum names, heal timing/commit/interrupt, Area2D hit resolution, hitstop time_scale restore, single-owner FX counts, training/endless bounds and scaling opts, settings keys and accessibility gates, `EnemyData` resources loading for all 12 keys.
