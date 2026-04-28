extends Node2D

# --- Tunables ---
@export var player_path: NodePath
@export var counter_label_path: NodePath
@export var spawn_per_second: float = 400.0
@export var spawn_radius_min: float = 600.0
@export var spawn_radius_max: float = 900.0
@export var despawn_radius: float = 2500.0
@export var max_mobs: int = 10000
@export var mob_speed: float = 90.0
@export var mob_radius: float = 14.0      # visual / separation radius
@export var mob_visual_size: float = 32.0 # rendered sprite edge length in px
@export var separation_strength: float = 0.5
@export var max_push_per_frame: float = 6.0

# --- State ---
var positions := PackedVector2Array()
var player: Node2D
var counter_label: Label
var mmi: MultiMeshInstance2D
var multimesh: MultiMesh
var spawn_accum: float = 0.0

# Spatial hash: cell size = 2 * mob_radius -> at most a handful of neighbours per cell
var _cell_size: float = 28.0
var _inv_cell: float = 1.0 / 28.0
var _grid: Dictionary = {}

func _ready() -> void:
	randomize()
	player = get_node(player_path)
	counter_label = get_node_or_null(counter_label_path)
	mmi = $MultiMeshInstance2D
	multimesh = mmi.multimesh
	multimesh.transform_format = MultiMesh.TRANSFORM_2D
	multimesh.use_colors = false
	multimesh.use_custom_data = false
	multimesh.instance_count = 0
	_cell_size = max(8.0, mob_radius * 2.0)
	_inv_cell = 1.0 / _cell_size

func _process(delta: float) -> void:
	_spawn(delta)
	_cull()
	_update_mobs(delta)
	_render()
	if counter_label:
		counter_label.text = "Mobs: %d   FPS: %d" % [positions.size(), Engine.get_frames_per_second()]

func _spawn(delta: float) -> void:
	spawn_accum += spawn_per_second * delta
	var to_spawn := int(spawn_accum)
	spawn_accum -= float(to_spawn)
	if positions.size() >= max_mobs:
		return
	var ppos := player.position
	for i in to_spawn:
		if positions.size() >= max_mobs:
			break
		var ang := randf() * TAU
		var r := randf_range(spawn_radius_min, spawn_radius_max)
		positions.append(ppos + Vector2(cos(ang), sin(ang)) * r)

func _cull() -> void:
	# Remove mobs that wandered way outside the play area (cheap safety net)
	var ppos := player.position
	var max_sq := despawn_radius * despawn_radius
	var n := positions.size()
	if n == 0:
		return
	var write := 0
	for i in n:
		var p := positions[i]
		if (p - ppos).length_squared() <= max_sq:
			positions[write] = p
			write += 1
	if write != n:
		positions.resize(write)

func _update_mobs(delta: float) -> void:
	var n := positions.size()
	if n == 0:
		return
	var ppos := player.position

	# 1) Build spatial hash
	_grid.clear()
	for i in n:
		var p := positions[i]
		var key := Vector2i(int(floor(p.x * _inv_cell)), int(floor(p.y * _inv_cell)))
		var bucket: Array = _grid.get(key, [])
		if bucket.is_empty():
			_grid[key] = bucket
		bucket.append(i)

	# 2) Move toward player + soft separation against neighbours
	var step := mob_speed * delta
	var min_d := mob_radius * 2.0
	var min_d_sq := min_d * min_d
	var max_push_sq := max_push_per_frame * max_push_per_frame

	for i in n:
		var p := positions[i]

		# follow
		var to_p := ppos - p
		var dist := to_p.length()
		if dist > 0.001:
			p += to_p / dist * step

		# separation against 3x3 neighbour cells
		var cx := int(floor(p.x * _inv_cell))
		var cy := int(floor(p.y * _inv_cell))
		var push := Vector2.ZERO
		for ox in range(-1, 2):
			for oy in range(-1, 2):
				var bucket: Array = _grid.get(Vector2i(cx + ox, cy + oy), [])
				for j in bucket:
					if j == i:
						continue
					var diff := p - positions[j]
					var ds := diff.length_squared()
					if ds < min_d_sq and ds > 0.0001:
						var dd := sqrt(ds)
						push += diff * ((min_d - dd) / dd)
		push *= separation_strength
		if push.length_squared() > max_push_sq:
			push = push.normalized() * max_push_per_frame
		p += push

		positions[i] = p

func _render() -> void:
	var n := positions.size()
	if multimesh.instance_count != n:
		multimesh.instance_count = n
	# QuadMesh has size 1x1 -> scale = visual edge length
	var s := mob_visual_size
	var scl := Vector2(s, s)
	for i in n:
		multimesh.set_instance_transform_2d(i, Transform2D(0.0, scl, 0.0, positions[i]))
