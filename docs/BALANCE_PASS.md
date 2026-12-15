# 刃響 — BLADE ECHO — バランス調整パス記録

- 実施日: 2026-12-16
- 対象: `E:\OpenCode\workspace\2026-12-15_blade-echo`
- 目的: `docs/PLAYTEST.md` / `docs/playtest_metrics.json` の計測で判明した「通常敵の軽攻撃スタンロック」「ボス `boss_aorashi` が短時間で撃破される」問題への限定バランス調整と、既存テスト／プレイテストによる検証。
- コミットは行っていない。`tests/suites/*`・`tests/playtest_runner*`・`docs/PLAYTEST.md`・`docs/playtest_metrics.json` は未編集（プレイテスト実行は `--no-write`）。

---

## 1. 変更内容

### 1.1 通常敵の攻撃中スーパーアーマー（`scripts/game/enemy.gd`）

- 追加した定義:
  - `LIGHT_ARMOR_ARCHETYPES = ["ronin", "archer", "shinobi", "sohei", "onmyoji"]`
  - `LIGHT_ARMOR_STATES = ["windup", "attack", "cast", "dash"]`
- `_has_super_armor(kind_heavy)`:
  - 従来どおり重攻撃（`heavy` / `ultimate` / `counter`、または `heavy` フラグ）にはアーマーを適用しない。
  - `brute` の `smash` / `belly`（`windup` / `active`）アーマーは従来どおり維持。
  - 上記アーキタイプが `_act_id != ""` かつ `state` が `windup` / `attack` / `cast` / `dash` のとき、軽攻撃に対してスーパーアーマー。
  - `ashigaru` はオンボーディング用の基本敵として軽攻撃で従来どおり割り込み可能。
- `_blocks_knockback(kind_heavy)` を分離し、新規の攻撃中アーマーではダメージ・体勢値・フラッシュ・ターゲット揺れ・ノックバックをすべて従来どおり適用し、硬直（hitstun）と攻撃キャンセルのみを抑制するようにした。`brute` の従来のノックバック無効は維持。
- 死亡・体勢崩れ（`_on_posture_full`）・重攻撃・カウンター・奥義は従来どおり割り込み／スタッガーする。敵のアクションタイマーと AI はヒット後も継続し、攻撃は予定どおり解決する。
- `idle` / `walk` / `recover` はアーマー対象外（`idle` / `walk` は軽攻撃で従来どおり割り込み可、`recover` は従来から割り込み対象外のまま）。

### 1.2 ボス耐久値・ブレイク調整

- ボス基本 HP（`scripts/core/data.gd` の `GameData.ENEMIES` と `resources/enemies/boss_*.tres` を一致更新）:

| ボス | 変更前 | 変更後 |
|---|---:|---:|
| `boss_aorashi` | 560 | 860 |
| `boss_enma` | 720 | 1080 |
| `boss_sekka` | 780 | 1170 |
| `boss_jinrai` | 880 | 1320 |
| `boss_rasetsu` | 1120 | 1680 |

- その他のステータス（damage / speed / souls / poise / 説明文）は不変。
- `scripts/game/boss.gd`:
  - `break_duration` デフォルト: **1.6 → 1.2**
  - `_damage_multiplier()` のブレイク中倍率: **1.5 → 1.35**
- `resources/enemies/boss_*.tres` の `base_params.break_duration`: **1.60 → 1.20**（全5件）
- ボスのパターン頻度・予兆・パリィ可否は未変更。ENDLESS の成長率（`endless_hp_growth` / `endless_damage_growth`）とランク閾値もテスト連鎖を避けるため未変更。

---

## 2. QA 回帰スイート

実行コマンド:
```powershell
& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --fixed-fps 60 --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/test_runner.tscn
```

- 変更前: TOTAL 1119 / PASSED 1119 / FAILED 0
- 変更後: **TOTAL 1119 / PASSED 1115 / FAILED 4**（EXIT=1）
- 失敗4件はいずれも調整前の固定値をテスト側が期待していることによるもので、本調整の仕様変更と一致する。テストは未編集（指示どおり）。
  1. `data.enemies_table_matches_contract` — `tests/suites/test_data.gd` の `BOSS_STATS` が旧 HP（560/720/780/880/1120）を期待。
  2. `tuning.boss_exports_defaults` — `tests/suites/test_combat.gd:248` が `break_duration == 1.6` を期待。
  3. `endless.direct_spawn_boss_scaled_560x1.75_980` — `tests/suites/test_stage_flow.gd:315` が旧 560×1.75=980 を期待（現在は 860×1.75=1505）。
  4. `boss_stage.max_hp_560` — `tests/suites/test_stage_flow.gd:359` が旧 560 を期待（現在は 860）。
- 割り込み挙動に関する既存テストは無く、その他のテストはすべて PASS。

### 一時プローブ検証（削除済み: `tests/tmp_balance_probe.*`）

- 結果: **48 PASS / 0 FAIL**。
- 確認内容:
  - `ronin` / `archer` / `shinobi` / `sohei` / `onmyoji` の `windup` / `cast` 中に軽攻撃を当てても state は変化せず、ダメージは加算される。
  - 同じ状況で重攻撃を当てると `hurt` へ遷移する。
  - `ashigaru` は `windup` 中の軽攻撃で `hurt` へ遷移する（従来どおり）。
  - `brute` は `windup` 中の軽攻撃を無視し、重攻撃で `hurt` へ遷移する（従来どおり）。
  - `ronin` の `idle` / `walk` は軽攻撃で割り込み可能、`recover` はスーパーアーマー対象外（従来どおり割り込み対象外）。
  - アーマー中に軽攻撃を受けても `ronin` の攻撃は `windup` → `attack` へ進行する。
  - `boss_aorashi` の `max_hp == 860`、`break_duration == 1.2`、`_damage_multiplier()` は通常 1.0 / `broken` 時 1.35。
  - 各ボス `.tres` の HP と `base_params.break_duration` が `data.gd` と一致。

---

## 3. プレイテスト再計測

実行コマンド（`docs/playtest_metrics.json` を上書きしないよう `--no-write` を付与）:
```powershell
& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --fixed-fps 60 --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/playtest_runner.tscn -- --no-write
```

- 結果: **EXIT=0**、RUNS 18、HARNESS_ERRORS 0、SCRIPT ERROR 0、stuck 0、WALL 18.87 s。全 18 ラン victory / wave_cap（敗北・タイムアウトなし）。
- 同一シード・同一ボット条件での変更前（`docs/PLAYTEST.md`）との比較:

### S3 — `boss_aorashi`（ch0 stage4）

| プロファイル# | 変更前 時間 / 被ダメ / ランク | 変更後 時間 / 被ダメ / ランク | 変更後 詳細 |
|---|---|---|---|
| novice #1 | 14.49s / 90.9 / A | 22.36s / 123.3 / A | パリィ1・回避1・回復2、kills 1 |
| novice #2 | 14.57s / 72.9 / S | 23.94s / 150.0 / B | パリィ1・回避1・回復2、kills 3（召喚含む） |
| standard #1 | 14.60s / 15.3 / SS | 19.74s / 48.6 / SS | パリィ4・見切り2・回復0 |
| standard #2 | 16.75s / 71.1 / S | 22.00s / 88.2 / A | パリィ2・見切り3・回復2 |
| expert #1 | 14.61s / 30.6 / SS | 20.83s / 30.6 / SS | パリィ3・見切り4・回復0 |
| expert #2 | 14.33s / 15.3 / SS | 20.21s / 30.6 / SS | パリィ3・見切り3・回復0 |

- 撃破時間は約 14〜17 秒 → 約 20〜24 秒に延長。Novice は防御・回復を一切使わない押し切りが不可能になり、被ダメが 123〜150・回復2回使用へ増加（終了時 HP は勝利で維持）。Standard/Expert もパリィ・回避の回数が増え、Standard の被ダメ・ランクが上昇した。
- ボットの敗北・スタック・ソフトロックは 0。

### S1 / S2 / S4（参考）

- **S1（ch0 stage0「竹林の入口」）**: 変更前 30.18〜34.45 秒 / 被ダメ 0〜72 / S〜SSS → 変更後 30.18〜33.72 秒 / 被ダメ 0〜72 / SS・S・SSS（ほぼ同等）。主な敵がオンボーディング用 `ashigaru` のため、意図どおり難易度は維持。
- **S2（ch2 stage0）**: Standard 41.27s / 120（A）、41.21s / 130（A）、Expert 38.01s / 64（S）、37.62s / 48（SS）。変更前（Standard 111〜120、Expert 64）と比べ Standard#2 で被ダメ +19、Expert#2 で -16 と小幅な変化。通常敵アーマー化の影響は限定的。
- **S4（endless wave 1〜5）**: 25.95s / 13.1、25.78s / 19.3 で変更前と同一（endless 成長率は未変更）。

---

## 4. 残課題・所見

1. **S2 以降の通常敵への効果が限定的**: ボットは引き続き軽攻撃中心で高コンボを維持しており、S2 の被ダメ上昇は小幅（+0〜19）。軽 1→2→3 のヒット間隔が短いため、`idle` / `walk` 中の割り込みは依然として成立し、敵が `windup` に入る前に硬直させる場面が多いと推測される。必要なら `windup >= 0.30` の攻撃限定アーマーや、ヒットストン短縮・攻撃間隔調整を追加検証する余地がある。
2. **S1 Novice の難易度は維持**: オンボーディング要件どおり `ashigaru` は割り込み可能のまま。S1 の被ダメ・クリア時間はほぼ不変。
3. **Endless 序盤は依然として軽い**: 指示どおり成長率は未変更のため、S4 の結果は変化なし。`endless_hp_growth 0.10` / `endless_damage_growth 0.05` を適用する場合は `test_stage_flow.gd`・`test_combat.gd` のスケーリング期待値の更新が必要。
4. **ランク閾値は未変更**: S1・S3 で S/SS が依然として出やすい水準。閾値変更は別パスで行うのが安全。
5. **QA スイートの赤4件**: 上記のとおり旧固定値の期待によるもの。テスト担当が新 HP / 新 `break_duration` に合わせて `tests/suites/` を更新すれば全件グリーンになる見込み（本パスではテスト未編集）。
6. **ボットは人間ではない**: 本再計測もシミュレートボットによるものであり、人間の体感・初見の難易度は別途確認が必要。
