class_name EnvironmentSkyLoader
extends WorldEnvironment
## Carrega o HDRI diurno (kloofendal_48d_partly_cloudy_puresky_2k.hdr) e aplica
## iluminação diurna coerente + perfil adaptativo de qualidade (Desktop vs. Mobile)
## calibrado para GL Compatibility (WebGL2).

const SKY_DIR := "res://assets/sky/"
const PREFERRED_HDRI := "res://assets/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr"

@export var sun_light_path: NodePath = NodePath("../DirectionalLight3D")
@export var camera_path: NodePath = NodePath("../Player/Head/Camera3D")


static func is_mobile_profile() -> bool:
	return (
		OS.has_feature("mobile")
		or OS.has_feature("web_android")
		or OS.has_feature("web_ios")
		or DisplayServer.is_touchscreen_available()
	)


func _ready() -> void:
	_load_hdri_sky()
	_apply_daylight_environment()
	_apply_adaptive_quality()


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


func _apply_adaptive_quality() -> void:
	var mobile := is_mobile_profile()
	var sun := get_node_or_null(sun_light_path) as DirectionalLight3D
	if sun != null:
		# Sol diurno ensolarado alinhado ao HDRI kloofendal_48d_partly_cloudy_puresky_2k
		sun.light_color = Color(1.0, 0.97, 0.91, 1.0)
		sun.light_energy = 1.55
		sun.shadow_enabled = true
		sun.shadow_opacity = 0.85
		if mobile:
			sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			sun.directional_shadow_max_distance = 45.0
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

	if environment != null:
		environment.fog_density = 0.0018 if mobile else 0.0011

	var cam := get_node_or_null(camera_path) as Camera3D
	if cam != null:
		cam.far = 230.0 if mobile else 360.0

	print("Galego's Farm: perfil visual ativo = %s" % ("mobile" if mobile else "desktop"))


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
