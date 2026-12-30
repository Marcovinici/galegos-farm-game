class_name InteractiveBench
extends Interactable
## Banco interativo (alpendre, piscina, churrasqueira e capela) com suporte a sentar/levantar
## sincronizado no multiplayer (evitando dois jogadores no mesmo assento).

var seat_local_offset: Vector3 = Vector3(0.0, 0.08, 0.14)
var stand_local_offset: Vector3 = Vector3(0.0, 0.12, 0.92)
var seat_forward_local: Vector3 = Vector3(0.0, 0.0, 1.0)
var occupant_peer_id: int = 0


func _ready() -> void:
	super._ready()
	action_label = "Sentar"
	max_distance = 3.2
	add_to_group("interactive_bench")


func is_occupied_by_other(local_peer_id: int) -> bool:
	return occupant_peer_id > 0 and occupant_peer_id != local_peer_id


func can_interact(player: Node) -> bool:
	if player == null:
		return false
	if player.has_method("is_seated") and player.is_seated():
		return false
	var my_id := 1
	var net := get_tree().root.get_node_or_null("Main/NetworkManager") as NetworkManager
	if net != null:
		my_id = net.get_local_peer_id()
	return not is_occupied_by_other(my_id)


func get_action_text(_player: Node) -> String:
	return "Sentar"


func get_seat_world_position() -> Vector3:
	return to_global(seat_local_offset)


func get_stand_world_position() -> Vector3:
	return to_global(stand_local_offset)


func get_seat_facing_yaw() -> float:
	var world_fwd := (global_transform.basis * seat_forward_local).normalized()
	world_fwd.y = 0.0
	if world_fwd.length_squared() < 0.001:
		return 0.0
	world_fwd = world_fwd.normalized()
	return atan2(-world_fwd.x, -world_fwd.z)


func set_occupant(peer_id: int) -> void:
	occupant_peer_id = peer_id


func interact(player: Node, net: NetworkManager) -> void:
	if player == null:
		return
	if net != null:
		net.request_sit_bench(interact_id)
	elif player.has_method("enter_bench_seat"):
		player.enter_bench_seat(self)
