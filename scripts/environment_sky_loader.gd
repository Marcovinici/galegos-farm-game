class_name EnvironmentSkyLoader
extends WorldEnvironment
## Carrega o HDRI diurno (kloofendal_48d_partly_cloudy_puresky_2k.hdr) e gerencia
## o modo de qualidade global em tempo real ("low" / "normal") calibrado para
## GL Compatibility (WebGL2) em desktop e celulares de 4 GB de RAM.

signal quality_mode_changed(mode: String)

const SKY_DIR := "res://assets/sky/"
const PREFERRED_HDRI := "res://assets/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr"

const QUALITY_LOW := "low"
const QUALITY_NORMAL := "normal"

const SCALE_3D_LOW := 0.65
const SCALE_3D_NORMAL := 1.0
const CAMERA_FAR_LOW := 160.0
const CAMERA_FAR_NORMAL := 360.0

@export var sun_light_path: NodePath = NodePath("../DirectionalLight3D")
@export var camera_path: NodePath = NodePath("../Player/Head/Camera3D")
@export var menu_camera_path: NodePath = NodePath("../MenuCamera")

static var _quality_mode: String = ""
static var _active_instance: EnvironmentSkyLoader = null


static func is_mobile_profile() -> bool:
	return (
		OS.has_feature("mobile")
		or OS.has_feature("android")
		or OS.has_feature("ios")
		or OS.has_feature("web_android")
		or OS.has_feature("web_ios")
		or DisplayServer.is_touchscreen_available()
	)


static func is_web_mobile_profile() -> bool:
	return OS.has_feature("web") and is_mobile_profile()


static func get_quality_mode() -> String:
	if _quality_mode.is_empty():
		# Apenas Web Mobile inicia em Baixa (limite de RAM do navegador);
		# Desktop nativo, Web Desktop e Android nativo (.apk) iniciam em Normal.
		_quality_mode = QUALITY_LOW if is_web_mobile_profile() else QUALITY_NORMAL
	return _quality_mode


static func is_low_quality() -> bool:
	return get_quality_mode() == QUALITY_LOW


static func get_quality_label(mode: String = "") -> String:
	var m := get_quality_mode() if mode.is_empty() else mode
	return "Baixa" if m == QUALITY_LOW else "Normal"


static func get_active() -> EnvironmentSkyLoader:
	if _active_instance != null and is_instance_valid(_active_instance):
		return _active_instance
	return null


static func set_quality_mode(mode: String) -> void:
	var normalized := QUALITY_LOW if mode == QUALITY_LOW else QUALITY_NORMAL
	_quality_mode = normalized
	var inst := get_active()
	if inst != null:
		inst.apply_quality_mode(normalized)


static func toggle_quality_mode() -> String:
	var next_mode := QUALITY_NORMAL if is_low_quality() else QUALITY_LOW
	set_quality_mode(next_mode)
	return next_mode


func _ready() -> void:
	_active_instance = self
	if OS.has_feature("android"):
		# Trava orientação em paisagem (ambos os lados) e ativa tela cheia no Android nativo
		DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE)
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	# Inicialização automática: "low" apenas na Web Mobile; "normal" no Desktop e Android nativo
	var initial_mode := get_quality_mode()
	_load_hdri_sky()
	_apply_daylight_environment()
	apply_quality_mode(initial_mode)


func _exit_tree() -> void:
	if _active_instance == self:
		_active_instance = null


func apply_quality_mode(mode: String) -> void:
	var normalized := QUALITY_LOW if mode == QUALITY_LOW else QUALITY_NORMAL
	_quality_mode = normalized
	var low := (normalized == QUALITY_LOW)
	var mobile := is_mobile_profile()

	# 1. Resolução interna 3D (mantém CanvasLayer / HUD / textos em 100% de nitidez)
	var vp := get_viewport()
	if vp != null:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = SCALE_3D_LOW if low else SCALE_3D_NORMAL

	# 2. Luz direcional do sol e sombras
	var sun := get_node_or_null(sun_light_path) as DirectionalLight3D
	if sun != null:
		sun.light_color = Color(1.0, 0.97, 0.91, 1.0)
		sun.light_energy = 1.55
		sun.shadow_opacity = 0.85
		if low:
			sun.shadow_enabled = false
		else:
			sun.shadow_enabled = true
			if mobile:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
				sun.directional_shadow_max_distance = 48.0
				sun.directional_shadow_fade_start = 0.78
				sun.shadow_bias = 0.08
				sun.shadow_normal_bias = 1.6
				sun.shadow_blur = 0.8
			else:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
				sun.directional_shadow_split_1 = 0.22
				sun.directional_shadow_blend_splits = true
				sun.directional_shadow_max_distance = 90.0
				sun.directional_shadow_fade_start = 0.82
				sun.shadow_bias = 0.06
				sun.shadow_normal_bias = 1.5
				sun.shadow_blur = 1.2

	# 3. Ambiente e neblina suave ajustados ao alcance de visão
	if environment != null:
		if low:
			environment.ambient_light_energy = 0.72
			environment.fog_enabled = true
			environment.fog_density = 0.0024
			environment.fog_sun_scatter = 0.0
		else:
			environment.ambient_light_energy = 0.65
			environment.fog_enabled = true
			environment.fog_density = 0.0011
			environment.fog_sun_scatter = 0.14

	# 4. Alcance das câmeras 3D (jogador e menu)
	var target_far := CAMERA_FAR_LOW if low else CAMERA_FAR_NORMAL
	var cam := get_node_or_null(camera_path) as Camera3D
	if cam != null:
		cam.far = target_far
	var menu_cam := get_node_or_null(menu_camera_path) as Camera3D
	if menu_cam != null:
		menu_cam.far = target_far

	# 5. Notifica todos os sistemas adaptativos da cena (terreno, props, UI, avatares remotos)
	if is_inside_tree():
		get_tree().call_group("quality_responsive", "apply_quality_mode", normalized)
	quality_mode_changed.emit(normalized)
	print("Galego's Farm: qualidade = %s (3D scale=%.2f, sun_shadow=%s, far=%.0fm)" % [
		get_quality_label(normalized),
		SCALE_3D_LOW if low else SCALE_3D_NORMAL,
		str(not low),
		target_far,
	])


func _load_hdri_sky() -> void:
	if environment == null or environment.sky == null:
		return
	var hdri_path := PREFERRED_HDRI if ResourceLoader.exists(PREFERRED_HDRI) else _find_first_hdri(SKY_DIR)
	if hdri_path.is_empty():
		return
	var tex := ResourceLoader.load(hdri_path) as Texture2D
	if tex == null:
		push_warning("Não foi possível carregar HDRI: " + hdri_path)
		return
	var pano := PanoramaSkyMaterial.new()
	pano.panorama = tex
	pano.energy_multiplier = 1.05
	environment.sky.sky_material = pano


func _apply_daylight_environment() -> void:
	if environment == null:
		return
	environment.background_mode = Environment.BG_SKY
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_color = Color(0.78, 0.87, 0.98, 1.0)
	environment.ambient_light_sky_contribution = 0.85
	environment.ambient_light_energy = 0.65
	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.tonemap_exposure = 1.0
	environment.tonemap_white = 6.0
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.73, 0.83, 0.94, 1.0)
	environment.fog_light_energy = 1.0
	environment.fog_sun_scatter = 0.14


func _find_first_hdri(dir_path: String) -> String:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return ""
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir():
			var ext := file_name.get_extension().to_lower()
			if ext in ["exr", "hdr"]:
				dir.list_dir_end()
				return dir_path.path_join(file_name)
		file_name = dir.get_next()
	dir.list_dir_end()
	return ""
