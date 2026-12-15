# 刃響 — BLADE ECHO — Interface Contract

> ⚠ **SUPERSEDED IN PART — read docs/CONTRACT_V2.md first.** V2 addendum wins on conflicts (physics/Area2D, enum states, heal, FX ownership, hitstop, settings, scenes/Theme, training bounds, endless scaling).

Version: 1.0.0 (foundation, 2026-12-15)
Status: **Authoritative.** Every gameplay, UI, art/audio and test agent must read this file before writing code and must not deviate from the names, keys, signatures and behaviours defined here. If something you need is not specified, choose the simplest option consistent with this document and report the gap; do not silently change an interface.

---

## 1. Design summary and directory ownership

### 1.1 Game summary

- **Title:** 「刃響 — BLADE ECHO」 (`刃響 — BLADE ECHO` in plain text; the em dash is U+2014 surrounded by single spaces).
- **Engine:** Godot 4.7.2, GDScript only, no plugins, no external dependencies at runtime, no network calls at runtime, no copyrighted assets.
- **Genre:** fast 2D pixel-art side-scrolling sword action.
- **Core combat:** light 3-hit combo, heavy attack, dash/dodge with i-frames, timed parry (perfect parry reflects projectiles), heal gourd (charges), ultimate at full resolve, counter buff (parry / perfect dodge), combo ranking.
- **Content:** 5 chapters x 5 stages, 7 normal enemy archetypes, 5 bosses, 3 stances (型), 8 permanent upgrades (研鑽), endless mode 「百鬼夜行」, training mode 「修練場」, 16 achievements, two difficulties (常 / 修羅).
- **Presentation:** internal resolution 640x360, window 1280x720, stretch `canvas_items` / `keep`, nearest-neighbour texture filtering, pixel-snapped 2D. Target playtime 5–10 hours.
- **Language:** all code, comments, identifiers, docs in English. All player-facing game text (names, descriptions, UI labels, popups) in Japanese.

### 1.2 Working rules

- Work only inside `E:\OpenCode\workspace\2026-12-15_blade-echo`.
- Work only on files you own (table below). Never edit another agent's files; report integration mismatches to the orchestrator instead.
- The repository is a git repo on `main`. Agents do not commit unless the orchestrator explicitly asks.
- Indentation: **tabs** in GDScript. Typed GDScript where practical. No warnings-as-errors.
- Avoid cyclic `preload`/`extends` chains: use `class_name` globals (`GameData`, `Player`, `Enemy`, `Boss`, `Projectile`, `Stage`, `FXLayer`, `HUD`, `UiKit`, ...) or dynamic calls through `stage` / `root`. Autoloads `Game` and `Audio` are referenced by their autoload names.
- Do not add required public keys/methods beyond this contract; extra private helpers are fine.

### 1.3 File ownership

| Path | Owner | Notes |
|---|---|---|
| `docs/CONTRACT.md`, `project.godot`, `scenes/main.tscn`, `icon.svg`, `.gitignore`, `assets/fonts/DotGothic16-Regular.ttf`, `assets/fonts/OFL.txt` | Foundation (done) | This contract; do not modify unless assigned. |
| `scripts/core/data.gd` (`class_name GameData`) | Core agent | Static data + helpers, section 2. |
| `scripts/core/game.gd` (autoload `Game`) | Core agent | Save data, progression, achievements, section 3. |
| `scripts/game/player.gd` (`class_name Player`) | Core agent | Section 6.2. |
| `scripts/game/fx.gd` (`class_name FXLayer`) | Core agent | Section 6.3. |
| `scripts/game/enemy.gd` (`class_name Enemy`), `scripts/game/boss.gd` (`class_name Boss extends Enemy`), `scripts/game/projectile.gd` (`class_name Projectile`) | Enemy agent | Section 6.4, 6.5. |
| `scripts/game/stage.gd` (`class_name Stage`), plus Stage-private helpers such as `scripts/game/zone.gd` (optional) | Stage agent | Section 6.6. |
| `scripts/core/audio.gd` (autoload `Audio`), `tools/generate_assets.py`, `tools/generate_audio.py`, everything under `assets/` except `assets/fonts/` | Art/Audio agent | Section 4, 5. |
| `scripts/ui/ui_kit.gd`, `title_screen.gd`, `story_select_screen.gd`, `upgrade_screen.gd`, `records_screen.gd`, `settings_screen.gd`, `hud.gd`, `result_screen.gd`, `scripts/game/game_root.gd` | UI agent | Section 7. |
| `tests/*` | QA / integration agents | Section 8. |

Font files (`assets/fonts/DotGothic16-Regular.ttf` ~2.07 MB, `assets/fonts/OFL.txt`) are already downloaded from the Google Fonts repository (SIL OFL 1.1).

---

## 2. `GameData` contract — `scripts/core/data.gd`

`class_name GameData` (implicitly extends `RefCounted`). **Static/const data and static functions only**; never an autoload, never instantiated, no `_init` side effects.

### 2.1 Constants (exact names)

```gdscript
const TITLE := "刃響 — BLADE ECHO"
const VERSION := "1.0.0"
const STANCE_ORDER := ["shippu", "tsukuyomi", "gouken"]
const UPGRADE_ORDER := ["vitality", "attack", "resolve", "heal", "parry", "dash", "counter", "soul"]
```

### 2.2 `STANCES: Dictionary`

Keys: `"shippu"`, `"tsukuyomi"`, `"gouken"`. Every value has exactly these fields:
`{id, name, kanji, desc, color: Color, damage_mult, speed_mult, posture_mult, parry_window, counter_mult, dash_iframe_bonus, resolve_mult, unlock_chapter: int}`

| id | name / kanji | color | damage_mult | speed_mult | posture_mult | parry_window | counter_mult | dash_iframe_bonus | resolve_mult | unlock_chapter |
|---|---|---|---|---|---|---|---|---|---|---|
| `shippu` | 疾風 | `Color(0.498, 0.906, 1.0)` (#7fe7ff) | 1.0 | 1.0 | 1.0 | 0.16 | 1.4 | 0.0 | 1.0 | -1 |
| `tsukuyomi` | 月読 | `Color(0.729, 0.655, 1.0)` (#baa7ff) | 0.95 | 0.95 | 1.0 | 0.24 | 2.0 | 0.04 | 1.15 | 0 |
| `gouken` | 剛剣 | `Color(1.0, 0.616, 0.361)` (#ff9d5c) | 1.35 | 0.82 | 1.35 | 0.14 | 1.5 | 0.0 | 1.0 | 1 |

`unlock_chapter == -1` means available from the start (疾風). `unlock_chapter = 0` (月読) unlocks after clearing chapter index 0 (boss stage, any difficulty); `unlock_chapter = 1` (剛剣) unlocks after clearing chapter index 1. `parry_window` seconds, `dash_iframe_bonus` seconds, other `*_mult` are multipliers.

Suggested `desc` (Japanese, one line each):
- shippu: `"攻守の要。疾さと反撃の伸びに優れた基本の型。"`
- tsukuyomi: `"受け流しの型。パリィの間合いが広く、反撃は強烈。"`
- gouken: `"一撃の重さを極めた型。鈍重だが崩しと斬撃は圧倒的。"`

### 2.3 `UPGRADES: Dictionary`

Each value: `{id, name, kanji, desc, max_level: int, base_cost: int, cost_step: int, effect_per_level: float, unit: String}`.
Cost of the next level when the current level is `L` (0-based): `base_cost + cost_step * L`, `-1` when `L >= max_level`. Total cost of all 29 levels = **4495** souls.

| id | name / kanji | effect | effect_per_level | unit | max_level | base_cost | cost_step | cost per level |
|---|---|---|---|---|---|---|---|---|
| `vitality` | 鉄身 | +15 max HP per level | 15 | `"HP"` | 5 | 70 | 35 | 70, 105, 140, 175, 210 |
| `attack` | 刃磨 | +8% damage per level | 0.08 | `"%"` | 5 | 80 | 45 | 80, 125, 170, 215, 260 |
| `resolve` | 気合 | +12% resolve gain per level | 0.12 | `"%"` | 4 | 60 | 40 | 60, 100, 140, 180 |
| `heal` | 薬籠 | +1 max heal charge per level | 1 | `"charge"` | 2 | 110 | 120 | 110, 230 |
| `parry` | 心眼 | +0.015 s parry window per level | 0.015 | `"s"` | 3 | 85 | 65 | 85, 150, 215 |
| `dash` | 縮地 | +0.02 s dash i-frames per level | 0.02 | `"s"` | 3 | 70 | 45 | 70, 115, 160 |
| `counter` | 返し刃 | +0.15 counter damage multiplier per level | 0.15 | `"%"` | 3 | 85 | 65 | 85, 150, 215 |
| `soul` | 魂紋 | +10% souls gained per level | 0.10 | `"%"` | 4 | 100 | 80 | 100, 180, 260, 340 |

Suggested `desc` (Japanese): vitality `"最大体力が15増える。"`, attack `"与えるダメージが8%増える。"`, resolve `"気力の上昇量が12%増える。"`, heal `"回復薬の最大所持数が1増える。"`, parry `"パリィの受付時間が0.015秒延びる。"`, dash `"回避の無敵時間が0.02秒延びる。"`, counter `"反撃のダメージ倍率が0.15上がる。"`, soul `"得られる魂が10%増える。"`.

### 2.4 `ENEMIES: Dictionary`

Keys (exactly 12): normal `"ashigaru"`, `"ronin"`, `"archer"`, `"shinobi"`, `"brute"`, `"sohei"`, `"onmyoji"`; bosses `"boss_aorashi"`, `"boss_enma"`, `"boss_sekka"`, `"boss_jinrai"`, `"boss_rasetsu"`.

Normal entry fields: `{id, name: String (Japanese), sprite: String, boss: false, hp, damage, speed, souls, poise, desc}`. `sprite` equals the sprite-sheet key (same as `id`).

| key | name | hp | damage | speed | souls | poise |
|---|---|---|---|---|---|---|
| `ashigaru` | 足軽 | 48 | 14 | 78 | 18 | 18 |
| `ronin` | 浪人 | 64 | 12 | 96 | 26 | 24 |
| `archer` | 弓兵 | 36 | 12 | 72 | 24 | 12 |
| `shinobi` | 忍 | 50 | 14 | 142 | 28 | 16 |
| `brute` | 剛力 | 130 | 24 | 56 | 58 | 55 |
| `sohei` | 僧兵 | 88 | 10 | 84 | 40 | 34 |
| `onmyoji` | 陰陽師 | 54 | 16 | 66 | 34 | 22 |

Boss entry fields: `{id, name: String (full display name, Japanese), sprite, boss: true, chapter: int, title: String, hp, damage, speed, souls, poise, desc}`.

| key | name (display) | title | chapter | hp | damage | speed | souls | poise |
|---|---|---|---|---|---|---|---|---|
| `boss_aorashi` | 竹林の主・青嵐 | 竹林の主 | 0 | 560 | 18 | 105 | 180 | 120 |
| `boss_enma` | 紅蓮の鬼将・焔 | 紅蓮の鬼将 | 1 | 720 | 24 | 78 | 260 | 150 |
| `boss_sekka` | 氷刃の舞姫・雪華 | 氷刃の舞姫 | 2 | 780 | 22 | 115 | 340 | 140 |
| `boss_jinrai` | 雷鳴の剣聖・迅雷 | 雷鳴の剣聖 | 3 | 880 | 26 | 150 | 430 | 160 |
| `boss_rasetsu` | 鬼哭の魔王・羅刹 | 鬼哭の魔王 | 4 | 1120 | 30 | 112 | 650 | 200 |

`desc` (Japanese, also shown in the 妖怪図鑑 of RecordsScreen — keep it readable):
- ashigaru: `"崩れ乍らの槍働き。数で押す雑兵。"`
- ronin: `"主を失った剣士。隙の少ない太刀筋で斬り込む。"`
- archer: `"遠間から矢を射る。接近を許せば脆い。"`
- shinobi: `"疾風の如く現れ、かまいたちを放つ。"`
- brute: `"鉄槌を振るう巨漢。一撃は重いが動きは鈍い。"`
- sohei: `"錫杖を操る武僧。長い間合いを得意とする。"`
- onmyoji: `"符を操り、遠くから術を撃ち込む。"`
- boss_aorashi: `"千年の竹に宿りし風の主。鎌風と突進で間合いを支配する。"`
- boss_enma: `"紅蓮の炎をまといし鬼の将。重い一撃と業火で攻め立てる。"`
- boss_sekka: `"氷の刃を舞わせる姫。優雅にして冷徹、凍結の陣を敷く。"`
- boss_jinrai: `"雷を斬り裂く剣聖。神速の居合と落雷を操る。"`
- boss_rasetsu: `"百鬼を統べる魔王。三つの相を持ち、全てを絶つ。"`

### 2.5 `CHAPTERS: Array`

5 dictionaries, index 0–4. Fields: `{id, numeral, name, title, tagline, desc, theme, boss, boss_name, accent: Color, stages: Array}` where `id` is `"c0"`..`"c4"` (same prefix as stage ids), `title` is `"<numeral> <name>"`, `boss` is the boss key, `boss_name` matches `ENEMIES[boss].name`, `accent` is `Color`.

| idx | id | numeral | name | title | theme | boss | boss_name | accent |
|---|---|---|---|---|---|---|---|---|
| 0 | `c0` | 第一章 | 竹林の月 | 第一章 竹林の月 | `bamboo` | `boss_aorashi` | 竹林の主・青嵐 | #7fe7ff `Color(0.498, 0.906, 1.0)` |
| 1 | `c1` | 第二章 | 紅蓮の城門 | 第二章 紅蓮の城門 | `castle` | `boss_enma` | 紅蓮の鬼将・焔 | #ff8a5c `Color(1.0, 0.541, 0.361)` |
| 2 | `c2` | 第三章 | 氷刃の谷 | 第三章 氷刃の谷 | `ice` | `boss_sekka` | 氷刃の舞姫・雪華 | #a9d8ff `Color(0.663, 0.847, 1.0)` |
| 3 | `c3` | 第四章 | 雷鳴の楼閣 | 第四章 雷鳴の楼閣 | `storm` | `boss_jinrai` | 雷鳴の剣聖・迅雷 | #ffe066 `Color(1.0, 0.878, 0.4)` |
| 4 | `c4` | 第五章 | 鬼哭の天守 | 第五章 鬼哭の天守 | `citadel` | `boss_rasetsu` | 鬼哭の魔王・羅刹 | #ff4d6d `Color(1.0, 0.302, 0.427)` |

`tagline` (one short line shown on chapter cards) and `desc` (2 sentences shown on the story select):
- ch0 tagline `"月影ゆれる竹林に、刃の音が谺する。"` / desc `"月明かりの竹林に辿り着いた。静かに揺れる葉音の奥で、主・青嵐が鎌風を構えて待つ。"`
- ch1 tagline `"炎の城門を抜け、鬼将の待つ天守へ。"` / desc `"紅蓮の炎に包まれた城門が立ちはだかる。鬼の将・焔は業火と重い一撃で道を塞ぐ。"`
- ch2 tagline `"凍てつく谷に、舞う氷刃の影。"` / desc `"吹雪の谷は足音さえ凍りつかせる。氷刃の舞姫・雪華が、冷徹な舞で旅人を試す。"`
- ch3 tagline `"轟く雷の楼閣で、剣聖が刃を鳴らす。"` / desc `"雷鳴轟く楼閣の頂で、剣聖・迅雷が居合の構えを見せる。雷光を斬るは一瞬の閃き。"`
- ch4 tagline `"鬼哭轟く天守に、魔王が座す。"` / desc `"百鬼の哭き声が響く天守。魔王・羅刹が三つの相を巡らせ、最後の門を守る。"`

#### 2.5.1 Stage names (exact, `stages[0..4]`)

| idx | ch0 | ch1 | ch2 | ch3 | ch4 |
|---|---|---|---|---|---|
| 0 | 竹林の入口 | 燃ゆる城外 | 吹雪の入口 | 雷雲の階下 | 鬼哭の大手門 |
| 1 | 篠風の小径 | 炎上する橋上 | 氷結の吊り橋 | 鳴動の廊下 | 亡者の廊下 |
| 2 | 月下の広場 | 鉄扉の前庭 | 氷柱の広間 | 避雷の大階段 | 血染めの大広間 |
| 3 | 青竹の待ち伏せ | 鬼火の回廊 | 白銀の氷原 | 雷光の舞殿 | 百鬼の天守閣 |
| 4 | 竹林の主 | 紅蓮の鬼将 | 氷刃の舞姫 | 雷鳴の剣聖 | 鬼哭の魔王 |

Kinds: stages 0–2 `"standard"`, stage 3 `"elite"`, stage 4 `"boss"`.

#### 2.5.2 Stage dictionary schema (exact)

```gdscript
{
	"id": "c0_s0",                 # "c<chapter>_s<stage_index>"
	"name": "竹林の入口",
	"kind": "standard",            # "standard" | "elite" | "boss"
	"width": 2600,                 # int, world width in pixels
	"arena_width": 640,            # int, always 640
	"encounters": [                # Array of encounter dicts
		{
			"arena_x": 560,        # int, arena center x in world pixels
			"trigger_x": 300,      # int, always arena_x - 260
			"waves": [             # Array of waves; each wave is an Array of spawn dicts
				[ {"type": "ashigaru", "x": -90.0}, {"type": "ashigaru", "x": 100.0} ],
				[ {"type": "archer", "x": 150.0, "elite": false} ],
			],
		},
		...
	],
}
```

Spawn dict: `{type: String (ENEMIES key), x: float (pixel offset from arena_x, within -250.0..250.0), elite: bool (optional, default false)}`.

Layout rules (must hold for every stage, verified by tests):
- **Standard stage** (`kind "standard"`, stages 0–2): `width` in 2400–3000; **3–4 encounters**; `arena_x` spaced ~700–800 apart, first `arena_x >= 500`, last `arena_x <= width - 360`; `trigger_x == arena_x - 260`; each encounter has **2–3 waves**; **max 4 spawns per wave** (5 allowed only in elite stages); enemy mix gets gradually harder within the stage (later encounters include the tougher types of the chapter pool).
- **Elite stage** (`kind "elite"`, stage 3): same layout rules as standard but **4 encounters**; the **last encounter has 3–4 waves** with some spawns carrying `"elite": true`; **max 5 spawns per wave**; earlier encounters max 4. At least 2 elite spawns in the stage.
- **Boss stage** (`kind "boss"`, stage 4): `width == 1280`; **exactly one encounter** `{arena_x: 640, trigger_x: 380, waves: [[{"type": <chapter boss key>, "x": 200.0}]]}`.
- **Enemy type pools by chapter** (only these types may appear as normal spawns):
  - ch0: `ashigaru`, `archer`, `ronin`, `brute` (introduce ashigaru/archer first, ronin and brute later)
  - ch1: `ronin`, `archer`, `shinobi`, `sohei`, `brute`
  - ch2: `shinobi`, `sohei`, `onmyoji`, `brute`, `archer`
  - ch3: `ronin`, `shinobi`, `onmyoji`, `sohei`, `brute`
  - ch4: all seven types, with elites
- `GameData` may build `CHAPTERS` programmatically from fixed tables at load time, but the runtime value of `CHAPTERS` must be fully static, complete and deterministic (no RNG).

### 2.6 `ACHIEVEMENTS: Array` (16 entries)

Each entry: `{id, name, desc, hidden: bool}` (Japanese `name` / `desc`).

| id | name | desc | hidden |
|---|---|---|---|
| `first_blood` | 初陣 | いずれかの舞台を踏破した。 | false |
| `chapter_1` | 第一章踏破 | 第一章「竹林の月」を常の難度で踏破した。 | false |
| `chapter_2` | 第二章踏破 | 第二章「紅蓮の城門」を常の難度で踏破した。 | false |
| `chapter_3` | 第三章踏破 | 第三章「氷刃の谷」を常の難度で踏破した。 | false |
| `chapter_4` | 第四章踏破 | 第四章「雷鳴の楼閣」を常の難度で踏破した。 | false |
| `chapter_5` | 第五章踏破 | 第五章「鬼哭の天守」を常の難度で踏破した。 | false |
| `untouchable` | 無傷の剣 | 一度も傷を負わずに舞台を踏破した。 | true |
| `parry_adept` | 見切りの初歩 | 通算100回のパリィを成功させた。 | false |
| `parry_master` | 見切りの極み | 通算300回のパリィを成功させた。 | false |
| `combo_50` | 五十連撃 | 1つの舞台で最大コンボ50以上を達成した。 | false |
| `combo_100` | 百連撃 | 1つの舞台で最大コンボ100以上を達成した。 | false |
| `shura_slayer` | 修羅の覇者 | いずれかの章を修羅の難度で踏破した。 | false |
| `endless_10` | 夜行十波 | 百鬼夜行で第10波に到達した。 | false |
| `endless_30` | 夜行三十波 | 百鬼夜行で第30波に到達した。 | true |
| `all_stances` | 三つの型 | 三つの型すべてを解放した。 | false |
| `soul_hoarder` | 魂の蒐集家 | 魂を3000以上同時に所持した。 | true |

Note: `combo_50` is the 16th entry added by the foundation agent to reconcile "16 dicts" with the 15 explicitly listed achievement IDs. All 15 listed IDs are present with exact keys. `hidden: true` means the UI shows `"？？？"` for name/desc until unlocked (UI decision; unlocking behaviour is unchanged).

### 2.7 `THEMES: Dictionary`

Keyed by theme string; each value `{bgm: String, floor_color: Color, accent: Color}`.

| theme | bgm | floor_color | accent |
|---|---|---|---|
| `bamboo` | `bgm_ch1` | #22352c `Color(0.133, 0.208, 0.173)` | #7fe7ff |
| `castle` | `bgm_ch2` | #3a2320 `Color(0.227, 0.137, 0.125)` | #ff8a5c |
| `ice` | `bgm_ch3` | #263a52 `Color(0.149, 0.227, 0.322)` | #a9d8ff |
| `storm` | `bgm_ch4` | #2a2a40 `Color(0.165, 0.165, 0.251)` | #ffe066 |
| `citadel` | `bgm_ch5` | #2c1622 `Color(0.173, 0.086, 0.133)` | #ff4d6d |

### 2.8 Static helper functions (exact signatures)

```gdscript
static func chapter(ch: int) -> Dictionary
```
Returns `CHAPTERS[clampi(ch, 0, 4)]`. Never errors for out-of-range input.

```gdscript
static func stage(ch: int, idx: int) -> Dictionary
```
Returns `CHAPTERS[clampi(ch, 0, 4)].stages[clampi(idx, 0, 4)]`.

```gdscript
static func is_boss_type(key: String) -> bool
```
`true` iff `ENEMIES.has(key)` and `ENEMIES[key].boss == true`.

```gdscript
static func boss_hp_mult(ch: int, difficulty: int) -> float
```
`hp_mult(ch) * (1.65 if difficulty == 1 else 1.0)` where `hp_mult(ch) = 1.0 + 0.16 * ch + 0.10 * ch * ch / 4.0` (ch clamped 0..4). Values: ch0 1.00, ch1 1.185, ch2 1.42, ch3 1.705, ch4 2.04; x1.65 on 修羅.

```gdscript
static func enemy_stats(type_key: String, chapter: int, difficulty: int, elite: bool = false) -> Dictionary
```
**The single source of scaling** for Enemy, Boss and Stage. Unknown `type_key` falls back to `"ashigaru"`. `ch = clampi(chapter, 0, 4)`, `shura = (difficulty == 1)`, `elite_eff = elite and not base.boss` (bosses are never elite). Returns `{hp: float, damage: float, speed: float, poise: float, souls: int}` (plus `id`, `name`, `boss`), computed as:

- `hp_mult = 1.0 + 0.16 * ch + 0.10 * ch * ch / 4.0` (bosses: use `boss_hp_mult(ch, difficulty)` for the combined chapter+difficulty factor, identical result)
- `dmg_mult = 1.0 + 0.08 * ch`
- `speed_mult = 1.0 + 0.03 * ch`
- `hp = roundi(base.hp * hp_mult * (1.65 if shura else 1.0) * (1.8 if elite_eff else 1.0))` as float
- `damage = roundi(base.damage * dmg_mult * (1.35 if shura else 1.0) * (1.25 if elite_eff else 1.0))` as float
- `speed = snappedf(base.speed * speed_mult * (1.06 if shura else 1.0), 0.1)` as float (no elite bonus)
- `poise = roundi(base.poise * (1.5 if elite_eff else 1.0))` as float
- `souls = roundi(base.souls * (1.6 if shura else 1.0) * (2.0 if elite_eff else 1.0))` as int

Example (must match): `enemy_stats("brute", 2, 1, true)` -> hp `roundi(130 * 1.42 * 1.65 * 1.8) = 548`, damage `roundi(24 * 1.16 * 1.35 * 1.25) = 47`, souls `roundi(58 * 1.6 * 2.0) = 186`.

```gdscript
static func stage_soul_base(ch: int, stage_idx: int, kind: String) -> int
```
`60 + 25 * ch + 15 * stage_idx`, plus `+80` if `kind == "elite"`, plus `+140` if `kind == "boss"`. (ch0 boss = 260, ch4 boss = 360, ch0 elite = 185.)

```gdscript
static func font() -> Font
```
Returns the cached `FontFile` loaded from `res://assets/fonts/DotGothic16-Regular.ttf` (loaded once into a static var; used as the default UI font everywhere). Falls back to `ThemeDB.fallback_font` if the file is missing. Never returns `null`.

`rank_for(...)` is **not** required — Stage computes stage rank (section 6.6.7); Game owns `rank_value` (section 3).

---

## 3. `Game` autoload contract — `scripts/core/game.gd`

`extends Node`. Autoload name `Game` (registered in `project.godot` before `Audio`). Created and owned by the Core agent.

### 3.1 Signals and fields

```gdscript
signal settings_changed
signal progress_changed

var save_path := "user://save.json"
var save_data: Dictionary = {}
var selected_chapter: int = 0        # last story chapter selected (0..4)
var selected_difficulty: int = 0     # last story difficulty selected (0 normal, 1 修羅)
```

- `settings_changed` — emitted whenever any value under `save_data.settings` changes (and after `apply_settings()`), so Audio can refresh bus volumes.
- `progress_changed` — emitted when souls, upgrades, stance selection/unlocks, cleared records, achievements or endless best change.

`_ready()`: `load_game()`, then `apply_settings()`. Also set an appropriate `process_mode` (default is fine); no timers needed.

### 3.2 Save schema (exact keys and defaults)

```jsonc
{
  "version": 1,
  "souls": 0,
  "upgrades": {},                       // upgrade id -> level (int 0..max_level); missing id == level 0
  "unlocked_chapters": 1,               // count of unlocked chapters, 1..5
  "cleared": {                          // all 25 keys "0_0" .. "4_4" present, e.g.
    "0_0": { "normal": null, "shura": null }   // or { "rank": "A", "time": 123.4, "clears": 1 }
  },
  "selected_stance": "shippu",
  "unlocked_stances": ["shippu"],       // subset of GameData.STANCE_ORDER, ordered
  "endless_best_wave": 0,
  "shura_cleared": { "0": false, "1": false, "2": false, "3": false, "4": false }, // chapter cleared on 修羅 (boss stage, difficulty 1)
  "settings": {
    "master_volume": 0.8, "music_volume": 0.65, "sfx_volume": 0.8,
    "screen_shake": true, "damage_numbers": true, "fullscreen": false
  },
  "stats": {
    "kills": 0, "parries": 0, "perfect_dodges": 0, "deaths": 0, "stage_clears": 0,
    "max_combo": 0, "play_seconds": 0.0, "total_souls": 0, "stages_cleared": 0
  },
  "achievements": {}                    // achievement id -> true (only unlocked ids are stored)
}
```

- `cleared` key = `"%d_%d" % [chapter, stage_idx]`; difficulty key = `"normal"` for difficulty 0, `"shura"` for difficulty 1.
- `stats.stage_clears` = number of recorded story victories (all difficulties, including repeats). `stats.stages_cleared` = count of distinct story stages cleared on normal (0..25), recomputed from `cleared` on each victory.
- Settings value ranges: volumes are floats `0.0..1.0`; the other three are bools.
- No user-controlled paths ever: the save path is fixed to `save_path` (default `user://save.json`).

### 3.3 Persistence rules

- `load_game()` — resets `save_data` to a fresh default dictionary, then if `save_path` exists and parses as a Dictionary (via `JSON.parse_string`), **deep-merges** it onto the defaults: every missing top-level key or nested key (in `settings`, `stats`, `shura_cleared`, and each `cleared["c_s"]` entry's `normal`/`shura` sub-keys) is filled from defaults; unknown extra keys are dropped; wrong-typed values fall back to the default for that key. Ensure every `"0_0".."4_4"` key exists in `cleared`, clamp `unlocked_chapters` to 1..5, clamp upgrade levels to `0..max_level`, ensure `"shippu"` is in `unlocked_stances` and `selected_stance` is unlocked and valid (else `"shippu"`). Missing or corrupt file → defaults, no crash, no exception. `load_game()` does **not** emit signals (call `apply_settings()`/emit after if needed).
- `save_game()` — writes `save_data` as JSON to a temp file (`save_path + ".tmp"`) then renames it over `save_path` (atomic-ish via `DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(save_path))`, falling back to a direct write). Never throws.
- **Save timing:** every mutating public method below that changes persistent state saves before returning (and emits `progress_changed` when progress changed). `add_souls` does not save by itself (its callers do).

### 3.4 Public methods (exact names and behaviour)

| Method | Behaviour |
|---|---|
| `load_game()` | See 3.3. |
| `save_game()` | See 3.3. |
| `reset_save(keep_settings: bool = true)` | Replace `save_data` with defaults; if `keep_settings`, copy the previous `settings` dict. Reset `selected_chapter=0`, `selected_difficulty=0`, save, emit `progress_changed` (and `settings_changed` if settings were reset). |
| `add_souls(amount: int)` | `souls = clampi(souls + amount, 0, 999999999)`; if `amount > 0`: `stats.total_souls += amount`; if `souls >= 3000`: `unlock_achievement("soul_hoarder")`. Emits `progress_changed` if the value changed. Does not save. |
| `get_souls() -> int` | `save_data.souls`. |
| `upgrade_level(id: String) -> int` | Current level (0 if absent or unknown id). |
| `upgrade_cost(id: String) -> int` | `-1` if unknown id or maxed; else `base_cost + cost_step * level`. |
| `buy_upgrade(id: String) -> bool` | Fails (`false`) for unknown/maxed id or insufficient souls. Deducts cost, increments level, saves, emits `progress_changed`, returns `true`. |
| `is_stance_unlocked(id: String) -> bool` | `id in unlocked_stances`. |
| `select_stance(id: String) -> bool` | If `id` is a valid, unlocked stance: set `selected_stance`, save, emit `progress_changed`, return `true`; else `false`. |
| `selected_stance() -> Dictionary` | `GameData.STANCES[save_data.selected_stance]` (guaranteed valid). |
| `is_chapter_unlocked(chapter: int) -> bool` | `chapter >= 0 and chapter < unlocked_chapters`. |
| `is_stage_unlocked(chapter: int, stage_idx: int) -> bool` | Chapter unlocked AND (`stage_idx == 0` OR `stage_idx` in 1..4 and the previous stage `(chapter, stage_idx-1)` is cleared on **normal**). |
| `is_shura_unlocked(chapter: int) -> bool` | Chapter's boss stage (`chapter`, 4) is cleared on **normal**. |
| `best_stage_rank(chapter: int, stage_idx: int, difficulty: int = 0) -> String` | Best saved rank for that slot (`"-"` if not cleared). |
| `record_stage_clear(chapter: int, stage_idx: int, difficulty: int, result: Dictionary) -> Dictionary` | See 3.5. |
| `record_endless(wave: int, result: Dictionary) -> Dictionary` | See 3.6. |
| `record_training(stats: Dictionary) -> void` | Optional stats accumulation only (adds numeric `kills`, `parries`, `perfect_dodges`, `max_combo`, `play_seconds` if present); adds no souls, unlocks nothing, does not save by default. |
| `record_defeat(result: Dictionary) -> Dictionary` | `stats.deaths += 1`; accumulates `play_seconds += result.time`, `kills += result.kills`, `parries += result.parries`, `perfect_dodges += result.perfect_dodges`, `max_combo = max(max_combo, result.max_combo)` when those keys exist; saves; emits `progress_changed`; returns `result` with `achievements` set to `[]` if absent (adds nothing else). |
| `unlock_achievement(id: String) -> bool` | Unknown id or already unlocked → `false`. Otherwise mark `achievements[id] = true`, save, emit `progress_changed`, return `true`. |
| `set_setting(key: String, value)` | Only keys present in `save_data.settings` are accepted (others ignored). Sets the value, calls `apply_settings()`, saves, emits `settings_changed`. |
| `apply_settings()` | Applies `fullscreen` via `DisplayServer.window_set_mode(WINDOW_MODE_FULLSCREEN or WINDOW_MODE_WINDOWED)`; emits `settings_changed` (Audio listens and updates bus volumes). Safe in headless mode. |
| `get_audio_volume(bus_name: String) -> float` | `"master"` → `settings.master_volume`, `"music"` → `settings.music_volume`, `"sfx"` → `settings.sfx_volume`, anything else → `1.0`. |
| `rank_value(rank: String) -> int` | Exact order: `"-"` 0, `"D"` 2, `"C"` 3, `"B"` 4, `"A"` 5, `"S"` 6, `"SS"` 7, `"SSS"` 8; anything unknown → 0. |
| `next_recommended_stage() -> Array` | `[chapter, stage_idx, difficulty]`. Scans ch 0..`unlocked_chapters - 1`, stage 0..4 for the first stage that is unlocked (`is_stage_unlocked`) and not yet cleared on normal; returns `[ch, s, 0]`. If every unlocked stage is already cleared on normal: `[unlocked_chapters - 1, 4, 0]` (which is `[4, 4, 0]` once all 5 chapters are unlocked). |
| `static func format_time(seconds: float) -> String` | `minutes = int(seconds) / 60`, `secs = fmod(seconds, 60.0)` → `"%d:%04.1f" % [minutes, secs]`, e.g. `"0:07.3"`, `"1:23.4"`, `"12:05.0"`. Negative input clamps to `"0:00.0"`. |

### 3.5 `record_stage_clear(chapter, stage_idx, difficulty, result)`

`result` is the Stage result dictionary (section 6.6.7) with `outcome == "victory"`. `chapter` and `stage_idx` are clamped to 0..4; `difficulty` to 0..1. Steps, in order:

1. `info = GameData.stage(chapter, stage_idx)`, `diff_key = "normal" if difficulty == 0 else "shura"`, `key = "%d_%d" % [chapter, stage_idx]`. Before modifying any record, capture `chapter_was_cleared: bool = cleared["%d_4" % chapter].normal != null` (used for the 修羅 unlock label in step 5).
2. **Souls earned** (int): `base = GameData.stage_soul_base(chapter, stage_idx, info.kind)`;
   `rank_mult` by rank: `SSS` 1.60, `SS` 1.50, `S` 1.40, `A` 1.25, `B` 1.10, anything else 1.0;
   `raw = base * rank_mult + (30.0 if result.no_hit else 0.0)`;
   `raw *= 1.0 + 0.10 * upgrade_level("soul")`; `raw *= 1.6 if difficulty == 1 else 1.0`;
   `souls_earned = roundi(raw)`. Then `add_souls(souls_earned)`.
3. **Clear record**: `prev = cleared[key][diff_key]`; `first_clear = prev == null`; `new_best = first_clear or rank_value(result.rank) > rank_value(prev.rank)`; if `new_best`: `cleared[key][diff_key] = {"rank": result.rank, "time": float(result.time), "clears": (1 if prev == null else prev.clears + 1)}`; else `prev.clears += 1`.
4. **Stats**: `stage_clears += 1`; `kills += result.kills`; `parries += result.parries`; `perfect_dodges += result.perfect_dodges`; `max_combo = maxi(max_combo, result.max_combo)`; `play_seconds += result.time`; recompute `stages_cleared` = count of keys with `cleared[k].normal != null`.
5. **`unlocked` labels** (Array of Japanese strings, in this order):
   - Boss stage (`stage_idx == 4`) and `unlocked_chapters < chapter + 2` and `chapter + 1 < 5`: `unlocked_chapters = chapter + 2` (clamped 5); append `GameData.chapter(chapter + 1).title + " 解放"` (e.g. `"第二章 紅蓮の城門 解放"`).
   - Boss stage and `difficulty == 0` and `chapter_was_cleared == false` (captured in step 1): append `"修羅の道 解放"`.
   - Boss stage and stance with `unlock_chapter == chapter` not yet in `unlocked_stances`: append it to `unlocked_stances` and append `"型『%s』解放" % stance.name` (e.g. `"型『月読』解放"`, `"型『剛剣』解放"`), in `GameData.STANCE_ORDER` order.
6. **`shura_cleared`**: if boss stage and `difficulty == 1`: `shura_cleared[str(chapter)] = true`.
7. **Achievements** — evaluate and call `unlock_achievement(id)` for each newly satisfied one, collecting ids in `newly` (Array[String]):
   - `first_blood`: any victory.
   - `chapter_1`..`chapter_5`: boss stage (`stage_idx == 4`) with `difficulty == 0` for chapter 0..4 respectively (`"chapter_%d" % (chapter + 1)`).
   - `untouchable`: `result.no_hit == true`.
   - `parry_adept` / `parry_master`: `stats.parries >= 100` / `>= 300` (after step 4).
   - `combo_50` / `combo_100`: `result.max_combo >= 50` / `>= 100` (per-stage max, not cumulative).
   - `shura_slayer`: boss stage and `difficulty == 1`.
   - `all_stances`: all 3 ids of `STANCE_ORDER` in `unlocked_stances`.
   - (`endless_10` / `endless_30` only from `record_endless`; `soul_hoarder` from `add_souls`.)
8. `save_game()`, emit `progress_changed`.
9. **Return** a new dictionary = shallow copy of `result` plus: `souls_earned: int`, `first_clear: bool`, `new_best: bool`, `achievements: Array` (ids unlocked by this call; may be empty), `unlocked: Array` (labels from step 5), `ended_story: bool` (`chapter == 4 and stage_idx == 4`; true for normal or 修羅). Also ensure `outcome`, `mode`, `chapter`, `stage_index`, `difficulty`, `rank`, `time`, `no_hit`, `kills`, `max_combo`, `parries`, `perfect_dodges`, `damage_taken`, `wave`, `stance_id` are present.

### 3.6 `record_endless(wave, result)`

`wave = maxi(1, wave)`. `difficulty = int(result.get("difficulty", 0))`; `shura = difficulty == 1`.

- `bonus = mini(int(result.get("kills", 0)), 150)`; `raw = (wave * 6 + bonus) * (1.0 + 0.10 * upgrade_level("soul")) * (2.0 if shura else 1.0)`; `souls_earned = roundi(raw)`; `add_souls(souls_earned)`.
- `new_best = wave > endless_best_wave`; if so `endless_best_wave = wave`.
- Stats: `play_seconds += result.time` (if present), `kills += result.kills`, `parries += result.parries`, `perfect_dodges += result.perfect_dodges`, `max_combo = maxi(max_combo, result.max_combo)` (when present).
- Achievements: `endless_10` if `wave >= 10`; `endless_30` if `wave >= 30`; collect newly unlocked ids in `newly`.
- Save, emit `progress_changed`. Return shallow copy of `result` plus `souls_earned: int`, `new_best: bool`, `achievements: Array`, `unlocked: []`. Preserve `wave` in the returned dict (set if absent).

---

## 4. `Audio` autoload contract — `scripts/core/audio.gd`

`extends Node`, autoload name `Audio` (second autoload, after `Game`). Owned by the Art/Audio agent.

### 4.1 Buses

- On `_ready()`: create audio buses `"Music"` and `"SFX"` (via `AudioServer.add_bus()` + `set_bus_name`, sending to `"Master"`) if they do not already exist; never duplicate them. Players for music use the `"Music"` bus, SFX players use `"SFX"`.
- `set_volumes_from_settings()`: reads `Game.get_audio_volume("master" | "music" | "sfx")` and applies them with `AudioServer.set_bus_volume_db(idx, linear_to_db(clampf(v, 0.0001, 1.0)))` (mute the bus when `v <= 0.0`). Connect `Game.settings_changed` to `set_volumes_from_settings` in `_ready()`. Call it once in `_ready()` after buses are created; guard against `Game` settings not existing yet.

### 4.2 API (exact)

```gdscript
func play_music(track: String, fade: float = 0.25) -> void
func stop_music(fade: float = 0.25) -> void
func play_sfx(sfx_name: String, pitch: float = 1.0, volume_db: float = 0.0) -> void
func set_volumes_from_settings() -> void
```

- `play_music(track, fade)`: `track` is a key like `"bgm_title"`; loads `res://assets/audio/<track>.wav` (existence check with `ResourceLoader.exists` / `FileAccess.file_exists`; missing file → keep silence, no crash, no error spam). Loops (`stream.loop_mode = AudioStreamWAV.LOOP_FORWARD`, `loop_begin = 0`, `loop_end = frame count` — or the equivalent on `AudioStreamWAV`). If the same track is already playing, do nothing (do not restart). Otherwise fade out the previous track over `fade` seconds (if `fade <= 0`, switch immediately) and cross-fade/start the new one on the `"Music"` bus with linear-in-dB or volume ramping. Streams should be cached by key so repeated calls are cheap.
- `stop_music(fade)`: fade out and stop the current music (`fade <= 0` stops immediately).
- `play_sfx(sfx_name, pitch, volume_db)`: `sfx_name` is a key like `"sfx_slash"`; loads `res://assets/audio/<sfx_name>.wav` (cached; missing file → silently ignore, no crash). Plays on the next free player from a pool of **10** `AudioStreamPlayer` nodes (children of Audio, bus `"SFX"`); if all are busy, steal the oldest. `pitch` sets `pitch_scale`, `volume_db` adds to `volume_db` (0.0 = normal). SFX play even while the scene tree is paused: set `process_mode = Node.PROCESS_MODE_ALWAYS` on Audio (and on the SFX players).
- All methods must be safe to call at any time (before `_ready` finishes, with missing files, with `Game` null in isolated tests).

### 4.3 Required audio files (generated as `.wav`, 22050 Hz, 16-bit PCM; music mono or stereo, SFX mono)

- **Music tracks (10):** `bgm_title`, `bgm_dojo`, `bgm_result`, `bgm_ch1`, `bgm_ch2`, `bgm_ch3`, `bgm_ch4`, `bgm_ch5`, `bgm_boss`, `bgm_endless`
- **SFX (24):** `sfx_slash`, `sfx_slash_heavy`, `sfx_hit`, `sfx_hit_heavy`, `sfx_parry`, `sfx_dodge`, `sfx_hurt`, `sfx_enemy_die`, `sfx_boss_die`, `sfx_heal`, `sfx_ultimate`, `sfx_select`, `sfx_confirm`, `sfx_back`, `sfx_wave`, `sfx_victory`, `sfx_defeat`, `sfx_break`, `sfx_charge`, `sfx_projectile`, `sfx_stance`, `sfx_buy`, `sfx_error`, `sfx_achievement`

All live at `res://assets/audio/<name>.wav` and are produced by `tools/generate_audio.py` (numpy allowed in `tools/` only). All original synthesized audio, no copyrighted samples.

---

## 5. Asset contract

All assets under `assets/` (except `assets/fonts/`, owned by foundation) are produced by `tools/generate_assets.py` / `tools/generate_audio.py` (Python + Pillow/numpy, available on this machine) and owned by the Art/Audio agent. Every asset must be original, programmatically generated art. No copyrighted assets.

### 5.1 Font

- `res://assets/fonts/DotGothic16-Regular.ttf` — DotGothic16 (Japanese pixel/gothic font, covers kana, kanji and Latin). Already present (~2.07 MB). License `res://assets/fonts/OFL.txt` (SIL OFL 1.1).
- Consumers obtain the font **only** via `GameData.font()` (which loads and caches the `FontFile`).

### 5.2 Sprite sheets

- Path pattern: `res://assets/sprites/<key>.png`.
- Metadata: `res://assets/sprites/sprites.json`.
- Frame size: **96x96** for `player` and the seven normal enemies; **128x128** for boss sheets.
- Layout: **8 columns**, frames laid left-to-right; **row index per animation**. 8 columns x 8 rows max per sheet (a 96x96 sheet is 768 px wide; a 128x128 sheet is 1024 px wide). Frames unused are transparent.
- Art faces **RIGHT** (in-game flip by `facing = -1` uses `flip_h` / `scale.x = -1`). Feet are anchored at roughly `(frame_w/2, frame_h - 8)` inside the frame; metadata supplies the anchor as normalized `origin` (`[0.5, 0.92]` for 96x96 frames, `[0.5, 0.9375]` for 128x128 frames). Consumers position the sprite so that the `origin` lands on the entity's `position` (its feet).
- **Keys (13):** `player`, `ashigaru`, `ronin`, `archer`, `shinobi`, `brute`, `sohei`, `onmyoji`, `boss_aorashi`, `boss_enma`, `boss_sekka`, `boss_jinrai`, `boss_rasetsu`.

Metadata schema:

```json
{
  "player": {
    "file": "res://assets/sprites/player.png",
    "frame_w": 96, "frame_h": 96,
    "origin": [0.5, 0.92],
    "animations": {
      "idle": {"row": 0, "frames": 4, "fps": 6, "loop": true},
      "run":  {"row": 1, "frames": 6, "fps": 12, "loop": true}
    }
  },
  "boss_aorashi": {
    "file": "res://assets/sprites/boss_aorashi.png",
    "frame_w": 128, "frame_h": 128,
    "origin": [0.5, 0.9375],
    "animations": { "idle": {"row": 0, "frames": 4, "fps": 6, "loop": true}, "...": {} }
  }
}
```

- **Required animation names — `player` (14):** `idle`, `run`, `jump`, `fall`, `dash`, `light1`, `light2`, `light3`, `heavy`, `parry`, `hurt`, `heal`, `ultimate`, `death`. (No dedicated victory animation is required; use `idle`.)
- **Required animation names — every enemy and boss (10):** `idle`, `walk`, `windup`, `attack`, `recover`, `cast`, `dash`, `hurt`, `stagger`, `death`. Bosses may additionally define `phase` (optional).
- Canonical row order (recommended; consumers must always read `sprites.json`, never hard-code rows):

| Sheet | rows 0.. |
|---|---|
| `player` | `idle` 0, `run` 1, `jump` 2, `fall` 3, `dash` 4, `light1` 5, `light2` 6, `light3` 7, `heavy` 8, `parry` 9, `hurt` 10, `heal` 11, `ultimate` 12, `death` 13 |
| enemies / bosses | `idle` 0, `walk` 1, `windup` 2, `attack` 3, `recover` 4, `cast` 5, `dash` 6, `hurt` 7, `stagger` 8, `death` 9, `phase` 10 (bosses) |

- Suggested frame counts/fps: idle 4@6, run 6@12, jump 2@8, fall 2@8, dash 2@14, light1–3 3–4@18 (loop false), heavy 5@14 (loop false), parry 3@16 (loop false), hurt 2@10, heal 4@8, ultimate 6@12, death 5@8 (loop false); enemy windup/attack/recover 3–5 frames at 10–14 fps (loop false), cast 4@10, walk 4–6@8–10, stagger 3@10, phase 4@8 (loop false). Default `loop` is `false` for one-shot actions and `true` for `idle`/`run`/`walk`.
- Design sizes: player about 40–48 px tall inside the 96x96 frame; normal enemies about 40–64 px tall (brute larger, ~72 px); bosses fill most of the 128x128 frame (~100–116 px tall). Characters must read clearly against the floors in 5.3; give silhouettes strong contrast and keep a consistent palette per faction. If a sheet needs more than 8 rows it is a design error — merge or drop optional animations.

### 5.3 Backgrounds — `res://assets/bg/`

For each theme `bamboo`, `castle`, `ice`, `storm`, `citadel`:

| File | Size | Requirements |
|---|---|---|
| `<theme>_sky.png` | 640x360 | Opaque background (sky, far moon/sun, ambient color). |
| `<theme>_far.png` | 640x360 | Transparent overlay, **horizontally tileable** (left edge continues right edge), distant layer. |
| `<theme>_mid.png` | 640x360 | Transparent overlay, **horizontally tileable**, mid-ground layer. |
| `<theme>_near.png` | 640x360 | Transparent overlay, **horizontally tileable**, near-foreground silhouettes/haze. |
| `<theme>_floor.png` | 64x64 | Tileable ground tile; the walkable **top surface is at the top of the tile** (row 0), the rest is ground body. |

Plus: `title_bg.png` (640x360), `dojo_bg.png` (640x360), `result_bg.png` (640x360, optional — UI falls back to `title_bg.png` if missing).

Parallax layering at runtime (Stage): `sky` fixed (or 0.05x), `far` ~0.25x, `mid` ~0.5x, `near` ~0.8x scroll factor relative to camera, all drawn as `TextureRect`/`Sprite2D` with `texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED`. Sky layers are rendered behind the world; overlays semi-transparent so the layers compose. Leave the bottom ~70 px of 640x360 overlays calm enough for the floor strip and HUD readability.

### 5.4 UI palette (used by UiKit, HUD, FX, menus)

| Name | Hex | Usage |
|---|---|---|
| ink | `#0b0e1a` | Deepest background / icon background |
| deep | `#131829` | Screen backdrop, dim overlay |
| panel | `#1b2238` | Panels, cards, buttons |
| ivory | `#f2ead7` | Primary text |
| muted | `#9aa4bd` | Secondary text, locked items |
| gold | `#f2d28a` | Highlights, seals, rank SSS, currency accents |
| crimson | `#e23b4e` | Damage, danger, HP loss, boss accents |
| cyan (spirit) | `#8fe7ff` | Resolve, spirit, parry flash |
| success | `#7fe0a0` | Heal, unlocked, positive |
| (chapter accent) | — | `GameData.chapter(ch).accent` / `GameData.THEMES[theme].accent` |

---

## 6. Gameplay interfaces

### 6.1 Coordinate system and shared conventions

- World units are pixels at the 640x360 internal resolution. **Ground top is at `y = 0`.** Entities are `Node2D` with `position` at their feet; positive y is down, so jumping gives negative y.
- Camera follows the player's x; camera y is fixed around `-70` to `-80` (so the ground sits in the lower part of the 360 px view). Camera limits are set by the Stage.
- Stage world width comes from `GameData.stage(ch, idx).width` (endless uses 1280).
- Hitboxes are axis-aligned world-space `Rect2` values obtained from `get_hurt_rect()`.
- **Attack dict** (player/enemy/zone/projectile → `player.take_hit(attack)`):
  `{damage: float, attacker: Node2D or null, knockback: Vector2, parryable: bool (default true), heavy: bool (default false), source: String ("melee" | "projectile" | "zone")}`
- **Hit dict** (`player` or reflected projectile → `enemy.take_hit(attacker, hit)`):
  `{damage: float, posture_damage: float, knockback: Vector2, hitstun: float, kind: String ("light" | "heavy" | "ultimate" | "counter"), heavy: bool}`
- Optional fields must always be read with defaults so partial dictionaries never crash (`attack.get("parryable", true)`, etc.).
- Stage is the hub for hitstop, shake, FX, combo and spawning. Entities talk to each other through `stage`.

### 6.2 `Player` — `scripts/game/player.gd` (`class_name Player extends Node2D`, Core agent)

**Properties**

| Property | Type | Meaning |
|---|---|---|
| `stage` | `Stage` | Assigned in `setup()`. |
| `facing` | `int` | `+1` right, `-1` left. |
| `velocity` | `Vector2` | Current velocity (px/s). |
| `hp` / `max_hp` | `float` | |
| `resolve` | `float` | 0..100; ultimate usable at 100. |
| `heal_charges` / `max_heal_charges` | `int` | Start each stage at max. |
| `stance` | `Dictionary` | `Game.selected_stance()`. |
| `is_dead` | `bool` | |
| `state` | `String` | e.g. `"idle"`, `"run"`, `"jump"`, `"fall"`, `"dash"`, `"light1"`, `"light2"`, `"light3"`, `"heavy"`, `"parry"`, `"hurt"`, `"heal"`, `"ultimate"`, `"dead"`. |
| `invuln_left` | `float` | Remaining invulnerability seconds. |

**Signals:** `hp_changed(hp: float, max_hp: float)`, `resolve_changed(resolve: float)`, `heal_changed(charges: int, max_charges: int)`.

**Methods**

```gdscript
func setup(stage: Stage) -> void            # called by Stage before or right after add_child; must work when already in tree
func get_hurt_rect() -> Rect2               # world coords, ~22x46 centered on feet; smaller while dashing
func take_hit(attack: Dictionary) -> String # returns "ignored" | "dodged" | "parried" | "hit" | "dead"
func is_invulnerable() -> bool
func add_resolve(amount: float) -> void
func reset_for_stage() -> void              # full HP, 0 resolve, full heal charges (or refill via stage rules), clear buffs/state
func get_buff_mult() -> float               # damage multiplier for the next hit from counter/perfect-dodge buff (1.0 when none)
```

**`take_hit(attack)` semantics** (in this order):
1. If `is_dead` → `"ignored"`. If the Stage is in training mode with invincible player → `"ignored"` (training player takes no damage; flinch-only or none). If `is_invulnerable()` (dash i-frames, post-hit i-frames, etc.):
   - If inside dash i-frames and NOT inside the parry window and the attack is a melee/projectile attack that could have hit → this is a **perfect dodge**: `stage.on_player_perfect_dodge()`, grant the buff, return `"dodged"`. (Simplest consistent rule: any attack avoided by dash i-frames counts as a perfect dodge; non-dash invulnerability such as post-hit i-frames returns `"ignored"`.)
   - Otherwise return `"ignored"`.
2. If the player is in the **parry state within the active parry window** and `attack.get("parryable", true)` and `attack.source != "zone"`:
   - If `attack.attacker != null` and `attack.attacker.is_inside_tree()` and `attack.attacker.has_method("on_parried")`: call `attack.attacker.on_parried(self)` — this applies to melee attackers, bosses, zones' owners and projectiles alike (Projectile exposes `on_parried()` as a harmless no-op; its reflection is driven by the returned `"parried"` result).
   - Call `stage.on_player_parry()`, grant the counter buff, add resolve, play parry FX/SFX (`stage.fx.parry_flash(...)`, `Audio.play_sfx("sfx_parry")`), return `"parried"`.
3. Otherwise apply the hit: `hp -= attack.damage`, knockback (`attack.knockback`), hitstun, brief invulnerability (e.g. 0.6 s), hurt state, screen shake + FX + `Audio.play_sfx("sfx_hurt")`, call `stage.on_player_hit(attack.damage)`, break combo (`stage.reset_combo()`), `hp_changed` signal. If `hp <= 0`: `hp = 0`, `is_dead = true`, state `"dead"`, call `stage.on_player_died()`, return `"dead"`. Else return `"hit"`.

A non-perfect parry attempt (outside the window) does not block damage. Projectiles: the Player's `take_hit` performs steps 1–2 and returns `"parried"`; the Projectile reacts to `"parried"` by reflecting itself (section 6.5).

**Stats derived from Game (read live or at `setup`/`reset_for_stage`):**
- `max_hp = 100 + 15 * Game.upgrade_level("vitality")`
- damage multiplier from attack upgrade: `1.0 + 0.08 * Game.upgrade_level("attack")`
- resolve gain multiplier: `(1.0 + 0.12 * Game.upgrade_level("resolve")) * stance.resolve_mult`
- `max_heal_charges = 2 + Game.upgrade_level("heal")`
- parry window: `stance.parry_window + 0.015 * Game.upgrade_level("parry")`
- dash i-frames: `0.22 + stance.dash_iframe_bonus + 0.02 * Game.upgrade_level("dash")`
- counter multiplier: `stance.counter_mult + 0.15 * Game.upgrade_level("counter")`
- stance `damage_mult`, `speed_mult`, `posture_mult` apply to damage, movement speed, and posture damage respectively.
- Movement: base run speed `235 * stance.speed_mult`, jump velocity `-520`, gravity `1500`.

**Gameplay requirements**
- Input via the actions in `project.godot` (`move_left`, `move_right`, `jump`, `light_attack`, `heavy_attack`, `parry`, `dash`, `heal`, `ultimate`, plus `pause` handled by HUD).
- Light combo: 3 hits (`light1` → `light2` → `light3`) with an input buffer (~0.15–0.2 s); heavy attack; jumping and air attacks allowed.
- Dash: a quick burst in the facing/move direction with i-frames for the dash duration; cooldown small; `state = "dash"`; leaves a `stage.fx.dodge_ghost(...)`.
- Parry: short active window (as computed above) from press; successful parry grants the counter buff.
- Heal: consumes one charge, heals a chunk (e.g. 40% of max HP, ~0.6–0.8 s vulnerable animation), signals `heal_changed`.
- Ultimate: requires `resolve >= 100.0`; consumes all resolve; wide high-damage multi-hit strike (`kind: "ultimate"`); brief i-frames; `stage.fx.shockwave`/slash effects; `Audio.play_sfx("sfx_ultimate")`.
- Resolve gain: on dealing damage (`stage` hits), parries and perfect dodges, scaled by the resolve gain multiplier; ultimate ready at 100.
- Hit tests: `for e in stage.get_enemies(): if hit_rect.intersects(e.get_hurt_rect()): if e.take_hit(self, hit): ...` — for each enemy that returns `true`: call `stage.add_combo(1)`, spawn `stage.fx.hit_spark(...)` and `stage.fx.damage_number(...)`, `stage.hitstop(...)` (heavier on heavy/ultimate/kill), `stage.shake(...)`, and play hit SFX. An attack hits each enemy at most once.
- Movement is clamped to `stage.get_player_bounds()` (x) and the floor at `y = 0`; the player cannot fall below ground. During a locked encounter the bounds are the arena bounds.
- On death: `is_dead = true`, `state = "dead"`, calls `stage.on_player_died()` once.
- The player never accesses `stage.hud` directly; HUD polls the player's fields and connects to its signals.
- The player uses `stage.fx.<method>`, `stage.hitstop()`, `stage.shake()`, `stage.screen_flash()`, `stage.add_combo()`, `stage.get_enemies()`, `stage.on_player_parry()`, `stage.on_player_perfect_dodge()`, `stage.on_player_hit(damage)`.

### 6.3 `FXLayer` — `scripts/game/fx.gd` (`class_name FXLayer extends Node2D`, Core agent)

A child node of the Stage (above the world, below HUD) that spawns crisp, pixel-art-ish temporary effects (drawn with `_draw()` primitives, `Line2D`, `Polygon2D` or `ColorRect`/`Label` nodes — no textures required). **Every temporary node frees itself** when its animation ends (no leaks). FX run during hitstop (`process_mode = ALWAYS` is acceptable for FX so flashes remain visible while the tree is paused for hitstop) but must respect the pause menu (not animate while the game is paused via the pause overlay; use `PROCESS_MODE_PAUSABLE` unless hitstop is implemented with `Engine.time_scale` — then FX can keep pausable mode).

```gdscript
func slash(pos: Vector2, facing: int, kind: String = "light", color: Color = Color.WHITE, scale: float = 1.0) -> void
func hit_spark(pos: Vector2, heavy: bool = false, color: Color = Color(1, 0.9, 0.7)) -> void
func parry_flash(pos: Vector2) -> void
func dodge_ghost(pos: Vector2, facing: int, color: Color) -> void
func spark_burst(pos: Vector2, color: Color, count: int = 10, speed: float = 220.0) -> void
func damage_number(pos: Vector2, amount: float, color: Color = Color.WHITE, crit: bool = false) -> void
func text_popup(pos: Vector2, text: String, color: Color = Color.WHITE, size: int = 12) -> void
func death_burst(pos: Vector2, color: Color, big: bool = false) -> void
func heal_effect(pos: Vector2) -> void
func shockwave(pos: Vector2, radius: float, color: Color, duration: float = 0.35) -> void
func lightning_bolt(pos: Vector2, height: float = 220.0, color: Color = Color(0.8, 0.95, 1.0)) -> void
func screen_flash(color: Color, strength: float = 0.35) -> void
func ghost_afterimage(pos: Vector2, facing: int, color: Color = Color.WHITE, scale: float = 1.0) -> void   # optional
```

- `slash`: crescent arc drawn in the facing direction; `kind` in `"light" | "heavy" | "ultimate" | "counter"` (and any other string falls back to a light slash); `scale` scales size.
- `damage_number`: rounds `amount` to int, shows the integer rising and fading; **skipped entirely when `Game.save_data.settings.damage_numbers` is `false`**; `crit` uses a larger gold/crimson style. `text_popup` is the generic version (used for `"BREAK"`, `"会心"`, etc.) and is never suppressed by the setting.
- `screen_flash`: full-viewport additive rectangle child of the FX layer (or a `CanvasLayer` at high layer) that fades over ~0.2 s. `stage.screen_flash()` forwards here (and may also pass the camera for shake).
- All methods must be safe to call at any time from entities; unknown `kind` strings must not crash.

### 6.4 `Enemy` — `scripts/game/enemy.gd` (`class_name Enemy extends Node2D`, Enemy agent)

**Fields**

| Field | Type | Meaning |
|---|---|---|
| `stage` | `Stage` | |
| `archetype` | `String` | `ENEMIES` key (e.g. `"ashigaru"`, `"boss_enma"`). |
| `display_name` | `String` | Japanese display name. |
| `hp` / `max_hp` | `float` | |
| `posture` / `max_posture` | `float` | Posture damage accumulation toward stagger/break (0..max). |
| `poise` | `float` | Resistance value from `enemy_stats` (used for knockback/hitstun resistance and posture-break thresholds). |
| `phase` | `int` | `1` normally. |
| `is_boss` | `bool` | `false` for normal enemies. |
| `alive` | `bool` | |
| `elite` | `bool` | |
| `facing` | `int` | `+1` right, `-1` left (default `-1`, facing the player on the left). |
| `velocity` | `Vector2` | |
| `state` | `String` | e.g. `"spawn"`, `"idle"`, `"walk"`, `"windup"`, `"attack"`, `"recover"`, `"cast"`, `"dash"`, `"hurt"`, `"stagger"`, `"death"`, bosses add `"phase"`/`"broken"`. |
| `spawn_timer` | `float` | Drop-in / materialize delay after creation (>0: not yet targetable, shows telegraph/shadow). |
| `death_timer` | `float` | Time since death (for death animation before `queue_free`). |
| `is_summon` | `bool` | `true` for boss adds / endless extras (bounded counts). |

**Methods**

```gdscript
func setup(stage: Stage, type_key: String, x: float, opts: Dictionary = {}) -> void
func get_hurt_rect() -> Rect2     # world coords around the body (feet-anchored)
func get_center() -> Vector2      # world coords, chest height (for FX / projectiles / targeting)
func take_hit(attacker: Node2D, hit: Dictionary) -> bool   # true if damage was applied
func on_parried(by: Node2D = null) -> void
```

- `opts`: `{elite: bool = false, is_summon: bool = false, facing: int = -1, passive: bool = false}` (extra keys ignored). `passive: true` is used for the training dummy: the enemy never attacks and never moves. `x` is the world x; y is `0` (ground), or slightly above and dropping in during spawn.
- `setup()` reads base stats from `GameData.enemy_stats(type_key, stage.chapter, stage.difficulty, elite)`; sets `archetype`, `display_name`, `max_hp = hp`, `max_posture` (e.g. ~`poise * 1.25` for normal enemies; Boss defines its own), `poise`, `elite`, `is_summon`, `is_boss = false` (the `Boss` subclass sets `is_boss = true`). Sprite/AnimationPlayer are built in code from `res://assets/sprites/sprites.json` (load once/cache; anchor frames at `origin`; face right art, flip for `facing == -1`). If the sprite sheet or metadata is missing, fall back to drawing a simple colored placeholder body so gameplay/tests still run.
- **`take_hit(attacker, hit)`**: returns `false` if `not alive`, `spawn_timer > 0`, or otherwise not targetable. Applies `hit.damage` (and posture damage from `hit.posture_damage`; knockback scaled down by `poise`/weight; hitstun unless attacking with super armor or a boss in a telegraphed armor window). When posture reaches `max_posture`, trigger stagger/break (normal enemies: `"stagger"` state; bosses: see 6.4.1). If `hp <= 0`: `hp = 0`, `alive = false`, state `"death"`, starts `death_timer`, calls `stage.on_enemy_died(self)` **exactly once**, plays death FX, `queue_free()` after the death animation (~0.5 s, boss ~1.2 s). Non-lethal hits flash the sprite and may interrupt windups when `hit.kind` is `"heavy"`/`"ultimate"`/`"counter"` (not bosses outside break).
- **`on_parried(by)`**: called by the Player right after a successful parry. Normal enemies: enter `"stagger"` state for a short time (e.g. 0.9 s) and take posture damage (e.g. +25% of `max_posture`); if posture fills, the stagger is longer. Bosses: add posture damage to the boss posture gauge; when `posture >= max_posture` → **BREAK** (6.4.1). The parry itself deals no direct HP damage.
- **Attacks**: enemies build an attack dict `{damage, attacker: self, knockback: Vector2(facing * kb, -60), parryable: true, heavy: bool, source: "melee"}` and call `stage.player.take_hit(attack)` when the hit frame/overlap occurs. (For zone/projectile attacks use `stage.spawn_zone` / `stage.spawn_projectile`.) On `"parried"` the Player has already called `self.on_parried(player)`; the enemy must then abort its attack. **All enemy attacks must be dodgeable with dash i-frames and parryable unless explicitly `parryable: false` (only zones/grabs; keep >= 80% of attacks parryable).** Telegraphed with `windup` animation/state before the hit (big/boss attacks windup >= 0.35 s) and a red/white glint FX via `stage.fx`.
- **Spawns from enemies** use `stage.spawn_projectile(...)`, `stage.spawn_zone(...)`, `stage.spawn_enemy(type_key, x, {"is_summon": true})`; use `stage.hitstop`, `stage.shake`, `stage.fx`. Enemies read `stage.chapter` and `stage.difficulty` only for stats via `GameData.enemy_stats`. Enemies stay inside `stage.get_enemy_bounds()` (x) and on the floor at y = 0. Enemies do not walk through the player; keep a minimum separation / attack at range.
- Enemies never access `stage.hud` directly. They never call `stage.on_combo` etc.; combo is driven by the Player on hits.
- **Archetype behaviours** (design intent; Enemy agent implements, all with `idle/walk/windup/attack/recover/cast/dash/hurt/stagger/death` animations, tuned by stats):
  - `ashigaru` 足軽: basic spear thrust, slow approach, short range; occasionally two quick pokes.
  - `ronin` 浪人: fast sword slash and a lunging slash; blocks nothing, medium range.
  - `archer` 弓兵: keeps distance, aims (~0.5 s windup) and fires an arrow projectile (`parryable: true`, reflectable); retreats when the player closes in.
  - `shinobi` 忍: high speed; dashes in with a passing slash, throws a short-range かまいたち projectile (`parryable: true`), back-steps.
  - `brute` 剛力: slow, high HP/poise; overhead smash (heavy, `parryable: true`, big knockback, ground shock FX) and a short-range charge/belly slam; long recovery (punish window).
  - `sohei` 僧兵: long-reach staff sweep and a 0.6 s ring/zone slam (`parryable: false`, mark clearly with a telegraph) when the player stays close too long.
  - `onmyoji` 陰陽師: keeps range; casts homing orbs (projectiles, `parryable: true`) and a delayed talisman zone under the player (`stage.spawn_zone`, `parryable: false`); fragile in melee.
  - Elite variants (`elite: true`): same behaviour with scaled stats, a distinct tint/aura, and slightly shorter cooldowns (e.g. ×0.85).
  - Summons/adds: bosses add at most **2 living** summons (`is_summon = true`).

#### 6.4.1 `Boss` — `scripts/game/boss.gd` (`class_name Boss extends Enemy`, Enemy agent)

- Extra fields: `boss_id: String` (same as `archetype`/key), `display_name` (from `ENEMIES[key].name`), `phase: int` (`1`, `2`, optionally `3`), `broken: bool`, `broken_timer: float`.
- Phases: phase 1 → 2 when `hp <= 0.5 * max_hp` (Rasetsu: phase 2 at 60% and phase 3 at 25%). A phase transition plays a short `"phase"` animation, becomes briefly invulnerable, emits a shockwave/shake/`screen_flash`, and unlocks the phase-2 (phase-3) pattern set. Phase transitions do not reset posture.
- **Break (posture break):** when `posture >= max_posture`: `broken = true`, `broken_timer = 1.6`, posture resets to 0, the current attack is interrupted (attack cancels, no damage), `stage.fx.text_popup(center + Vector2(0, -40), "BREAK", gold, 16)`, `Audio.play_sfx("sfx_break")`, `stage.shake(6.0)`, `stage.hitstop(0.12)`. While `broken`, the boss takes **1.5x damage**, is in `"stagger"`/broken state (no attacks), and posture cannot accumulate. When `broken_timer` ends → `broken = false`, back to idle. `stage.boss.broken` / `phase` / `posture` / `max_posture` are read by the HUD boss bar.
- **Attack patterns** are pattern-table driven (per phase): each pattern = `{id, anim, windup, active, recover, cooldown, attack(s)}` with fair telegraphs (windup >= 0.35 s for big attacks, >= 0.25 s for quick pokes), cooldown-gated and randomized deterministically enough (`RandomNumberGenerator` with a fixed or time-seeded local RNG; never global RNG side effects for gameplay tables in GameData). Each boss must feel clearly different:

| Boss | key | Chapter | Identity / signature patterns (all phases listed as 1 / 2 [/ 3]) |
|---|---|---|---|
| 竹林の主・青嵐 | `boss_aorashi` | 0 | Wind master. 1: 鎌風 projectile wave (2–3 green crescent projectiles, `parryable: true`), lunging slash, short combo. 2: adds falling 竹葉 zones (`spawn_zone`, `parryable: false`, 0.8 s telegraph), 3-projectile fan, 2-summon cap of `ashigaru`/`archer` summons. |
| 紅蓮の鬼将・焔 | `boss_enma` | 1 | Flame oni general. 1: heavy overhead cleave (parryable, big knockback), 2-hit combo, short fire-line zone. 2: 業火 pillars (2–3 sequential zones under/near the player, 0.7 s telegraph), charge across the arena (parryable, heavy), summons `ronin`/`sohei` (max 2). |
| 氷刃の舞姫・雪華 | `boss_sekka` | 2 | Ice dancing princess. 1: spinning slash dance (multi-hit, parryable), 3-ice-shard fan (`parryable: true`), sliding dash slash. 2: 凍結 zone (large, slow, `parryable: false`, leaves a `stay_time` chilling field), teleport-like dash to the other side, summons `shinobi`/`onmyoji` (max 2). |
| 雷鳴の剣聖・迅雷 | `boss_jinrai` | 3 | Thunder sword saint. 1: 神速居合 (very fast dash-slash after a 0.35–0.45 s stance, parryable, high damage), 3-slash combo, leaping slash. 2: 落雷 (`lightning_bolt` FX + delayed `spawn_zone` at the player's position and one predicted offset, 0.65 s telegraph, `parryable: false`), chain dash, summons `ronin`/`shinobi` (max 2). |
| 鬼哭の魔王・羅刹 | `boss_rasetsu` | 4 | Demon king. Phase thresholds 60% / 25%. 1: heavy cleave + shockwave, dark orbs (`parryable: true`), dash slash. 2: adds 鬼火 zones and a 5-orb fan, faster combos, summons `sohei`/`onmyoji` (max 2). 3: full-arena pattern cycles: lightning-like pillars (`lightning_bolt` + zones), multi-dash, orb rain, summons `brute`/`shinobi` (max 2 living at any time). |

- Boss HUD data: the Stage sets `stage.boss` when a boss spawns; the boss clears `hp` etc. normally; boss death: `alive = false` → `stage.on_enemy_died(self)` once and `stage.on_boss_died(self)` once (in that order; `on_boss_died` only if not already called). `stage.boss` stays referencing the (dead) boss or becomes null — HUD only draws the boss bar when `stage.boss != null and is_instance_valid(stage.boss) and stage.boss.alive` (boss bar fades out on death).
- `on_parried(by)`: adds posture damage (e.g. ~9–12% of `max_posture` per parry, larger for a parried "heavy" attack; tune per boss), plays a posture hit flash; triggers BREAK as above.

### 6.5 `Projectile` — `scripts/game/projectile.gd` (`class_name Projectile extends Node2D`, Enemy agent)

```gdscript
func setup(stage: Stage, pos: Vector2, velocity: Vector2, damage: float, opts: Dictionary = {}) -> void
func get_rect() -> Rect2
func on_parried(by: Node2D = null) -> void   # no-op hook; reflection is driven by take_hit's "parried" result
```

- `opts` (all optional): `{owner_enemy: Node2D, color: Color, radius: float = 8.0, gravity: float = 0.0, homing: float = 0.0, lifetime: float = 4.0, parryable: bool = true, from_player: bool = false, sprite: String = "orb"}`. (Any `damage_owner` key is ignored — velocity/direction determines ownership.)
- Visual: drawn procedurally or from a tiny generated sprite; uses `color`/`sprite` (`"orb"`, `"arrow"`, `"shard"`, `"talisman"`, `"crescent"`, `"ghost"` — unknown → orb). Crisp pixel look, small trail/glow child is fine.
- **Self-updating:** the Projectile moves itself in `_physics_process` (skipped while `stage.hitstop_active` / frozen; `queue_free` is never called inside `take_hit` in a way that breaks the caller). Stage adds it to `stage.projectiles` on `spawn_projectile` and the projectile calls `stage.remove_projectile(self)` (or Stage prunes invalid entries) when it frees itself. Frees itself when: `lifetime <= 0`, off the world bounds (arena/stage bounds with margin), `position.y > 60` after gravity, or after hitting.
- **Enemy-owned projectile** (`from_player == false`): each physics frame tests `get_rect().intersects(stage.player.get_hurt_rect())`; on overlap builds `attack = {damage: damage, attacker: owner_enemy, knockback: Vector2(sign(velocity.x or 1) * 180.0, -40.0), parryable: parryable, heavy: false, source: "projectile"}` and calls `var res: String = stage.player.take_hit(attack)`:
  - `"parried"` and `parryable`: **reflect** — `from_player = true`, owner becomes player, retarget velocity toward the nearest living enemy (`stage.get_enemies()` nearest to self; if none, reverse along the incoming direction), speed = `max(current_speed, initial_speed) * 1.6`, `damage = max(damage * 1.8, 30.0)`, new lifetime (e.g. 3.0 s); `stage.fx.parry_flash(position)`; do **not** free. (The Player already called `stage.on_player_parry()`.)
  - `"dodged"` / `"ignored"`: the projectile keeps flying (no hit).
  - `"hit"` / `"dead"`: free the projectile (burst FX).
- **Player-owned projectile** (`from_player == true`): tests each `e` in `stage.get_enemies()`; on overlap with `e.get_hurt_rect()` builds `hit = {damage: damage, posture_damage: damage * 0.6, knockback: Vector2(sign(velocity.x) * 140.0, -50.0), hitstun: 0.25, kind: "counter", heavy: false}` and calls `e.take_hit(stage.player, hit)`; if it returns `true`: `stage.add_combo(1)`, `stage.fx.hit_spark(...)`, `stage.fx.damage_number(...)`; then free the projectile (pierce is optional; single hit by default). If `stage.player` is dead/null, player-owned projectiles just expire.
- `get_rect()`: world-space `Rect2` centered on `position` with half-extent `radius` (square is fine).

### 6.6 `Stage` — `scripts/game/stage.gd` (`class_name Stage extends Node2D`, Stage agent)

**Fields set by GameRoot BEFORE `add_child(stage)`** (so `_ready()` can read them):

```gdscript
var root: Node
var mode: String = "story"          # "story" | "endless" | "training"
var chapter: int = 0                # 0..4
var stage_index: int = 0            # 0..4
var difficulty: int = 0             # 0 normal (常), 1 修羅
var endless_start_wave: int = 1     # optional, endless only (default 1)
```

**Signal:** `signal stage_finished(result: Dictionary)` — emitted **exactly once** when the stage ends (victory, defeat, or abandon). The root handles UI navigation. On retry, the root creates a brand-new Stage instance (Stage itself never restarts).

**Process mode:** `process_mode = Node.PROCESS_MODE_PAUSABLE` on the Stage (and its children except the HUD, which is `ALWAYS` and a child of the Stage added by the Stage or by itself — the HUD is a `CanvasLayer` created by Stage via `preload("res://scripts/ui/hud.gd").new()`). The pause overlay pauses the tree (`get_tree().paused = true`), so Stage/Player/Enemy/Projectile/Audio-independent nodes stop; HUD keeps processing.

**Node setup in `_ready()`** (fields are assigned here):
- Background: parallax layers from `res://assets/bg/<theme>_sky|far|mid|near.png` (theme from `GameData.THEMES[chapter.theme]`, or `bgm_dojo`-style `dojo_bg`/`title_bg` for training), floor tiles `<theme>_floor.png` repeated across the stage width (top surface at y = 0, extending downward), arena gates/barriers at the active arena edges.
- World: `player: Player`, `fx: FXLayer`, `camera: Camera2D`, `hud: HUD`, `enemies: Array`, `projectiles: Array`, `zones: Array`, zone helpers. Child draw order: background (CanvasLayer layer -10 / far back) → world floor & gates → entities (`z_index` ordering: enemies behind, player, fx above, projectile) → FX layer → HUD CanvasLayer (layer 10).
- HUD: `hud.stage = self`, `hud.player = player`, `hud.root = root` assigned **before** `add_child(hud)`; connect `hud.retry_requested` → `_on_hud_retry`, `hud.abandon_requested` → `_on_hud_abandon`.
- Player: created, `player.setup(self)`, added; positioned at `start_x` (story: 110; endless: 440; training: 520), then `reset_for_stage()`.
- Camera: follows player x (smooth or direct), y fixed at about `-72` to `-80`, clamped to the world bounds. During an active encounter the camera is locked to the arena center x (`arena_center`) and does not follow the player.
- Encounter manager initialised per mode; music started via `Audio.play_music(...)` (`bgm_ch1`..`bgm_ch5` from `GameData.THEMES[theme].bgm` during story exploration — i.e. `bgm_ch<chapter+1>`; `bgm_boss` when a boss spawns; `bgm_endless` for endless; `bgm_dojo` for training).

**Public fields** (read by HUD, Player, Enemy, GameRoot, tests):

| Field | Type | Meaning |
|---|---|---|
| `player` | `Player` | |
| `fx` | `FXLayer` | |
| `enemies` | `Array` | All spawned enemies (alive or in death animation; prune freed ones). |
| `projectiles` | `Array` | Live projectiles. |
| `zones` | `Array` | Live ground zones. |
| `hitstop_active` | `bool` | `true` while hitstop freeze is active. Entities check `stage.hitstop_active` and skip their movement while true. |
| `arena_left`, `arena_right`, `arena_center` | `float` | Current playable arena x bounds and center. Outside encounters for story: `[0, width]` (player bounds `[40, width - 40]`); during an encounter: `[arena_x - 300, arena_x + 300]`, center `arena_x`. Endless: `[340, 940]`, center `640`. Training: `[40, 1240]`, center `640`. |
| `encounter_active` | `bool` | Story/endless: an encounter/wave is in progress. |
| `wave_current`, `wave_total` | `int` | Current wave number (1-based) and total waves in the current encounter (`wave_total = 0` outside encounters; for endless `wave_total = 0` and `wave_current` = current wave number). |
| `wave_label` | `String` | Text for the HUD wave counter, e.g. `"WAVE 1/3"`, `"BOSS"`, `"WAVE 12"`. |
| `combo`, `combo_timer`, `max_combo` | `int`, `float`, `int` | Current combo hits, remaining time before reset (~2.0–2.5 s, refreshed on each `add_combo`), and the maximum combo reached this stage. |
| `elapsed` | `float` | Seconds since stage start (not counting pauses; accumulates only when not paused/finished). |
| `parries`, `perfect_dodges`, `kills` | `int` | Counters for the result. |
| `damage_taken` | `float` | Sum of HP damage actually applied to the player (after mitigation; training mode ignores hits so stays 0). |
| `boss` | `Enemy` | Current boss or `null`. |
| `finished` | `bool` | `true` once `finish_stage` has run. |
| `training_mode` | `bool` | `mode == "training"`. |
| `chapter`, `stage_index`, `difficulty`, `mode`, `root` | as set by root | |

**Public methods (exact names)**

```gdscript
func get_player() -> Player
func get_enemies() -> Array                              # valid enemies with alive == true, INCLUDING ones still materialising (spawn_timer > 0) so waves are never declared cleared early; untargetable ones refuse damage in take_hit()
func get_player_bounds() -> Vector2                      # (left_x, right_x) player clamp during current state
func get_enemy_bounds() -> Vector2                       # (left_x, right_x) enemy clamp (arena bounds, inset by ~20)
func spawn_enemy(type_key: String, x: float, opts: Dictionary = {}) -> Enemy
func spawn_projectile(pos: Vector2, velocity: Vector2, damage: float, opts: Dictionary = {}) -> Projectile
func spawn_zone(pos: Vector2, radius: float, delay: float, damage: float, opts: Dictionary = {}) -> Node
func hitstop(seconds: float) -> void
func shake(amount: float) -> void
func screen_flash(color: Color, strength: float) -> void
func add_combo(hits: int = 1) -> void
func reset_combo() -> void
func on_player_parry() -> void
func on_player_perfect_dodge() -> void
func on_player_hit(damage: float) -> void
func on_enemy_died(enemy: Enemy) -> void
func on_boss_died(boss: Enemy) -> void
func on_player_died() -> void
func finish_stage(outcome: String) -> void               # outcome: "victory" | "defeat" | "abandon"
```

- `get_enemies()`: returns the Array of valid enemies with `alive == true` (enemies still materialising with `spawn_timer > 0` ARE included so waves are never declared cleared early, but Player attacks should skip untargetable ones via `take_hit` returning `false`).
- `get_player_bounds()`: x range for the player as `Vector2(left_x, right_x)`. During a locked encounter (and endless, and after an encounter is cleared, see story flow): `Vector2(arena_left + 16.0, arena_right - 16.0)` where `arena_left = arena_center - 300.0`, `arena_right = arena_center + 300.0`; note after an encounter clears, the right bound widens to the exploration bound while the left stays at `arena_center - 300.0` (the effective bounds are always `Vector2(maxf(explore_left, lock_left), minf(explore_right, lock_right))` — the Stage may implement exactly that). Exploration bounds: `[40.0, width - 40.0]`. Endless: `Vector2(356.0, 924.0)`. Training: `Vector2(56.0, 1224.0)`.
- `get_enemy_bounds()`: `Vector2(arena_left + 20.0, arena_right - 20.0)` (exploration: `[20.0, width - 20.0]`).
- `spawn_enemy(type_key, x, opts)` → creates `Boss` when `GameData.is_boss_type(type_key)` else `Enemy`; `opts` `{elite: bool = false, is_summon: bool = false, passive: bool = false}`; calls `setup(self, type_key, x, opts)`; adds to `enemies` and to the tree; returns it. For boss keys this also sets `boss`, starts `Audio.play_music("bgm_boss")`, and calls `hud.show_banner(ENEMIES[type_key].name, ENEMIES[type_key].title, chapter accent)`.
- `spawn_projectile(pos, velocity, damage, opts)` → creates `Projectile`, adds to `projectiles`, calls `setup(self, pos, velocity, damage, opts)`. `opts` as in 6.5 plus `{silent: true}` to skip the spawn SFX. The Projectile plays `sfx_projectile` on spawn unless `silent` is true.
- `spawn_zone(pos, radius, delay, damage, opts)` → creates a ground zone: a telegraph circle at `pos` for `delay` seconds (pulsing ring / fill, color from `opts.color` default crimson), then on trigger damages the player once if the player's hurt rect/feet point is within `radius` of `pos` using `attack = {damage, attacker: opts.get("owner_enemy", null), knockback: Vector2(sign(player.x - pos.x) * 140.0, -60.0), parryable: false, heavy: false, source: "zone"}`; the zone never calls `on_parried`. `opts`: `{owner_enemy, color: Color, parryable: false, stay_time: float = 0.0}`. If `stay_time > 0`, the zone stays after triggering as a hazard (re-damages on a per-player cooldown ~0.5 s while the player stands inside) for `stay_time` seconds, then fades. During hitstop, zone timers do not advance. Zones are tracked in `zones` and free themselves. Return value: the zone node (class is Stage-private; tests may ignore it).
- `hitstop(seconds)`: freeze gameplay for `seconds` (recommended implementation: set `hitstop_active = true` and a timer that runs even while paused-by-hitstop, e.g. on a `PROCESS_MODE_ALWAYS` child or a manual unscaled timer in `_process`; entities check `stage.hitstop_active` and skip movement/AI/timers, while FX and shake continue). Repeated calls take the max remaining time. Must not conflict with the pause overlay (`get_tree().paused`).
- `shake(amount)`: camera trauma add; ignored when `Game.save_data.settings.screen_shake` is `false`.
- `screen_flash(color, strength)`: forwards to `fx.screen_flash(color, strength)`.
- `add_combo(hits)`: `combo += hits`; `max_combo = maxi(max_combo, combo)`; `combo_timer = 2.2`; small HUD pop via HUD polling. `reset_combo()`: `combo = 0`, `combo_timer = 0.0`. In `_process`: if `combo > 0`: `combo_timer -= delta`; at `<= 0` → `combo = 0`.
- `on_player_parry()`: `parries += 1`; `add_combo(1)`; `hitstop(0.06)`; `shake(3.0)`. Bookkeeping only — the Player plays `sfx_parry` and spawns `fx.parry_flash`.
- `on_player_perfect_dodge()`: `perfect_dodges += 1`; `add_combo(1)`; `hitstop(0.05)`. The Player plays `sfx_dodge` and spawns `fx.dodge_ghost`.
- `on_player_hit(damage)`: `damage_taken += maxf(0.0, damage)`; `reset_combo()` (the Player already applied HP loss and FX/SFX).
- `on_enemy_died(enemy)`: increments `kills` once per enemy (**summons also count as kills**; guard per enemy so double calls are ignored), prunes the enemy from living lists, plays `fx.death_burst(enemy.get_center(), <color>, enemy.is_boss)` (the Enemy plays its own `sfx_enemy_die` / `sfx_boss_die` in its death handling; Stage never replays those SFX). Also advances wave/encounter flow.
- `on_boss_died(boss)`: boss encounter end handling: after 0.5 s, remove all leftover summons (lethal `take_hit` per summon or mark them dead with death FX) so the encounter can complete; stop/switch `bgm_boss` (`Audio.play_music(<chapter bgm>)` or `Audio.stop_music(0.4)` on victory); `stage.boss` may keep referencing the dead boss (HUD checks `boss.alive`) — set `boss = null` once the encounter completes.
- `on_player_died()`: if not already `finished`: `reset_combo()`; schedule `finish_stage("defeat")` after 0.9 s (death animation), guarded so it runs once. Training mode: the player cannot die. ResultScreen plays `sfx_defeat`.
- `finish_stage(outcome)`: guard `if finished: return`; set `finished = true`; build the result dict (6.6.7) and emit `stage_finished(result)` (deferred or direct, exactly once). `outcome` `"abandon"` is used by the pause menu path (below); rank is `"-"` for non-victory outcomes.

**Story flow (mode `"story"`)**
- Load `info = GameData.stage(chapter, stage_index)`. World width `info.width`; `timer`/`elapsed` starts at 0 when play begins.
- Start at x = 110, y = 0, bounds `[40, width - 40]`, camera follows the player. `hud.show_banner(info name, chapter title, chapter accent)` at the start (e.g. title = stage name, subtitle = chapter title, duration ~1.8 s).
- Encounters are processed in order. The next encounter triggers when `player.position.x >= enc.trigger_x` and all previous encounters are cleared. On trigger: `encounter_active = true`, `arena_center = enc.arena_x`, `arena_left = arena_x - 300`, `arena_right = arena_x + 300`, camera locks to arena center, gates/barriers appear at `arena_left`/`arena_right` (drawn on the floor edges, blocking passage visually), player bounds clamp to the arena.
- Spawn waves: each spawn gets a drop-in telegraph (shadow/marker + `fx.text_popup` or ring, ~0.4 s) then `spawn_enemy(type, enc.arena_x + spawn.x, {"elite": spawn.get("elite", false)})` (enemies materialise with `spawn_timer` ~0.35 s). Wave 1 starts immediately after lock; `wave_current`, `wave_total = enc.waves.size()`, `wave_label = "WAVE %d/%d"`. `hud.show_wave(wave_label)` optional on each wave.
- Wave clear condition: all spawns of the wave have been spawned AND `get_enemies()` is empty (enemies still materialising count). On wave clear: if more waves remain, wait 0.6 s (`Audio.play_sfx("sfx_wave")` optional), then spawn the next wave. For a **boss wave**: the wave is cleared when the boss is dead (all spawns spawned and no living boss; `on_boss_died` kills leftover summons after 0.5 s); adds still alive at boss death are killed by the stage (see `on_boss_died`).
- Encounter clear (all waves): `encounter_active = false`; the player can no longer walk back past the cleared arena (left bound stays at `arena_center - 300.0`, right bound becomes `width - 40.0`, i.e. player bounds `[arena_center - 300.0, width - 40.0]`), remove both gates, resume camera follow, advance the encounter index. Combo resets. No mid-stage healing.
- After the last encounter is cleared: wait 0.9 s (player can move), then `finish_stage("victory")`.
- Boss music: when the boss is about to spawn (boss encounter begins), `Audio.play_music("bgm_boss")`.
- Player death at any point → `finish_stage("defeat")` (after 0.9 s) and stop further flow.
- Wave completion must never softlock: if an enemy is somehow freed without dying, prune it from `enemies` so waves can still clear.

**Elite stage**: same flow as story; elite spawns have `"elite": true` and use `{"elite": true}` in `spawn_enemy`; elites show a subtle aura or tag (`fx.text_popup(center + ..., "精鋭", gold)` on spawn is optional).

**Endless flow (mode `"endless"`)**
- Fixed arena: world width 1280, `arena_x = 640`, `arena_left = 340`, `arena_right = 940`, camera fixed at `arena_center = 640` with y offset. Player starts at x = 440. Background theme: `GameData.chapter(clampi(Game.selected_chapter, 0, 4)).theme`. Music `bgm_endless`.
- `difficulty` for scaling as passed by root (normally 0). `wave_current` starts at `endless_start_wave` (default 1). `wave_label = "WAVE %d" % wave_current`. `wave_total = 0`.
- Wave loop: 0.8 s pause between waves (first wave starts after ~0.8 s; optional banner `"百鬼夜行"`). Wave composition for wave `n = wave_current` (deterministic, no RNG):
  - `count = mini(2 + int(n / 2.0), 5)` → n=1: 2, n=2: 3, n=3: 3, n=4: 4, n=5: 4, n≥6: 5.
  - Type pool: `n <= 3`: `["ashigaru", "ashigaru", "ronin"]`; `n <= 7`: `["ashigaru", "ronin", "archer", "shinobi"]`; `n <= 12`: `["ronin", "shinobi", "sohei", "archer", "brute"]`; `n <= 18`: `["shinobi", "sohei", "onmyoji", "brute", "ronin"]`; `n >= 19`: all seven `["ashigaru", "ronin", "archer", "shinobi", "brute", "sohei", "onmyoji"]`.
  - Spawn list (non-boss wave): for `i` in 0..`count-1`: `type = pool[(i * 2 + n) % pool.size()]`; `x = -200.0 + 400.0 * float(i + 1) / float(count + 1)`; `elite = (n % 5 == 0 and i == 0)`.
  - **Boss wave** (`n % 10 == 0`): `boss_key = GameData.CHAPTERS[((n / 10) - 1) % 5].boss`; spawn the boss at offset `x = 170.0`, plus `adds = mini(1 + int((n - 10) / 10.0), 2)` adds spawned with `{"is_summon": true}` at offsets `x = -190.0 + k * 70.0` for `k` in 0..`adds-1` with `type = pool[(n + k * 2) % pool.size()]`. Boss waves override the elite rule. Music: `bgm_boss` during boss waves, back to `bgm_endless` when the wave clears.
  - Every 5 waves (`n % 5 == 0`, including boss waves): refill **+1 heal charge** on the player (clamped to `max_heal_charges`).
- Wave cleared when all spawned enemies are dead (`get_enemies()` empty; for boss waves: boss dead → `on_boss_died` clears adds after 0.5 s). Then `wave_current += 1`, breather, spawn next wave. Endless continues until player defeat.
- On defeat: `finish_stage("defeat")` with `result.wave = wave_current` (the highest wave reached = current wave number at defeat), `mode = "endless"`, `rank = "-"`. No victory in endless. `endless_start_wave` lets tests jump ahead: wave numbering and composition use the wave number `n`.

**Training flow (mode `"training"`)**
- `training_mode = true`; `difficulty = 0`. World width 1280, arena `[340, 940]`, `arena_center = 640`; player bounds `Vector2(56.0, 1224.0)`; camera fixed at x = 640 (no scrolling). Background `dojo_bg.png` (fallback `title_bg.png`), music `bgm_dojo`.
- One training dummy: spawned via `spawn_enemy("ronin", 760.0, {"passive": true})` — **`passive: true`** means the Enemy never attacks and never moves (only reacts to hits; the sprite plays `idle`/`hurt`/`stagger`/`death`); the Stage respawns the dummy 0.8 s after `on_enemy_died` at x = 760.0. Kills still count toward HUD/FX but training results are never recorded (abandon discards them).
- Player is invincible: `player.take_hit` returns `"ignored"` when `stage.training_mode` is true. HP stays at max; heal charges refill to max every 5 s; resolve does not decay and can be used repeatedly.
- No waves and no `finish_stage` from gameplay. Training ends only via abandon: pause → タイトルへ → `finish_stage("abandon")` (rank `"-"`, `mode = "training"`).
- `hud` shows the training controls list (HUD's responsibility).

**Pause / retry / abandon**
- HUD listens for the `pause` action (when not finished, and not on the result screen). Opening pause sets `get_tree().paused = true` and shows overlay buttons 再開 / 最初から / タイトルへ. 再開 → `get_tree().paused = false`. 最初から → HUD sets `get_tree().paused = false` then emits `retry_requested`. タイトルへ → HUD sets `get_tree().paused = false` then emits `abandon_requested`.
- Stage connects: `hud.retry_requested` → `root.retry_stage()` (ensure `get_tree().paused = false` and set `finished = true` so no stray `stage_finished` fires; do not emit `stage_finished` on retry); `hud.abandon_requested` → ensure `get_tree().paused = false`, then `finish_stage("abandon")` (the root then shows the title).
- Stage must `queue_free()` cleanly. In `_exit_tree()`, if `is_inside_tree()` and `get_tree() != null`, set `get_tree().paused = false` (the root also unpauses before every screen/stage switch, so either path alone is safe).

#### 6.6.7 Result dictionary and rank (exact)

`finish_stage(outcome)` builds:

```gdscript
{
	"outcome": outcome,            # "victory" | "defeat" | "abandon"
	"mode": mode,                  # "story" | "endless" | "training"
	"chapter": chapter,            # int
	"stage_index": stage_index,    # int
	"difficulty": difficulty,      # int
	"wave": wave_reached,          # int: endless = wave_current (wave reached); story/training = 0
	"time": elapsed,               # float seconds
	"kills": kills,                # int
	"max_combo": max_combo,        # int
	"parries": parries,            # int
	"perfect_dodges": perfect_dodges,  # int
	"damage_taken": damage_taken,  # float
	"no_hit": damage_taken <= 0.0, # bool
	"rank": rank,                  # String
	"stance_id": stance_id,        # String, e.g. "shippu"
}
```

**Rank (story victory only).** `score = 1000.0 - maxf(0.0, elapsed - 90.0) * 2.0 - damage_taken * 3.0 + minf(parries * 8.0, 120.0) + minf(max_combo * 2.0, 160.0) + (120.0 if no_hit else 0.0)`.
Map: `score >= 1050.0` → `"SSS"`; `>= 920.0` → `"SS"`; `>= 800.0` → `"S"`; `>= 660.0` → `"A"`; `>= 500.0` → `"B"`; else `"C"`.
For outcome `"defeat"` / `"abandon"` or mode `"endless"` / `"training"`: rank is `"-"`. Rank letters are the ones Game's `rank_value` understands (`- C B A S SS SSS`).

The Stage itself never calls `Game.record_*`; the root (`GameRoot._on_stage_finished`) does.

---

## 7. UI / GameRoot contract

All screens are code-built (no `.tscn` required; no external Theme resources; no `TextEdit`). Fonts via `GameData.font()`; sizes 10–32 px within 640x360; nothing may overflow at 640x360. Fully operable with **mouse** (Buttons, Sliders) and **keyboard/gamepad** (focus navigation through `ui_*` actions; grab focus on screen open, restore focus sensibly after mouse use). Pixel-styled crisp panels (flat rectangles, 1–2 px borders, no anti-aliased soft shadows; palette in 5.4). All visible text Japanese.

### 7.1 `scripts/ui/ui_kit.gd` — `class_name UiKit`

Static helpers + palette constants (exact names):
`const INK := Color("0b0e1a")`, `DEEP := Color("131829")`, `PANEL := Color("1b2238")`, `IVORY := Color("f2ead7")`, `MUTED := Color("9aa4bd")`, `GOLD := Color("f2d28a")`, `CRIMSON := Color("e23b4e")`, `CYAN := Color("8fe7ff")`, `SUCCESS := Color("7fe0a0")`, `BORDER := Color("2c3552")` (panel border), `DIM := Color(0.043, 0.055, 0.102, 0.78)` (modal backdrop).
Recommended static functions (names are the UI agent's choice, but these are expected): `font() -> Font` (forwards `GameData.font()`), `make_button(text: String, min_size: Vector2 = Vector2.ZERO) -> Button`, `panel_style(...) -> StyleBoxFlat`, `make_panel(...) -> PanelContainer`, `label(text: String, size: int = 12, color: Color = IVORY) -> Label`, `draw_panel(ci: CanvasItem, rect: Rect2, fill: Color = PANEL, border: Color = BORDER)`, `draw_bar(ci: CanvasItem, rect: Rect2, ratio: float, fill: Color, back: Color = DEEP)`. Buttons should have visible `focus` and `hover` styles (e.g. gold border / brighter fill) so keyboard/gamepad focus is obvious.

### 7.2 `GameRoot` — `scripts/game/game_root.gd` (extends `Node`, no `class_name`, UI agent)

Root of `res://scenes/main.tscn` (node name `GameRoot`). Manages screens and the Stage lifecycle. Public methods (exact names):

| Method | Behaviour |
|---|---|
| `show_title()` | Clear current screen/stage, `get_tree().paused = false`, create `TitleScreen` (set `root = self` before `add_child`), `Audio.play_music("bgm_title")`. |
| `show_story_select()` | Same clearing; create `StorySelectScreen`, `Audio.play_music("bgm_dojo")`. |
| `show_upgrade()` | Clear current screen/stage, unpause, create `UpgradeScreen`, `Audio.play_music("bgm_dojo")` (no-op if already playing that track). |
| `show_records()` | Create `RecordsScreen`; `Audio.play_music("bgm_dojo")`. |
| `show_settings()` | Create `SettingsScreen`; `Audio.play_music("bgm_dojo")`. |
| `start_stage(mode: String, chapter: int = 0, stage_index: int = 0, difficulty: int = 0)` | Clear current screen/stage, unpause. Remember `last_stage_config = {"mode": mode, "chapter": chapter, "stage_index": stage_index, "difficulty": difficulty}`. For story: `Game.selected_chapter = chapter`, `Game.selected_difficulty = difficulty`. Create `Stage`, assign `root = self`, `mode`, `chapter`, `stage_index`, `difficulty`, (endless: `endless_start_wave` from `last_endless_start_wave` if set, default 1), connect `stage_finished` → `_on_stage_finished`, `add_child(stage)`. Music is handled by Stage. |
| `retry_stage()` | `start_stage` with `last_stage_config` (same mode/chapter/stage_index/difficulty). |
| `next_stage()` | After a story victory: if `stage_index < 4` → `start_stage("story", chapter, stage_index + 1, difficulty)`; elif `chapter < 4` and `Game.is_chapter_unlocked(chapter + 1)` → `start_stage("story", chapter + 1, 0, difficulty)`; else `show_story_select()`. For endless (`mode == "endless"`): `retry_stage()`. Training: `show_title()`. |
| `show_result(result: Dictionary)` | Clear current screen/stage, unpause, create `ResultScreen`, set `result` and `root = self` before `add_child`, `Audio.play_music("bgm_result")`. |
| `_on_stage_finished(result: Dictionary)` | Connected to `Stage.stage_finished`. `get_tree().paused = false`; `var mode: String = result.get("mode", "story")`; `var outcome: String = result.get("outcome", "defeat")`. If `outcome == "abandon"` or `mode == "training"`: `Game.save_game()`, `show_title()`, return. If `mode == "endless"`: `var enriched: Dictionary = Game.record_endless(int(result.get("wave", 1)), result)`, `show_result(enriched)`, return. If `mode == "story"`: if `outcome == "victory"`: `enriched = Game.record_stage_clear(int(result.chapter), int(result.stage_index), int(result.difficulty), result)` else `enriched = Game.record_defeat(result)`; `show_result(enriched)`. |

`_ready()`: calls `show_title()`.

Internal state: `current_screen: Node` (or null), `stage: Stage` (or null), `last_stage_config: Dictionary = {"mode": "story", "chapter": 0, "stage_index": 0, "difficulty": 0}`, and `result_context: Dictionary` = `{"mode", "chapter", "stage_index", "difficulty"}` captured from each Stage result (used by `next_stage()`). Clearing a screen/stage: detach + `queue_free` the current screen/stage before creating the next one; always leave `get_tree().paused == false`.

### 7.3 Screens (`res://scripts/ui/`, each `extends Control` unless noted; navigated screens receive `var root: Node` before `add_child`)

**`title_screen.gd` — `class_name TitleScreen extends Control`**
- Background `res://assets/bg/title_bg.png` (stretch to 640x360, fallback to `UiKit.DEEP` fill). Title logo text 「刃響」 + "BLADE ECHO" + small version `GameData.VERSION`.
- Buttons (top-to-bottom, exact labels): 「物語」 → `root.show_story_select()`; 「百鬼夜行」 → `root.start_stage("endless", 0, 0, 0)` if `Game.is_chapter_unlocked(1)`, else the button is disabled and shows the hint 「第一章踏破で解放」; 「修練場」 → `root.start_stage("training")`; 「研鑽・型」 → `root.show_upgrade()`; 「記録」 → `root.show_records()`; 「設定」 → `root.show_settings()`; 「終了」 → `get_tree().quit()`.
- Shows current souls (top-right, e.g. 「魂 1,240」); the first button grabs focus. Button focus/hover plays `sfx_select`; pressing plays `sfx_confirm`; `ui_cancel` does nothing on the title screen.

**`story_select_screen.gd` — `class_name StorySelectScreen extends Control`**
- Shows 5 chapters (chapter title, tagline, accent, lock state). Locked chapters (`not Game.is_chapter_unlocked(ch)`) can be highlighted to show the unlock hint 「前章踏破で解放」 but cannot be launched. Default selected chapter = `clampi(Game.selected_chapter, 0, 4)`; default selected stage = next uncleared/unlocked stage of that chapter (first of stages 0..4 unlocked and not cleared on normal; if all cleared, stage 4) via `Game.is_stage_unlocked` and `Game.best_stage_rank`.
- Stage list for the selected chapter: 5 rows (stage number, name, lock icon 「未開放」, clear mark 「踏破」, best rank badge for normal (and 修羅 when available)). Selecting a stage updates the launch target; only unlocked stages are selectable.
- Difficulty toggle: 「常」 / 「修羅」 (difficulty 0/1). 修羅 selectable only if `Game.is_shura_unlocked(chapter)` (else disabled with hint 「章踏破で解放」); in 修羅, stages require `is_shura_unlocked(chapter)` and `is_stage_unlocked(chapter, stage_idx)`.
- Selected stance display (name/kanji + short desc) with hint to change in 研鑽・型. Souls display.
- Buttons (exact labels): 「出撃」 → `root.start_stage("story", selected_chapter, selected_stage, selected_difficulty)`; 「研鑽・型」 → `root.show_upgrade()`; 「記録」 → `root.show_records()`; 「設定」 → `root.show_settings()`; 「タイトルへ」 → `root.show_title()`.
- Fully focus-navigable; `ui_cancel` returns to title (`root.show_title()`, play `sfx_back`).

**`upgrade_screen.gd` — `class_name UpgradeScreen extends Control`**
- Header: souls (updates live), title 「研鑽・型」.
- 8 upgrade rows in `GameData.UPGRADE_ORDER`: name + kanji, description, level pips (`level / max_level`), cost (`Game.upgrade_cost(id)`, or 「極」 when maxed), buy Button 「鍛える」 (disabled when maxed or unaffordable). Buying calls `Game.buy_upgrade(id)`; success → `sfx_buy`, failure → `sfx_error`. Levels/souls refresh immediately.
- 3 stance cards in `GameData.STANCE_ORDER`: name, kanji, color, description, key stat summary, state: equipped (「装備中」), unlocked (「装備」 button → `Game.select_stance(id)`, `sfx_stance`), locked (shows unlock condition: 「第一章踏破で解放」 / 「第二章踏破で解放」).
- Back button 「タイトルへ」 → `root.show_title()`; `ui_cancel` → title (`sfx_back`). Scrollable or compact enough to fit 640x360 (e.g. two-column layout).

**`records_screen.gd` — `class_name RecordsScreen extends Control`**
- Tabbed or sectioned, scrollable (`ScrollContainer` or paged sections): 「戦績」 (stats: 討伐数, パリィ, 完璧な回避, 踏破数, 敗北数, 最大コンボ, 総獲得魂, 所持魂, 百鬼夜行 最高到達波, プレイ時間 via `Game.format_time`), 「章別成績」 (5x5 grid of best ranks normal / 修羅 per stage), 「実績」 (all 16 achievements with unlocked state; locked hidden ones show 「？？？」), 「妖怪図鑑」 (7 normal enemies + 5 bosses: name, title, stats or description). Every section lists all entries of `GameData`.
- Back 「タイトルへ」 → `root.show_title()`; `ui_cancel` → title (`sfx_back`).

**`settings_screen.gd` — `class_name SettingsScreen extends Control`**
- Controls: 3 `HSlider`s (range 0..100, integer display) for 「マスター音量」 (`master_volume`), 「音楽音量」 (`music_volume`), 「効果音量」 (`sfx_volume`) — slider value / 100.0 is stored; 3 `CheckBox`es: 「画面揺れ」 (`screen_shake`), 「ダメージ表示」 (`damage_numbers`), 「フルスクリーン」 (`fullscreen`).
- Every change immediately calls `Game.set_setting(key, value)` (which saves, applies, emits `settings_changed`) and plays `sfx_select`/`sfx_confirm` as appropriate.
- Back 「タイトルへ」 → `root.show_title()`; `ui_cancel` → title (`sfx_back`).

**`hud.gd` — `class_name HUD extends CanvasLayer`**
- Fields: `stage`, `player`, `root` (set by Stage before `add_child`); signals `retry_requested`, `abandon_requested`. `process_mode = Node.PROCESS_MODE_ALWAYS`; `layer = 10`.
- `_ready()`: build UI (code-built), connect `player` signals if available, fall back to polling in `_process` (polling is the contract; signals optional).
- Displays (polls Stage/Player each frame; all in palette colors, crisp pixel panels):
  - HP bar (value `player.hp` / `player.max_hp`, crimson/gold, with numeric text), resolve bar (`player.resolve` 0..100, cyan when full pulse), heal charges (gourd pips × `player.heal_charges` / `max_heal_charges`), stance emblem (kanji) + name, current stage/chapter label (「第一章 竹林の月」 + stage name; endless: 「百鬼夜行」; training: 「修練場」).
  - Wave counter (`stage.wave_label`) when `stage.encounter_active` or endless; elapsed timer (`Game.format_time(stage.elapsed)`).
  - Combo counter (`stage.combo`, hidden at 0 or < 2) + rank letter with thresholds: **0–7 D, 8–15 C, 16–27 B, 28–44 A, 45–64 S, 65–89 SS, 90+ SSS**; color scale muted → ivory → cyan → gold → crimson/gold for SSS; small timer bar for `combo_timer`.
  - Boss bar when `stage.boss != null and is_instance_valid(stage.boss) and stage.boss.alive`: boss name, HP bar, posture bar (`posture / max_posture`), phase indicator (「相 I」/「相 II」/「相 III」 or dots), 「BREAK」 flash when `boss.broken`.
  - Banner: `show_banner(title: String, subtitle: String = "", color: Color = Color.WHITE, duration: float = 2.2)` — large centered title + subtitle that fades in/out over `duration`; `show_wave(text: String)` — brief wave text (e.g. top-center, 0.9 s); `show_hint(text: String)` optional — small bottom hint line.
  - Training mode (`stage.training_mode`): static controls panel: 「A/D 移動　Space ジャンプ　J 軽攻撃　K 重攻撃　L パリィ　Shift 回避　R 回復　Q 奥義」 (also mouse/gamepad buttons work).
  - Toast helper for in-stage messages optional.
- Pause overlay: on `pause` action (`_unhandled_input` or `_input`, when `stage != null and not stage.finished` and overlay not open, and `not get_tree().paused`): `get_tree().paused = true`, show dim overlay + panel 「一時停止」 with buttons 「再開」 (close overlay, `get_tree().paused = false`, `sfx_back`), 「最初から」 (`get_tree().paused = false`, close overlay, emit `retry_requested`), 「タイトルへ」 (`get_tree().paused = false`, close overlay, emit `abandon_requested`). While the overlay is open, `pause`/`ui_cancel` closes it (resume). Because HUD is `ALWAYS`, it also processes while the tree is paused; ensure the pause action doesn't immediately re-toggle (consume the event). The overlay grabs focus on 「再開」.
- HUD is freed together with the Stage.

**`result_screen.gd` — `class_name ResultScreen extends Control`**
- Field `result: Dictionary` (enriched by Game), `root: Node`, both set before `add_child`. Background `result_bg.png` (fallback `title_bg.png`).
- Title banner by outcome/mode: story victory 「勝利」 (and 「踏破」 for boss stage / chapter clear), story defeat 「無念」, endless 「百鬼夜行 終了」 with 「第N波到達」, training/abandon 「修行終了」/「撤退」 as appropriate.
- Rank seal (large letter, color by rank; `"-"` shown as 「—」 or hidden for defeat/endless), stats grid (time, kills/討伐, max combo/最大コンボ, parries/パリィ, perfect dodges/完璧な回避, damage taken/被ダメージ, stance/型), souls earned 「魂 +N」 (with count-up or static), `first_clear` / `new_best` badges (「初踏破」「自己ベスト」), unlocked list (`result.unlocked` labels as cards), achievements (`result.achievements` ids → names/desc from `GameData.ACHIEVEMENTS` as cards; play `sfx_achievement` once if non-empty).
- If `result.get("ended_story", false)` is true: show ending text/scroll (several lines of Japanese concluding the story, e.g. 「魔王・羅刹は討たれ、夜明けの光が天守を照らす。──刃の響きは、静かな風の中へ溶けていった。」 plus 「── 刃響 完 ──」) — fades in or scrolls in a panel.
- Buttons (exact labels and rules):
  - Story victory and not `ended_story`: 「次の舞台へ」 → `root.next_stage()`; 「再挑戦」 → `root.retry_stage()`; 「章選択へ」 → `root.show_story_select()`.
  - Story victory and `ended_story == true`: no 「次の舞台へ」; 「再挑戦」 → `root.retry_stage()`; 「章選択へ」 → `root.show_story_select()`; 「タイトルへ」 → `root.show_title()`.
  - Story defeat: 「再挑戦」 → `root.retry_stage()`; 「章選択へ」 → `root.show_story_select()`.
  - Endless: 「再挑戦」 → `root.retry_stage()`; 「タイトルへ」 → `root.show_title()`.
  - Training/abandon results are never shown (the root returns to the title directly).
- Plays `Audio.play_sfx("sfx_victory")` on story victory (once in `_ready`), `Audio.play_sfx("sfx_defeat")` on defeat, and `sfx_achievement` if achievements unlocked. First primary button grabs focus. `ui_cancel` → behaves like 「章選択へ」 for story, 「タイトルへ」 otherwise.

---

## 8. Testing and run commands

- Godot console binary: `"E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"` (Godot 4.7.2.stable.official).
- Refresh the class cache / import assets (run after adding `class_name` scripts or assets):
  `& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" --import`
- Parse-check a single script:
  `& <godot> --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" --check-only --script res://scripts/core/data.gd`
  Note: `--check-only --script` does **not** reliably load the global `class_name` cache, so scripts that reference other global classes may report false errors; prefer the project boot test below.
- Boot check (no window): `& <godot> --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" --quit-after 30` (runs the main scene for 30 frames headless; check stderr for errors).
- Automated test scenes live in `res://tests/` and are run with:
  `& <godot> --headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/test_runner.tscn`
  Tests run with the normal autoloads (`Game`, `Audio`). Test runner prints `PASS`/`FAIL` lines and exits with `get_tree().quit(0 or 1)`.
- Use `--headless --quit-after N` for boot checks; do not launch the full game windowed in automated checks.
- Headless notes: `DisplayServer.window_set_mode` is a safe no-op; audio plays silently; `user://` maps to the user data dir (`%APPDATA%\Godot\app_userdata\<project name>\`). Tests that touch the save file should use a distinct `Game.save_path` (e.g. `"user://test_save.json"`) and remove it afterwards, or rely on `Game.reset_save()`.
- `user://` save path: `save_path` is mutable so tests can redirect it; the shipped default is `"user://save.json"`.

---

## 9. Conventions and integration checklist

- GDScript typed where practical; tabs for indentation; no warnings-as-errors; no cyclic preloads (use `class_name` globals or dynamic calls through `stage`/`root`).
- No copyrighted assets, no runtime network calls, no editor plugins, no external runtime dependencies. Python (Pillow, numpy) is used only inside `tools/`.
- Never edit files owned by another agent. If an interface here seems wrong or missing, report the mismatch to the orchestrator instead of changing someone else's file or silently diverging.
- Keep game text Japanese and code/docs English.
- Agents must keep the game booting: after their changes, `--headless --import` and `--quit-after 30` should run without script errors.
- Attack → `player.take_hit(attack)` returns `"ignored" | "dodged" | "parried" | "hit" | "dead"`; hit → `enemy.take_hit(attacker, hit)` returns `bool`.
- Player owns resolve and the counter/perfect-dodge buff; Stage owns combo, hitstop, shake, counters, result, rank; Game owns souls, progress, achievements, save; Audio owns buses and playback; HUD only reads.
- Exact SFX ownership (to avoid doubles): Player plays `sfx_slash`, `sfx_slash_heavy`, `sfx_hit`, `sfx_hit_heavy`, `sfx_parry`, `sfx_dodge`, `sfx_hurt`, `sfx_heal`, `sfx_ultimate`; Enemy/Boss plays `sfx_enemy_die`, `sfx_boss_die`, `sfx_break`, `sfx_charge`; Projectile plays `sfx_projectile` (unless `opts.silent`); Stage plays `sfx_wave`, `sfx_stance` (optional); UI plays `sfx_select`, `sfx_confirm`, `sfx_back`, `sfx_buy`, `sfx_error`, `sfx_achievement`; ResultScreen plays `sfx_victory` / `sfx_defeat`.
- Quick integration checklist for every agent:
  1. Names/keys match this document exactly (typos in dictionary keys are the most common defect).
  2. Nothing crashes when optional keys are missing.
  3. No direct cross-agent field access outside the documented fields/methods.
  4. Headless boot produces no script errors.
  5. Report integration mismatches rather than patching another agent's file.
