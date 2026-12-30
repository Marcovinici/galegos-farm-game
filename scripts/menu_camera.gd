extends Camera3D
## Câmera panorâmica suave exibida atrás do menu inicial, enquadrando a Galego's Farm.

@export var look_target: Vector3 = Vector3(-55.0, 18.8, -152.0)
@export var orbit_center: Vector3 = Vector3(-55.0, 23.2, -148.0)
@export var orbit_radius: float = 29.0
@export var base_angle_rad: float = 0.48
@export var sway_amplitude_rad: float = 0.22
@export var sway_speed: float = 0.14

var _t: float = 0.0


func _ready() -> void:
	_update_pose()


func _process(delta: float) -> void:
	if not current:
		return
	_t += delta
	_update_pose()


func _update_pose() -> void:
	var angle := base_angle_rad + sin(_t * sway_speed) * sway_amplitude_rad
	var pos := Vector3(
		orbit_center.x + sin(angle) * orbit_radius,
		orbit_center.y + sin(_t * sway_speed * 0.7) * 0.8,
		orbit_center.z + cos(angle) * orbit_radius
	)
	global_position = pos
	look_at(look_target, Vector3.UP)
