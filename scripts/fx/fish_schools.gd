extends Node3D
# Schools of small reef fish round where the vehicle starts (levels/baselevel.gd adds this to custom levels): Reynolds'
# boids, each fish steering by what its nearest neighbours do (keeping apart, swimming the way they swim, keeping
# with them), a few schools of a few species, each its own MultiMesh (one draw), drawn with scripts/fx/fish.gdshader on
# 3d-modeller's models of them (imports/fish/*.glb, loaded by scripts/fx/fish_mesh.gd). Visual only: no physics bodies,
# no forces on anything, and nothing the Ping360 (physics rays) can see.
#
# Each fish swims at its own cruising speed, its turns and its changes of speed limited (a fish turns hard and darts
# off only when alarmed), banks into its turns, and its tail beats faster the faster it goes. Each species keeps to its
# own band of height over the reef or the sand (and well under the surface), and to its home range: the damselfish
# hover over the coral heads, the anthias over the reef, the fusiliers roam the water over the sand where the vehicle
# works. A fish looks ahead along its way and turns up and away from rock it would run into.
# The vehicle frightens them: a fish turns away from it within a few body lengths (further, the faster it comes),
# darts off at its burst speed when it comes close or fast, and the alarm spreads through the school from neighbour to
# neighbour; fleeing sideways out of its way, the school splits round it and closes again behind it as the alarm dies
# away. The water the thrusters throw (BlueROV2Heavy's thrust_out) sweeps the fish in it along and scatters them.
#
# Nothing is ever drawn inside the vehicle, the rock, the corals or the seabed, above the surface, or in the tether:
# besides the steering, every step ends by moving each fish out of them; a fish that cannot be pushed straight out
# (squeezed in a gap) darts to the nearest clear water round where it was, and only if there is none within a dart does
# it fade where it was last drawn (dithered, over FADE_OUT), to fade in again (FADE_IN) where it is clear. No fish
# ever pops out or in.
#   - The terrain: a height map of the highest solid in every 0.25 m column, made once at the start from the level's
#     static collision shapes' own triangles (each one's highest point over each cell it covers, so it is never under
#     the real surface) and the boxes round the corals (visual only, no collision), then the highest within two cells
#     round each cell. A fish stays over it by its own half length, a margin, and as far as it can swim before the
#     next step. So fish never go under an overhang either.
#   - The vehicle: a box round all its meshes (frame, thrusters, claws), kept clear by the fish's half length, a margin,
#     and as far as the fish and the vehicle (its speed found from how it moves, as the harness moves it by hand) can
#     go before the next step. If the vehicle goes further than that before it (it was moved, or sped up), the school
#     steps at once.
#   - Moving props (the level's rigid bodies, the boat): their boxes, the same way. The tether: its particles' polyline,
#     inflated for the drawn tube's curve.
#   - The surface: 0.25 m under it, plus the fish's half length.
# Between steps the shader carries each fish on along its heading for the time since (never more than h, which every
# clearance above allows for), so the schools step only `rate` times a second, a school each frame or so, and the
# schools beyond what one can see (past the camera's far plane) sleep, stepping only now and then.
#
# Neighbours: each fish keeps its K nearest (topological neighbours, as real fish and birds go by), updated by trying a
# random school-mate and a neighbour's neighbour every step: no search over the whole school, and a split school's
# halves still pull together through the neighbours they had.
#
# Fish: from `fish=` (user argument) or the page's ?fish=: 0 none (and the level's own fish as they were), N about N
# fish in all, in the high quality's mix of species; else by quality (low 56, medium 150, high 290). With fish on, the
# level's own fish (the reef's frozen MultiMeshes `fish_*`) are hidden.

const FishMesh = preload("res://scripts/fx/fish_mesh.gd")
const FISH_SHADER = preload("res://scripts/fx/fish.gdshader")
const UnderwaterLook = preload("res://scripts/fx/underwater_look.gd")
const WaterVisibility = preload("res://scripts/fx/water_visibility.gd")

# m, the height map's cells, how far round it reaches from where the vehicle starts, and the cells round each cell
# whose heights it takes the highest of
const CELL = 0.25
const REACH = 24.0
const DILATE = 2
# m between a fish's body and anything solid, the vehicle, the tether; and under the surface
const MARGIN = 0.04
const ROV_MARGIN = 0.08
const SURFACE_CLEAR = 0.25
# m round the tether's tube (its chords and its curve, sampled), for what lies between the samples
const TETHER_SLACK = 0.03
# m/s, the most a step allows for the vehicle, the tether or a prop to go before the next: what goes faster makes the
# school step again as soon as it has gone further than that
const MAX_ALLOWED_SPEED = 2.5
# m/s, the most the boat and what goes with it (its anchor chain) move
const DRIFT = 0.5
# the tail's swing (scripts/fx/fish.gdshader's swing), over the length
const SWING = 0.09
# s, a fish that has no clear place within a dart fades out where it was last drawn, and in again where it is clear
const FADE_OUT = 0.2
const FADE_IN = 0.4
# m round a school's fish its MultiMesh is never culled within, beyond what they can swim to before the next step
const CULL_PAD = 1.0
# neighbours each fish keeps
const K = 6
# the level's faces made into the height map each frame at the start, and the steps (of 0.1 s) the schools take
# before they are shown, as many each frame
const BAKE_FACES_PER_FRAME = 4000
const PREWARM_S = 20.0
const PREWARM_STEPS_PER_FRAME = 25
# steps a second, by quality
const RATES = [10.0, 10.0, 12.0]

# length (m, as the models are made), its spread; cruise and burst speed (m/s);
# turn rate cruising and alarmed (rad/s); acceleration cruising and darting (m/s^2); band of height over the bottom
# (m); home range (m); m within which the vehicle frightens them (moving slowly), and startles them; the boids'
# weights and distances (w_centre: the pull of the whole school's middle on a calm fish further from it than the
# school's packed radius, which keeps a school whole where its fish see only their nearest neighbours); the belly's
# silver and how much each fish's colour varies (scripts/fx/fish.gdshader; the colours and markings are the models')
const SPECIES = {
	"chromis": {
		"length": 0.08, "spread": 0.15,
		"cruise": 0.16, "burst": 0.9, "turn": 2.6, "turn_alarm": 9.0, "accel": 0.6, "dart": 7.0,
		"band": Vector2(0.35, 1.6), "home": 2.5, "fear": 0.8, "startle": 0.4,
		"separation": 0.1, "w_sep": 1.6, "w_align": 0.5, "w_cohesion": 0.9, "w_home": 0.6, "w_centre": 0.25,
		"silver": 0.25, "variation": 0.12,
	},
	"anthias": {
		"length": 0.1, "spread": 0.2,
		"cruise": 0.2, "burst": 1.0, "turn": 2.4, "turn_alarm": 8.0, "accel": 0.6, "dart": 6.0,
		"band": Vector2(0.5, 2.4), "home": 4.0, "fear": 1.2, "startle": 0.5,
		"separation": 0.16, "w_sep": 1.4, "w_align": 0.35, "w_cohesion": 0.55, "w_home": 0.5, "w_centre": 0.2,
		"silver": 0.25, "variation": 0.18,
	},
	"fusilier": {
		"length": 0.2, "spread": 0.12,
		"cruise": 0.42, "burst": 1.5, "turn": 1.6, "turn_alarm": 6.0, "accel": 0.8, "dart": 6.0,
		"band": Vector2(1.6, 4.5), "home": 5.0, "fear": 2.0, "startle": 0.8,
		"separation": 0.3, "w_sep": 1.5, "w_align": 1.2, "w_cohesion": 1.0, "w_home": 0.5, "w_centre": 0.6,
		"silver": 0.6, "variation": 0.1,
	},
	"sergeant": {
		"length": 0.15, "spread": 0.15,
		"cruise": 0.24, "burst": 1.1, "turn": 2.2, "turn_alarm": 7.5, "accel": 0.6, "dart": 6.0,
		"band": Vector2(0.6, 2.6), "home": 5.0, "fear": 1.4, "startle": 0.6,
		"separation": 0.22, "w_sep": 1.4, "w_align": 0.4, "w_cohesion": 0.5, "w_home": 0.5, "w_centre": 0.3,
		"silver": 0.4, "variation": 0.12,
	},
}
# species and fish per school, by quality; reef species go to the coral heads, the fusiliers over the work area
const SCHOOLS = [
	[["chromis", 32], ["fusilier", 24]],
	[["chromis", 50], ["anthias", 40], ["fusilier", 60]],
	[["chromis", 80], ["anthias", 70], ["fusilier", 100], ["sergeant", 40]],
]
const MIDWATER = ["fusilier"]


class School:
	var name: String
	var sp: Dictionary
	var n: int
	var pos := PackedVector3Array()
	var head := PackedVector3Array()
	var speed := PackedFloat32Array()
	var size := PackedFloat32Array()
	var cruise := PackedFloat32Array()
	var phase := PackedFloat32Array()
	var alarm := PackedFloat32Array()
	var bank := PackedFloat32Array()
	var turn := PackedFloat32Array()
	var own := PackedFloat32Array()
	var nbr := PackedInt32Array()
	var hidden := PackedByteArray()
	# how much of each fish is drawn (1 all, 0 none: fading), and whether its instance is held where it was last drawn
	# (not where it is) while it fades out
	var fade := PackedFloat32Array()
	var held := PackedByteArray()
	# the MultiMesh's transforms (12 floats an instance), and what the shader reads from `data_tex` for each, in two rows:
	# the first x the speed in body lengths a second, y the tail beat's phase, z the fish's own variation, w the turn
	# rate; the second x the fade
	var buffer := PackedFloat32Array()
	var data := PackedFloat32Array()
	var data_tex: ImageTexture
	var home := Vector3.ZERO
	var node: MultiMeshInstance3D
	var material: ShaderMaterial
	var elapsed := 0.0
	var bounds := AABB()
	var r_max := 0.0
	# the radius round a fish's middle that holds all of it, swinging its tail, over its length
	var half := 0.6
	var asleep := false
	# the vehicle and the tether as they were at the last step, and how far they may go before the next
	var rov_at := Transform3D()
	var rov_budget := INF
	var tether_at := PackedVector3Array()
	var tether_idx := PackedInt32Array()
	var tether_budget := INF
	var props_at: Array = []
	var props_budget := INF
	# the school's fish and how far they may go, for what was not near it at the last step
	var guard := AABB()
	var steps := 0
	# the per-frame log's: each fish where it was drawn last frame, and how much
	var trace_at := PackedVector3Array()
	var trace_fade := PackedFloat32Array()


var vehicle: Node3D
var rig: Node3D
var camera: Camera3D
var tether: Node
var quality: int
var rate := 15.0
var h_max := 0.1
var schools: Array[School] = []
var level_fish: Array[Node3D] = []
var rng := RandomNumberGenerator.new()
var seed_value := 376
var ready_to_swim := false
var wanted := -1
# where the vehicle was at the start (wherever it is when the schools start again, they live round here)
var spawn_at := Vector3.ZERO

# the height map: the corner of its first cell (x, z), cells across x and z, the highest solid in each cell (raw), and
# the highest round each (dilated)
var grid_origin := Vector2.ZERO
var grid_w := 0
var grid_d := 0
var heights := PackedFloat32Array()
var heights_dil := PackedFloat32Array()
var _bake_faces: Array = []
var _bake_index := 0
var _bake_face := 0
var _prewarm_left := 0

# the vehicle: its box (in its own frame) and its motion, found from frame to frame
var rov_box := AABB()
var rov_radius := 1.0
var rov_xf := Transform3D()
var rov_prev := Transform3D()
var rov_speed := 0.0
var rov_velocity := Vector3.ZERO
var rov_spin := 0.0
var rov_ready := false
var thrusters: Array = []
# props, what moves: [body, shape owner, shape]; [prop, its box] for those moving this frame; the tether's box
var props: Array = []
var moving_props: Array = []
var _shape_boxes := {}
var tether_radius := 0.004
var tether_box := AABB()

# counts, for the test and the log: fish-steps not drawn at all, fading (in or out), darted clear, and cut (no clear
# place anywhere, nor where it was drawn: gone at once, the one case a fish is not faded)
var hidden_steps := 0
var faded_steps := 0
var dart_steps := 0
var cut_steps := 0
var forced_steps := 0
var total_steps := 0
# µs spent swimming, over how many frames (the harness's frame time lines)
var cpu_usec := 0
var cpu_frames := 0
var _lcg := 376
# the per-frame log (user argument `fishlog`, or the page's ?fishlog=1; the visuals harness's fish video turns it on):
# a `FISHLOG` line a frame for each school, its time since the harness's last mark(), for lining it up with a recording
var trace := false
var trace_mark := "start"
var trace_t0 := 0


static func requested_count() -> int:
	var v = ""
	if OS.has_feature("web"):
		v = str(JavaScriptBridge.eval("new URLSearchParams(location.search).get('fish') ?? ''"))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("fish="):
			v = a.substr(5)
	return int(v) if v.is_valid_int() else -1


func _ready():
	name = "FishSchools"
	process_priority = 50
	quality = UnderwaterLook.get_quality()
	rate = RATES[quality]
	h_max = 1.6 / rate
	wanted = requested_count()
	trace = "fishlog" in OS.get_cmdline_user_args() or OS.has_feature("web") and str(JavaScriptBridge.eval(
			"new URLSearchParams(location.search).get('fishlog') ?? ''")) == "1"
	rng.seed = seed_value
	_setup.call_deferred()


func _setup():
	vehicle = get_tree().get_first_node_in_group("vehicles")
	if vehicle == null:
		queue_free()
		return
	camera = vehicle.get_node_or_null("Camera3D")
	# the vehicle's scene: the body, its gripper's claws, its tether
	rig = vehicle.get_parent() if vehicle.get_parent() is Node3D else vehicle
	for n in rig.get_children():
		if n.get_script() and n.get_script().resource_path.ends_with("spool_tether.gd"):
			tether = n
			tether_radius = (n.draw_diameter if n.draw_diameter > 0 else n.diameter) * 0.5
	var start = vehicle.global_position
	spawn_at = start
	grid_w = int(REACH * 2.0 / CELL)
	grid_d = grid_w
	grid_origin = Vector2(start.x - REACH, start.z - REACH)
	heights.resize(grid_w * grid_d)
	heights.fill(-1000.0)
	_bake_faces = _collect_solids()
	_hide_level_fish()
	set_process(true)


# the triangles of every static body's shapes (world), and the boxes round the corals and the like (the level's
# MultiMeshes of things that stand on the bottom: not its fish, kelp or grass, which fish swim through or over);
# what moves (rigid bodies, the floating boat, and anything that goes with it like its anchor chain) is kept as props,
# a box round each of their shapes, not the vehicle's
func _collect_solids() -> Array:
	var faces: Array = []
	var level_root = get_parent()
	var boats = get_tree().get_nodes_in_group("boats")
	for body in level_root.find_children("*", "CollisionObject3D", true, false):
		if body is Area3D or rig.is_ancestor_of(body) or body == rig:
			continue
		var moves = not body is StaticBody3D or body is AnimatableBody3D
		for boat in boats:
			if boat == body or boat.is_ancestor_of(body):
				moves = true
		for owner_id in body.get_shape_owners():
			if body.is_shape_owner_disabled(owner_id):
				continue
			for k in body.shape_owner_get_shape_count(owner_id):
				var shape: Shape3D = body.shape_owner_get_shape(owner_id, k)
				if moves:
					props.append([body, owner_id, shape])
				elif shape is ConcavePolygonShape3D:
					faces.append([body.global_transform * body.shape_owner_get_transform(owner_id), shape.get_faces()])
				else:
					faces.append([body.global_transform * body.shape_owner_get_transform(owner_id), _box_faces(_shape_box(shape))])
	# the level's own (not the boat's anchor chain, drawn as a MultiMesh, which its collider stands for)
	var level = level_root
	for child in level_root.get_children():
		if child.scene_file_path and child.scene_file_path == Globals.active_level:
			level = child
	for mm in level.find_children("*", "MultiMeshInstance3D", true, false):
		var n = String(mm.name)
		if rig.is_ancestor_of(mm) or mm.get_parent() == self:
			continue
		if mm.multimesh == null or mm.multimesh.mesh == null or not mm.is_visible_in_tree():
			continue
		if n.begins_with("fish") or n.begins_with("kelp") or n.begins_with("grass"):
			continue
		var box = mm.multimesh.mesh.get_aabb()
		var corners = _box_faces(box)
		var buf = mm.multimesh.buffer
		var stride = 12 + (4 if mm.multimesh.use_colors else 0) + (4 if mm.multimesh.use_custom_data else 0)
		if mm.multimesh.transform_format != MultiMesh.TRANSFORM_3D or buf.size() < stride * mm.multimesh.instance_count:
			continue
		for i in mm.multimesh.instance_count:
			var o = i * stride
			var t = Transform3D(Basis(Vector3(buf[o], buf[o + 4], buf[o + 8]), Vector3(buf[o + 1], buf[o + 5], buf[o + 9]),
					Vector3(buf[o + 2], buf[o + 6], buf[o + 10])), Vector3(buf[o + 3], buf[o + 7], buf[o + 11]))
			faces.append([mm.global_transform * t, corners])
	return faces


# a box as triangles (two over each face would do; its corners as degenerate triangles are enough for the highest point
# over each cell, as a box's top is flat or its highest corner)
static func _box_faces(box: AABB) -> PackedVector3Array:
	var f = PackedVector3Array()
	var p = box.position
	var e = box.end
	var top = [Vector3(p.x, e.y, p.z), Vector3(e.x, e.y, p.z), Vector3(e.x, e.y, e.z), Vector3(p.x, e.y, e.z)]
	var bottom = [Vector3(p.x, p.y, p.z), Vector3(e.x, p.y, p.z), Vector3(e.x, p.y, e.z), Vector3(p.x, p.y, e.z)]
	f.append_array([top[0], top[1], top[2], top[0], top[2], top[3]])
	f.append_array([bottom[0], bottom[1], bottom[2], bottom[0], bottom[2], bottom[3]])
	for k in 4:
		var a = top[k]
		var b = top[(k + 1) % 4]
		var c = bottom[(k + 1) % 4]
		var d = bottom[k]
		f.append_array([a, b, c, a, c, d])
	return f


func _hide_level_fish():
	for mm in get_parent().find_children("fish*", "MultiMeshInstance3D", true, false):
		mm.visible = false
		level_fish.append(mm)


# a share of the faces into the height map: the highest point of each triangle over each cell it may cover (the
# triangle's plane at the cell's highest corner, never above the triangle's highest point)
func _bake_some() -> bool:
	var budget = BAKE_FACES_PER_FRAME
	var inv = 1.0 / CELL
	while _bake_index < _bake_faces.size() and budget > 0:
		var item = _bake_faces[_bake_index]
		var xf: Transform3D = item[0]
		var f: PackedVector3Array = item[1]
		var count = f.size() / 3
		while _bake_face < count and budget > 0:
			var a = xf * f[_bake_face * 3]
			var b = xf * f[_bake_face * 3 + 1]
			var c = xf * f[_bake_face * 3 + 2]
			_bake_face += 1
			budget -= 1
			var x0 = int(floor((min(a.x, b.x, c.x) - grid_origin.x) * inv))
			var x1 = int(floor((max(a.x, b.x, c.x) - grid_origin.x) * inv))
			var z0 = int(floor((min(a.z, b.z, c.z) - grid_origin.y) * inv))
			var z1 = int(floor((max(a.z, b.z, c.z) - grid_origin.y) * inv))
			if x1 < 0 or z1 < 0 or x0 >= grid_w or z0 >= grid_d:
				continue
			x0 = max(x0, 0); z0 = max(z0, 0); x1 = min(x1, grid_w - 1); z1 = min(z1, grid_d - 1)
			var top = max(a.y, b.y, c.y)
			var n = (b - a).cross(c - a)
			var sx = 0.0
			var sz = 0.0
			var flat = abs(n.y) > 1e-6 * n.length() and abs(n.y) > 0.05 * n.length()
			if flat:
				sx = -n.x / n.y
				sz = -n.z / n.y
			for z in range(z0, z1 + 1):
				var cz = grid_origin.y + (z + (1 if sz > 0.0 else 0)) * CELL
				for x in range(x0, x1 + 1):
					var hgt = top
					if flat:
						var cx = grid_origin.x + (x + (1 if sx > 0.0 else 0)) * CELL
						hgt = min(top, a.y + sx * (cx - a.x) + sz * (cz - a.z))
					var i = z * grid_w + x
					if hgt > heights[i]:
						heights[i] = hgt
		if _bake_face >= count:
			_bake_index += 1
			_bake_face = 0
	return _bake_index >= _bake_faces.size()


func _dilate():
	# the highest within DILATE cells, along x then along z
	var tmp = PackedFloat32Array()
	tmp.resize(heights.size())
	for z in grid_d:
		for x in grid_w:
			var m = -1000.0
			for k in range(max(x - DILATE, 0), min(x + DILATE, grid_w - 1) + 1):
				m = max(m, heights[z * grid_w + k])
			tmp[z * grid_w + x] = m
	heights_dil.resize(heights.size())
	for z in grid_d:
		for x in grid_w:
			var m = -1000.0
			for k in range(max(z - DILATE, 0), min(z + DILATE, grid_d - 1) + 1):
				m = max(m, tmp[k * grid_w + x])
			heights_dil[z * grid_w + x] = m


func ground(p: Vector3) -> float:
	var x = clampi(int(floor((p.x - grid_origin.x) / CELL)), 0, grid_w - 1)
	var z = clampi(int(floor((p.z - grid_origin.y) / CELL)), 0, grid_d - 1)
	return heights[z * grid_w + x]


func floor_at(p: Vector3) -> float:
	var x = clampi(int(floor((p.x - grid_origin.x) / CELL)), 0, grid_w - 1)
	var z = clampi(int(floor((p.z - grid_origin.y) / CELL)), 0, grid_d - 1)
	return heights_dil[z * grid_w + x]


# the vehicle's box, round every mesh it draws (frame, thrusters, lamps, claws), in its own frame; not its effects (on
# the FX layer), its tether, or what it shows only at times
func _measure_vehicle():
	var inv = vehicle.global_transform.affine_inverse()
	var first = true
	for m in rig.find_children("*", "MeshInstance3D", true, false):
		if not m.is_visible_in_tree() or not m.layers & (1 | UnderwaterLook.VEHICLE_LAYER) or m.mesh == null:
			continue
		if tether and (tether.is_ancestor_of(m) or m.top_level):
			continue
		var box = inv * m.global_transform * m.get_aabb()
		rov_box = box if first else rov_box.merge(box)
		first = false
	if first:
		rov_box = AABB(Vector3(-0.5, -0.25, -0.45), Vector3(1.0, 0.5, 0.9))
	rov_radius = max(rov_box.position.length(), rov_box.end.length())
	for k in range(1, 9):
		var t = vehicle.get_node_or_null("t%d" % k)
		if t:
			thrusters.append(t)
	rov_xf = vehicle.global_transform
	rov_prev = rov_xf
	rov_ready = true
	print("fish: vehicle box %s (radius %.2f m), %d thrusters, %d moving props" % [rov_box, rov_radius, thrusters.size(), props.size()])


func _spawn():
	var mix: Array = SCHOOLS[quality]
	if wanted > 0:
		var total = 0
		mix = SCHOOLS[2].duplicate(true)
		for m in mix:
			total += m[1]
		var left = wanted
		for k in mix.size():
			mix[k][1] = left if k == mix.size() - 1 else max(int(round(float(wanted) * mix[k][1] / total)), 0)
			left -= mix[k][1]
		mix = mix.filter(func(m): return m[1] > 0)
	var homes = _choose_homes(mix)
	for k in mix.size():
		_make_school(mix[k][0], mix[k][1], homes[k], k)
	var total = 0
	for s in schools:
		total += s.n
	print("fish: %d fish in %d schools (%s), %.0f steps/s, quality %d" % [total, schools.size(),
			", ".join(schools.map(func(s): return "%s %d at %s" % [s.name, s.n, s.home.snapped(Vector3.ONE * 0.1)])), rate, quality])


# where each school lives: the reef species over the highest relief near the start (the coral heads), spread apart;
# the midwater species over the sand near the start, where the vehicle goes down and works
func _choose_homes(mix: Array) -> Array:
	var start = spawn_at
	var spots: Array = []
	var step = 4
	for z in range(8, grid_d - 8, step):
		for x in range(8, grid_w - 8, step):
			var c = Vector3(grid_origin.x + (x + 0.5) * CELL, 0, grid_origin.y + (z + 0.5) * CELL)
			var flat = Vector2(c.x - start.x, c.z - start.z).length()
			if flat > 13.0 or flat < 3.0:
				continue
			var hi = -1000.0
			var lo = 1000.0
			for dz in range(-8, 9, 2):
				for dx in range(-8, 9, 2):
					var hh = heights[(z + dz) * grid_w + x + dx]
					if abs(dx) <= 4 and abs(dz) <= 4:
						hi = max(hi, hh)
					lo = min(lo, hh)
			spots.append([hi - lo - flat * 0.03, c, hi])
	spots.sort_custom(func(a, b): return a[0] > b[0])
	var homes: Array = []
	var used: Array = []
	for m in mix:
		if m[0] in MIDWATER:
			homes.append(Vector3(start.x + 2.0, 0, start.z + 1.0))
			continue
		var found = Vector3(start.x - 4.0, 0, start.z - 6.0)
		for s in spots:
			var ok = true
			for u in used:
				if Vector2(s[1].x - u.x, s[1].z - u.z).length() < 4.5:
					ok = false
			if ok:
				found = s[1]
				break
		used.append(found)
		homes.append(found)
	return homes


func _make_school(kind: String, count: int, home: Vector3, index: int):
	var s = School.new()
	s.name = kind
	s.sp = SPECIES[kind]
	s.n = count
	s.home = home
	var sp = s.sp
	for arr in [s.pos, s.head]:
		arr.resize(count)
	for arr in [s.speed, s.size, s.cruise, s.phase, s.alarm, s.bank, s.turn, s.own]:
		arr.resize(count)
	s.nbr.resize(count * K)
	s.hidden.resize(count)
	s.fade.resize(count)
	s.fade.fill(1.0)
	s.held.resize(count)
	s.buffer.resize(count * 12)
	s.data.resize(count * 8)
	var band: Vector2 = sp.band
	var mesh = FishMesh.make(kind)
	var radius = 0.0
	for v in mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		radius = max(radius, v.length())
	s.half = radius + SWING + 0.01
	var dir = Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized()
	for i in count:
		var r = sp.home * 0.5 * pow(rng.randf(), 0.5)
		var a = rng.randf() * TAU
		var p = Vector3(home.x + cos(a) * r, 0, home.z + sin(a) * r)
		p.y = ground(p) + rng.randf_range(band.x, band.y)
		s.pos[i] = p
		s.head[i] = (dir + Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(-0.1, 0.1), rng.randf_range(-0.3, 0.3))).normalized()
		s.size[i] = sp.length * (1.0 + rng.randf_range(-sp.spread, sp.spread))
		s.cruise[i] = sp.cruise * rng.randf_range(0.8, 1.2)
		s.speed[i] = s.cruise[i]
		s.phase[i] = rng.randf() * TAU
		s.own[i] = rng.randf()
		s.r_max = max(s.r_max, s.size[i] * s.half)
	_nearest_neighbours(s)
	var mm = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	s.material = ShaderMaterial.new()
	s.material.shader = FISH_SHADER
	# the per-fish data is a texture the vertex shader fetches by instance, not the MultiMesh's custom data: the web build
	# on ANGLE's Vulkan backend (headless Chrome, Linux) drew the fish as huge black shards, in most runs, with the latter
	s.data_tex = ImageTexture.create_from_image(Image.create(count, 2, false, Image.FORMAT_RGBAF))
	s.material.set_shader_parameter("fish_data", s.data_tex)
	s.material.set_shader_parameter("silver", sp.silver)
	s.material.set_shader_parameter("variation", sp.variation)
	s.node = MultiMeshInstance3D.new()
	s.node.name = "Fish_" + kind
	s.node.multimesh = mm
	s.node.material_override = s.material
	s.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# drawn by BlueSim's cameras, not the sun's depth maps
	s.node.layers = UnderwaterLook.FX_LAYER
	s.node.top_level = true
	# culled by its own box (world: the node stays at the origin), kept round the fish at every step, padded
	s.node.extra_cull_margin = CULL_PAD
	s.node.visible = false
	add_child(s.node)
	# the schools step in turn, not all in the same frame
	s.elapsed = float(index) / 4.0 / rate
	schools.append(s)


func _nearest_neighbours(s: School):
	for i in s.n:
		var best: Array = []
		for j in s.n:
			if j != i:
				best.append([s.pos[i].distance_squared_to(s.pos[j]), j])
		best.sort_custom(func(a, b): return a[0] < b[0])
		for k in K:
			s.nbr[i * K + k] = best[min(k, best.size() - 1)][1] if best.size() else i


# starts the schools again as from the start, the same each time for the same seed (the harness and the test)
func reset(new_seed: int, prewarm_s := PREWARM_S):
	seed_value = new_seed
	rng.seed = new_seed
	_lcg = new_seed
	for s in schools:
		s.node.queue_free()
	schools.clear()
	_spawn()
	for k in int(prewarm_s * 10.0):
		for s in schools:
			_step(s, 0.1)
	for s in schools:
		s.node.visible = true


# moves a school (its kind's first) so that its middle is at `at`, as it is, then puts its fish clear (the harness, to
# have a school where a fixed pose looks)
func gather(kind: String, at: Vector3):
	for s in schools:
		if s.name != kind:
			continue
		var mid = Vector3.ZERO
		for i in s.n:
			mid += s.pos[i] / s.n
		for i in s.n:
			s.pos[i] += at - mid
			s.buffer[i * 12 + 3] += at.x - mid.x
			s.buffer[i * 12 + 7] += at.y - mid.y
			s.buffer[i * 12 + 11] += at.z - mid.z
		s.held.fill(0)
		s.fade.fill(1.0)
		s.bounds = AABB(at, Vector3.ZERO)
		_step(s, 0.02)
		return


func _process(delta):
	# nothing drawn (the visuals harness holding a shot for a web driver's screenshot): nothing moves
	if not RenderingServer.render_loop_enabled:
		return
	if not ready_to_swim:
		_start_up()
		return
	var t0 = Time.get_ticks_usec()
	_swim(delta)
	cpu_usec += Time.get_ticks_usec() - t0
	cpu_frames += 1


func _swim(delta):
	_follow_vehicle(delta)
	var eye = camera.get_viewport().get_camera_3d() if camera and camera.get_viewport() else null
	var far = WaterVisibility.far()
	for s in schools:
		s.elapsed += delta
		var asleep = eye != null and eye.global_position.distance_to(s.bounds.get_center()) > far + s.bounds.size.length() * 0.5 + 2.0
		if asleep:
			# past the camera's far plane: it draws nothing of the school there, so nothing is hidden by hand
			s.asleep = true
			if s.elapsed >= 0.5:
				_step(s, s.elapsed)
			continue
		var due = s.elapsed >= 1.0 / rate or s.asleep
		if not due and _overtaken(s):
			due = true
			forced_steps += 1
		if due:
			_step(s, s.elapsed)
		s.asleep = false
		s.node.visible = true
		s.material.set_shader_parameter("elapsed", min(s.elapsed, h_max))
	if trace:
		for s in schools:
			_trace(s, eye)


# the log's clock starts again at a mark (the harness's `VISUALS mark NAME`)
func mark(name: String):
	trace_mark = name
	trace_t0 = Time.get_ticks_usec()


# a school as the camera sees it this frame: its fish drawn (and of those, fading), not drawn at all, with a zero basis
# in the buffer, inside the view's frustum and behind the camera; whether its culling box is in the view; and, of the
# fish well inside the picture (not within 10% of its edges), those that popped (their fade changed by more than a third
# since the last frame) or jumped (drawn more than 0.25 m from where they were); its heights, box and the eye
func _trace(s: School, eye: Camera3D):
	var hid = 0
	var faded = 0
	var zero = 0
	var frustum = 0
	var behind = 0
	var pops = 0
	var jumps = 0
	var lo = Vector3.INF
	var hi = -Vector3.INF
	var b = s.buffer
	var first = s.trace_at.size() != s.n
	if first:
		s.trace_at.resize(s.n)
		s.trace_fade.resize(s.n)
	var vp = eye.get_viewport().get_visible_rect().size if eye else Vector2.ONE
	for i in s.n:
		var p = s.pos[i]
		lo = lo.min(p)
		hi = hi.max(p)
		var fd = s.fade[i] if s.node.visible else 0.0
		if fd <= 0.0:
			hid += 1
		elif fd < 1.0:
			faded += 1
		var o = i * 12
		if b[o] == 0.0 and b[o + 4] == 0.0 and b[o + 8] == 0.0:
			zero += 1
		var xf = drawn_transform(s, i)
		var c: Vector3 = xf.origin if xf != null else Vector3(b[o + 3], b[o + 7], b[o + 11])
		if eye:
			if eye.is_position_behind(c):
				behind += 1
			elif eye.is_position_in_frustum(c):
				frustum += 1
				var sp = eye.unproject_position(c) / vp
				if not first and sp.x > 0.1 and sp.x < 0.9 and sp.y > 0.1 and sp.y < 0.9:
					if absf(fd - s.trace_fade[i]) > 0.34:
						pops += 1
					if fd > 0.0 and s.trace_fade[i] > 0.0 and c.distance_to(s.trace_at[i]) > 0.25:
						jumps += 1
		s.trace_at[i] = c
		s.trace_fade[i] = fd
	var box_in = -1
	if eye:
		box_in = 1
		var box: AABB = s.node.multimesh.custom_aabb
		for pl in eye.get_frustum():
			# the box's corner furthest inside the plane (outside is along its normal)
			var c = Vector3(box.position.x if pl.normal.x > 0.0 else box.end.x, box.position.y if pl.normal.y > 0.0 else box.end.y,
					box.position.z if pl.normal.z > 0.0 else box.end.z)
			if pl.is_point_over(c):
				box_in = 0
	print("FISHLOG mark=%s rel=%.3f frame=%d school=%s n=%d drawn=%d hidden=%d faded=%d asleep=%d visible=%d frustum=%d behind=%d zero_basis=%d box_in_view=%d pops=%d jumps=%d y=%.2f..%.2f mid=%s aabb=%s eye=%s fov=%.1f" % [
			trace_mark, (Time.get_ticks_usec() - trace_t0) / 1e6, Engine.get_frames_drawn(), s.name, s.n, s.n - hid, hid, faded,
			int(s.asleep), int(s.node.visible), frustum, behind, zero, box_in, pops, jumps, lo.y, hi.y,
			str(((lo + hi) * 0.5).snapped(Vector3.ONE * 0.01)), str((hi - lo).snapped(Vector3.ONE * 0.01)),
			str(eye.global_position.snapped(Vector3.ONE * 0.01)) if eye else "none", eye.fov if eye else 0.0])


func _start_up():
	if vehicle == null:
		return
	if _bake_index < _bake_faces.size() or _bake_faces.is_empty() and heights_dil.is_empty():
		if _bake_some():
			_bake_faces.clear()
			_dilate()
			_measure_vehicle()
			_spawn()
			_prewarm_left = int(PREWARM_S * 10.0)
		return
	if _prewarm_left > 0:
		for k in min(_prewarm_left, PREWARM_STEPS_PER_FRAME):
			for s in schools:
				_step(s, 0.1)
		_prewarm_left -= PREWARM_STEPS_PER_FRAME
		return
	for s in schools:
		s.node.visible = true
		s.elapsed = 0.0
	ready_to_swim = true


# the vehicle's pose and how fast it goes and turns, from frame to frame (the harness moves it by hand, its velocity 0)
func _follow_vehicle(delta):
	rov_prev = rov_xf
	rov_xf = vehicle.global_transform
	var moved = rov_xf.origin.distance_to(rov_prev.origin) / max(delta, 1e-4)
	var body = vehicle as RigidBody3D
	var v = body.linear_velocity if body else Vector3.ZERO
	var spin = (rov_xf.basis.orthonormalized().get_rotation_quaternion().angle_to(rov_prev.basis.orthonormalized().get_rotation_quaternion())) / max(delta, 1e-4)
	if body:
		spin = max(spin, body.angular_velocity.length())
	# a jump (the harness placing it) is not a speed: the schools near it step at once instead (_overtaken)
	rov_speed = max(v.length(), moved if moved < 5.0 else 0.0)
	rov_velocity = v if v.length() >= moved or moved >= 5.0 else (rov_xf.origin - rov_prev.origin) / max(delta, 1e-4)
	rov_spin = spin if spin < 20.0 else 0.0
	tether_box = AABB()
	if tether and "x" in tether:
		var x: PackedVector3Array = _tether_points()
		if x.size():
			tether_box = AABB(x[0], Vector3.ZERO)
			for p in x:
				tether_box = tether_box.expand(p)
			tether_box = tether_box.grow(0.3)
	moving_props.clear()
	for k in props.size():
		var prop = props[k][0]
		# rigid bodies can be pushed or carried fast; the boat and its chain drift slowly, which a step's margin covers
		if is_instance_valid(prop) and prop is RigidBody3D and not prop.sleeping:
			moving_props.append([k, _prop_world_box(k)])


# whether the vehicle, the tether or a prop has gone further since the school's last step than its clearances allow
func _overtaken(s: School) -> bool:
	if s.rov_budget < INF:
		var gone = rov_xf.origin.distance_to(s.rov_at.origin) + rov_radius * rov_xf.basis.orthonormalized().get_rotation_quaternion().angle_to(
				s.rov_at.basis.orthonormalized().get_rotation_quaternion())
		if gone > s.rov_budget:
			return true
	if s.tether_budget < INF and tether:
		var x: PackedVector3Array = _tether_points()
		for k in s.tether_idx.size():
			var i = s.tether_idx[k]
			if i >= x.size() or x[i].distance_to(s.tether_at[k]) > s.tether_budget:
				return true
	if s.props_budget < INF:
		for pa in s.props_at:
			var now = _prop_world_box(pa[0])
			if now.position.distance_to(pa[1].position) + now.end.distance_to(pa[1].end) > s.props_budget:
				return true
	# the tether or a moving prop that was not near the school at its step and now is
	if s.tether_idx.is_empty() and tether_box.size != Vector3.ZERO and tether_box.intersects(s.guard):
		return true
	for mp in moving_props:
		if mp[1].intersects(s.guard):
			var known = false
			for pa in s.props_at:
				if pa[0] == mp[0]:
					known = true
			if not known:
				return true
	return false


# a prop's shape's box, in the world, now
func _prop_world_box(k: int) -> AABB:
	var pr = props[k]
	var body = pr[0]
	if not is_instance_valid(body):
		return AABB()
	return body.global_transform * body.shape_owner_get_transform(pr[1]) * _shape_box(pr[2])


# a shape's box in its own frame (its debug mesh's, for the ones with no simpler form)
func _shape_box(shape: Shape3D) -> AABB:
	if shape is BoxShape3D:
		return AABB(-shape.size * 0.5, shape.size)
	if shape is SphereShape3D:
		return AABB(-Vector3.ONE * shape.radius, Vector3.ONE * shape.radius * 2.0)
	if shape is CapsuleShape3D or shape is CylinderShape3D:
		return AABB(Vector3(-shape.radius, -shape.height * 0.5, -shape.radius), Vector3(shape.radius * 2.0, shape.height, shape.radius * 2.0))
	if not _shape_boxes.has(shape):
		_shape_boxes[shape] = shape.get_debug_mesh().get_aabb()
	return _shape_boxes[shape]


# one step of a school: steering, then moving, then putting every fish clear of everything
func _step(s: School, dt_in: float):
	total_steps += 1
	s.steps += 1
	var dt = min(dt_in, 0.12)
	s.elapsed = 0.0
	var sp = s.sp
	var n = s.n
	var surface = Globals.surface_altitude
	var band: Vector2 = sp.band
	var sep_r: float = sp.separation
	var sep_r2 = sep_r * sep_r
	var w_sep: float = sp.w_sep
	var w_align: float = sp.w_align
	var w_coh: float = sp.w_cohesion
	var w_home: float = sp.w_home
	var home_r: float = sp.home
	var burst: float = sp.burst
	var decay = exp(-dt / 2.5)
	var max_pitch = 0.55
	# what is near the school: the vehicle, the tether's segments, props, the thrusters' wash
	var reach = s.r_max + burst * h_max + 0.5
	var near_box = s.bounds.grow(reach) if s.bounds.size != Vector3.ZERO else AABB(s.home - Vector3.ONE * 20, Vector3.ONE * 40)
	var rov_near = false
	var rov_inv = Transform3D()
	# a vehicle holding still is let near (reef fish get used to a diver hovering), one coming at them is not
	var fear_r: float = sp.fear * (0.45 + 1.6 * clamp(rov_speed, 0.0, 1.0))
	var rov_motion = min(rov_speed + rov_spin * rov_radius, MAX_ALLOWED_SPEED) * h_max
	if rov_ready:
		rov_inv = rov_xf.affine_inverse()
		var c = rov_xf * rov_box.get_center()
		rov_near = near_box.grow(fear_r + rov_radius + rov_motion).has_point(c)
	var rov_he = rov_box.size * 0.5
	var rov_c = rov_box.get_center()
	var rov_dir = rov_velocity.normalized() if rov_velocity.length() > 0.05 else Vector3.ZERO
	var segs: Array = []
	var tether_motion = 0.0
	s.tether_idx = PackedInt32Array()
	s.tether_at = PackedVector3Array()
	s.tether_budget = INF
	if tether and "x" in tether:
		var x: PackedVector3Array = _tether_points()
		var v: PackedVector3Array = tether.v if "v" in tether else PackedVector3Array()
		var grown = near_box.grow(0.5)
		for i in range(x.size() - 1):
			var seg = AABB(x[i], Vector3.ZERO).expand(x[i + 1])
			if seg.grow(0.3).intersects(grown):
				# the chord, and the curve the tube is drawn along where it bends (rope/spool_tether.gd's Hermite)
				segs.append([x[i], x[i + 1]])
				var curve = tether_curve(x, i)
				for k in range(curve.size() - 1):
					segs.append([curve[k], curve[k + 1]])
				for j in [i, i + 1]:
					if not j in s.tether_idx:
						s.tether_idx.append(j)
						s.tether_at.append(x[j])
						if j < v.size():
							tether_motion = max(tether_motion, v[j].length())
		# faster than this (snapping after the vehicle was moved by hand) the school steps again at once (_overtaken)
		tether_motion = (min(tether_motion, MAX_ALLOWED_SPEED) + 0.2) * h_max
		if segs.size():
			s.tether_budget = tether_motion
	var boxes: Array = []
	s.props_at = []
	s.props_budget = INF
	for k in props.size():
		var body = props[k][0]
		if not is_instance_valid(body):
			continue
		var box = _prop_world_box(k)
		if box.intersects(near_box):
			var pv = body.linear_velocity.length() + body.angular_velocity.length() * box.size.length() if body is RigidBody3D else DRIFT
			var motion = (min(pv, MAX_ALLOWED_SPEED) + 0.1) * h_max
			boxes.append([box, motion])
			s.props_at.append([k, box])
			s.props_budget = min(s.props_budget, motion)
	var jets: Array = []
	if rov_near and "thrust_out" in vehicle:
		for t in thrusters:
			var f = vehicle.thrust_out.get(t, 0.0)
			if abs(f) > 2.0:
				var dirj = -t.global_basis.x.normalized() * sign(f)
				var strength = abs(f) / vehicle.THRUST
				jets.append([t.global_position, dirj, 0.4 + 1.4 * strength, strength])
	# the school's arrays as locals (a member looked up on every use costs more than the maths)
	var pos := s.pos
	var head := s.head
	var speed := s.speed
	var size := s.size
	var cruise := s.cruise
	var phase := s.phase
	var alarms := s.alarm
	var banks := s.bank
	var turns := s.turn
	var own := s.own
	var nbr := s.nbr
	var hidden := s.hidden
	var buf := s.buffer
	var dat := s.data
	var hts := heights
	var hts_dil := heights_dil
	var ox = grid_origin.x
	var oz = grid_origin.y
	var inv_cell = 1.0 / CELL
	var gw = grid_w
	var gw1 = grid_w - 1
	var gd1 = grid_d - 1
	var lo_x = ox + DILATE * CELL + 0.5
	var lo_z = oz + DILATE * CELL + 0.5
	var hi_x = ox + grid_w * CELL - DILATE * CELL - 0.5
	var hi_z = oz + grid_d * CELL - DILATE * CELL - 0.5
	var half = s.half
	var home = s.home
	var turn_cruise: float = sp.turn
	var turn_alarm: float = sp.turn_alarm
	var accel: float = sp.accel
	var dart: float = sp.dart
	var startle: float = sp.startle
	var bank_k = min(dt * 6.0, 1.0)
	var top_base = surface - SURFACE_CLEAR
	var ceiling = surface - SURFACE_CLEAR - 0.4
	var cos_pitch = sqrt(1.0 - max_pitch * max_pitch)
	var anything_near = rov_near or segs.size() > 0 or boxes.size() > 0
	var centre = Vector3.ZERO
	for i in n:
		centre += pos[i]
	centre /= n
	var packed = sep_r * sqrt(float(n)) * 0.8
	var w_centre: float = sp.w_centre
	var lo = Vector3.INF
	var hi = -Vector3.INF
	var probe_random = s.steps % 2 == 0
	var fades := s.fade
	var helds := s.held
	var row1 = n * 4
	var fade_out = dt / FADE_OUT
	var fade_in = dt / FADE_IN
	# m, the furthest a fish is drawn moving in a step (darting, swept by the thrusters' wash): put further than that, it
	# fades out where it was drawn and in where it is
	var dart_reach = (burst * 2.0 + 1.5) * dt + 0.02
	for i in n:
		var p = pos[i]
		var p0 = p
		var f = head[i]
		var spd = speed[i]
		var L = size[i]
		var r_f = L * half
		# neighbours
		var sep = Vector3.ZERO
		var ali = Vector3.ZERO
		var coh = Vector3.ZERO
		var alarm_n = 0.0
		var far_k = 0
		var far_d = -1.0
		var base = i * K
		for k in K:
			var j = nbr[base + k]
			var d = pos[j] - p
			var dd = d.length_squared()
			if dd > far_d:
				far_d = dd
				far_k = k
			if dd < sep_r2:
				sep -= d * (sep_r / (dd + 0.0004) - 1.0 / sep_r) * 0.3
			ali += head[j]
			coh += d
			alarm_n = max(alarm_n, alarms[j])
		# try a school-mate in place of the furthest neighbour: a random one and a neighbour's neighbour, by turns
		_lcg = (_lcg * 1103515245 + 12345) & 0x7fffffff
		var jp = _lcg % n if probe_random else nbr[nbr[base + _lcg % K] * K + (_lcg >> 8) % K]
		if jp != i:
			var dd = p.distance_squared_to(pos[jp])
			if dd < far_d:
				var known = false
				for k in K:
					if nbr[base + k] == jp:
						known = true
				if not known:
					nbr[base + far_k] = jp
		var alarm = max(alarms[i] * decay, alarm_n * 0.8 * decay)
		var calm = 1.0 - alarm
		var steer = f * 1.5 + sep * w_sep + ali * (w_align * (0.3 + 0.7 * calm) / K)
		var cohesion = coh / K
		steer += cohesion * (w_coh * calm / max(cohesion.length(), 0.3))
		var to_centre = centre - p
		var off = to_centre.length() - packed
		if off > 0.0:
			steer += to_centre * (w_centre * calm * min(off / packed, 2.0) / (off + packed))
		# home range
		var hx = home.x - p.x
		var hz = home.z - p.z
		var hd = sqrt(hx * hx + hz * hz)
		if hd > home_r:
			var pull = w_home * min((hd - home_r) / home_r, 2.0) / hd
			steer.x += hx * pull
			steer.z += hz * pull
		# height over the bottom, and under the surface
		var g = hts[clampi(int((p.z - oz) * inv_cell), 0, gd1) * gw + clampi(int((p.x - ox) * inv_cell), 0, gw1)]
		var alt = p.y - g
		if alt < band.x:
			steer.y += (band.x - alt) / band.x * 1.5
		elif alt > band.y:
			steer.y -= min((alt - band.y) * 0.6, 1.0)
		if p.y > ceiling:
			steer.y -= (p.y - ceiling) * 2.0
		# looking ahead: rock rising in the way, turn up and away from it
		var ahead = p + f * (0.4 + 1.5 * max(spd, 0.15))
		var ga = hts[clampi(int((ahead.z - oz) * inv_cell), 0, gd1) * gw + clampi(int((ahead.x - ox) * inv_cell), 0, gw1)]
		if ahead.y < ga + band.x:
			var gx = ground(ahead + Vector3(0.5, 0, 0)) - ground(ahead - Vector3(0.5, 0, 0))
			var gz = ground(ahead + Vector3(0, 0, 0.5)) - ground(ahead - Vector3(0, 0, 0.5))
			var rise = (ga + band.x - ahead.y)
			steer.y += rise * 2.0
			steer -= Vector3(gx, 0, gz) * 1.5 * min(rise, 1.0)
		# and the floor it is kept over (the height map's highest round, which stands out round a coral head's sides)
		var fa = hts_dil[clampi(int((ahead.z - oz) * inv_cell), 0, gd1) * gw + clampi(int((ahead.x - ox) * inv_cell), 0, gw1)] + r_f + MARGIN + 0.1
		if ahead.y < fa:
			var rise_d = fa - ahead.y
			steer.y += rise_d * 2.0
			steer -= Vector3(f.x, 0.0, f.z) * min(rise_d, 1.0)
		# the vehicle
		var wash = Vector3.ZERO
		if rov_near:
			var q = rov_inv * p - rov_c
			var dq = q - q.clamp(-rov_he, rov_he)
			var d = dq.length()
			if d < fear_r:
				var away = (rov_xf.basis * (dq if d > 1e-3 else q)).normalized()
				var w = 1.0 - d / fear_r
				var flee = away
				if rov_dir != Vector3.ZERO:
					# out of its way, to the side, rather than ahead of it, and level: fish dodge round a predator in
					# their own layer of water more than up or down
					var side = away - rov_dir * away.dot(rov_dir)
					side.y *= 0.35
					if side.length() > 0.01:
						flee = away * 0.5 + side.normalized() * 1.2
					if away.dot(rov_dir) > 0.0:
						flee -= rov_dir * 0.3
				steer += flee * w * w * 6.0
				var closing = max(rov_velocity.dot(-away), 0.0)
				if d < startle + closing * 0.8:
					alarm = 1.0
				else:
					alarm = max(alarm, w * 0.5)
			for jet in jets:
				var rel = p - jet[0]
				var along = rel.dot(jet[1])
				if along > 0.0 and along < jet[2]:
					var radial = (rel - jet[1] * along).length()
					if radial < 0.08 + 0.3 * along:
						wash += jet[1] * 1.5 * jet[3] * (1.0 - along / jet[2])
						alarm = max(alarm, 0.7)
		# turning and speed, limited
		var want = steer.normalized() if steer.length_squared() > 1e-8 else f
		if abs(want.y) > max_pitch:
			var flat = Vector2(want.x, want.z)
			if flat.length_squared() < 1e-8:
				flat = Vector2(f.x, f.z)
			flat = flat.normalized() * cos_pitch
			want = Vector3(flat.x, sign(want.y) * max_pitch, flat.y)
		var turn_max = (turn_cruise + (turn_alarm - turn_cruise) * alarm) * dt
		var nf = want
		var cos_a = f.dot(want)
		if cos_a < cos(turn_max):
			nf = f.slerp(want, turn_max / acos(clamp(cos_a, -1.0, 1.0)))
			if not nf.is_finite() or nf.length_squared() < 0.25:
				nf = f
			nf = nf.normalized()
		var target = cruise[i] + (burst - cruise[i]) * pow(alarm, 0.7)
		if alarm < 0.05 and cohesion.length_squared() < sep_r2:
			target *= 0.85
		spd = move_toward(spd, target, ((accel + (dart - accel) * alarm) if target > spd else 1.5) * dt)
		# the turn rate (left positive), from the heading's change across
		var hf = Vector2(f.x, f.z).length() * Vector2(nf.x, nf.z).length()
		var yaw_rate = clamp(asin(clamp((f.z * nf.x - f.x * nf.z) / max(hf, 1e-4), -1.0, 1.0)) / dt, -4.0, 4.0)
		f = nf
		p += f * (spd * dt) + wash * dt
		# put it clear of everything: the bottom and the surface here, the rest only if near
		var swim = spd * h_max
		var bottom = hts_dil[clampi(int((p.z - oz) * inv_cell), 0, gd1) * gw + clampi(int((p.x - ox) * inv_cell), 0, gw1)] + r_f + MARGIN + swim
		# a wall in that floor (a coral head's or a rock's side): lifted onto it, the fish would jump up further than it
		# swims in the step; it stays this side of it instead, and turns up and away from it
		var bottom0 = hts_dil[clampi(int((p0.z - oz) * inv_cell), 0, gd1) * gw + clampi(int((p0.x - ox) * inv_cell), 0, gw1)] + r_f + MARGIN + swim
		if bottom > bottom0 and bottom - p.y > spd * dt + 0.02:
			var into = Vector3(p.x - p0.x, 0.0, p.z - p0.z)
			p.x = p0.x
			p.z = p0.z
			bottom = bottom0
			var up_away = (Vector3.UP * 0.8 - into.normalized() * 0.6).normalized() if into.length() > 1e-4 else Vector3.UP
			var cos_u = f.dot(up_away)
			if cos_u < 0.999:
				var nu = f.slerp(up_away, minf(turn_alarm * dt / acos(clamp(cos_u, -1.0, 1.0)), 1.0))
				if nu.is_finite() and nu.length_squared() > 0.25:
					f = nu.normalized()
		var clear = true
		if anything_near or p.y < bottom or p.y > top_base - r_f - swim or p.x < lo_x or p.x > hi_x or p.z < lo_z or p.z > hi_z:
			var ok = _clear(s, i, p, f, spd, r_f, rov_he, rov_c, rov_inv, rov_motion, rov_near, segs, tether_motion, boxes, surface)
			p = ok[0]
			f = ok[1]
			clear = ok[2]
			if not clear:
				# squeezed: the nearest clear water round where it was, or where it was pushed to
				var q = _escape(p0, p, r_f, swim, rov_he, rov_c, rov_inv, rov_motion, rov_near, segs, tether_motion, boxes, surface)
				if q != null:
					var away: Vector3 = q - p0
					p = q
					clear = true
					# and turns that way, as fast as an alarmed fish turns
					var cos_w = f.dot(away.normalized()) if away.length() > 1e-3 else 1.0
					if cos_w < 0.999:
						var nw = f.slerp(away.normalized(), minf(turn_alarm * dt / acos(clamp(cos_w, -1.0, 1.0)), 1.0))
						if nw.is_finite() and nw.length_squared() > 0.25:
							f = nw.normalized()
					if away.length() > spd * dt + 0.01:
						dart_steps += 1
		var o = i * 12
		# where it was drawn: a fish with no clear place, or put further than a dart from it, fades out there (not carried
		# on) while that is still clear of everything as it is now; if it is not (the vehicle or the tether came into it),
		# it is drawn where it was pushed to, or if nowhere is clear, not at all
		var shown = clear
		var last = Vector3(buf[o + 3], buf[o + 7], buf[o + 11])
		if fades[i] > 0.0 and (not clear or p.distance_to(last) > dart_reach):
			if _is_clear(last, r_f, 0.0, rov_he, rov_c, rov_inv, rov_motion, rov_near, segs, tether_motion, boxes, surface):
				shown = false
			elif not clear:
				fades[i] = 0.0
				cut_steps += 1
		if shown:
			helds[i] = 0
			fades[i] = minf(fades[i] + fade_in, 1.0)
		else:
			helds[i] = 1
			fades[i] = maxf(fades[i] - fade_out, 0.0)
		if fades[i] < 1.0:
			faded_steps += 1
		hidden[i] = 1 if fades[i] <= 0.0 else 0
		if fades[i] <= 0.0:
			hidden_steps += 1
		dat[row1 + i * 4] = fades[i]
		pos[i] = p
		head[i] = f
		speed[i] = spd
		alarms[i] = alarm
		turns[i] = yaw_rate
		var bank = banks[i] + (clamp(yaw_rate * spd * 0.9, -0.6, 0.6) - banks[i]) * bank_k
		banks[i] = bank
		var ph = phase[i] + TAU * clamp(spd / L / 0.7, 1.5, 16.0) * dt
		if ph > TAU * 64.0:
			ph -= TAU * 64.0
		phase[i] = ph
		lo = lo.min(p)
		hi = hi.max(p)
		# the instance: its -z along the heading, banked, scaled to its length, and its data; a fish fading out keeps the
		# pose it was last drawn in, no longer carried on by the shader
		if not shown:
			dat[i * 4] = 0.0
			dat[i * 4 + 1] = ph
			dat[i * 4 + 3] = 0.0
			continue
		var right = Vector3(-f.z, 0.0, f.x)
		var rl = right.length()
		right = right / rl if rl > 1e-4 else Vector3.RIGHT
		var up = right.cross(f).normalized()
		var cb = cos(bank)
		var sb = sin(bank)
		var bx = (right * cb + up * sb) * L
		var by = (up * cb - right * sb) * L
		var bz = -f * L
		buf[o] = bx.x; buf[o + 1] = by.x; buf[o + 2] = bz.x; buf[o + 3] = p.x
		buf[o + 4] = bx.y; buf[o + 5] = by.y; buf[o + 6] = bz.y; buf[o + 7] = p.y
		buf[o + 8] = bx.z; buf[o + 9] = by.z; buf[o + 10] = bz.z; buf[o + 11] = p.z
		dat[i * 4] = spd / L
		dat[i * 4 + 1] = ph
		dat[i * 4 + 2] = own[i]
		dat[i * 4 + 3] = yaw_rate
	s.pos = pos
	s.head = head
	s.speed = speed
	s.phase = phase
	s.alarm = alarms
	s.bank = banks
	s.turn = turns
	s.nbr = nbr
	s.hidden = hidden
	s.fade = fades
	s.held = helds
	s.buffer = buf
	s.data = dat
	s.bounds = AABB(lo, hi - lo)
	var grow = s.r_max + burst * h_max + 0.1
	# the box it is culled by: round where the fish are and where a fish fading out is held, padded well beyond
	var drawn_box = s.bounds
	for i in n:
		if helds[i]:
			drawn_box = drawn_box.expand(Vector3(buf[i * 12 + 3], buf[i * 12 + 7], buf[i * 12 + 11]))
	var cull = drawn_box.grow(grow + CULL_PAD)
	s.node.multimesh.custom_aabb = cull
	s.node.custom_aabb = cull
	s.node.multimesh.buffer = s.buffer
	s.data_tex.update(Image.create_from_data(n, 2, false, Image.FORMAT_RGBAF, s.data.to_byte_array()))
	# how far the vehicle may go before the next step without touching a fish: as far as the clearance allowed for
	# where it was near, and as far as it was from the school (round its box) where it was not
	s.rov_at = rov_xf
	s.rov_budget = INF
	if rov_ready:
		var guard = s.bounds.grow(grow)
		var c = rov_xf * rov_box.get_center()
		var gap = c.distance_to(c.clamp(guard.position, guard.end)) - rov_radius
		s.rov_budget = (rov_motion if rov_near else 0.0) + max(gap, 0.0)
	s.guard = s.bounds.grow(grow + 0.2)


# a fish moved clear of the bottom, the surface, the vehicle, the tether and props, by as far as it and they may go
# before the next step; [position, heading, whether it is clear]
func _clear(s: School, i: int, p: Vector3, f: Vector3, spd: float, r_f: float, rov_he: Vector3, rov_c: Vector3,
		rov_inv: Transform3D, rov_motion: float, rov_near: bool, segs: Array, tether_motion: float, boxes: Array,
		surface: float) -> Array:
	var reach = spd * h_max
	var lo_x = grid_origin.x + DILATE * CELL + 0.5
	var lo_z = grid_origin.y + DILATE * CELL + 0.5
	var hi_x = grid_origin.x + grid_w * CELL - DILATE * CELL - 0.5
	var hi_z = grid_origin.y + grid_d * CELL - DILATE * CELL - 0.5
	for attempt in 3:
		p.x = clamp(p.x, lo_x, hi_x)
		p.z = clamp(p.z, lo_z, hi_z)
		var bottom = floor_at(p) + r_f + MARGIN + reach
		var top = surface - SURFACE_CLEAR - r_f - reach
		if p.y < bottom:
			p.y = bottom
			if f.y < 0.0:
				f = Vector3(f.x, 0.0, f.z).normalized() if Vector2(f.x, f.z).length() > 1e-3 else Vector3.FORWARD
		if p.y > top:
			p.y = top
			if f.y > 0.0:
				f = Vector3(f.x, 0.0, f.z).normalized() if Vector2(f.x, f.z).length() > 1e-3 else Vector3.FORWARD
		if rov_near:
			var inflate = r_f + ROV_MARGIN + reach + rov_motion
			var he = rov_he + Vector3.ONE * inflate
			var q = rov_inv * p - rov_c
			if abs(q.x) < he.x and abs(q.y) < he.y and abs(q.z) < he.z:
				# out through the nearest face, but not down into the bottom or up out of the water
				var best = Vector3.ZERO
				var best_d = INF
				for axis in 3:
					for side in [-1.0, 1.0]:
						var nq = q
						nq[axis] = side * (he[axis] + 0.001)
						var np = rov_xf * (nq + rov_c)
						var cost = abs(nq[axis] - q[axis])
						if np.y < floor_at(np) + r_f + MARGIN + reach or np.y > top:
							cost += 100.0
						if cost < best_d:
							best_d = cost
							best = np
				var out = best - p
				p = best
				var n = out.normalized()
				if f.dot(n) < 0.0:
					f = (f - n * f.dot(n)).normalized()
					if not f.is_finite() or f.length() < 0.5:
						f = n
		for seg in segs:
			var a: Vector3 = seg[0]
			var b: Vector3 = seg[1]
			var ab = b - a
			var t = clamp((p - a).dot(ab) / max(ab.length_squared(), 1e-8), 0.0, 1.0)
			var c = a + ab * t
			var r_t = tether_radius + TETHER_SLACK + r_f + MARGIN + reach + tether_motion
			var d = p - c
			if d.length() < r_t:
				var away = d.normalized() if d.length() > 1e-4 else ab.cross(Vector3.UP).normalized()
				if not away.is_finite() or away.length() < 0.5:
					away = Vector3.RIGHT
				p = c + away * r_t
		for bx in boxes:
			var box: AABB = bx[0].grow(r_f + MARGIN + reach + bx[1])
			if box.has_point(p):
				var c = box.get_center()
				var e = box.size * 0.5
				var q = p - c
				var best_axis = 1
				var best_pen = e.y - q.y
				for axis in 3:
					for side in [-1.0, 1.0]:
						var pen = e[axis] - side * q[axis]
						if axis == 1 and side < 0.0:
							continue
						if pen < best_pen:
							best_pen = pen
							best_axis = axis * 2 + (1 if side > 0.0 else 0)
				var ax = best_axis / 2
				var sd = 1.0 if best_axis % 2 == 1 else -1.0
				p[ax] = c[ax] + sd * (e[ax] + 0.001)
		if _is_clear(p, r_f, reach, rov_he, rov_c, rov_inv, rov_motion, rov_near, segs, tether_motion, boxes, surface):
			return [p, f, true]
	return [p, f, false]


# the nearest clear place round p0 (where the fish was) or p (where it was pushed to), out to a little more than a
# dart: up, away from the vehicle, sideways, down; null if there is none
func _escape(p0: Vector3, p: Vector3, r_f: float, reach: float, rov_he: Vector3, rov_c: Vector3, rov_inv: Transform3D,
		rov_motion: float, rov_near: bool, segs: Array, tether_motion: float, boxes: Array, surface: float) -> Variant:
	var dirs: Array = []
	if rov_near:
		var away = p0 - rov_xf * rov_c
		if away.length() > 1e-3:
			dirs.append(away.normalized())
			dirs.append(Vector3(away.x, 0.0, away.z).normalized() if Vector2(away.x, away.z).length() > 1e-3 else Vector3.UP)
	dirs.append_array([Vector3.UP, Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK,
			Vector3(1, 1, 0).normalized(), Vector3(-1, 1, 0).normalized(), Vector3(0, 1, 1).normalized(),
			Vector3(0, 1, -1).normalized(), Vector3.DOWN])
	var lo_x = grid_origin.x + DILATE * CELL + 0.5
	var lo_z = grid_origin.y + DILATE * CELL + 0.5
	var hi_x = grid_origin.x + grid_w * CELL - DILATE * CELL - 0.5
	var hi_z = grid_origin.y + grid_d * CELL - DILATE * CELL - 0.5
	for d in [0.0, 0.04, 0.08, 0.14, 0.22, 0.32, 0.45, 0.6]:
		for base in [p0, p]:
			for dir in (dirs if d > 0.0 else [Vector3.ZERO]):
				var q: Vector3 = base + dir * d
				q.x = clamp(q.x, lo_x, hi_x)
				q.z = clamp(q.z, lo_z, hi_z)
				if _is_clear(q, r_f, reach, rov_he, rov_c, rov_inv, rov_motion, rov_near, segs, tether_motion, boxes, surface):
					return q
	return null


func _is_clear(p: Vector3, r_f: float, reach: float, rov_he: Vector3, rov_c: Vector3, rov_inv: Transform3D,
		rov_motion: float, rov_near: bool, segs: Array, tether_motion: float, boxes: Array, surface: float) -> bool:
	if p.y < floor_at(p) + r_f + MARGIN + reach - 1e-4 or p.y > surface - SURFACE_CLEAR - r_f - reach + 1e-4:
		return false
	if rov_near:
		var he = rov_he + Vector3.ONE * (r_f + ROV_MARGIN + reach + rov_motion)
		var q = rov_inv * p - rov_c
		if abs(q.x) < he.x and abs(q.y) < he.y and abs(q.z) < he.z:
			return false
	for seg in segs:
		var a: Vector3 = seg[0]
		var ab: Vector3 = seg[1] - a
		var t = clamp((p - a).dot(ab) / max(ab.length_squared(), 1e-8), 0.0, 1.0)
		if p.distance_to(a + ab * t) < tether_radius + TETHER_SLACK + r_f + MARGIN + reach + tether_motion - 1e-4:
			return false
	for bx in boxes:
		if bx[0].grow(r_f + MARGIN + reach + bx[1] - 1e-4).has_point(p):
			return false
	return true


# where the shader draws a school's fish i now (without the tail's swing, which stays within `half` of its length of its middle): its
# instance carried on along its heading and turned, for the time since the step, as scripts/fx/fish.gdshader does
# (a fish fading out is not carried on). Null if it is not drawn at all.
func drawn_transform(s: School, i: int) -> Variant:
	if s.fade[i] <= 0.0 or not s.node.visible:
		return null
	var o = i * 12
	var b = s.buffer
	var d = s.data
	var m = Transform3D(Basis(Vector3(b[o], b[o + 4], b[o + 8]), Vector3(b[o + 1], b[o + 5], b[o + 9]),
			Vector3(b[o + 2], b[o + 6], b[o + 10])), Vector3(b[o + 3], b[o + 7], b[o + 11]))
	var e = min(s.elapsed, h_max)
	var yaw = d[i * 4 + 3] * e
	var r = Basis(Vector3(cos(yaw), 0, -sin(yaw)), Vector3(0, 1, 0), Vector3(sin(yaw), 0, cos(yaw)))
	var chord = Vector3(-sin(yaw * 0.5), 0, -cos(yaw * 0.5)) * d[i * 4] * e
	return Transform3D(m.basis * r, m * chord)


# the tether's particles as it draws them: its first at the vehicle where it is this frame, its last at the spool
func _tether_points() -> PackedVector3Array:
	var x: PackedVector3Array = tether.x
	if x.size() < 2:
		return x
	x = x.duplicate()
	x[0] = tether.attach_point()
	x[-1] = tether.anchor
	return x


# the curve rope/spool_tether.gd draws the tube along between particles i and i + 1 where it bends (Hermite, tangents
# scaled to the neighbouring segments' lengths), at 5 points
static func tether_curve(pts: PackedVector3Array, i: int) -> PackedVector3Array:
	var n = pts.size() - 1
	var p0: Vector3 = pts[max(i - 1, 0)]
	var p1: Vector3 = pts[i]
	var p2: Vector3 = pts[i + 1]
	var p3: Vector3 = pts[min(i + 2, n)]
	var d01 := maxf(p0.distance_to(p1), 1e-6)
	var d12 := maxf(p1.distance_to(p2), 1e-6)
	var d23 := maxf(p2.distance_to(p3), 1e-6)
	var m1: Vector3 = ((p1 - p0) * (d12 / d01) * d12 + (p2 - p1) * d01) / (d01 + d12) if i > 0 else p2 - p1
	var m2: Vector3 = ((p2 - p1) * d23 + (p3 - p2) * (d12 / d23) * d12) / (d12 + d23) if i + 2 <= n else p2 - p1
	m1 = (p2 - p1).lerp(m1, minf(1.0, 2.0 * d01 / d12))
	m2 = (p2 - p1).lerp(m2, minf(1.0, 2.0 * d23 / d12))
	var out = PackedVector3Array()
	for k in 5:
		var t = k / 4.0
		var t2 = t * t
		var t3 = t2 * t
		out.append((2.0 * t3 - 3.0 * t2 + 1.0) * p1 + (t3 - 2.0 * t2 + t) * m1 + (-2.0 * t3 + 3.0 * t2) * p2 + (t3 - t2) * m2)
	return out
