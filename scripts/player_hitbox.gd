class_name PlayerHitbox
extends Area3D
## Área de colisão de uma região corporal do jogador (em layer separado: Layer 8 / bit 128).
## Não interage com física de movimento (Layer 1) nem com a câmera local; preparada para raycasts/tiros na Etapa 5.

@export var hit_region: String = "torso"
@export var damage_percent: float = 0.25
@export var owner_peer_id: int = 0

var owner_player: Node = null


func _ready() -> void:
	collision_layer = PlayerSurvival.HITBOX_COLLISION_LAYER
	collision_mask = 0
	monitoring = false
	monitorable = true
	add_to_group("player_hitbox")
	set_meta("hit_region", hit_region)
	set_meta("damage_percent", damage_percent)
	set_meta("owner_peer_id", owner_peer_id)


func get_damage_amount() -> float:
	return PlayerSurvival.MAX_HP * damage_percent


func set_owner_peer_id(pid: int) -> void:
	owner_peer_id = pid
	set_meta("owner_peer_id", pid)
