# 刃響 — BLADE ECHO — 設計ドキュメント（V2 実装・検証済み）

Status: **V2 実装・検証済み（2026-12-16 時点）**。本ドキュメントは `godot-game-development` スキルのフェーズ 1（コンセプト）・2（スコープ決定）に沿って整理した設計原本であり、V2 再実装は `docs/CONTRACT_V2.md` に沿って実装・検証済みである。§7 の「現状の観察（ソース）」は再実装前（V1）の記録として残し、ステータス列を V2 の結果に更新した。
根拠: `docs/CONTRACT_V2.md` v2.0.0（V2 追加分・権威）、`docs/CONTRACT.md` v1.0.0（V2 で上書きされない範囲）、`scripts/core/data.gd`（名前・数値の権威）、`project.godot`（Input Map）、`scripts/game/*.gd` / `scripts/ui/*.gd`（V2 実装）、`docs/PLAYTEST.md` / `docs/BALANCE_PASS.md`（バランス計測・調整）、`docs/EXPORT.md`（エクスポート記録）、`docs/screenshots/SCREENSHOT_NOTES.md`（実ウィンドウ目視 QA）。

> 記載した数値は V2 実装＋バランスパス（`docs/BALANCE_PASS.md`）時点のもの。プレイ時間の見積もりはシミュレーテッドボットによる計測・外挿であり、人間による実測ではない（`docs/PLAYTEST.md` §6）。
> V2 の検証サマリ: 自動回帰 QA スイート 1129 件 PASS / 0 FAIL（`tests/test_runner.tscn`）、実ウィンドウ目視 QA 23 枚（`docs/screenshots/`、Minor 8 件＋Low は修正・再撮影済み）、ボット 18 ランのプレイテスト（`docs/PLAYTEST.md`）とバランスパス（`docs/BALANCE_PASS.md`）、Windows Release/Debug・Web エクスポートとクリーンフォルダ起動確認（`docs/EXPORT.md`）。

---

## 1. 遊びの約束（コンセプト）

月光の竹林から鬼哭の天守まで、刀一本で資金（魂）を稼ぎながら五つの章を斬り進む、高速2D横スクロール剣戟アクション。敵の「溜め」を読んでパリィか「見切り」回避で受け流し、隙に三連撃・重攻撃・奥義で崩した瞬間の気持ちよさを、型（スタンス）と永続強化で自分なりに磨き上げるゲームである。

- **誰が**: 主を失った流浪の剣士（プレイヤー）。型を三つ使い分け、魂を研鑽に投資する。
- **何を**: 接近して間合いを読み、パリィ／回避 → 三連撃・重攻撃 → 奥義、という一連の剣裁きを1分単位で回す。
- **なぜ面白い**: 同じ敵のパターンでも、受け流し（パリィ反撃）と見切り（回避バフ）、そして三つの型で「返し方」が変わる。当てた瞬間のHit stop・火花・音と、溜まるコンボランク・気力・魂が、次の操作を自然に誘う。

### コアロープ（スキルの語彙）

| 段 | 本作での具体例 |
|---|---|
| 操作（意図） | J連打で「3連撃を叩き込む」、Lで「溜めをパリィする」、Shiftで「見切り回避する」、Qで「気力を全部使う」 |
| 結果（変化） | 敵のHP・体勢（posture）が減り、BREAKで硬直／怯み、ノックバック、コンボが+1、気力が+3.5〜6、魂が確定で入る |
| 報酬（達成・音・表示） | 火花＋ダメージ数字＋Hit stop＋画面揺れ、`sfx_hit` / `sfx_hit_heavy` / `sfx_parry`、コンボランク（D→…→SSS）、「見切り」ポップアップ、BREAK表示、魂の加算音 |
| 次の操作 | パリィ成功で`counter_buff`（反撃倍率）が1.4秒残る → その間に重攻撃／奥義 → 気力が満ちたらQ → 波が消えて次の遭遇へ |

### ループ成立の4条件（スキル `game-feel.md` の定義）

| 条件 | 本作での対応（検証可能な形） |
|---|---|
| 意図がある | 軽攻撃は`light1→light2→light3`の3連撃、重攻撃は巨大な溜めとノックバック、パリィは「溜めに合わせる」、回避は「見切り」、奥義は「気力100でQ」、型替えは「同じ敵を別の返し方で解体する」。いずれも入力前に目的が説明できる。 |
| 結果が即座 | 軽1のstartup 0.06 s、パリィ受付は型で0.14〜0.24 s、入力バッファ`BUFFER_TIME = 0.13`、coyote `COYOTE_TIME = 0.09`。ヒット判定の同一フレームに`stage.hitstop()` / `stage.shake()` / `stage.fx.hit_spark()`を呼ぶ。 |
| 結果が判別できる | 通常命中は型色＋白、重／反撃は金色の星型火花と太い数字、パリィは白シアンのリング＋画面フラッシュ、見切りは「見切り」文字＋バフ色、BREAKは専用音と表示、コンボランクは色（muted→ivory→cyan→gold）でも変化を伝える。文字だけに依存しない。 |
| 変化がある | 同じ`sfx_hit`も`pitch_scale`を0.92〜1.08で微ランダム化。型（疾風/月読/剛剣）が同じ敵パターンの受け方・ダメージ・体勢倍率を変える。精鋭スポーン、章ごとの敵プール、波 composition で間合いと配置をずらす。 |

---

## 2. 参考作と借用点＋独自の変化

| 参考作 | 借用点（1つ） | 本作での落とし込み |
|---|---|---|
| **SEKIRO** | パリィ／体勢（posture）のリズムと BREAK | 敵の溜めをLで受け、`posture_damage`を蓄積。BREAKで硬直を作り、反撃の窓を開く。`sfx_parry`＋白フラッシュで「受けた」を即伝える。 |
| **Katana ZERO** | 2D横見のキビキビした剣のテンポ、読みやすい予兆、即リトライ | 640×360・ピクセルスナップ、0.06 s始動の軽攻撃、attack tables で刻まれたstart/active/recover、失敗後0.9 sで結果画面、再挑戦はボタン一つ。 |
| **Hades** | 短いラン単位の構成＋永続強化＋難易度のエスカレーション | 1舞台1〜数分の遭遇を5章×5ステージに連ね、稼いだ魂を8種29段の研鑽へ投資。修羅難度と百鬼夜行（wave無限）で習熟を試す。 |

**独自の変化**: 受け流しの二択——パリィ反撃（`counter_buff` 1.4 s・倍率は型依存）か、完璧な回避「見切り」（回避バフ 1.5 s・倍率1.5＋気力8）——に加え、三つの型（疾風／月読／剛剣）が**同じ敵パターンに対して別の解を強制する**。月読はパリィ0.24 s・反撃2.0倍、剛剣はダメージ1.35倍・体勢1.35倍だが速度0.82倍、というトレードオフにより、「何を返すか」ではなく「どう返すか」を毎回選び直す点が本作固有である。

---

## 3. スコープ（Must / Should / Could）と垂直スライス

スキル `workflow.md` の定義に従う。**Must が気持ちよく動くまで Should / Could を作らない**。

| 区分 | スキルでの意味 | 本作の対象 |
|---|---|---|
| **Must** | これが無いとゲームではない | まず**1画面・1ルール・1分の灰BOX垂直スライス**：移動・ジャンプ・3連撃・重攻撃・回避・パリィ・HP・再挑戦。四角い主人公と敵1体だけで「動きが気持ちいい」ところまで詰める。演出や音は後回し。 |
| **Should** | あると明らかに良くなる | 7体の通常敵＋5体のボス、5章×5ステージ、3つの型、8種の研鑽、FX／音／HUD、セーブ。ここで本作の「面白さ」が成立する。 |
| **Could** | 時間が余ったら | 百鬼夜行（endless）、修羅難度・NG+、16実績、戦績／章別成績／妖怪図鑑、ストーリーとエンディング。 |

### 垂直スライス

- 担当パスは `scenes/prototype/greybox.tscn`（スクリプト `scripts/prototype/greybox.gd`）。**V2 で作成・検証済み**（記録: `docs/GREYBOX_NOTES.md`）。完全版は同じパターン（入力バッファ、attack table、当たり判定、Hit stop、HP、再挑戦）をそのまま拡張したものとして derive されている。灰BOXは出荷対象外（エクスポートの除外対象。CONTRACT_V2 §2）。
- 灰BOXの判定基準（スキル `workflow.md#4` より）：図形だけで配置し、操作は1つずつ、`@export` で数値を触りながら「気持ちいい」まで調整する。まず軽攻撃→3連撃→パリィ→回避の順に1操作ずつ足す。

### 検証ステータス

| 記録項目 | 結果 |
|---|---|
| シミュレーテッドボット 18 ラン（3 スキル帯） | 計測・分析済み: `docs/PLAYTEST.md` / `docs/playtest_metrics.json`。その後の調整は `docs/BALANCE_PASS.md`（調整後はボット再計測ではなく QA・ヘッドレス検証中心） |
| 灰BOXプロトタイプ検証 | 済み: `scenes/prototype/greybox.tscn` / `docs/GREYBOX_NOTES.md` |
| 教えずに遊ばせた最初の30秒の行動（人間） | —（未計測。ボット計測は人間の代替ではない） |
| 1フレームで反応したか（F6目視） | —（未計測） |
| クリア率 / 平均試行回数 / 所要時間 / 死亡地点（人間） | —（未計測。ボット統計は `docs/PLAYTEST.md` を参照） |
| 3人ぶんの共通した迷い | —（未計測） |

---

## 4. 操作とコアループ

### 操作表（`project.godot` の Input Map に準拠）

| 操作 | アクション名 | キーボード | マウス | ジョイパッド（`button_index`） |
|---|---|---|---|---|
| 移動 | `move_left` / `move_right` | A / D、← / → | — | 左アナログスティック（axis 0, -1.0 / +1.0） |
| ジャンプ | `jump` | Space | — | ボタン 0（A／下） |
| 軽攻撃 | `light_attack` | J | 左クリック（button 1） | ボタン 2（X／左） |
| 重攻撃 | `heavy_attack` | K | 中クリック（button 3） | ボタン 3（Y／上） |
| パリィ | `parry` | L | 右クリック（button 2） | ボタン 10（右肩） |
| ダッシュ／回避 | `dash` | Shift | ホイール下（button 5） | ボタン 1（B／右） |
| 回復（瓢箪） | `heal` | R | — | ボタン 11（十字キー上） |
| 奥義 | `ultimate` | Q | — | ボタン 9（左肩） |
| 一時停止 | `pause` | Esc | — | ボタン 6（START） |
| 決定／戻る（UI） | `ui_accept` / `ui_cancel` | Enter / Space / Esc | ボタン | ボタン 0 / ボタン 1 |

注: ジョイパッドの数字は `project.godot` に定義された `button_index`（Godot の JoyButton 定数値）。カッコ内は一般的な XInput 配列の目安であり、権威は Input Map の数値である。修練場のHUDにも「A/D 移動　Space ジャンプ　J 軽攻撃　K 重攻撃　L パリィ　Shift 回避　R 回復　Q 奥義」が表示される。

### 1分のコアループ

```
接近 → 敵の溜め（予兆）を読む → パリィ または 見切り回避
  → 隙に軽攻撃×3（light1→2→3）／重攻撃で体勢を削る
  → 気力100で奥義（Q、4 tick・半径190px・無敵）
  → 波を消す → 魂 reward → 研鑽へ投資 → 次の遭遇／次の型へ
```

- 標準ステージは1アリーナ2〜3波、1ステージ3〜4遭遇。遭遇間はゲートで区切り、次へ進む前に間合いを整える。
- **入力バッファ / coyote**: `BUFFER_TIME = 0.13 s`、`COYOTE_TIME = 0.09 s`。Hit stop中も`_capture_presses()`で押下をラッチし、停止明けに入力が消えないようにする。軽1／軽2のrecover中は次の軽／重へキャンセル可能。
- **パリィ**: 型の`parry_window`（疾風0.16 / 月読0.24 / 剛剣0.14）＋研鑽「心眼」0.015 s/段。成功で`counter_buff`（1.4 s、倍率は型の`counter_mult`＋「返し刃」0.15/段）、気力+12、Hit stop 0.09 s。
- **回避 i-frames**: `DASH_IFRAME_BASE = 0.22 s`＋型の`dash_iframe_bonus`（月読+0.04）＋「縮地」0.02 s/段。ダッシュ中1回だけ「見切り」が発火し、気力+8・バフ1.5 s・倍率1.5。
- 上記の値は V2 では `@export` 変数（CONTRACT_V2 §4）として公開されており、Inspector から調整できる。既定値は V1 の挙動を維持し、バランス調整は `docs/BALANCE_PASS.md` を参照。人間による操作感の最終確認は未実施（§8）。

---

## 5. コンテンツ構成（現行データ／`data.gd` 準拠）

### 章とステージ

5章 × 5ステージ = 25舞台。各章は standard×3（index 0–2）＋ elite×1（index 3）＋ boss×1（index 4）。

| idx | 章 | theme | ボス |
|---|---|---|---|
| 0 | 竹林の月 | `bamboo` | 竹林の主・青嵐 |
| 1 | 紅蓮の城門 | `castle` | 紅蓮の鬼将・焔 |
| 2 | 氷刃の谷 | `ice` | 氷刃の舞姫・雪華 |
| 3 | 雷鳴の楼閣 | `storm` | 雷鳴の剣聖・迅雷 |
| 4 | 鬼哭の天守 | `citadel` | 鬼哭の魔王・羅刹 |

ステージ名は章ごとに5つずつ固定（例: ch0 = 竹林の入口／篠風の小径／月下の広場／青竹の待ち伏せ／竹林の主）。bossステージは `width == 1280`、1遭遇・1波で章ボスのみをスポーンする。

### 通常敵（7種／base値、`enemy_stats()` で章・難度・精鋭によりスケール）

| key | 名前 | HP | damage | speed | souls | poise |
|---|---|---|---|---|---|---|
| `ashigaru` | 足軽 | 48 | 14 | 78 | 18 | 18 |
| `ronin` | 浪人 | 64 | 12 | 96 | 26 | 24 |
| `archer` | 弓兵 | 36 | 12 | 72 | 24 | 12 |
| `shinobi` | 忍 | 50 | 14 | 142 | 28 | 16 |
| `brute` | 剛力 | 130 | 24 | 56 | 58 | 55 |
| `sohei` | 僧兵 | 88 | 10 | 84 | 40 | 34 |
| `onmyoji` | 陰陽師 | 54 | 16 | 66 | 34 | 22 |

### ボス（5体）

| key | 表示名 | chapter | HP | damage | speed | souls | poise |
|---|---|---|---|---|---|---|---|
| `boss_aorashi` | 竹林の主・青嵐 | 0 | 860 | 18 | 105 | 180 | 120 |
| `boss_enma` | 紅蓮の鬼将・焔 | 1 | 1080 | 24 | 78 | 260 | 150 |
| `boss_sekka` | 氷刃の舞姫・雪華 | 2 | 1170 | 22 | 115 | 340 | 140 |
| `boss_jinrai` | 雷鳴の剣聖・迅雷 | 3 | 1320 | 26 | 150 | 430 | 160 |
| `boss_rasetsu` | 鬼哭の魔王・羅刹 | 4 | 1680 | 30 | 112 | 650 | 200 |

ボス基本 HP はバランスパス（`docs/BALANCE_PASS.md` §1.2）で 560/720/780/880/1120 → 860/1080/1170/1320/1680 に引き上げられた。あわせて `break_duration` は 1.6 → 1.2、ブレイク中ダメージ倍率は 1.5 → 1.35、通常敵の被ヒット時スタッガーは攻撃を中断しないよう変更されている。`scripts/core/data.gd` と `resources/enemies/boss_*.tres` は一致している。

### 型（stance／3種）

| id | 名前 | damage | speed | posture | parry window | counter | iframe bonus | resolve | 解放 |
|---|---|---|---|---|---|---|---|---|---|
| `shippu` | 疾風 | 1.0 | 1.0 | 1.0 | 0.16 s | 1.4 | 0.0 | 1.0 | 最初から |
| `tsukuyomi` | 月読 | 0.95 | 0.95 | 1.0 | 0.24 s | 2.0 | +0.04 | 1.15 | 第1章踏破 |
| `gouken` | 剛剣 | 1.35 | 0.82 | 1.35 | 0.14 s | 1.5 | 0.0 | 1.0 | 第2章踏破 |

### 研鑽（upgrade／8種・合計29段・総コスト4495魂）

| id | 名前 | 効果/段 | max | 初期コスト |
|---|---|---|---|---|
| `vitality` | 鉄身 | 最大HP +15 | 5 | 70 |
| `attack` | 刃磨 | ダメージ +8% | 5 | 80 |
| `resolve` | 気合 | 気力上昇 +12% | 4 | 60 |
| `heal` | 薬籠 | 回復charge +1 | 2 | 110 |
| `parry` | 心眼 | パリィ受付 +0.015 s | 3 | 85 |
| `dash` | 縮地 | 回避i-frame +0.02 s | 3 | 70 |
| `counter` | 返し刃 | 反撃倍率 +0.15 | 3 | 85 |
| `soul` | 魂紋 | 獲得魂 +10% | 4 | 100 |

### 実績・モード

- 実績16種: `first_blood`（初陣）/ `chapter_1`〜`chapter_5`（各章踏破）/ `untouchable`（無傷の剣）/ `parry_adept`（見切りの初歩）/ `parry_master`（見切りの極み）/ `combo_50`（五十連撃）/ `combo_100`（百連撃）/ `shura_slayer`（修羅の覇者）/ `endless_10`（夜行十波）/ `endless_30`（夜行三十波）/ `all_stances`（三つの型）/ `soul_hoarder`（魂の蒐集家）。
- モード: **物語**（`story`、5章×5舞台）／**百鬼夜行**（`endless`、wave無限、10波ごとにボス、5波ごとに回復+1）／**修練場**（`training`、木人・無敵・操作練習）。
- 難度: **常**（0）／**修羅**（1）。章を常で踏破すると同章の修羅とNG+的な周回が解放される。修羅はHP×1.65・damage×1.35・魂×1.6。

### プレイ時間の見積もり（設計目標）

本作の「5〜10時間」は**設計目標**であり、保証ではない。V2 のシミュレーテッドボット計測（`docs/PLAYTEST.md` §6）から外挿した推定では、物語 1 周（常）は約 0.8〜2.6 時間、修羅・百鬼夜行・S ランク・16 実績・3 型解放・8 種 29 段の研鑽（4495魂）まで含めたやり込みは約 4.3〜11.6 時間（中心 5〜8 時間程度）である。**物語 1 周だけで 5〜10 時間に届く見込みは薄い**ことが PLAYTEST.md に明記されている。これらはボット外挿による推定であり、人間による実プレイ時間での検証は未実施である。

---

## 6. ペーシングと難易度曲線

スキル `game-feel.md` の「導入 → 反復 → 変化 → 休息 → 挑戦」の波を、1遭遇／1ステージ／1章／1ランの各スケールで重ねる。

| 段 | ステージ／章での実装 |
|---|---|
| 導入 | 新しい敵種を1つだけ、安全な状況で出す。ch0_s0の1波目は`ashigaru`×2（同種のみ）、2波目で`archer`を加える。 |
| 反復 | 同じ型を少しずつずらす。2波目・3波目で配置`x`と組み合わせを変え、「足軽は数で、弓兵は遠間で」という対処を覚えさせる。 |
| 変化 | 章の後半で覚えた型を崩す。ch0では`ronin`（隙の少ない太刀）→`brute`（重いが鈍い）を追加し、パリィと回避の使い分けを強いる。 |
| 休息 | 物語は遭遇間のゲート移動（visual gate、`GATE_SPEED = 4.5`）で間を空ける。百鬼夜行は `ENDLESS_WAVE_GAP = 0.8 s` のbreather、章クリア後の研鑽画面も休息。回復瓢箪は百鬼夜行で5波ごとに+1、修練場で5秒ごとに全回復（物語ステージには回復スポットは無い）。 |
| 挑戦 |精英ステージ（index 3）で最後の遭遇が3〜4波・精鋭スポーン（HP×1.8・damage×1.25・poise×1.5）、ボスステージ（index 4）で章の締め。失敗からは0.9 sで結果画面、再挑戦はボタン一つ。 |

### 章プールによる段階的導入

`data.gd` の章プールは以下の通り。**一度に増やす要素は1つ**という原則に従い、各章で新種を1〜2種ずつ導入する。

| 章 | 許容される通常敵プール | 新規導入 |
|---|---|---|
| ch0 竹林の月 | `ashigaru`, `archer`, `ronin`, `brute` | まず足軽 → 弓兵 → 浪人／剛力 |
| ch1 紅蓮の城門 | `ronin`, `archer`, `shinobi`, `sohei`, `brute` | 忍（高速）／僧兵（長間合い） |
| ch2 氷刃の谷 | `shinobi`, `sohei`, `onmyoji`, `brute`, `archer` | 陰陽師（遠隔術） |
| ch3 雷鳴の楼閣 | `ronin`, `shinobi`, `onmyoji`, `sohei`, `brute` | 既存種の組み合わせで高度化 |
| ch4 鬼哭の天守 | 全7種＋精鋭 | 全種混合＋精鋭で総仕上げ |

現行 `data.gd` の導入部は ch0_s0 = `[ashigaru, ashigaru]` → `[ashigaru, archer]` であり、上記の意図（足軽→弓兵→浪人／剛力）と整合する。再実装時もこの順を維持し、もし opening encounter（導入部の遭遇）が意図とずれた場合は**データ側を調整対象**として扱う（設計を後から捏造しない）。

### 難易度の数式（`GameData.enemy_stats()` が単一のソース）

章スケール: HP `1.0 + 0.16*ch + 0.10*ch²/4`、damage `1.0 + 0.08*ch`、speed `1.0 + 0.03*ch`。修羅はHP×1.65・damage×1.35・speed×1.06・魂×1.6。精鋭はHP×1.8・damage×1.25・poise×1.5・魂×2（ボスは精鋭化しない）。同じ数式を通常敵・ボス・ステージが共有するため、曲線は章indexと難度だけで決まり、RNGは入らない。

---

## 7. スキル準拠のための再実装方針（現状との差分）

すべて **V2 で実装・検証済み**（2026-12-16 時点）。「現状の観察（ソース）」列は再実装前（V1）の記録であり、V2 の結果は「ステータス」列に示す。未検証の残項目は §8 を参照。

| スキル要件 | 現状の観察（V1 ソース） | 再実装方針 | ステータス（V2） |
|---|---|---|---|
| `CharacterBody2D` + `move_and_slide()` | `Player extends Node2D`、手動 `_integrate()`（`position += velocity * delta`）、Rect2で当たり判定（`player.gd`） | Node構成を `CharacterBody2D`＋`move_and_slide()` に変更（velocityへdeltaを掛けない）。重力は加速度にのみdeltaを掛ける。 | 実装済み（`scripts/game/player.gd` は `CharacterBody2D`、`scenes/player.tscn`。QA・ボットプレイテストで検証） |
| `Area2D`（トリガー）と `CharacterBody2D`（物理）の使い分け | 攻撃・被弾はRect2の手動交差（`player.gd` / `stage.gd`） | 攻撃ヒット／被弾トリガーを `Area2D`、物理押し出しを `CharacterBody2D` に分離。 | 実装済み（Player/Enemy/Boss は `CharacterBody2D`＋hurtbox/attack `Area2D`、Projectile/Zone は `Area2D`。衝突レイヤは CONTRACT_V2 §3） |
| `@export` 調整値 | `const GRAVITY`, `RUN_SPEED`, `LIGHT_SWINGS` 等は定数（`player.gd`） | Inspectorから触れる `@export` に変更。灰色BOXで数値をいじりながら「気持ちよさの勾配」を確認。 | 実装済み（Player/Enemy/Boss/FX/Stage に `@export` 群。QA が既定値・export 数を検証） |
| enum ステートマシン | `state: String`（`"light1"` 等）の `match` 分岐（`player.gd`） | `enum State { IDLE, RUN, JUMP, FALL, LIGHT1, LIGHT2, LIGHT3, HEAVY, DASH, PARRY, HURT, HEAL, ULTIMATE, DEAD }` に置換。 | 実装済み（`Player.State`。enum は `AIR` を採用し CONTRACT_V2 §5 に準拠） |
| シグナルによる疎結合 | `hp_changed` / `resolve_changed` / `heal_changed`、`stage_finished` 等は既に存在 | 契約どおり維持し、直接フィールド書き換えを減らす。HUDは読み取り専用。 | 実装済み（HUD は signal 接続＋連続値はポーリング fallback） |
| データドリブン `Resource`（`EnemyData` `.tres`） | `GameData` は `const Dictionary`＋`static func`（`data.gd`） | 敵・型・研鑽を `Resource` / `.tres` 化し、シーン量産を避ける。名前・数値は `data.gd` を移行元とする。 | 実装済み（`resources/enemies/*.tres` 12 件、`scripts/core/enemy_data.gd`。`base_params` は実行時にも参照。数値の正は `GameData.enemy_stats`） |
| `scenes/` 配下のシーンファイル | `scenes/main.tscn` のみ。画面はコードビルド（`CONTRACT.md`） | `scenes/player.tscn`, `scenes/enemies/`, `scenes/ui/`, `scenes/prototype/greybox.tscn` を整備。 | 実装済み（`scenes/player.tscn`, `scenes/enemies/*.tscn`, `scenes/ui/*.tscn`, `scenes/prototype/greybox.tscn`。UI `.tscn` はテーマ付きルートのみのシェルで画面レイアウトはコードビルド — CONTRACT_V2 §2/§8 の合意事項） |
| 白フラッシュ（シェーダー、`modulate` に頼らない） | FXは手描きの星型火花＋加算ColorRect（`fx.gd`）。スプライトの`modulate`フラッシュは未実装 | 命中時にhit-flashシェーダー（white flash）を適用。`modulate` だけに頼らない。 | 実装済み（`resources/shaders/hit_flash.gdshader` を Enemy/Boss/Player が使用） |
| 加算（additive）火花 | `screen_flash` は `CanvasItemMaterial.BLEND_MODE_ADD`。個別火花は通常ブレンド | 火花パーティクルも加算マテリアルに統一し、hit_spark／parry_flashの階層を揃える。 | 実装済み（`scripts/game/fx.gd` を加算合成化） |
| 接触点・同一フレームのFX | 命中判定の同じフレームに `stage.fx.hit_spark(center, ...)` を呼ぶ（`player.gd`） | 現状の同一フレーム性を維持。敵の中心（接触点）で発火させる。 | 実装済み（接触点は攻撃重なり領域と対象 hurtbox の交差中心、fallback は向かい合う胸高さ。CONTRACT_V2 §6.2） |
| 段階別フィードバック（軽／重／crit／パリィ） | `slash(kind)` が `light/heavy/ultimate/counter`、`hit_spark(heavy)`、`damage_number(crit)` を持つ（`fx.gd`） | 軽・重・反撃・パリィで火花サイズ／音／Hit stop／揺れを明示的に段階化し、毎回同じ演出を付ける。 | 実装済み（単一所有権は CONTRACT_V2 §6.2、QA が所有権・回数を検証） |
| `Engine.time_scale` ＋実時間タイマーのHit stop | `hitstop_active` フラグと`delta`減算でプレイヤー物理を停止（`stage.gd` / `player.gd`） | `Engine.time_scale = slow` ＋ `create_timer(duration, true, false, true)`（ignore_time_scale）で実時間復元。多重呼び出しを1本のタイマーに集約。 | 実装済み（`Stage.hitstop` が token 付きで復元。CONTRACT_V2 §6.3。QA 検証済み） |
| `Camera2D.offset` の画面揺れ | `camera.offset = off`（`stage.gd`）、小さく短い減衰 | 維持。強さをイベント別（軽2.2 / 重5.5 / パリィ4.0 / 奥義最大9.0）に揃える。 | 実装済み（`screen_shake == false` または `reduce_motion == true` で no-op） |
| squash & stretch | プレースホルダー描画に `crouch` / `lean` / `bob`（`player.gd`） | Tweenでジャンプ時に縦伸び `Vector2(0.8, 1.25)`、着地・命中で横潰し `Vector2(1.3, 0.7)`。当たり判定形状は触らない。 | 実装済み（`reduce_motion == true` で無効） |
| SFXのピッチ変化 | `_rng.randf_range(0.92, 1.08)` 等で`Audio.play_sfx(..., pitch)`（`player.gd`） | 維持。`max_polyphony` も設定し、同時再生でも破綻しないようにする。 | 実装済み（`Audio.play_sfx` の自動ピッチジッタ ±4%、`max_polyphony` 設定） |
| ゲームパッド振動 | 未使用 | `Input.start_joy_vibration()` をパリィ／BREAK／奥義に段階別で追加。設定で無効化可能にする。 | 実装済み（パリィ／重・反撃・奥義／被弾／ボス BREAK／反射弾反撃。`vibration == false` またはパッド未接続で no-op。CONTRACT_V2 §6.5） |
| UI: Theme／Container／focus neighbor／コントラスト | コードビルド、focus/hoverスタイルあり（`CONTRACT.md` §7） | `Theme`＋`Container`＋`focus_neighbor_*` を明示。ボタンhover/pressでスケール変化。色覚に頼らず形・文字でも二重符号化。 | 実装済み（`resources/theme/blade_echo_theme.tres`、`scenes/ui/*.tscn` はテーマ付きルート、Containers/anchors 併用。コントラスト・グレースケールは `docs/screenshots/SCREENSHOT_NOTES.md`） |
| アクセシビリティ: reduce motion／particles／vibrationトグル | `screen_shake` / `damage_numbers` のみ（`settings`） | `reduce_motion`, `particles`, `vibration` を設定に追加し、揺れ・火花・振動を個別に止められるようにする。 | 実装済み（`reduce_motion` / `particles` / `vibration` を追加。メニュー背景のパーティクル・環境モーション・結果画面のシール／魂カウントアップも抑制。CONTRACT_V2 §7.3） |
| 灰BOXプロトタイプ＋プレイテストログ | `scenes/prototype/greybox.tscn` は未作成、`docs/PLAYTEST.md` も未作成 | 本パスで灰BOXを作成し、3人ぶんの視察・計測を `docs/PLAYTEST.md` に記録。 | 一部実装済み: 灰BOXは `scenes/prototype/greybox.tscn` / `docs/GREYBOX_NOTES.md`、ボット 18 ランの計測は `docs/PLAYTEST.md`・`docs/playtest_metrics.json`、調整は `docs/BALANCE_PASS.md`。**人間 3 名の視察は未実施**（§8） |
| エクスポートビルド | 未実施（`CONTRACT.md` §8 に手順のみ） | デバッグ版／リリース版を分離し、別のクリーンフォルダで起動確認。Web版は日本語表示（ICUデータ）も確認。 | 一部実装済み: Windows Release/Debug・Web をエクスポートしクリーンフォルダで起動確認（`docs/EXPORT.md`、`builds/`）。**Web のブラウザ実検証・人間聴感・実機パッドは未実施**。OFL.txt 同梱と prototype 除外も対応済み（全 3 プリセットの `include_filter` / `exclude_filter` で再エクスポートし、バイトスキャンで全文一致・除外を確認。`docs/EXPORT.md` §5/§7） |

---

## 8. 未解決の問い・今後の検証

| 検証項目 | 現状 | 必要な確認 |
|---|---|---|
| 操作の気持ちよさ／数値調整 | V2 で `@export` 化済み。ボット 18 ラン（`docs/PLAYTEST.md`）とバランスパス（`docs/BALANCE_PASS.md`）で主要数値を調整済み | **人間**がグレーBOX／実ゲームで手触りを確認。必要なら Inspector で `@export` を1変数ずつ変えて再評価し、クリア率・試行回数・死亡地点を記録。 |
| 音の聴感 | `docs/audio_report.txt` はプログラムチェックのみ（PASS 10 music + 24 SFX、peak / RMS / DC / loop edge） | **人間の耳**で音量バランス（BGM→環境音→効果音）、耳痛、ループ継ぎ目を確認。自動解析は聴感の代わりにならない。 |
| コントローラー／マウス専用プレイ | Input Map は3入力とも定義済み、振動は `vibration` 設定で制御 | キーボード、マウスのみ、ジョイパッドのみでそれぞれ1ステージ通せるか（実機パッドの振動含む）。UIのフォーカス移動も含む。 |
| 色だけに依存しない設計 | 実ウィンドウ撮影＋グレースケール検査を実施（`docs/screenshots/SCREENSHOT_NOTES.md`、Minor 8 件＋Low は修正・再撮影済み） | 新規 UI 追加時にグレースケール／低コントラスト表示での判別を継続確認。 |
| エクスポート後起動 | Windows Release/Debug をクリーンフォルダで起動確認済み（`docs/EXPORT.md`） | 対応済み: UI 修正・最終 remediation 後の再エクスポート（2026-12-16 01:41）で Release/Debug の headless + windowed クリーンフォルダ起動がいずれも exit 0。OFL.txt 同梱・`scenes/prototype/*` / `scripts/prototype/*` 除外も含めて確認済み（サイズ・ハッシュ・スキャン結果は `docs/EXPORT.md` §5–§7）。 |
| Webエクスポートの可否 | エクスポート出力あり（`builds/web/`、スレッド非使用）。ブラウザでの起動・操作・日本語表示・音声は未検証 | ブラウザ起動と日本語表示（ICUデータ）を確認。採用する場合のみ対応／工数を判断。 |
| 実プレイ時間 vs 5–10時間 | ボット計測からの外挿推定のみ（`docs/PLAYTEST.md` §6: 物語 1 周 約 0.8〜2.6h、やり込み 約 4.3〜11.6h、中心 5〜8h 程度）。物語 1 周だけで 5〜10h は届かない見込み | **人間の実プレイ**で計測。前提が崩れたら再見積もり。 |

**上限の明示**: 自動プレイテスト（シミュレーテッドボット）は、スキル `workflow.md#6` が求める「3人ぶんの共通点」を代替できない。自分は「どう遊ぶか」を知っているため、迷いを再現できない。操作方法を教えずに3人に遊ばせ、声に出してもらった一言と、クリア率・所要時間・死亡地点の記録が最終的な判断材料になる。人間によるこの視察は未実施であり、プレイ時間・難易度に関する数値は実プレイでの再検証が必要である。
