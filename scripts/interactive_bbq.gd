class_name InteractiveBBQ
extends Interactable
## Churrasqueira interativa da Galego's Farm:
## - Alterna ligada/desligada sincronizada no multiplayer
## - Brasa emissiva + OmniLight3D sem sombra + CPUParticles3D leves (100% compatíveis com WebGL2).

var is_lit: bool = false

var _coal_mesh: MeshInstance3D = null
var _coal_mat: StandardMaterial3D = null
var _fire_light: OmniLight3D = null
var _smoke_particles: CPUParticles3D = null
var _ember_particles: CPUParticles3D = null
var _flicker_time: float = 0.0


func _ready() -> void:
	super._ready()
	if interact_id.is_empty():
		interact_id = "bbq_galegos_farm"
	max_distance = 3.4
	add_to_group("interactive_bbq")
	_build_visuals()
	set_lit(false)


func get_action_text(_player: Node) -> String:
	return "Desligar churrasqueira" if is_lit else "Ligar churrasqueira"


func set_lit(lit: bool) -> void:
	is_lit = lit
	if _coal_mat != null:
		_coal_mat.emission_enabled = lit
		_coal_mat.albedo_color = Color(0.12, 0.05, 0.03, 1.0) if lit else Color(0.09, 0.09, 0.10, 1.0)
		_coal_mat.emission_energy_multiplier = 1.25 if lit else 0.0
	if _fire_light != null:
		_fire_light.visible = lit
	if _smoke_particles != null:
		_smoke_particles.emitting = lit
	if _ember_particles != null:
		_ember_particles.emitting = lit


func interact(_player: Node, net: NetworkManager) -> void:
	if net != null:
		net.request_toggle_bbq(interact_id)
	else:
		set_lit(not is_lit)


func _process(delta: float) -> void:
	if not is_lit:
		return
	_flicker_time += delta * 7.5
	var pulse := 0.5 + 0.5 * sin(_flicker_time) * cos(_flicker_time * 0.63)
	if _fire_light != null:
		_fire_light.light_energy = 1.35 + pulse * 0.60
	if _coal_mat != null:
		_coal_mat.emission_energy_multiplier = 1.05 + pulse * 0.45


func _make_soft_circle_texture(inner_col: Color, outer_col: Color) -> GradientTexture2D:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	grad.colors = PackedColorArray([inner_col, Color(inner_col.r, inner_col.g, inner_col.b, inner_col.a * 0.45), outer_col])
	var tex := GradientTexture2D.new()
	tex.width = 32
	tex.height = 32
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.gradient = grad
	return tex


func _build_visuals() -> void:
	# Leito de carvão/brasa dentro da churrasqueira
	_coal_mesh = MeshInstance3D.new()
	_coal_mesh.name = "CharcoalBed"
	var bm := BoxMesh.new()
	bm.size = Vector3(1.12, 0.09, 0.72)
	_coal_mesh.mesh = bm
	_coal_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_coal_mat = StandardMaterial3D.new()
	_coal_mat.albedo_color = Color(0.09, 0.09, 0.10, 1.0)
	_coal_mat.roughness = 0.94
	_coal_mat.emission = Color(0.95, 0.22, 0.02, 1.0)
	_coal_mat.emission_enabled = false
	_coal_mesh.material_override = _coal_mat
	add_child(_coal_mesh)

	# Luz pontual leve (sem sombra para manter alto FPS em WebGL2/mobile)
	_fire_light = OmniLight3D.new()
	_fire_light.name = "BBQFireLight"
	_fire_light.position = Vector3(0.0, 0.42, 0.12)
	_fire_light.light_color = Color(1.0, 0.46, 0.12, 1.0)
	_fire_light.light_energy = 1.65
	_fire_light.omni_range = 6.5
	_fire_light.omni_attenuation = 1.4
	_fire_light.shadow_enabled = false
	_fire_light.visible = false
	add_child(_fire_light)

	# Partículas de fumaça leve com textura radial suave (CPUParticles3D — 100% WebGL2)
	_smoke_particles = CPUParticles3D.new()
	_smoke_particles.name = "SmokeParticles"
	_smoke_particles.position = Vector3(0.0, 0.28, 0.0)
	_smoke_particles.amount = 10
	_smoke_particles.lifetime = 2.4
	_smoke_particles.emitting = false
	_smoke_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_smoke_particles.emission_box_extents = Vector3(0.32, 0.05, 0.20)
	_smoke_particles.direction = Vector3(0.0, 1.0, 0.0)
	_smoke_particles.spread = 14.0
	_smoke_particles.gravity = Vector3(0.0, 0.42, 0.0)
	_smoke_particles.initial_velocity_min = 0.55
	_smoke_particles.initial_velocity_max = 1.05
	_smoke_particles.scale_amount_min = 0.45
	_smoke_particles.scale_amount_max = 0.95
	var smoke_quad := QuadMesh.new()
	smoke_quad.size = Vector2(0.55, 0.55)
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	smoke_mat.albedo_texture = _make_soft_circle_texture(Color(0.75, 0.75, 0.78, 0.32), Color(0.75, 0.75, 0.78, 0.0))
	smoke_quad.material = smoke_mat
	_smoke_particles.mesh = smoke_quad
	add_child(_smoke_particles)

	# Partículas de faísca/brasa suaves
	_ember_particles = CPUParticles3D.new()
	_ember_particles.name = "EmberParticles"
	_ember_particles.position = Vector3(0.0, 0.08, 0.0)
	_ember_particles.amount = 12
	_ember_particles.lifetime = 0.85
	_ember_particles.emitting = false
	_ember_particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_ember_particles.emission_box_extents = Vector3(0.42, 0.04, 0.25)
	_ember_particles.direction = Vector3(0.0, 1.0, 0.0)
	_ember_particles.spread = 28.0
	_ember_particles.gravity = Vector3(0.0, 0.75, 0.0)
	_ember_particles.initial_velocity_min = 0.45
	_ember_particles.initial_velocity_max = 1.05
	var ember_quad := QuadMesh.new()
	ember_quad.size = Vector2(0.08, 0.08)
	var ember_mat := StandardMaterial3D.new()
	ember_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ember_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ember_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	ember_mat.albedo_texture = _make_soft_circle_texture(Color(1.0, 0.65, 0.16, 1.0), Color(1.0, 0.35, 0.05, 0.0))
	ember_quad.material = ember_mat
	_ember_particles.mesh = ember_quad
	add_child(_ember_particles)
