extends Label
## Exibe o contador de FPS, posição/estado do jogador e dicas de controle (Desktop e Touch).

@export var target_path: NodePath


func _process(_delta: float) -> void:
	var fps := Engine.get_frames_per_second()
	var pos_text := ""
	var state_text := ""
	if not target_path.is_empty():
		var target := get_node_or_null(target_path) as Node3D
		if target:
			pos_text = " | Pos: (%.0f, %.1f, %.0f)" % [target.position.x, target.position.y, target.position.z]
			if target.has_method("is_swimming") and target.is_swimming():
				state_text = " [Nadando]"
	text = "FPS: %d%s%s\nWASD: mover | Espaço: pular/subir | C/Ctrl: mergulhar | Shift: correr | Mouse: olhar | ESC: cursor | T: touch" % [fps, pos_text, state_text]
