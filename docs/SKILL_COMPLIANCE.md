# 刃響 — BLADE ECHO — `godot-game-development` スキル準拠最終記録

- 対象: `E:\OpenCode\workspace\2026-12-15_blade-echo`（Godot 4.7.2-stable / GDScript / 外部プラグインなし）
- 記録日: 2026-12-16
- 対象スキル: `godot-game-development` v1.0.0（`SKILL.md` と `references/*.md` 6 本）
- 根拠: `docs/CONTRACT_V2.md`（権威）、`docs/DESIGN.md`、`docs/GREYBOX_NOTES.md`、`docs/PLAYTEST.md`、`docs/BALANCE_PASS.md`、`docs/EXPORT.md`、`docs/screenshots/SCREENSHOT_NOTES.md`、および実ソース・テスト・ビルドの確認
- 本記録はドキュメントのみ。コード・テスト・シーン・リソース・エクスポート結果は変更していない。コミットは行っていない（ユーザー判断）。

---

## 1. ステータス

**V2 再実装・検証済み（2026-12-16 時点）。最終ゲートレビューは「no findings above Low」を満たした。**

- 最終独立レビュー判定: Critical 0 / High 0 / Medium 4 / Low 6 / Info 2。
- Final Remediation 後の最終ゲート再レビュー判定: **0 Critical / 0 High / 0 Medium / 4 Low**。リリースを阻害する指摘は残っていない。
- QA 回帰スイート: `TOTAL 1129 / PASSED 1129 / FAILED 0`（`EXIT=0`）。最終ゲートでは全 3 回再現。
- 本記録の時点で、当時残っていた 4 Low のうち「コンタクトシートの鮮度」と「`DESIGN.md` の『予定』表記」は対応済み。残り 2 件（是正変更専用の回帰アサーション不足、`EnemyData` の未使用ミラーフィールド）は §6 に正直に残す。

## 2. 当初監査からの変化（要約）

当初のスキル監査では、実装は「動くがスキル準拠の観点では約 45〜55%」という概算評価だった（定量的計測ではなく監査官の判断）。主なギャップは次の 3 領域。

| 領域 | 当初の状態 | V2 で再実装した内容 |
|---|---|---|
| アーキテクチャ | `Node2D` + 手動 `Rect2` 交差、`state: String`、`const` 固定値、コードビルドの画面 | `CharacterBody2D` / `Area2D` の使い分け、`enum State`、`@export` 調整値、`.tscn` + `Resource` + `Theme` のファイル構成 |
| 手触り（game feel） | フラグ式ヒットストップ、`modulate` 依存のフラッシュ、単調な火花 | `Engine.time_scale` + 実時間タイマーのヒットストップ、hit-flash シェーダー、加算火花、squash / target shake / 振動 / ダッキング、単一所有権のフィードバック |
| ワークフロー | 灰BOX・計測・アクセシビリティ・配布記録が未整備 | 灰BOX垂直スライス、18 ランのボット計測、3 つの新アクセシビリティ設定、Windows Release/Debug + Web のエクスポートとクリーンフォルダ起動検証 |

詳細な差分は `docs/DESIGN.md` §7 の「現状の観察（V1 ソース）」と「ステータス（V2）」の対比を参照。

---

## 3. スキル領域 → 実装根拠 → 検証根拠 の対応表

状態は **適合** / **一部**（推奨パターンの適用が限定的、または人間による最終検証が未実施）で記載する。

### 3.1 企画・設定・ルール実装

| スキル領域 | 実装の根拠（ファイル／節） | 検証の根拠 | 状態 |
|---|---|---|---|
| コンセプト（誰が／何を／なぜ面白い） | `docs/DESIGN.md` §1（三つの型と受け流し二択、コアロープ）、`docs/CONTRACT_V2.md` §1 | 仕様レビュー、`docs/DESIGN.md` §1 の 4 条件対応表 | 適合 |
| スコープ（Must/Should/Could・垂直スライス） | `docs/DESIGN.md` §3、`scenes/prototype/greybox.tscn` + `scripts/prototype/greybox.gd` | `docs/GREYBOX_NOTES.md`（46 PASS / 0 FAIL、ウィンドウ描画確認）、QA `test_ui_audio_greybox` | 適合 |
| プロジェクト設定（Godot 4.7.2 / GDScript / フォルダ） | `project.godot`、`scenes/`、`scripts/`、`resources/`、`assets/` の構成（`CONTRACT_V2` §2） | QA `test_project_config`（main scene / autoload / 入力 / レイヤ / tick / 解像度） | 適合 |
| Input Map（`ui_*` を流用しない） | `project.godot` [input]: `move_left/right`、`jump`、`light_attack`、`heavy_attack`、`parry`、`dash`、`heal`、`ultimate`、`pause`、`restart`。`docs/DESIGN.md` §4 | QA `test_project_config`、`docs/PLAYTEST.md` §1.3（実 Input action のみで操作） | 適合 |
| `CharacterBody2D` / `Area2D` の使い分け | Player/Enemy は `CharacterBody2D`、Boss は Enemy 継承、Projectile/Zone は `Area2D`。各 `.tscn` に物理ノードと hurtbox/attack 領域（`CONTRACT_V2` §3） | QA `test_combat`（実シーン + physics、Area2D 当たり解決）、`docs/PLAYTEST.md` §4.7 | 適合 |
| 衝突レイヤと当たり解決 | `project.godot` [layer_names] 10 層、`physics_ticks_per_second=60`、`get_overlapping_areas()` + `set_meta` 解決（`CONTRACT_V2` §3） | QA `test_project_config`、`test_combat`、`docs/GREYBOX_NOTES.md` §Design | 適合 |
| `@export` による Inspector 調整 | 本番ゲームスクリプトに 88 件（Player 49 / Enemy 14 / Boss 5 / FX 8 / Stage 12）、`EnemyData` に 13 件。灰BOXに 66 件（プロジェクト全体で 167 件） | QA `test_combat`（`tuning.boss_exports_defaults` 等）、`docs/GREYBOX_NOTES.md` §Exported tuning | 適合 |
| enum ステートマシン | `Player.State { IDLE, RUN, AIR, LIGHT1, LIGHT2, LIGHT3, HEAVY, DASH, PARRY, HURT, HEAL, ULTIMATE, DEAD }`、`get_state_name()`（`CONTRACT_V2` §5） | QA `test_combat`、`docs/PLAYTEST.md` §1.4（`get_state_name()` を読み取り参照） | 適合 |
| シグナルによる疎結合 | `hp_changed` / `resolve_changed` / `heal_changed`、`stage_finished` 等。HUD は signal 接続 + 連続値はポーリング fallback（`CONTRACT_V2` §5/§8） | QA `test_combat`、`test_stage_flow`、`test_ui_audio_greybox` | 適合 |
| データドリブン `Resource`（敵・型・研鑽） | `scripts/core/enemy_data.gd`（`class_name EnemyData extends Resource`）、`resources/enemies/*.tres` 12 件。`GameData.enemy_stats` が数値の最終権威（`CONTRACT_V2` §4） | QA `test_data`（12 `.tres` のロード・一致）、`test_combat`（`base_params` の実効化）。ただし §6 Low 4 も参照 | 適合 |
| セーブ（`user://save.json`） | `scripts/core/game.gd`: 設定・進行・実績を 1 ファイルへ。一時ファイル → リネームのアトミック書き込み + 直接書き込み fallback | QA `test_game_save`（9 キー型検証・マージ・往復・進行/実績 API）。`docs/PLAYTEST.md` §1.3 のセーブ隔離 | 適合 |
| オブジェクトプール | 明示的なプールは未実装。Projectile/FX は `preload` + `instantiate()` で生成し `queue_free()` で破棄する構成 | QA・`docs/PLAYTEST.md` ともにプールの再利用は未検証。軽量な 2D 構成でスタック/リーク障害は観測されていない（終了時 ObjectDB 警告は既知の静的キャッシュ由来） | 一部 |

### 3.2 ゲームフィール・当たり演出・アニメーション

| スキル領域 | 実装の根拠（ファイル／節） | 検証の根拠 | 状態 |
|---|---|---|---|
| 入力バッファ / coyote time | `buffer_time 0.13 s` / `coyote_time 0.09 s`（`@export`）。Hitstop 中も `_capture_presses()` で押下をラッチ（`docs/DESIGN.md` §4） | QA `test_combat`、`docs/GREYBOX_NOTES.md` §Verified | 適合 |
| ヒットストップ（実時間で復元） | `Stage.hitstop()` がトークン付きで `Engine.time_scale = 0.05` → `create_timer(seconds, true, false, true)` → 最新トークンのみ復元。`finish_stage()` / `_exit_tree()` でも復元（`CONTRACT_V2` §6.3） | QA `test_combat`（time_scale 復元、多重ヒットストップ）、`docs/PLAYTEST.md` §5.6、`docs/GREYBOX_NOTES.md` | 適合 |
| 画面揺れ（小さく短く・上限付き） | `Stage.shake()`、`max_shake 12.0`、実時間減衰（`delta / Engine.time_scale`）。軽 2.2 / 重 5.5 / パリィ 4.0 / 奥義最大 9.0 | QA `test_combat`、`docs/DESIGN.md` §7。`screen_shake=false` または `reduce_motion=true` で no-op | 適合 |
| squash & stretch | ジャンプで縦伸び `Vector2(0.8, 1.25)`、着地・命中で横潰し `Vector2(1.3, 0.7)`。当たり判定形状は触らず、`reduce_motion` で無効（`CONTRACT_V2` §7.3） | QA `test_ui_audio_greybox`（reduce_motion gate）、`docs/DESIGN.md` §7 | 適合 |
| SFX ピッチ変化・ダッキング | `Audio.play_sfx` がゲーム効果音 ±4% / UI ±5% の自動ジッタ、`Audio.duck_music(-3.0, 0.10, 0.25)` を重・反撃・奥義・パリィ・BREAK で呼出 | QA `test_ui_audio_greybox`（Audio API）。※ `max_polyphony` の明示設定はソースに見つからず、本記録では主張しない | 一部 |
| 触覚（ゲームパッド振動） | `Input.start_joy_vibration()` をパリィ / 重・反撃・奥義 / 被弾 / ボス BREAK / 反射弾反撃で段階別に呼出。パッド未接続または `vibration=false` で no-op（`CONTRACT_V2` §6.5） | QA（ガード条件のコード確認）、`docs/PLAYTEST.md` §5.6。実機パッド未提供 | 一部 |
| 即リトライ | 失敗 ~0.9 秒で結果画面、結果画面の `restart`（R / ジョイパッド Back）で再挑戦 | QA `test_stage_flow`（結果画面 restart ルーティング） | 適合 |
| 当たり演出 7 レイヤー（Where / When / Contrast） | hit-flash シェーダー（`resources/shaders/hit_flash.gdshader`）、hitstop、加算火花、ノックバック、target shake、screen shake、SFX を同一ヒットイベントで発火。接触点は攻撃重なり領域と hurtbox の交差中心（`CONTRACT_V2` §6.2） | QA `test_combat`（単一所有権・回数・接触点）、`docs/screenshots/SCREENSHOT_NOTES.md`（実ウィンドウ目視） | 適合 |
| 加算（additive）ブレンディング | `scripts/game/fx.gd` を加算合成化。火花 / フラッシュは光り、土煙・影は通常 Mix（`CONTRACT_V2` §6.2） | QA `test_combat`、`docs/screenshots/SCREENSHOT_NOTES.md` | 適合 |
| フィードバックの単一所有権 | `CONTRACT_V2` §6.2 の所有権表: 命中は攻撃側、被弾・死亡は Enemy/Boss 側、死亡バースト / ボス追加演出は Stage 側、反映弾は Projectile 側 | QA `test_combat`（spark / number / sfx / death_burst の重複なし）、`docs/PLAYTEST.md` §4.7 | 適合 |
| 強さに応じた演出の段階 | 軽 / 重 / 反撃 / パリィ / 奥義で火花サイズ・音・hitstop・揺れを明示的に変更。パリィは受け手に命中演出を出さない（`CONTRACT_V2` §6.1/§6.4） | QA `test_combat`、`docs/DESIGN.md` §1 のループ条件 | 適合 |
| アニメと判定の同期 | スプライトの斬撃弧が主演出（`fx.slash` の重複を削除）。start/active/recover を `@export` テーブルから state 進行へマップ（`CONTRACT_V2` §6.4） | QA `test_combat`、`docs/GREYBOX_NOTES.md` §Attack tables | 適合 |

### 3.3 UI・アクセシビリティ

| スキル領域 | 実装の根拠（ファイル／節） | 検証の根拠 | 状態 |
|---|---|---|---|
| Theme / Control / Container / アンカー | `resources/theme/blade_echo_theme.tres`（DotGothic16・既定サイズ・各 Control スタイル）、`scenes/ui/*.tscn` + `hud.tscn`。画面レイアウトはコードの Container / アンカーで 640×360 を保持（`CONTRACT_V2` §2/§8） | QA `test_ui_audio_greybox`（全メニューシーン・テーマ）、`docs/screenshots/SCREENSHOT_NOTES.md`。M3 は受認判断（§4） | 適合（受認） |
| フォーカス・ボタンフィードバック | `focus_neighbor_*`、open 時の focus grab、hover 1.05 / press 0.95 / release 1.0（`reduce_motion` でスキップ） | QA `test_ui_audio_greybox`、`SCREENSHOT_NOTES.md` の 04b–04d（タブフォーカスと選択一致） | 適合 |
| 色だけに依存しない設計（二重符号化） | ランクは色 + 文字、チェックは塗り + 枠、ロックは減光 + 鍵マーク、低 HP は文字 / 形の手掛かりを併用（`CONTRACT_V2` §8） | `docs/screenshots/grayscale_contact.png`（タイトル / 章選択 / 設定 / ステージ / ボス / リザルト）と `SCREENSHOT_NOTES.md` §Colour-independence | 適合 |
| コントラスト・フォント下限 | `BORDER` を PANEL 対 3:1 以上へ、小さな赤文字は `#ff9aa3`。HUD 数値 ≥12、HUD 主数値 13–16、ボス名 ≥14、メニュー 15–16、本文 ≥12、項目ラベル ≥11（`CONTRACT_V2` §8）。スキル一般例の「画面高 1/20（=18px）」より低いが、密な HUD には 18px を要求しない契約判断 | QA `test_ui_audio_greybox`（コントラスト・HUD 確認）、`SCREENSHOT_NOTES.md`（Minor 2 の 12px 化、25% スケールとグレースケールで判別確認） | 適合（契約判断） |
| 3 つのアクセシビリティ設定 | `reduce_motion` / `particles` / `vibration` を `screen_shake` / `damage_numbers` / `fullscreen` に追加（`CONTRACT_V2` §7.3）。M1 是正でメニュー背景・ロゴ drift・結果シール / 魂カウントアップもゲート | QA `test_ui_audio_greybox`（reduce_motion gate）、`docs/EXPORT.md` §8（設定は dev/QA で検証） | 適合 |
| 低 HP の手掛かり | 画面縁の脈動 + 文字 / 形の cue（`reduce_motion` で脈動のみ停止） | `CONTRACT_V2` §8。ただし低 HP の「危」vignette 自体は `SCREENSHOT_NOTES.md` §Not captured で未撮影と明記 | 一部 |
| CanvasLayer の HUD | `scenes/ui/hud.tscn` は `CanvasLayer`。カメラ揺れに巻き込まれない | QA `test_ui_audio_greybox`、`SCREENSHOT_NOTES.md` | 適合 |

### 3.4 プレイテスト・配布

| スキル領域 | 実装の根拠（ファイル／節） | 検証の根拠 | 状態 |
|---|---|---|---|
| 灰BOX（図形だけで動きを詰める） | `scenes/prototype/greybox.tscn` / `scripts/prototype/greybox.gd`。1 画面・1 分、66 件の `@export`、46 PASS / 0 FAIL（`docs/GREYBOX_NOTES.md`） | `docs/GREYBOX_NOTES.md` §Verified behaviour、ウィンドウ描画確認。出荷ビルドからは除外 | 適合 |
| プレイテスト（記録・調整値） | `tests/playtest_runner.*` + `tests/playtest/bot_controller.gd`、`docs/PLAYTEST.md`、`docs/playtest_metrics.json` | 18 ラン（3 プロファイル × 4 シナリオ）、`RUNS 18` / `HARNESS_ERRORS 0` / stuck 0 / `EXIT=0`。**人間の「教えずに 3 人」は未実施**（§6） | 一部 |
| バランス調整（1 変数ずつ） | `docs/BALANCE_PASS.md`: 通常敵 5 種の軽攻撃スーパーアーマー、ボス HP 860/1080/1170/1320/1680、`break_duration` 1.2、ブレイク中倍率 1.35 | 48 PASS / 0 FAIL の一時プローブ、`docs/PLAYTEST.md` §3.4（ボス 14–17 秒 → 20–24 秒、Novice の無防備クリア消滅） | 適合 |
| エクスポート（Release / Debug / Web、別フォルダで起動） | `export_presets.cfg` 3 プリセット、`docs/EXPORT.md` | Windows Release 114,366,672 B / Debug 108,274,896 B / Web 45,097,378 B、いずれも `EXIT=0`。クリーンフォルダ headless + windowed 起動 `EXIT=0`（§5） | 適合 |
| ライセンス・アセット（SIL OFL 1.1） | 外部アセットはフォント DotGothic16 のみ、他は本プロジェクト用に生成（README ライセンス節）。`assets/fonts/OFL.txt` を `include_filter` で PCK/exe に同梱、Windows / Web の隣にもコピー。`docs/EXPORT.md` §7 のバイトスキャン | 4,492 B がソースと 3 コピーでバイト同一（MD5 `62713C1A…DDB3FD0`）、3 つの PCK すべてに全文一致 | 適合 |
| 配布物から開発ファイルを除外 | `exclude_filter` に `tests/*, tools/*, docs/*, builds/*, scenes/prototype/*, scripts/prototype/*` | 3 つの PCK で `greybox` / `prototype/` / `tests/` / `tools/` / `docs/` / `builds/` すべて 0（§5） | 適合 |

---

## 4. 最終レビュー指摘 → 是正の対応表

最終独立レビュー（2026-12-16）の 4 Medium と Low L1–L6 に対する対応。詳細は各是正レーンの記録を参照。

| ID | 指摘（要約） | 対応 | 状態 |
|---|---|---|---|
| M1 | メニュー背景のパーティクル / 環境アニメが `particles=false` / `reduce_motion` を無視、結果シールポップも未ゲート | `ui_kit.gd` に `particles_enabled()` を追加し背景パーティクルをスキップ、`t=0` 固定。title ロゴ drift / seal pulse を静止、result はシール即時スタンプ・魂即時表示 | Resolved（コード是正） |
| M2 | `screen_shake=false` がカメラシェイクしかミュートせず、目標揺れ / squash / flash / pop / ボタン拡大は `reduce_motion` のみを見る（契約との不一致） | 契約 §7.3 と README を「`screen_shake` はカメラ揺れのみ、`reduce_motion` がその他の演出を制御」と明記。**コード変更なしの明示的受認** | Resolved-by-contract（§4.1） |
| M3 | UI 6 画面と `hud.tscn` がルートのみのシェルでノードツリーをコード生成（契約 §2 との不一致、機能不具合なし） | 契約 §2/§8 で「UI `.tscn` は Theme / script を持つルートのみ、レイアウトはコードの Container / アンカー」と明記。**明示的受認** | Resolved-by-contract（§4.2） |
| M4 | DotGothic16 の `OFL.txt` が Windows exe / Web PCK に同梱されていない（SIL OFL 1.1 の再配布要件） | `export_presets.cfg` 全 3 プリセットに `include_filter` 追加、再エクスポート、バイトスキャンで全文一致を確認 | Resolved（再エクスポート） |
| L1 | 反射弾命中で resolve / カウンタ振動が出ない | `projectile.gd:_on_reflected_hit` に `add_resolve(3.5)`（has_method ガード）とカウンタ振動を追加（パッド接続 + `vibration` ゲート） | Resolved |
| L2 | `EnemyData` `.tres` のチューニング項目が未使用（バランスパスで手同期が必要だった） | `enemy.gd` / `boss.gd` の `setup` で `base_params`（`max_posture_mult` / `break_duration` / `hit_posture_mult`）を実効化 | Resolved（ただし §6 Low 4 も参照） |
| L3 | HUD の「薬」「相」「体勢」が 11px（12px 下限未満） | 11px → 12px、フォントメトリックで重なりなしを検証 | Resolved |
| L4 | `DESIGN.md` / `CONTRACT_V2.md` にバランス前の旧値・「未作成 / 予定」表記 | ボス HP / break 値 / QA 件数 / スクショ枚数を実状へ更新。残り 2 行も本パスで対応（§4.3） | Resolved |
| L5 | greybox が PCK に同梱されていた | `export_presets.cfg` の `exclude_filter` に `scenes/prototype/*` / `scripts/prototype/*` を追加し再エクスポート | Resolved |
| L6 | `format_time` が `0:60.0` を表示しうる | 10 分の 1 秒へ先丸めしてから繰り上がり計算。`hud.gd` は `Game.format_time` へ委譲 | Resolved |

### 4.1 M2 を受認した理由

`screen_shake` は V1 からある「カメラ揺れだけを止める」設定であり、これを拡張して target shake / squash / flash / ポップ / ボタン演出まで止めると、効果の粒度が失われ「演出を控えめに」と「画面揺れ」が同じ意味になる。演出の低減手段を 1 つのトグルに統合すると利用者の選択肢が狭まるため、2 つの設定を独立させて維持する判断をした。スキル `ui-design.md` も画面揺れ・パーティクル等の個別トグルと `reduce motion` の併用を推奨しており、この判断と整合する。契約と README をコードの実挙動に合わせており、機能不具合ではなく仕様の明示による解消である。

### 4.2 M3 を受認した理由

6 つのメニュー / 結果画面の `.tscn` は Theme と script を付けた `Control` ルートのみとし、静的・動的コントロールは Container / アンカー / 明示位置でコード生成する。これは 640×360 のピクセルレイアウトを画面ごとに固定し、Theme をルートで一括適用するための意図的な構成である（`CONTRACT_V2` §2 の「accepted conformance decision」）。Player / Enemy / Boss / Projectile / Zone の物理ノードと HUD の `CanvasLayer` は確実にシーンに置かれており、スキルが求める「シーンとスクリプトの分離」は満たしている。ランタイム不具合は報告されていない。

### 4.3 本記録パスで対応した 2 Low

- **コンタクトシートの鮮度**: `docs/screenshots/contact_sheet.png` と `grayscale_contact.png` は 2026-12-15 23:39 のままで、個別 23 PNG は 2026-12-16 01:44 に再撮影されていた。2026-12-16 01:55 に最新 23 PNG から 2 枚を再生成（寸法・レイアウトは従来どおり 4 列 / 2 列、`1320×1256` と `1316×1206`）。
- **`DESIGN.md` の「予定」表記**: `:245`（OFL 同梱・prototype 除外）と `:257`（クリーンフォルダ再確認）を「対応済み」+ `docs/EXPORT.md` 参照へ更新。

---

## 5. 検証証拠サマリ

| 検証 | 証拠 |
|---|---|
| QA 回帰（`TOTAL 1129 / PASSED 1129 / FAILED 0`） | `& "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --fixed-fps 60 --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/test_runner.tscn`。6 スイート: `test_project_config` / `test_data` / `test_game_save` / `test_combat` / `test_stage_flow` / `test_ui_audio_greybox`。`EXIT=0`、`ELAPSED_MS 2016–2151`、`SCRIPT ERROR|Parse Error|FAIL` = 0。最終ゲートで 3 回再現 |
| ヘッドレス起動 | `--headless --path "E:\OpenCode\workspace\2026-12-15_blade-echo" --quit-after 30` → `EXIT=0`。`WARNING: 2 ObjectDB instances were leaked at exit` のみ（既知の静的キャッシュ / 再生中 audio 由来） |
| プレイテスト | `--headless --fixed-fps 60 … res://tests/playtest_runner.tscn` → `EXIT=0`、`RUNS 18`、`HARNESS_ERRORS 0`、`SCRIPT ERROR 0`、stuck 0、`WALL_MS 19628`（19.63 秒）。3 プロファイル（Novice / Standard / Expert）× 4 シナリオ（S1–S4）。生データ `docs/playtest_metrics.json` |
| 調整後バランス | ボス基本 HP 860 / 1080 / 1170 / 1320 / 1680、`break_duration 1.2`、ブレイク中倍率 1.35。一時プローブ 48 PASS / 0 FAIL、`docs/PLAYTEST.md` §3.4 でボス戦 14–17 秒 → 20–24 秒、Novice の「パリィ 0・回避 0・回復 0」クリアが消滅 |
| スクリーンショット | 実ウィンドウ 1280×720 × 23 枚を 2026-12-16 01:44:11–01:44:45 に再撮影（`EXIT=0`、`23 saved, 0 problems`）。コンタクトシート / グレースケールは 01:55 に最新 PNG から再生成。`docs/screenshots/SCREENSHOT_NOTES.md` |
| ビルドサイズ・ハッシュ | Release `builds/windows/BladeEcho.exe` 114,366,672 B、mtime 01:41:14、SHA-256 `9619DF3EAC9A81C84327F1E397BE4C55A1A444A74AF7C4CF545A62B9A9B50645`。Debug `BladeEchoDebug.exe` 108,274,896 B、SHA-256 `57F2C83FEDB8A5F8219EA0ACFFFDC3E23FBB7A6BEB59585982EC4D75725BF058`（console wrapper 57,856 B）。Web 45,097,378 B（`index.pck` 5,231,300 B、`index.wasm` 39,514,754 B）。いずれも最終 production 編集（01:38:50）より後の 01:41 |
| クリーンフォルダ起動 | exe のみをプロジェクト外 temp へ配置。Release headless `EXIT=0`、Release windowed `EXIT=0`（1,360 ms、OpenGL 3.3.0 / NVIDIA 621.40 / RTX 5080 コンテキスト生成）、Debug headless `EXIT=0`。残プロセスなし |
| OFL バイト確認 | `assets/fonts/OFL.txt` 4,492 B、MD5 `62713C1AE9C71C97C42F00F56DDB3FD0`。ソース + `builds/windows/OFL.txt` + `builds/windows/debug/OFL.txt` + `builds/web/OFL.txt` が同一。3 つの PCK で `OFL.txt` = 1、`SIL OPEN FONT LICENSE` = 1、全文 4,492 B がバイト一致 |
| 開発ファイルの非同梱 | 3 つの PCK で `greybox` / `scenes/prototype` / `scripts/prototype` / `prototype/` / `tests/` / `tools/` / `docs/` / `builds/` / `test_runner` / `playtest_runner` / `generate_assets` / `capture_screens` すべて 0。exe 内の単語 `prototype` 8 件は PCK 前の Windows テンプレート領域（GLSL / AUTHORS 文字列）でゲームデータではない |
| 関連記録 | [`docs/DESIGN.md`](DESIGN.md) / [`docs/CONTRACT_V2.md`](CONTRACT_V2.md) / [`docs/GREYBOX_NOTES.md`](GREYBOX_NOTES.md) / [`docs/PLAYTEST.md`](PLAYTEST.md) / [`docs/BALANCE_PASS.md`](BALANCE_PASS.md) / [`docs/EXPORT.md`](EXPORT.md) / [`docs/screenshots/SCREENSHOT_NOTES.md`](screenshots/SCREENSHOT_NOTES.md) |

---

## 6. 正直な残存制限

実装レベルの準拠と、人間による最終検証は別問題である。以下は主張を過大にしないための開示。

1. **シミュレーテッドボットは人間の 3 名ではない。** 18 ランは実 Input action と実シーンで動いているが、スキル `workflow.md#6` が求める「説明せずに 3 人に遊ばせ、迷いを記録する」代替にはならない。ボットは攻撃実行が正確で、Expert は敵の内部タイマーを読み取る「疑似スキル」である。
2. **人間の手触り・聴感は未確認。** 灰BOX / 実ゲームの `@export` を触りながら気持ちよさを調整したのは自動計測とコードレビュー中心。BGM → 環境音 → 効果音のバランス、耳痛、ループ継ぎ目は `docs/audio_report.txt` のプログラムチェックのみで、人間の耳で聴いていない。
3. **Web ビルドはブラウザで未実行。** `builds/web/` のエクスポートは成功しているが、HTTP 配信・起動・操作・音声・IndexedDB セーブ・日本語描画（ICU）は未検証。公開もしていない。
4. **エクスポート済みプロセスのセーブ / 音声 / フルスクリーンは未確認。** これらは dev / QA で検証済みだが、クリーンフォルダ起動は `--quit-after` による起動確認のみで、操作・保存往復・実聴は行っていない。
5. **実機ゲームパッドは未テスト。** 振動のガード条件はコードで確認しているが、ハードウェア接続での動作確認はない。
6. **コード署名なし。** 未署名のため SmartScreen / 他マシン GPU での動作は未検証。
7. **git コミットなし。** 全ファイルが未追跡で、ユーザー判断によりコミットしていない（`.gitignore` の `builds/` / `.godot/` は正常）。
8. **是正変更専用の回帰アサーションが無い。** テスト最新版は 00:54、total 1129 のまま。`UiKit.draw_backdrop` / `particles_enabled` のゲート、結果画面の静止シール / 即時魂、反射弾の resolve +3.5 と振動ガード、live `EnemyData.base_params` 上書き、`format_time(59.96)` 境界は目視・一時プローブで確認したが、恒久テストには未反映（最終レビュー Low 3）。
9. **`EnemyData` の未使用ミラーフィールド。** `hp` / `damage` / `speed` / `poise` / `souls`（`enemy_data.gd:14-18`）はテストが期待値を合わせているだけで runtime は読まない。`boss_*.tres` の `base_params.max_posture_mult` も `Boss.setup` の `BOSS_POSTURE` で上書きされる。動作影響なし（最終レビュー Low 4）。
10. **`docs/DESIGN.md` §7 の `max_polyphony` 記載は未検証。** 本記録の作成時にソースを確認したが、明示的な `max_polyphony` 設定は見つからなかった（ピッチジッタとダッキングは実装済み）。本記録では当該機能を主張しない。

最終ゲートレビュー時点の 4 Low のうち 1 と 2 は本パスで解消済み（§4.3）。3 と 4 は上記のとおり残存するが、いずれも出荷動作に影響せずゲート阻害ではない。

---

## 7. 結論

「刃響 — BLADE ECHO」は、プレイ可能な完成品として揃っている。物語 25 舞台、修羅難度・百鬼夜行・修練場、7 種の通常敵 + 5 体のボス・3 つの型・8 種 29 段の研鑽・16 実績、パリィ / 見切り / 奥義 / 回復のコアループ、UI とアクセシビリティ、Windows Release/Debug と Web のエクスポートまで実装され、QA 1129/1129・18 ランのボットプレイ・23 枚の実ウィンドウ目視・クリーンフォルダ起動で検証されている。

`godot-game-development` スキルに対しては、**実装レベルで準拠**していると結論づける。当初の約 45〜55% というギャップは、物理ノード、enum、`@export`、Resource / Theme、演出の単一所有権、灰BOX、プレイテスト、配布記録の再実装で解消し、最終レビューの Medium 4 件も是正または明示的受認により解消した。最終ゲートは 0 Critical / 0 High / 0 Medium で通過している。

ただし、スキルが最終確認として求める「人間による初見プレイテスト・聴感・実機入力・ブラウザ実行」は未実施である。この記録はその事実を開示した上での「実装準拠」判定であり、人間の手触り・難易度・プレイ時間の最終保証ではない。これらの検証はリリース判断の前に別途手配すべきである。
