extends WorldEnvironment
## Carrega automaticamente o primeiro HDRI (.exr/.hdr) encontrado em res://assets/sky/
## caso exista; caso contrário mantém o céu procedural de fim de tarde como fallback.

const SKY_DIR := "res://assets/sky/"


func _ready() -> void:
	if environment == null or environment.sky == null:
		return
	var hdri_path := _find_first_hdri(SKY_DIR)
	if hdri_path.is_empty():
		return
	var tex := ResourceLoader.load(hdri_path) as Texture2D
	if tex == null:
		push_warning("Não foi possível carregar HDRI: " + hdri_path)
		return
	var pano := PanoramaSkyMaterial.new()
	pano.panorama = tex
	pano.energy_multiplier = 1.0
	environment.sky.sky_material = pano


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
