class_name GameData
extends RefCounted
## Static game database for 刃響 — BLADE ECHO.
## Holds every constant, table and scaling helper defined in docs/CONTRACT.md (section 2).
## Never instantiated; all data and helpers are static.

const TITLE := "刃響 — BLADE ECHO"
const VERSION := "1.0.0"
const STANCE_ORDER := ["shippu", "tsukuyomi", "gouken"]
const UPGRADE_ORDER := ["vitality", "attack", "resolve", "heal", "parry", "dash", "counter", "soul"]

const FONT_PATH := "res://assets/fonts/DotGothic16-Regular.ttf"

# ---------------------------------------------------------------------------
# Stances (型)
# ---------------------------------------------------------------------------
const STANCES := {
	"shippu": {
		"id": "shippu",
		"name": "疾風",
		"kanji": "疾",
		"desc": "攻守の要。疾さと反撃の伸びに優れた基本の型。",
		"color": Color(0.498, 0.906, 1.0),
		"damage_mult": 1.0,
		"speed_mult": 1.0,
		"posture_mult": 1.0,
		"parry_window": 0.16,
		"counter_mult": 1.4,
		"dash_iframe_bonus": 0.0,
		"resolve_mult": 1.0,
		"unlock_chapter": -1,
	},
	"tsukuyomi": {
		"id": "tsukuyomi",
		"name": "月読",
		"kanji": "月",
		"desc": "受け流しの型。パリィの間合いが広く、反撃は強烈。",
		"color": Color(0.729, 0.655, 1.0),
		"damage_mult": 0.95,
		"speed_mult": 0.95,
		"posture_mult": 1.0,
		"parry_window": 0.24,
		"counter_mult": 2.0,
		"dash_iframe_bonus": 0.04,
		"resolve_mult": 1.15,
		"unlock_chapter": 0,
	},
	"gouken": {
		"id": "gouken",
		"name": "剛剣",
		"kanji": "剛",
		"desc": "一撃の重さを極めた型。鈍重だが崩しと斬撃は圧倒的。",
		"color": Color(1.0, 0.616, 0.361),
		"damage_mult": 1.35,
		"speed_mult": 0.82,
		"posture_mult": 1.35,
		"parry_window": 0.14,
		"counter_mult": 1.5,
		"dash_iframe_bonus": 0.0,
		"resolve_mult": 1.0,
		"unlock_chapter": 1,
	},
}

# ---------------------------------------------------------------------------
# Permanent upgrades (研鑽)
# ---------------------------------------------------------------------------
const UPGRADES := {
	"vitality": {
		"id": "vitality",
		"name": "鉄身",
		"kanji": "体",
		"desc": "最大体力が15増える。",
		"max_level": 5,
		"base_cost": 70,
		"cost_step": 35,
		"effect_per_level": 15.0,
		"unit": "HP",
	},
	"attack": {
		"id": "attack",
		"name": "刃磨",
		"kanji": "刃",
		"desc": "与えるダメージが8%増える。",
		"max_level": 5,
		"base_cost": 80,
		"cost_step": 45,
		"effect_per_level": 0.08,
		"unit": "%",
	},
	"resolve": {
		"id": "resolve",
		"name": "気合",
		"kanji": "気",
		"desc": "気力の上昇量が12%増える。",
		"max_level": 4,
		"base_cost": 60,
		"cost_step": 40,
		"effect_per_level": 0.12,
		"unit": "%",
	},
	"heal": {
		"id": "heal",
		"name": "薬籠",
		"kanji": "薬",
		"desc": "回復薬の最大所持数が1増える。",
		"max_level": 2,
		"base_cost": 110,
		"cost_step": 120,
		"effect_per_level": 1.0,
		"unit": "charge",
	},
	"parry": {
		"id": "parry",
		"name": "心眼",
		"kanji": "眼",
		"desc": "パリィの受付時間が0.015秒延びる。",
		"max_level": 3,
		"base_cost": 85,
		"cost_step": 65,
		"effect_per_level": 0.015,
		"unit": "s",
	},
	"dash": {
		"id": "dash",
		"name": "縮地",
		"kanji": "縮",
		"desc": "回避の無敵時間が0.02秒延びる。",
		"max_level": 3,
		"base_cost": 70,
		"cost_step": 45,
		"effect_per_level": 0.02,
		"unit": "s",
	},
	"counter": {
		"id": "counter",
		"name": "返し刃",
		"kanji": "返",
		"desc": "反撃のダメージ倍率が0.15上がる。",
		"max_level": 3,
		"base_cost": 85,
		"cost_step": 65,
		"effect_per_level": 0.15,
		"unit": "%",
	},
	"soul": {
		"id": "soul",
		"name": "魂紋",
		"kanji": "魂",
		"desc": "得られる魂が10%増える。",
		"max_level": 4,
		"base_cost": 100,
		"cost_step": 80,
		"effect_per_level": 0.10,
		"unit": "%",
	},
}

# ---------------------------------------------------------------------------
# Enemies (7 normal archetypes + 5 bosses)
# ---------------------------------------------------------------------------
const ENEMIES := {
	"ashigaru": {
		"id": "ashigaru",
		"name": "足軽",
		"sprite": "ashigaru",
		"boss": false,
		"hp": 48,
		"damage": 14,
		"speed": 78,
		"souls": 18,
		"poise": 18,
		"desc": "崩れ乍らの槍働き。数で押す雑兵。",
	},
	"ronin": {
		"id": "ronin",
		"name": "浪人",
		"sprite": "ronin",
		"boss": false,
		"hp": 64,
		"damage": 12,
		"speed": 96,
		"souls": 26,
		"poise": 24,
		"desc": "主を失った剣士。隙の少ない太刀筋で斬り込む。",
	},
	"archer": {
		"id": "archer",
		"name": "弓兵",
		"sprite": "archer",
		"boss": false,
		"hp": 36,
		"damage": 12,
		"speed": 72,
		"souls": 24,
		"poise": 12,
		"desc": "遠間から矢を射る。接近を許せば脆い。",
	},
	"shinobi": {
		"id": "shinobi",
		"name": "忍",
		"sprite": "shinobi",
		"boss": false,
		"hp": 50,
		"damage": 14,
		"speed": 142,
		"souls": 28,
		"poise": 16,
		"desc": "疾風の如く現れ、かまいたちを放つ。",
	},
	"brute": {
		"id": "brute",
		"name": "剛力",
		"sprite": "brute",
		"boss": false,
		"hp": 130,
		"damage": 24,
		"speed": 56,
		"souls": 58,
		"poise": 55,
		"desc": "鉄槌を振るう巨漢。一撃は重いが動きは鈍い。",
	},
	"sohei": {
		"id": "sohei",
		"name": "僧兵",
		"sprite": "sohei",
		"boss": false,
		"hp": 88,
		"damage": 10,
		"speed": 84,
		"souls": 40,
		"poise": 34,
		"desc": "錫杖を操る武僧。長い間合いを得意とする。",
	},
	"onmyoji": {
		"id": "onmyoji",
		"name": "陰陽師",
		"sprite": "onmyoji",
		"boss": false,
		"hp": 54,
		"damage": 16,
		"speed": 66,
		"souls": 34,
		"poise": 22,
		"desc": "符を操り、遠くから術を撃ち込む。",
	},
	"boss_aorashi": {
		"id": "boss_aorashi",
		"name": "竹林の主・青嵐",
		"sprite": "boss_aorashi",
		"boss": true,
		"chapter": 0,
		"title": "竹林の主",
		"hp": 860,
		"damage": 18,
		"speed": 105,
		"souls": 180,
		"poise": 120,
		"desc": "千年の竹に宿りし風の主。鎌風と突進で間合いを支配する。",
	},
	"boss_enma": {
		"id": "boss_enma",
		"name": "紅蓮の鬼将・焔",
		"sprite": "boss_enma",
		"boss": true,
		"chapter": 1,
		"title": "紅蓮の鬼将",
		"hp": 1080,
		"damage": 24,
		"speed": 78,
		"souls": 260,
		"poise": 150,
		"desc": "紅蓮の炎をまといし鬼の将。重い一撃と業火で攻め立てる。",
	},
	"boss_sekka": {
		"id": "boss_sekka",
		"name": "氷刃の舞姫・雪華",
		"sprite": "boss_sekka",
		"boss": true,
		"chapter": 2,
		"title": "氷刃の舞姫",
		"hp": 1170,
		"damage": 22,
		"speed": 115,
		"souls": 340,
		"poise": 140,
		"desc": "氷の刃を舞わせる姫。優雅にして冷徹、凍結の陣を敷く。",
	},
	"boss_jinrai": {
		"id": "boss_jinrai",
		"name": "雷鳴の剣聖・迅雷",
		"sprite": "boss_jinrai",
		"boss": true,
		"chapter": 3,
		"title": "雷鳴の剣聖",
		"hp": 1320,
		"damage": 26,
		"speed": 150,
		"souls": 430,
		"poise": 160,
		"desc": "雷を斬り裂く剣聖。神速の居合と落雷を操る。",
	},
	"boss_rasetsu": {
		"id": "boss_rasetsu",
		"name": "鬼哭の魔王・羅刹",
		"sprite": "boss_rasetsu",
		"boss": true,
		"chapter": 4,
		"title": "鬼哭の魔王",
		"hp": 1680,
		"damage": 30,
		"speed": 112,
		"souls": 650,
		"poise": 200,
		"desc": "百鬼を統べる魔王。三つの相を持ち、全てを絶つ。",
	},
}

# ---------------------------------------------------------------------------
# Achievements (16 entries)
# ---------------------------------------------------------------------------
const ACHIEVEMENTS := [
	{"id": "first_blood", "name": "初陣", "desc": "いずれかの舞台を踏破した。", "hidden": false},
	{"id": "chapter_1", "name": "第一章踏破", "desc": "第一章「竹林の月」を常の難度で踏破した。", "hidden": false},
	{"id": "chapter_2", "name": "第二章踏破", "desc": "第二章「紅蓮の城門」を常の難度で踏破した。", "hidden": false},
	{"id": "chapter_3", "name": "第三章踏破", "desc": "第三章「氷刃の谷」を常の難度で踏破した。", "hidden": false},
	{"id": "chapter_4", "name": "第四章踏破", "desc": "第四章「雷鳴の楼閣」を常の難度で踏破した。", "hidden": false},
	{"id": "chapter_5", "name": "第五章踏破", "desc": "第五章「鬼哭の天守」を常の難度で踏破した。", "hidden": false},
	{"id": "untouchable", "name": "無傷の剣", "desc": "一度も傷を負わずに舞台を踏破した。", "hidden": true},
	{"id": "parry_adept", "name": "見切りの初歩", "desc": "通算100回のパリィを成功させた。", "hidden": false},
	{"id": "parry_master", "name": "見切りの極み", "desc": "通算300回のパリィを成功させた。", "hidden": false},
	{"id": "combo_50", "name": "五十連撃", "desc": "1つの舞台で最大コンボ50以上を達成した。", "hidden": false},
	{"id": "combo_100", "name": "百連撃", "desc": "1つの舞台で最大コンボ100以上を達成した。", "hidden": false},
	{"id": "shura_slayer", "name": "修羅の覇者", "desc": "いずれかの章を修羅の難度で踏破した。", "hidden": false},
	{"id": "endless_10", "name": "夜行十波", "desc": "百鬼夜行で第10波に到達した。", "hidden": false},
	{"id": "endless_30", "name": "夜行三十波", "desc": "百鬼夜行で第30波に到達した。", "hidden": true},
	{"id": "all_stances", "name": "三つの型", "desc": "三つの型すべてを解放した。", "hidden": false},
	{"id": "soul_hoarder", "name": "魂の蒐集家", "desc": "魂を3000以上同時に所持した。", "hidden": true},
]

# ---------------------------------------------------------------------------
# Themes
# ---------------------------------------------------------------------------
const THEMES := {
	"bamboo": {
		"bgm": "bgm_ch1",
		"floor_color": Color(0.133, 0.208, 0.173),
		"accent": Color(0.498, 0.906, 1.0),
	},
	"castle": {
		"bgm": "bgm_ch2",
		"floor_color": Color(0.227, 0.137, 0.125),
		"accent": Color(1.0, 0.541, 0.361),
	},
	"ice": {
		"bgm": "bgm_ch3",
		"floor_color": Color(0.149, 0.227, 0.322),
		"accent": Color(0.663, 0.847, 1.0),
	},
	"storm": {
		"bgm": "bgm_ch4",
		"floor_color": Color(0.165, 0.165, 0.251),
		"accent": Color(1.0, 0.878, 0.4),
	},
	"citadel": {
		"bgm": "bgm_ch5",
		"floor_color": Color(0.173, 0.086, 0.133),
		"accent": Color(1.0, 0.302, 0.427),
	},
}

# ---------------------------------------------------------------------------
# Chapters and stages (built once from fixed tables; fully deterministic)
# ---------------------------------------------------------------------------
const _CHAPTER_META := [
	{
		"id": "c0",
		"numeral": "第一章",
		"name": "竹林の月",
		"title": "第一章 竹林の月",
		"tagline": "月影ゆれる竹林に、刃の音が谺する。",
		"desc": "月明かりの竹林に辿り着いた。静かに揺れる葉音の奥で、主・青嵐が鎌風を構えて待つ。",
		"theme": "bamboo",
		"boss": "boss_aorashi",
		"boss_name": "竹林の主・青嵐",
		"accent": Color(0.498, 0.906, 1.0),
	},
	{
		"id": "c1",
		"numeral": "第二章",
		"name": "紅蓮の城門",
		"title": "第二章 紅蓮の城門",
		"tagline": "炎の城門を抜け、鬼将の待つ天守へ。",
		"desc": "紅蓮の炎に包まれた城門が立ちはだかる。鬼の将・焔は業火と重い一撃で道を塞ぐ。",
		"theme": "castle",
		"boss": "boss_enma",
		"boss_name": "紅蓮の鬼将・焔",
		"accent": Color(1.0, 0.541, 0.361),
	},
	{
		"id": "c2",
		"numeral": "第三章",
		"name": "氷刃の谷",
		"title": "第三章 氷刃の谷",
		"tagline": "凍てつく谷に、舞う氷刃の影。",
		"desc": "吹雪の谷は足音さえ凍りつかせる。氷刃の舞姫・雪華が、冷徹な舞で旅人を試す。",
		"theme": "ice",
		"boss": "boss_sekka",
		"boss_name": "氷刃の舞姫・雪華",
		"accent": Color(0.663, 0.847, 1.0),
	},
	{
		"id": "c3",
		"numeral": "第四章",
		"name": "雷鳴の楼閣",
		"title": "第四章 雷鳴の楼閣",
		"tagline": "轟く雷の楼閣で、剣聖が刃を鳴らす。",
		"desc": "雷鳴轟く楼閣の頂で、剣聖・迅雷が居合の構えを見せる。雷光を斬るは一瞬の閃き。",
		"theme": "storm",
		"boss": "boss_jinrai",
		"boss_name": "雷鳴の剣聖・迅雷",
		"accent": Color(1.0, 0.878, 0.4),
	},
	{
		"id": "c4",
		"numeral": "第五章",
		"name": "鬼哭の天守",
		"title": "第五章 鬼哭の天守",
		"tagline": "鬼哭轟く天守に、魔王が座す。",
		"desc": "百鬼の哭き声が響く天守。魔王・羅刹が三つの相を巡らせ、最後の門を守る。",
		"theme": "citadel",
		"boss": "boss_rasetsu",
		"boss_name": "鬼哭の魔王・羅刹",
		"accent": Color(1.0, 0.302, 0.427),
	},
]

const _STAGE_NAMES := [
	["竹林の入口", "篠風の小径", "月下の広場", "青竹の待ち伏せ", "竹林の主"],
	["燃ゆる城外", "炎上する橋上", "鉄扉の前庭", "鬼火の回廊", "紅蓮の鬼将"],
	["吹雪の入口", "氷結の吊り橋", "氷柱の広間", "白銀の氷原", "氷刃の舞姫"],
	["雷雲の階下", "鳴動の廊下", "避雷の大階段", "雷光の舞殿", "雷鳴の剣聖"],
	["鬼哭の大手門", "亡者の廊下", "血染めの大広間", "百鬼の天守閣", "鬼哭の魔王"],
]

# Stage composition tables. Each chapter is an Array of 5 stage definitions
# (index 0..3 are used; index 4 is the boss stage whose layout is fixed).
#   width      : world width in pixels
#   arenas     : arena center x for every encounter
#   encounters : Array of encounters; each encounter is an Array of waves;
#                each wave lists enemy type keys. A "*" prefix marks an elite spawn.
# Spawn x offsets are derived deterministically from the wave size in _make_spawns().
#
# Enemy type pools:
#   ch0: ashigaru, archer, ronin, brute
#   ch1: ronin, archer, shinobi, sohei, brute
#   ch2: shinobi, sohei, onmyoji, brute, archer
#   ch3: ronin, shinobi, onmyoji, sohei, brute
#   ch4: all seven types
const _STAGE_DEFS := [
	# --- Chapter 0: 竹林の月 ---
	[
		{
			"width": 2400,
			"arenas": [520, 1220, 1920],
			"encounters": [
				# Onboarding: one new thing at a time (single ashigaru -> pair -> archer with a melee escort).
				[["ashigaru"], ["ashigaru", "ashigaru"]],
				[["ashigaru", "archer"], ["ashigaru", "ashigaru", "archer"]],
				[["ashigaru", "archer"], ["ashigaru", "ashigaru", "archer"]],
			],
		},
		{
			"width": 2500,
			"arenas": [560, 1300, 2040],
			"encounters": [
				[["ashigaru", "ashigaru", "archer"], ["ashigaru", "archer", "ashigaru"]],
				[["ashigaru", "ronin"], ["ronin", "ashigaru", "archer"]],
				[["ronin", "ashigaru", "archer"], ["ronin", "ronin", "ashigaru"]],
			],
		},
		{
			"width": 3000,
			"arenas": [540, 1240, 1940, 2640],
			"encounters": [
				[["ashigaru", "ashigaru", "archer"], ["ashigaru", "ronin", "archer"]],
				[["ashigaru", "ronin", "archer"], ["ronin", "ashigaru", "archer"]],
				[["ronin", "ronin", "archer"], ["brute", "ashigaru", "archer"]],
				[
					["brute", "ashigaru", "archer"],
					["ronin", "ronin", "ashigaru", "archer"],
					["brute", "ronin", "archer"],
				],
			],
		},
		{
			"width": 3000,
			"arenas": [520, 1220, 1920, 2620],
			"encounters": [
				[["ronin", "ashigaru", "archer"], ["ronin", "ronin", "archer", "ashigaru"]],
				[["brute", "archer", "ashigaru"], ["ronin", "ronin", "archer", "ashigaru"]],
				[
					["ronin", "ronin", "ashigaru"],
					["brute", "ronin", "archer"],
					["ronin", "ronin", "archer", "ashigaru"],
				],
				[
					["ronin", "ronin", "ashigaru", "archer"],
					["*brute", "ashigaru", "archer"],
					["ronin", "ronin", "*archer", "ashigaru"],
					["*ronin", "brute", "archer", "ashigaru"],
				],
			],
		},
		{"width": 1280, "arenas": [], "encounters": []},
	],
	# --- Chapter 1: 紅蓮の城門 ---
	[
		{
			"width": 2400,
			"arenas": [520, 1220, 1920],
			"encounters": [
				[["ronin", "archer"], ["ronin", "shinobi", "archer"]],
				[["shinobi", "archer", "ronin"], ["shinobi", "ronin", "archer"]],
				[["shinobi", "ronin", "archer"], ["ronin", "shinobi", "sohei"]],
			],
		},
		{
			"width": 2500,
			"arenas": [560, 1300, 2040],
			"encounters": [
				[["ronin", "shinobi", "archer"], ["ronin", "ronin", "shinobi", "archer"]],
				[["shinobi", "sohei", "archer"], ["ronin", "shinobi", "sohei"]],
				[["sohei", "ronin", "archer"], ["ronin", "shinobi", "sohei", "archer"]],
			],
		},
		{
			"width": 3000,
			"arenas": [540, 1240, 1940, 2640],
			"encounters": [
				[["shinobi", "ronin", "archer"], ["ronin", "shinobi", "sohei"]],
				[["sohei", "archer", "shinobi"], ["ronin", "shinobi", "sohei", "archer"]],
				[["ronin", "sohei", "archer"], ["brute", "archer", "shinobi"]],
				[
					["brute", "ronin", "archer"],
					["brute", "shinobi", "archer"],
					["brute", "sohei", "ronin", "archer"],
				],
			],
		},
		{
			"width": 3000,
			"arenas": [520, 1220, 1920, 2620],
			"encounters": [
				[["ronin", "shinobi", "archer"], ["ronin", "ronin", "shinobi", "archer"]],
				[["sohei", "ronin", "archer"], ["ronin", "shinobi", "sohei", "archer"]],
				[["brute", "archer", "sohei", "shinobi"], ["ronin", "shinobi", "sohei", "archer"]],
				[
					["brute", "ronin", "shinobi", "archer"],
					["*sohei", "ronin", "archer", "shinobi"],
					["*brute", "ronin", "archer", "shinobi"],
					["*ronin", "*sohei", "archer", "shinobi"],
				],
			],
		},
		{"width": 1280, "arenas": [], "encounters": []},
	],
	# --- Chapter 2: 氷刃の谷 ---
	[
		{
			"width": 2400,
			"arenas": [520, 1220, 1920],
			"encounters": [
				[["shinobi", "archer"], ["shinobi", "shinobi", "archer"]],
				[["shinobi", "archer", "sohei"], ["shinobi", "sohei", "archer"]],
				[["sohei", "shinobi", "archer"], ["shinobi", "sohei", "onmyoji"]],
			],
		},
		{
			"width": 2500,
			"arenas": [560, 1300, 2040],
			"encounters": [
				[["sohei", "shinobi", "archer"], ["shinobi", "sohei", "onmyoji", "archer"]],
				[["onmyoji", "archer", "sohei"], ["shinobi", "sohei", "onmyoji", "shinobi"]],
				[["sohei", "shinobi", "onmyoji"], ["shinobi", "sohei", "onmyoji", "archer"]],
			],
		},
		{
			"width": 3000,
			"arenas": [540, 1240, 1940, 2640],
			"encounters": [
				[["sohei", "shinobi", "archer"], ["shinobi", "sohei", "onmyoji", "archer"]],
				[["onmyoji", "archer", "sohei"], ["brute", "archer", "shinobi"]],
				[["shinobi", "sohei", "onmyoji", "archer"], ["brute", "shinobi", "sohei", "archer"]],
				[
					["brute", "sohei", "archer"],
					["brute", "shinobi", "onmyoji", "archer"],
					["brute", "sohei", "onmyoji", "shinobi"],
				],
			],
		},
		{
			"width": 3000,
			"arenas": [520, 1220, 1920, 2620],
			"encounters": [
				[["sohei", "shinobi", "archer"], ["shinobi", "sohei", "onmyoji", "archer"]],
				[["shinobi", "sohei", "onmyoji", "archer"], ["brute", "shinobi", "archer"]],
				[["brute", "sohei", "archer"], ["brute", "shinobi", "onmyoji", "archer"]],
				[
					["brute", "shinobi", "onmyoji", "archer"],
					["*brute", "sohei", "archer", "shinobi"],
					["*sohei", "onmyoji", "archer", "shinobi"],
					["*brute", "*onmyoji", "archer"],
				],
			],
		},
		{"width": 1280, "arenas": [], "encounters": []},
	],
	# --- Chapter 3: 雷鳴の楼閣 ---
	[
		{
			"width": 2400,
			"arenas": [520, 1220, 1920],
			"encounters": [
				[["ronin", "shinobi"], ["ronin", "shinobi", "onmyoji"]],
				[["shinobi", "onmyoji", "ronin"], ["shinobi", "onmyoji", "sohei"]],
				[["ronin", "onmyoji", "sohei"], ["shinobi", "sohei", "onmyoji", "ronin"]],
			],
		},
		{
			"width": 2500,
			"arenas": [560, 1300, 2040],
			"encounters": [
				[["ronin", "shinobi", "onmyoji"], ["shinobi", "sohei", "onmyoji", "ronin"]],
				[["onmyoji", "sohei", "ronin"], ["ronin", "shinobi", "sohei", "onmyoji"]],
				[["shinobi", "sohei", "onmyoji", "ronin"], ["brute", "onmyoji", "shinobi"]],
			],
		},
		{
			"width": 3000,
			"arenas": [540, 1240, 1940, 2640],
			"encounters": [
				[["ronin", "shinobi", "onmyoji"], ["shinobi", "sohei", "onmyoji", "ronin"]],
				[["onmyoji", "sohei", "ronin"], ["brute", "shinobi", "onmyoji"]],
				[["ronin", "sohei", "onmyoji", "shinobi"], ["brute", "sohei", "ronin"]],
				[
					["brute", "onmyoji", "shinobi"],
					["brute", "sohei", "ronin", "onmyoji"],
					["brute", "shinobi", "sohei", "onmyoji"],
				],
			],
		},
		{
			"width": 3000,
			"arenas": [520, 1220, 1920, 2620],
			"encounters": [
				[["ronin", "shinobi", "onmyoji"], ["shinobi", "sohei", "onmyoji", "ronin"]],
				[["onmyoji", "sohei", "ronin"], ["brute", "shinobi", "sohei", "onmyoji"]],
				[["brute", "ronin", "onmyoji", "shinobi"], ["brute", "sohei", "shinobi", "onmyoji"]],
				[
					["brute", "shinobi", "sohei", "onmyoji"],
					["*ronin", "sohei", "onmyoji", "shinobi"],
					["*brute", "shinobi", "onmyoji", "sohei"],
					["*onmyoji", "brute", "sohei", "shinobi"],
				],
			],
		},
		{"width": 1280, "arenas": [], "encounters": []},
	],
	# --- Chapter 4: 鬼哭の天守 ---
	[
		{
			"width": 2400,
			"arenas": [520, 1220, 1920],
			"encounters": [
				[["ashigaru", "shinobi", "archer"], ["ronin", "shinobi", "onmyoji"]],
				[["onmyoji", "shinobi", "sohei"], ["ronin", "onmyoji", "sohei", "shinobi"]],
				[["sohei", "onmyoji", "shinobi", "ronin"], ["brute", "shinobi", "onmyoji", "archer"]],
			],
		},
		{
			"width": 2500,
			"arenas": [560, 1300, 2040],
			"encounters": [
				[["ronin", "shinobi", "onmyoji"], ["ronin", "onmyoji", "sohei", "shinobi"]],
				[["sohei", "shinobi", "ashigaru", "archer"], ["brute", "archer", "shinobi", "onmyoji"]],
				[["onmyoji", "sohei", "ronin", "shinobi"], ["brute", "ashigaru", "sohei", "onmyoji"]],
			],
		},
		{
			"width": 3000,
			"arenas": [540, 1240, 1940, 2640],
			"encounters": [
				[["ronin", "shinobi", "onmyoji"], ["ronin", "onmyoji", "sohei", "shinobi"]],
				[["sohei", "ashigaru", "shinobi", "archer"], ["brute", "archer", "shinobi", "onmyoji"]],
				[["onmyoji", "sohei", "ronin", "shinobi"], ["brute", "sohei", "ronin", "onmyoji"]],
				[
					["brute", "ashigaru", "shinobi", "archer"],
					["brute", "onmyoji", "sohei", "ronin"],
					["brute", "sohei", "shinobi", "onmyoji"],
				],
			],
		},
		{
			"width": 3000,
			"arenas": [520, 1220, 1920, 2620],
			"encounters": [
				[["ronin", "shinobi", "onmyoji"], ["ronin", "onmyoji", "sohei", "shinobi"]],
				[["sohei", "ashigaru", "shinobi", "archer"], ["brute", "archer", "shinobi", "onmyoji"]],
				[["brute", "sohei", "ronin", "onmyoji"], ["brute", "onmyoji", "shinobi", "archer"]],
				[
					["brute", "sohei", "shinobi", "onmyoji", "ronin"],
					["*brute", "ashigaru", "archer", "shinobi", "ronin"],
					["*sohei", "*onmyoji", "brute", "shinobi", "archer"],
					["*ronin", "*brute", "sohei", "onmyoji", "ashigaru"],
				],
			],
		},
		{"width": 1280, "arenas": [], "encounters": []},
	],
]

static var CHAPTERS: Array = _build_chapters()
static var _cached_font: Font = null

# ---------------------------------------------------------------------------
# Chapter / stage construction
# ---------------------------------------------------------------------------
static func _build_chapters() -> Array:
	var chapters: Array = []
	for ch in _CHAPTER_META.size():
		var meta: Dictionary = _CHAPTER_META[ch]
		var stages: Array = []
		for idx in 5:
			stages.append(_build_stage(ch, idx, str(_STAGE_NAMES[ch][idx]), str(meta["boss"])))
		chapters.append({
			"id": meta["id"],
			"numeral": meta["numeral"],
			"name": meta["name"],
			"title": meta["title"],
			"tagline": meta["tagline"],
			"desc": meta["desc"],
			"theme": meta["theme"],
			"boss": meta["boss"],
			"boss_name": meta["boss_name"],
			"accent": meta["accent"],
			"stages": stages,
		})
	return chapters

static func _build_stage(ch: int, idx: int, stage_name: String, boss_key: String) -> Dictionary:
	var kind := "standard"
	if idx == 3:
		kind = "elite"
	elif idx == 4:
		kind = "boss"
	var def: Dictionary = _STAGE_DEFS[ch][idx]
	var width: int = int(def["width"])
	var encounters: Array = []
	if kind == "boss":
		encounters.append({
			"arena_x": 640,
			"trigger_x": 380,
			"waves": [[{"type": boss_key, "x": 200.0}]],
		})
	else:
		var arenas: Array = def["arenas"]
		var enc_defs: Array = def["encounters"]
		for e in enc_defs.size():
			var arena_x: int = int(arenas[e])
			var waves: Array = []
			for wave_spec in enc_defs[e]:
				waves.append(_make_wave(wave_spec))
			encounters.append({
				"arena_x": arena_x,
				"trigger_x": arena_x - 260,
				"waves": waves,
			})
	return {
		"id": "c%d_s%d" % [ch, idx],
		"name": stage_name,
		"kind": kind,
		"width": width,
		"arena_width": 640,
		"encounters": encounters,
	}

static func _make_wave(wave_spec: Array) -> Array:
	var count: int = wave_spec.size()
	var spawns: Array = []
	for i in count:
		var raw: String = str(wave_spec[i])
		var is_elite: bool = raw.begins_with("*")
		var type_key: String = raw.substr(1) if is_elite else raw
		var x: float = 0.0
		if count > 1:
			x = snappedf(lerpf(-200.0, 200.0, float(i) / float(count - 1)), 0.1)
		var spawn: Dictionary = {"type": type_key, "x": x}
		if is_elite:
			spawn["elite"] = true
		spawns.append(spawn)
	return spawns

# ---------------------------------------------------------------------------
# Static helpers (contract section 2.8)
# ---------------------------------------------------------------------------
static func chapter(ch: int) -> Dictionary:
	return CHAPTERS[clampi(ch, 0, 4)]

static func stage(ch: int, idx: int) -> Dictionary:
	return chapter(ch)["stages"][clampi(idx, 0, 4)]

static func is_boss_type(key: String) -> bool:
	if not ENEMIES.has(key):
		return false
	return ENEMIES[key]["boss"] == true

static func boss_hp_mult(ch: int, difficulty: int) -> float:
	var c: int = clampi(ch, 0, 4)
	var hp_mult: float = 1.0 + 0.16 * c + 0.10 * c * c / 4.0
	if difficulty == 1:
		hp_mult *= 1.65
	return hp_mult

static func enemy_stats(type_key: String, chapter: int, difficulty: int, elite: bool = false) -> Dictionary:
	var base: Dictionary = ENEMIES.get(type_key, ENEMIES["ashigaru"])
	var ch: int = clampi(chapter, 0, 4)
	var shura: bool = difficulty == 1
	var is_boss: bool = base["boss"] == true
	var elite_eff: bool = elite and not is_boss

	var hp_mult: float
	if is_boss:
		hp_mult = boss_hp_mult(ch, difficulty)
	else:
		hp_mult = (1.0 + 0.16 * ch + 0.10 * ch * ch / 4.0) * (1.65 if shura else 1.0)
	var dmg_mult: float = 1.0 + 0.08 * ch
	var speed_mult: float = 1.0 + 0.03 * ch

	var hp: float = float(roundi(float(base["hp"]) * hp_mult * (1.8 if elite_eff else 1.0)))
	var damage: float = float(roundi(float(base["damage"]) * dmg_mult * (1.35 if shura else 1.0) * (1.25 if elite_eff else 1.0)))
	var speed: float = snappedf(float(base["speed"]) * speed_mult * (1.06 if shura else 1.0), 0.1)
	var poise: float = float(roundi(float(base["poise"]) * (1.5 if elite_eff else 1.0)))
	var souls: int = roundi(float(base["souls"]) * (1.6 if shura else 1.0) * (2.0 if elite_eff else 1.0))

	return {
		"id": base["id"],
		"name": base["name"],
		"boss": is_boss,
		"hp": hp,
		"damage": damage,
		"speed": speed,
		"poise": poise,
		"souls": souls,
	}

static func stage_soul_base(ch: int, stage_idx: int, kind: String) -> int:
	var base: int = 60 + 25 * ch + 15 * stage_idx
	if kind == "elite":
		base += 80
	elif kind == "boss":
		base += 140
	return base

static func font() -> Font:
	if _cached_font != null:
		return _cached_font
	if ResourceLoader.exists(FONT_PATH):
		var res: Resource = load(FONT_PATH)
		if res is Font:
			_cached_font = res
			return _cached_font
	if FileAccess.file_exists(FONT_PATH):
		var ff := FontFile.new()
		if ff.load_dynamic_font(FONT_PATH) == OK:
			_cached_font = ff
			return _cached_font
	_cached_font = ThemeDB.fallback_font
	if _cached_font == null:
		_cached_font = SystemFont.new()
	return _cached_font
