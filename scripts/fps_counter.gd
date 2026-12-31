extends Label
## Exibe o contador de FPS, posição/estado do jogador e dicas de controle durante a partida.
## No mobile mantém uma linha enxuta para não poluir a tela.

@export var target_path: NodePath


func _process(_delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	if target_path.is_empty():
		text = "FPS: %d" % fps
		return
	var target := get_node_or_null(target_path) as Node3D
	if target == null:
		text = "FPS: %d" % fps
		return
	if target.has_method("is_controls_enabled") and not target.is_controls_enabled():
		text = "FPS: %d" % fps
		return

	if EnvironmentSkyLoader.is_mobile_profile():
		text = "FPS: %d" % fps
		return

	var pos_text := " | Pos: (%.0f, %.1f, %.0f)" % [target.position.x, target.position.y, target.position.z]
	var state_text := ""
	if target.has_method("is_in_vehicle") and target.is_in_vehicle():
		var v = target.get_active_vehicle()
		if v is KayakVehicle:
			state_text = " [Caiaque]"
		else:
			state_text = " [Garupa]" if target.get_active_vehicle_role() == "passenger" else " [Bicicleta]"
	elif target.has_method("is_seated") and target.is_seated():
		state_text = " [Sentado]"
	elif target.has_method("is_swimming") and target.is_swimming():
		state_text = " [Nadando]"
	text = "FPS: %d%s%s\nWASD: mover | E: interagir | Clique: atirar | G: soltar | TAB: placar | ESC: cursor" % [fps, pos_text, state_text]
