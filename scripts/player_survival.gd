class_name PlayerSurvival
extends Node
## Sistema de sobrevivência do jogador local (Solo e Multiplayer):
## - Progressão gradual de Nível por tempo vivo (30s, +45s, +60s, +75s...), sem cronômetro na HUD
## - Fôlego de 15s quando submerso (rio/piscina) com morte instantânea por "Afogamento"
## - HP (0..100) sem regeneração passiva, com cura gradual no ponto de recuperação da Galego's Farm
## - Dano por queda alta (~6 m+) e interface unificada de dano/hitbox/morte pronta para Etapa 5
## - Ciclo de morte (~3s com aviso da causa) + reset completo + respawn seguro na Galego's Farm.

signal level_changed(new_level: int)
signal hp_changed(hp: float, max_hp: float, is_healing: bool)
signal breath_changed(breath: float, max_breath: float, visible: bool)
signal player_died(cause: String, respawn_delay: float)
signal player_respawned(spawn_pos: Vector3)

const MAX_HP := 100.0
const MAX_BREATH := 15.0
const BREATH_RECOVERY_RATE := 6.0
const HEAL_RATE_PER_SEC := 18.0
const RESPAWN_DELAY_SEC := 3.0

## Layer 8 dedicado para hitboxes por região corporal (bit 7 = 128)
const HITBOX_COLLISION_LAYER := 128

## Percentuais de dano sobre os 100 de vida por região corporal (Etapa 4 / Etapa 5)
const HIT_REGION_DAMAGE := {
	"head": 100.0,
	"chest": 50.0,
	"torso": 25.0,
	"limbs": 10.0,
}

const FALL_MIN_HEIGHT := 6.0
const FALL_MIN_SPEED := 10.5

var level: int = 1
var alive_seconds: float = 0.0
var hp: float = MAX_HP
var breath: float = MAX_BREATH
var is_dead: bool = false
var last_death_cause: String = ""

var _session_active: bool = false
var _is_healing: bool = false
var _respawn_timer: float = 0.0
var _player: Node = null
var _network_manager: NetworkManager = null


static func seconds_for_next_level(current_level: int) -> float:
	# Nv.1->2: 30s, Nv.2->3: +45s, Nv.3->4: +60s, Nv.4->5: +75s (+15s por nível)
	return 30.0 + float(maxi(current_level - 1, 0)) * 15.0


static func compute_level_for_alive_seconds(total_seconds: float) -> int:
	var lv := 1
	var rem := maxf(total_seconds, 0.0)
	while true:
		var need := seconds_for_next_level(lv)
		if rem < need:
			break
		rem -= need
		lv += 1
	return lv


static func get_damage_for_region(region: String) -> float:
	var key := region.strip_edges().to_lower()
	return float(HIT_REGION_DAMAGE.get(key, 10.0))


func _ready() -> void:
	_player = get_parent()
	_network_manager = get_node_or_null("../../NetworkManager") as NetworkManager
	if _network_manager != null:
		_network_manager.room_entered.connect(_on_room_entered)
		_network_manager.returned_to_menu.connect(_on_returned_to_menu)


func _process(delta: float) -> void:
	if not _session_active:
		return

	if is_dead:
		_respawn_timer -= delta
		if _respawn_timer <= 0.0:
			_complete_respawn()
		return

	# 1. Progressão gradual de nível por tempo vivo (interno, sem cronômetro na HUD)
	alive_seconds += delta
	var computed_level := compute_level_for_alive_seconds(alive_seconds)
	if computed_level != level:
		level = computed_level
		level_changed.emit(level)
		if _network_manager != null:
			_network_manager.notify_local_status(level, hp, true)

	# 2. Afogamento (rio e piscina via sensor de água do PlayerController)
	var submerged := false
	if _player != null and _player.has_method("is_head_submerged"):
		submerged = _player.is_head_submerged()

	var prev_breath := breath
	if submerged:
		breath = maxf(0.0, breath - delta)
		if breath <= 0.0:
			breath_changed.emit(0.0, MAX_BREATH, true)
			trigger_death("Afogamento")
			return
	elif breath < MAX_BREATH:
		breath = minf(MAX_BREATH, breath + BREATH_RECOVERY_RATE * delta)

	var show_breath := submerged or breath < (MAX_BREATH - 0.01)
	if absf(breath - prev_breath) > 0.0001 or submerged or not show_breath:
		breath_changed.emit(breath, MAX_BREATH, show_breath)

	# 3. Ponto de recuperação de HP dentro da Galego's Farm (sem regeneração passiva fora dele)
	var in_heal := false
	if _player != null and _player.has_method("is_in_heal_zone"):
		in_heal = _player.is_in_heal_zone()

	var healing_now := in_heal and hp < MAX_HP
	if healing_now:
		hp = minf(MAX_HP, hp + HEAL_RATE_PER_SEC * delta)
		_is_healing = true
		hp_changed.emit(hp, MAX_HP, true)
		if hp >= MAX_HP and _network_manager != null:
			_network_manager.notify_local_status(level, hp, true)
	elif _is_healing:
		_is_healing = false
		hp_changed.emit(hp, MAX_HP, false)


func reset_full_status() -> void:
	level = 1
	alive_seconds = 0.0
	hp = MAX_HP
	breath = MAX_BREATH
	is_dead = false
	_is_healing = false
	_respawn_timer = 0.0
	last_death_cause = ""
	level_changed.emit(level)
	hp_changed.emit(hp, MAX_HP, false)
	breath_changed.emit(breath, MAX_BREATH, false)


func apply_fall_impact(fall_height: float, impact_speed: float) -> void:
	if not _session_active or is_dead:
		return
	if fall_height < FALL_MIN_HEIGHT or impact_speed < FALL_MIN_SPEED:
		return
	# ~6m = 15 HP, ~10m = 49 HP, >=16m = 100 HP (letal)
	var dmg := clampf(15.0 + (fall_height - FALL_MIN_HEIGHT) * 8.5, 10.0, MAX_HP)
	apply_damage(dmg, "Queda")


func apply_hit_region(region: String, cause: String = "Acerto") -> void:
	var dmg := get_damage_for_region(region)
	apply_damage(dmg, cause)


func apply_damage(amount: float, cause: String = "Dano") -> void:
	if not _session_active or is_dead:
		return
	if amount <= 0.0:
		return
	hp = maxf(0.0, hp - amount)
	_is_healing = false
	hp_changed.emit(hp, MAX_HP, false)
	if hp <= 0.0:
		trigger_death(cause)
	elif _network_manager != null:
		_network_manager.notify_local_status(level, hp, true)


func trigger_death(cause: String = "Morte") -> void:
	if not _session_active or is_dead:
		return
	is_dead = true
	_is_healing = false
	last_death_cause = cause.strip_edges() if not cause.strip_edges().is_empty() else "Morte"
	hp = 0.0
	_respawn_timer = RESPAWN_DELAY_SEC

	if _player != null and _player.has_method("set_controls_enabled"):
		_player.set_controls_enabled(false)

	hp_changed.emit(0.0, MAX_HP, false)
	breath_changed.emit(breath, MAX_BREATH, false)
	player_died.emit(last_death_cause, RESPAWN_DELAY_SEC)

	if _network_manager != null:
		_network_manager.notify_local_death(last_death_cause)


func _complete_respawn() -> void:
	if not _session_active:
		return
	var spawn_pos := Vector3(-53.0, 16.95, -151.8)
	if _network_manager != null:
		spawn_pos = _network_manager.pick_safe_farm_respawn_position()

	reset_full_status()

	if _player != null:
		if _player.has_method("teleport_and_reset_physics"):
			_player.teleport_and_reset_physics(spawn_pos)
		else:
			_player.global_position = spawn_pos
		if _player.has_method("set_controls_enabled"):
			_player.set_controls_enabled(true)

	player_respawned.emit(spawn_pos)
	if _network_manager != null:
		_network_manager.notify_local_respawn(spawn_pos)


func _on_room_entered(_room_code: String, _is_host: bool, _transport: String) -> void:
	_session_active = true
	reset_full_status()
	if _network_manager != null:
		_network_manager.notify_local_status(level, hp, true)


func _on_returned_to_menu(_notice: String) -> void:
	_session_active = false
	reset_full_status()
