class_name WorldInteractions
extends RefCounted
## Registra e instancia os pontos interativos da Subetapa 5A nas construções do mapa:
## - Bancos sentáveis (alpendre, piscina, mesa da churrasqueira e capela)
## - Churrasqueira da Galego's Farm (ligar/desligar com brasa, luz e partículas leves)
## - Ponto de pegar a espingarda dentro da casa próxima à capela (CasaProxima1).

static var _benches: Dictionary = {} # interact_id -> InteractiveBench
static var _bbqs: Dictionary = {}    # interact_id -> InteractiveBBQ


static func clear_registry() -> void:
	_benches.clear()
	_bbqs.clear()


static func get_bench(bench_id: String) -> InteractiveBench:
	var b = _benches.get(bench_id)
	if b != null and is_instance_valid(b):
		return b as InteractiveBench
	return null


static func get_bbq(bbq_id: String) -> InteractiveBBQ:
	var q = _bbqs.get(bbq_id)
	if q != null and is_instance_valid(q):
		return q as InteractiveBBQ
	return null


static func get_all_bbqs() -> Dictionary:
	return _bbqs


static func get_all_benches() -> Dictionary:
	return _benches


static func setup_for_buildings(buildings_root: Node3D) -> void:
	if buildings_root == null:
		return
	clear_registry()

	var container := buildings_root.get_node_or_null("Interactables") as Node3D
	if container != null:
		container.queue_free()
	container = Node3D.new()
	container.name = "Interactables"
	buildings_root.add_child(container)

	# 1. Galego's Farm: bancos do alpendre, piscina, mesa da churrasqueira e churrasqueira
	var farm := buildings_root.get_node_or_null("GalegosFarm") as Node3D
	if farm != null:
		var farm_props := farm.get_node_or_null("Props") as Node3D
		if farm_props != null:
			for bench_name in ["PorchBench1", "PorchBench2", "PoolBench1", "PoolBench2"]:
				var bnode := farm_props.get_node_or_null(bench_name) as Node3D
				if bnode != null:
					_add_wooden_bench_seat(container, bnode, "bench_farm_" + bench_name.to_lower())

			var picnic := farm_props.get_node_or_null("BBQPicnicTable") as Node3D
			if picnic != null:
				_add_picnic_table_seats(container, picnic, "bench_farm_bbq")

		var bbq_area := farm.get_node_or_null("BBQArea") as Node3D
		if bbq_area != null:
			_add_bbq_interactable(container, bbq_area)

		# Pontos de pegar veículos (Subetapa 5B): bicicleta fora da sede e caiaque atrás da sede
		_add_vehicle_pickup(container, farm, "BikePickupFarm", "pickup_bike_farm", "bike", Vector3(13.5, 0.0, 12.0), -35.0)
		_add_vehicle_pickup(container, farm, "KayakPickupFarm", "pickup_kayak_farm", "kayak", Vector3(0.0, 0.0, -12.0), 90.0)

	# 2. Capela: todos os 10 bancos
	var capela := buildings_root.get_node_or_null("Capela") as Node3D
	if capela != null:
		var capela_props := capela.get_node_or_null("Props") as Node3D
		if capela_props != null:
			for child in capela_props.get_children():
				if child is Node3D and child.name.begins_with("Bench"):
					_add_wooden_bench_seat(container, child as Node3D, "bench_capela_" + child.name.to_lower())

	# 3. Casa próxima à capela (CasaProxima1): ponto de pegar a espingarda + banco da varanda
	var casa_capela := buildings_root.get_node_or_null("CasaProxima1") as Node3D
	if casa_capela != null:
		var c1_props := casa_capela.get_node_or_null("Props") as Node3D
		if c1_props != null:
			var pbench := c1_props.get_node_or_null("PorchBench") as Node3D
			if pbench != null:
				_add_wooden_bench_seat(container, pbench, "bench_casa1_porch")
		_add_shotgun_pickup(container, casa_capela)

	# 4. CasaProxima2: banco da varanda
	var casa2 := buildings_root.get_node_or_null("CasaProxima2") as Node3D
	if casa2 != null:
		var c2_bench := casa2.get_node_or_null("Props/PorchBench") as Node3D
		if c2_bench != null:
			_add_wooden_bench_seat(container, c2_bench, "bench_casa2_porch")

	print("[WorldInteractions] Registrados %d bancos, %d churrasqueira(s), espingarda e pontos de bicicleta/caiaque." % [
		_benches.size(), _bbqs.size()
	])


static func _add_wooden_bench_seat(container: Node3D, bench_node: Node3D, bench_id: String) -> void:
	var seat := InteractiveBench.new()
	seat.name = bench_id
	seat.interact_id = bench_id
	# Orthonormaliza o basis para ignorar escala do prop (ex.: bancos 1.45x da capela)
	var gx := bench_node.global_transform
	var ortho := Transform3D(gx.basis.orthonormalized(), gx.origin)
	seat.seat_local_offset = Vector3(0.0, 0.0, 0.12)
	seat.stand_local_offset = Vector3(0.0, 0.08, 0.96)
	seat.seat_forward_local = Vector3(0.0, 0.0, 1.0)

	var col := CollisionShape3D.new()
	col.name = "Col"
	var bx := BoxShape3D.new()
	bx.size = Vector3(1.5, 1.0, 0.85)
	col.shape = bx
	col.position = Vector3(0.0, 0.5, 0.05)
	seat.add_child(col)

	container.add_child(seat)
	seat.global_transform = ortho
	_benches[bench_id] = seat


static func _add_picnic_table_seats(container: Node3D, picnic_node: Node3D, prefix: String) -> void:
	# wooden_picnic_table tem bancos laterais em X = -0.82 e X = +0.82
	var gx := picnic_node.global_transform
	var ortho := Transform3D(gx.basis.orthonormalized(), gx.origin)
	var sides := [
		{"id": prefix + "_l", "offset": Vector3(-0.84, 0.0, 0.0), "stand": Vector3(-1.55, 0.08, 0.0), "fwd": Vector3(1.0, 0.0, 0.0)},
		{"id": prefix + "_r", "offset": Vector3(0.84, 0.0, 0.0), "stand": Vector3(1.55, 0.08, 0.0), "fwd": Vector3(-1.0, 0.0, 0.0)},
	]
	for s in sides:
		var seat := InteractiveBench.new()
		seat.name = str(s["id"])
		seat.interact_id = str(s["id"])
		seat.seat_local_offset = Vector3.ZERO
		seat.stand_local_offset = (s["stand"] as Vector3) - (s["offset"] as Vector3)
		seat.seat_forward_local = s["fwd"]

		var col := CollisionShape3D.new()
		col.name = "Col"
		var bx := BoxShape3D.new()
		bx.size = Vector3(0.65, 0.85, 2.2)
		col.shape = bx
		col.position = Vector3(0.0, 0.45, 0.0)
		seat.add_child(col)

		container.add_child(seat)
		seat.global_transform = Transform3D(ortho.basis, ortho * (s["offset"] as Vector3))
		_benches[seat.interact_id] = seat


static func _add_bbq_interactable(container: Node3D, bbq_area: Node3D) -> void:
	var bbq := InteractiveBBQ.new()
	bbq.name = "BBQGalegosFarm"
	bbq.interact_id = "bbq_galegos_farm"

	var col := CollisionShape3D.new()
	col.name = "Col"
	var bx := BoxShape3D.new()
	bx.size = Vector3(1.9, 1.5, 1.5)
	col.shape = bx
	col.position = Vector3(0.0, 0.35, 0.15)
	bbq.add_child(col)

	container.add_child(bbq)
	# BBQBase fica em local (-2.6, 0.6, -3.2) com topo em y=1.15 dentro de BBQArea
	var hearth_pos := bbq_area.to_global(Vector3(-2.6, 1.18, -3.2))
	bbq.global_transform = Transform3D(bbq_area.global_transform.basis.orthonormalized(), hearth_pos)
	_bbqs[bbq.interact_id] = bbq


static func _add_shotgun_pickup(container: Node3D, casa_capela: Node3D) -> void:
	var pickup := ShotgunPickup.new()
	pickup.name = "ShotgunPickupCapela"
	pickup.interact_id = "pickup_shotgun_capela"

	var col := CollisionShape3D.new()
	col.name = "Col"
	var bx := BoxShape3D.new()
	bx.size = Vector3(1.4, 0.8, 0.9)
	col.shape = bx
	col.position = Vector3(0.0, 0.25, 0.0)
	pickup.add_child(col)

	container.add_child(pickup)
	# Sobre a mesa de jantar (DiningTable em local (-2.0, 0.05, 0.6), tampo ~0.76m) dentro da CasaProxima1
	var table_top := casa_capela.to_global(Vector3(-2.0, 0.82, 0.6))
	pickup.global_transform = Transform3D(casa_capela.global_transform.basis.orthonormalized(), table_top)


static func _add_vehicle_pickup(
	container: Node3D,
	farm: Node3D,
	node_name: String,
	pickup_id: String,
	vtype: String,
	local_pos: Vector3,
	yaw_deg: float
) -> void:
	var pickup := VehiclePickup.new()
	pickup.name = node_name
	pickup.interact_id = pickup_id
	pickup.vehicle_type = vtype

	var col := CollisionShape3D.new()
	col.name = "Col"
	var bx := BoxShape3D.new()
	bx.size = Vector3(1.4, 1.35, 2.2) if vtype == "bike" else Vector3(1.4, 1.0, 3.2)
	col.shape = bx
	col.position = Vector3(0.0, 0.65, 0.0)
	pickup.add_child(col)

	container.add_child(pickup)
	var world_pos := farm.to_global(local_pos)
	var basis := farm.global_transform.basis.orthonormalized() * Basis(Vector3.UP, deg_to_rad(yaw_deg))
	pickup.global_transform = Transform3D(basis, world_pos)
