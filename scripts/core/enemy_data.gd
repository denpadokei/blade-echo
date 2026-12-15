class_name EnemyData
extends Resource
## Data-driven enemy / boss definition (V2 contract §2, §4).
## Static identity and base behaviour parameters live in res://resources/enemies/<key>.tres.
## Scaled runtime stats still come from GameData.enemy_stats(...).

@export var id: String = ""
@export var display_name: String = ""
@export var sprite: String = ""
@export var boss: bool = false
@export var chapter: int = 0
@export var title: String = ""
@export var description: String = ""
@export var hp: float = 0.0
@export var damage: float = 0.0
@export var speed: float = 0.0
@export var poise: float = 0.0
@export var souls: int = 0
## Per-archetype tuning defaults (body size, posture multipliers, break_duration, ...).
## `base_params` values are live: Enemy.setup reads `max_posture_mult` and
## Boss.setup reads `hit_posture_mult` / `break_duration` (falling back to script
## defaults when a key is absent). Top-level hp/damage/speed/poise/souls mirror
## GameData.ENEMIES for editor reference and resource<->data consistency tests;
## scaled runtime stats still come from `GameData.enemy_stats(...)`.
@export var base_params: Dictionary = {}


## Returns the resource path for an enemy key.
static func path_for(key: String) -> String:
	return "res://resources/enemies/%s.tres" % key


## Loads the EnemyData resource for an enemy key, or null when missing/invalid.
static func load_for(key: String) -> EnemyData:
	if key == "":
		return null
	var path := path_for(key)
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	if res is EnemyData:
		return res as EnemyData
	return null
