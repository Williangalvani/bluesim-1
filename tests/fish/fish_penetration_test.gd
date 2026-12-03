extends Node
## Test (not part of the game): the reef level with its fish schools (scripts/fx/fish_schools.gd), the vehicle driven
## (kinematic, by hand) through every school at 0.3, 0.8 and 1.5 m/s from different headings, hovering in a school,
## spinning in one, going down through one, passing low over the reef through one with its thrusters blowing, and
## placed (jumped) into one, then left alone while the schools re-form; a fixed seed. Every frame it checks every fish
## the shader draws (where scripts/fx/fish.gdshader puts it: the sim's drawn_transform()) against the real geometry,
## not the sim's height map and boxes: a sphere that holds all of the fish (its mesh's furthest vertex from its middle,
## plus the tail's swing) against
##   - the level's collision shapes (physics shape queries), and whether its middle is inside a closed rock or under the
##     seabed (the crossings of a ray up from it: the trimeshes are surfaces, a point query finds nothing inside them);
##     the seabed is the level's big floor body, terrain everything else solid (rocks, wreck, props, the boat)
##   - the corals' meshes' boxes (visual only, no collision; in a physics space of their own here)
##   - the vehicle's collision shapes (body and claws: in a physics space of their own, put where the vehicle is drawn
##     each frame, as the level's space has a kinematic body where it was at the last physics step) and each of its
##     meshes' boxes
##   - the water's surface (5 cm under it, for the wave troughs)
##   - the tether's tube as rope/spool_tether.gd draws it (its chords and its curve where it bends)
## Prints `FISH penetrations rov=N terrain=N seabed=N surface=N tether=N max_depth_m=D fish=N seconds=S` (also
## coral=N and nonfinite=N, fish drawn with a non-finite pose; N counts fish-frames), the fish's closest approach to each, how many fish-steps were not drawn because
## no clear place was found (faded out), were fading out or in, darted to clear water, or were cut (gone at once), the schools' coherence (mean distance to the nearest school-mate, in body lengths, and
## their spread) over time and how long each took to re-form after each pass, and the smallest distance between two
## fish. FAILs on any penetration.
##   godot4.7 --headless --path . --fixed-fps 60 res://tests/fish/fish_penetration_test.tscn -- [seconds=S] [quality=Q]
##     [fish=N] [dump=FILE.png] (the height map: raw | dilated)

const FishSchools = preload("res://scripts/fx/fish_schools.gd")
const SEED = 2026
const SURFACE_WAVES = 0.05

var fish: FishSchools
var rov: RigidBody3D
var rig: Node3D
var tether: Node
var space: PhysicsDirectSpaceState3D
var coral_space: RID
var coral_state: PhysicsDirectSpaceState3D
var coral_bodies: Array[RID] = []
var coral_shapes: Array[RID] = []
var coral_names := {}
var seabed: CollisionObject3D
var rov_bodies := {}
# the vehicle's shapes in a space of their own: [its body or claw, shape owner, the shape's static body there]
var rov_space: RID
var rov_state: PhysicsDirectSpaceState3D
var rov_shapes: Array = []
var rov_boxes: Array = []  # [mesh, its box in its own frame]
var sphere := SphereShape3D.new()
var down := PhysicsRayQueryParameters3D.new()
var query := PhysicsShapeQueryParameters3D.new()
var seconds := 75.0
var dump := ""
var describe := false
var test_seed := SEED
var done := false
var frames := 0
var plan: Array = []  # [frame, transform, label]
var labels := {}
var counts := {"rov": 0, "terrain": 0, "seabed": 0, "surface": 0, "tether": 0, "coral": 0}
# fish-frames drawn with a non-finite pose (which every comparison above would pass)
var nonfinite := 0
var closest := {"rov": INF, "terrain": INF, "seabed": INF, "surface": INF, "tether": INF, "coral": INF}
var max_depth := 0.0
var worst := ""
var fish_frames := 0
var min_sep := INF
var coherence: Array = []  # per school: [[t, mean nn (body lengths), spread (m)]]
var passes: Array = []  # [frame it ends, school index, label]
var checker: Node


class Checker:
	extends Node
	var test

	func _init(t):
		test = t
		process_priority = 1000

	func _process(_delta):
		test._check()


func _enter_tree():
	if not Globals.active_level:
		ProjectSettings.load_resource_pack("res://levels/reef.pck")
		Globals.active_level = "res://custom_level.tscn"
		Globals.active_vehicle = "bluerovheavy"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("seconds="): seconds = float(a.substr(8))
		if a.begins_with("dump="): dump = a.substr(5)
		if a == "describe": describe = true
		if a.begins_with("seed="): test_seed = int(a.substr(5))


func _ready():
	var base = load("res://levels/baselevel.tscn").instantiate()
	add_child(base)
	await get_tree().process_frame
	await get_tree().process_frame
	rov = get_tree().get_first_node_in_group("vehicles")
	rov.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	rov.freeze = true
	rig = rov.get_parent()
	fish = base.get_node_or_null("FishSchools")
	if fish == null:
		print("FISH FAIL no schools (fish=0?)")
		get_tree().quit(1)
		return
	var t0 = Time.get_ticks_msec()
	while not fish.ready_to_swim:
		await get_tree().process_frame
	print("FISH ready after %d ms (%d frames)" % [Time.get_ticks_msec() - t0, Engine.get_process_frames()])
	fish.reset(test_seed)
	for n in rig.get_children():
		if n.get_script() and n.get_script().resource_path.ends_with("spool_tether.gd"):
			tether = n
	space = rov.get_world_3d().direct_space_state
	_find_solids(base)
	_make_coral_space(base)
	# the vehicle's own space sees it where it is: a ball at its middle is inside its shapes, one 3 m over it is not
	_place_rov_shapes()
	var probe = PhysicsShapeQueryParameters3D.new()
	var ball = SphereShape3D.new()
	ball.radius = 0.05
	probe.shape = ball
	probe.transform = Transform3D(Basis(), rov.global_position)
	var inside = rov_state.intersect_shape(probe, 1).size() if rov_state else 0
	probe.transform = Transform3D(Basis(), rov.global_position + Vector3(0, 3, 0))
	var above = rov_state.intersect_shape(probe, 1).size() if rov_state else 1
	print("FISH rov shapes=%d hit at its middle=%d hit 3 m over it=%d" % [rov_shapes.size(), inside, above])
	if inside != 1 or above != 0:
		print("FISH FAIL the vehicle's shapes are not where it is")
		get_tree().quit(1)
		return
	if dump:
		_dump(dump)
	if describe:
		for k in 6:
			for s in fish.schools:
				var xs = []
				for i in s.n:
					xs.append(s.pos[i].distance_to(s.home + Vector3(0, s.pos[i].y, 0)))
				xs.sort()
				print("FISH describe t=%d %s bounds=%s dist_from_home p10=%.1f p50=%.1f p90=%.1f max=%.1f hidden=%d alarm0=%.2f speed0=%.2f" % [k * 5, s.name, s.bounds,
						xs[s.n / 10], xs[s.n / 2], xs[s.n * 9 / 10], xs[-1], Array(s.hidden).count(1), s.alarm[0], s.speed[0]])
			var t1 = Time.get_ticks_usec()
			var count = 0
			for j in 50:
				for s in fish.schools:
					fish._step(s, 0.1)
					count += s.n
			print("FISH describe step cost %.2f us per fish-step" % [float(Time.get_ticks_usec() - t1) / count])
		get_tree().quit()
		return
	_plan()
	for s in fish.schools:
		coherence.append([])
	checker = Checker.new(self)
	add_child(checker)
	set_process(true)


# the seabed (the solid with the widest footprint), the vehicle's bodies and meshes
func _find_solids(base: Node):
	var widest = 0.0
	for body in base.find_children("*", "CollisionObject3D", true, false):
		if body is Area3D:
			continue
		if rig.is_ancestor_of(body) or body == rig:
			rov_bodies[body.get_rid()] = true
			_copy_rov_shapes(body)
			continue
		var box = AABB()
		for owner_id in body.get_shape_owners():
			for k in body.shape_owner_get_shape_count(owner_id):
				box = box.merge(body.global_transform * body.shape_owner_get_transform(owner_id) * body.shape_owner_get_shape(owner_id, k).get_debug_mesh().get_aabb())
		if box.size.x * box.size.z > widest:
			widest = box.size.x * box.size.z
			seabed = body
	var inv = rov.global_transform.affine_inverse()
	for m in rig.find_children("*", "MeshInstance3D", true, false):
		if m.mesh == null or not m.is_visible_in_tree() or not m.layers & (1 | (1 << 16)):
			continue
		if tether and tether.is_ancestor_of(m):
			continue
		rov_boxes.append([m, m.get_aabb()])
	print("FISH seabed=%s rov bodies=%d rov meshes=%d tether=%s" % [seabed.get_path(), rov_bodies.size(), rov_boxes.size(), tether != null])


# a vehicle body's (or claw's) shapes as static bodies in the vehicle's own space, which _place_rov_shapes() puts where
# the vehicle is now
func _copy_rov_shapes(body: CollisionObject3D):
	if not rov_space.is_valid():
		rov_space = PhysicsServer3D.space_create()
		PhysicsServer3D.space_set_active(rov_space, true)
		rov_state = PhysicsServer3D.space_get_direct_state(rov_space)
	for owner_id in body.get_shape_owners():
		if body.is_shape_owner_disabled(owner_id):
			continue
		for k in body.shape_owner_get_shape_count(owner_id):
			var copy = PhysicsServer3D.body_create()
			PhysicsServer3D.body_set_mode(copy, PhysicsServer3D.BODY_MODE_STATIC)
			PhysicsServer3D.body_set_space(copy, rov_space)
			PhysicsServer3D.body_add_shape(copy, body.shape_owner_get_shape(owner_id, k).get_rid())
			rov_shapes.append([body, owner_id, copy])


func _place_rov_shapes():
	for r in rov_shapes:
		PhysicsServer3D.body_set_state(r[2], PhysicsServer3D.BODY_STATE_TRANSFORM,
				r[0].global_transform * r[0].shape_owner_get_transform(r[1]))


# the corals and the like (the level's MultiMeshes of things on the bottom, as the sim takes them), as boxes in a
# physics space of their own
func _make_coral_space(base: Node):
	coral_space = PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(coral_space, true)
	var n = 0
	var level = base.get_node("custom_level")
	for mm in level.find_children("*", "MultiMeshInstance3D", true, false):
		var name_ = String(mm.name)
		if mm.multimesh == null or mm.multimesh.mesh == null or rig.is_ancestor_of(mm) or name_.begins_with("fish") \
				or name_.begins_with("Fish_") or name_.begins_with("kelp") or name_.begins_with("grass") or not mm.is_visible_in_tree():
			continue
		var box: AABB = mm.multimesh.mesh.get_aabb()
		var b = mm.multimesh.buffer
		var stride = 12 + (4 if mm.multimesh.use_colors else 0) + (4 if mm.multimesh.use_custom_data else 0)
		if mm.multimesh.transform_format != MultiMesh.TRANSFORM_3D or b.size() < stride * mm.multimesh.instance_count:
			continue
		for i in mm.multimesh.instance_count:
			var o = i * stride
			var t = Transform3D(Basis(Vector3(b[o], b[o + 4], b[o + 8]), Vector3(b[o + 1], b[o + 5], b[o + 9]),
					Vector3(b[o + 2], b[o + 6], b[o + 10])), Vector3(b[o + 3], b[o + 7], b[o + 11]))
			var world = mm.global_transform * t
			if abs(world.basis.determinant()) < 1e-9:
				continue
			# physics takes no scale: the box scaled, the body turned and placed
			var scale = world.basis.get_scale()
			var turn = world.basis.orthonormalized()
			var shape = PhysicsServer3D.box_shape_create()
			PhysicsServer3D.shape_set_data(shape, box.size * 0.5 * scale)
			coral_shapes.append(shape)
			var body = PhysicsServer3D.body_create()
			PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
			PhysicsServer3D.body_set_space(body, coral_space)
			PhysicsServer3D.body_add_shape(body, shape, Transform3D(Basis(), box.get_center() * scale))
			PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(turn, world.origin))
			coral_bodies.append(body)
			coral_names[body] = "%s#%d" % [name_, i]
			n += 1
	coral_state = PhysicsServer3D.space_get_direct_state(coral_space)
	print("FISH corals=%d" % n)


# the vehicle's drive: for each school, passes through its middle at 0.3, 0.8 and 1.5 m/s from different headings,
# each from 6 m off to 6 m past and a few seconds for it to re-form; then hovering in one, spinning in one, going down
# through one, low over the reef through one with the thrusters blowing, and jumps into each; never into the rock
func _plan():
	var f = 0
	var k = 0
	for si in fish.schools.size():
		var s = fish.schools[si]
		for v in ([0.3, 0.8, 1.5] if si == 0 else [0.8, 1.5]):
			var heading = deg_to_rad(37.0 + 70.0 * si + 121.0 * k)
			var dir = Vector3(cos(heading), 0, sin(heading))
			f = _drive(f, si, -dir * 4.0, dir * 4.0, v, heading, "pass %s %.1f m/s" % [s.name, v])
			f = _hold(f, 3.0)
			k += 1
	var s0 = fish.schools[0]
	f = _jump(f, 0, Vector3.ZERO, 0.0, "jump into %s" % s0.name)
	f = _hold(f, 3.0)
	f = _spin(f, 0, 3.0, "spin in %s" % s0.name)
	var li = fish.schools.size() - 1
	f = _drive(f, li, Vector3(0, 3.0, 0), Vector3(0, -3.0, 0), 0.5, 0.3, "down through %s" % fish.schools[li].name)
	f = _drive(f, 0, Vector3(-5, -0.6, 2), Vector3(5, -0.6, -2), 0.8, 2.0, "low over the reef through %s, thrusters on" % s0.name, true)
	for si in fish.schools.size():
		f = _jump(f, si, Vector3(0.3, 0, 0.2), 1.0, "jump into %s" % fish.schools[si].name)
		f = _hold(f, 1.5)
	var end = int(seconds * 60.0)
	if f < end:
		f = _hold(f, (end - f) / 60.0)
	seconds = f / 60.0
	print("FISH plan %d frames (%.0f s)" % [f, seconds])


# a plan's step: where the vehicle goes this frame, relative to where the school (index) was when the move began
# (each move aims at the school as it is then, wherever it has roamed); [frame, school, offset, heading, thrust, start]
func _rov_at(p: Vector3, heading: float) -> Transform3D:
	# kept over the rock (the vehicle's half height and a little, over the highest around it)
	var low = -1000.0
	for dx in [-0.7, 0.0, 0.7]:
		for dz in [-0.7, 0.0, 0.7]:
			low = max(low, fish.ground(p + Vector3(dx, 0, dz)))
	p.y = clamp(p.y, low + 0.45, Globals.surface_altitude - 0.3)
	return Transform3D(Basis(Vector3.UP, heading), p)


func _drive(f: int, school: int, a: Vector3, b: Vector3, v: float, heading: float, label: String, thrust := false) -> int:
	var n = int(a.distance_to(b) / v * 60.0)
	labels[f] = label
	for i in n + 1:
		plan.append([f + i, school, a.lerp(b, float(i) / n), heading, thrust, f])
	passes.append([f, f + n, school, label])
	return f + n + 1


func _hold(f: int, s: float) -> int:
	var n = int(s * 60.0)
	for i in n:
		plan.append([f + i, -1, null, 0.0, false, f])
	return f + n


func _jump(f: int, school: int, offset: Vector3, heading: float, label: String) -> int:
	labels[f] = label
	plan.append([f, school, offset, heading, false, f])
	passes.append([f, f, school, label])
	return f + 1


func _spin(f: int, school: int, s: float, label: String) -> int:
	labels[f] = label
	var n = int(s * 60.0)
	for i in n:
		plan.append([f + i, school, Vector3.ZERO, i / 60.0 * PI * 0.5, false, f])
	return f + n


# where each move aims (its school's middle as the move began), by its first frame
var aims := {}


func _process(_delta):
	if plan.is_empty() or checker == null:
		return
	if frames >= plan.size():
		_finish()
		return
	var step = plan[frames]
	if labels.has(frames):
		print("FISH t=%.2f %s" % [frames / 60.0, labels[frames]])
	if step[2] != null:
		if not aims.has(step[5]):
			aims[step[5]] = fish.schools[step[1]].bounds.get_center()
		rov.global_transform = _rov_at(aims[step[5]] + step[2], step[3])
	for k in range(1, 9):
		var t = rov.get_node_or_null("t%d" % k)
		if t:
			rov.thrust_out[t] = 30.0 if step[4] else 0.0
	frames += 1


func _check():
	if plan.is_empty() or frames == 0 or done:
		return
	var surface = Globals.surface_altitude - SURFACE_WAVES
	var tube = _tether_tube()
	var tube_r = (tether.draw_diameter if tether.draw_diameter > 0 else tether.diameter) * 0.5 if tether else 0.0
	var t = frames / 60.0
	_place_rov_shapes()
	query.exclude = rov_bodies.keys()
	for si in fish.schools.size():
		var s = fish.schools[si]
		for i in s.n:
			var xf = fish.drawn_transform(s, i)
			if xf == null:
				continue
			fish_frames += 1
			if not xf.is_finite():
				nonfinite += 1
				if nonfinite <= 5:
					print("FISH non-finite t=%.2f %s %d: %s" % [t, s.name, i, xf])
				continue
			var c: Vector3 = xf.origin
			var r = s.size[i] * s.half
			# the surface
			_note("surface", surface - (c.y + r), "%s %d at %s" % [s.name, i, c])
			# the level: shapes touching the sphere
			sphere.radius = r
			query.shape = sphere
			query.transform = Transform3D(Basis(), c)
			query.collide_with_areas = false
			for hit in space.intersect_shape(query, 16):
				var what = _kind(hit.rid)
				var depth = _depth(space, r)
				_note(what, -depth, "%s %d at %s in %s" % [s.name, i, c, hit.collider.name if hit.collider else hit.rid])
			# the vehicle's shapes, where it is drawn
			if rov_state and rov_state.intersect_shape(query, 1).size():
				_note("rov", -_depth(rov_state, r), "%s %d at %s in the vehicle's shapes" % [s.name, i, c])
			# how far over what is under it (for the closest approach)
			down.from = c
			down.to = c - Vector3(0, 20, 0)
			var below = space.intersect_ray(down)
			if below:
				var what_below = _kind(below.rid)
				if what_below != "rov":
					closest[what_below] = min(closest[what_below], c.y - below.position.y - r)
			# inside a rock, under the seabed: crossings of a ray up from the middle
			for kind in _inside(c):
				_note(kind, -0.001, "%s %d at %s inside (ray)" % [s.name, i, c])
			# the corals' boxes
			var in_coral = coral_state.intersect_shape(query, 1)
			if in_coral.size():
				_note("coral", -0.001, "%s %d at %s in %s's box" % [s.name, i, c, coral_names.get(in_coral[0].rid, "?")])
			# the vehicle's meshes' boxes, and the distance to its box for the closest approach
			var near = INF
			for mb in rov_boxes:
				var m: MeshInstance3D = mb[0]
				var q = m.global_transform.affine_inverse() * c
				var box: AABB = mb[1]
				var scale = m.global_transform.basis.get_scale()
				var dq = (q - q.clamp(box.position, box.end)) * scale
				near = min(near, dq.length() - r)
			_note("rov", near, "%s %d at %s in the vehicle's meshes" % [s.name, i, c])
			# the tether's tube
			if tube.size() > 1:
				var d = INF
				for k in tube.size() - 1:
					var a: Vector3 = tube[k]
					var ab: Vector3 = tube[k + 1] - a
					var u = clamp((c - a).dot(ab) / max(ab.length_squared(), 1e-9), 0.0, 1.0)
					d = min(d, c.distance_to(a + ab * u))
				_note("tether", d - r - tube_r, "%s %d at %s in the tether" % [s.name, i, c])
	if frames % 30 == 0:
		_coherence(t)


func _note(kind: String, clearance: float, what: String):
	closest[kind] = min(closest[kind], clearance)
	if clearance < 0.0:
		counts[kind] += 1
		if -clearance > max_depth:
			max_depth = -clearance
			worst = "%s: %s (%.3f m)" % [kind, what, -clearance]
		if counts[kind] <= 5:
			print("FISH penetration t=%.2f %s: %s depth=%.3f" % [frames / 60.0, kind, what, -clearance])


func _kind(rid: RID) -> String:
	if rov_bodies.has(rid):
		return "rov"
	if seabed and rid == seabed.get_rid():
		return "seabed"
	return "terrain"


# how deep the last shape query's sphere went into what it touched in `in_space` (the deepest contact)
func _depth(in_space: PhysicsDirectSpaceState3D, r: float) -> float:
	var deepest = 0.001
	var pairs = in_space.collide_shape(query, 16)
	for k in range(0, pairs.size() - 1, 2):
		deepest = max(deepest, pairs[k].distance_to(pairs[k + 1]))
	return deepest


# the solids a point is inside of: those a ray from it up past the surface crosses an odd number of times
func _inside(c: Vector3) -> Array:
	var crossings := {}
	var from = c
	var ray = PhysicsRayQueryParameters3D.new()
	ray.hit_back_faces = true
	ray.hit_from_inside = true
	ray.collide_with_areas = false
	for k in 16:
		ray.from = from
		ray.to = Vector3(c.x, Globals.surface_altitude + 10.0, c.z)
		var hit = space.intersect_ray(ray)
		if hit.is_empty():
			break
		if rov_bodies.has(hit.rid):
			ray.exclude = ray.exclude + [hit.rid]
			continue
		crossings[hit.rid] = crossings.get(hit.rid, 0) + 1
		from = hit.position + Vector3(0, 0.0005, 0)
	var out = []
	for rid in crossings:
		if crossings[rid] % 2 == 1:
			out.append(_kind(rid))
	return out


# the tube's centreline as rope/spool_tether.gd draws it, every segment both as its chord and as its curve
func _tether_tube() -> PackedVector3Array:
	if tether == null or tether.x.size() < 2:
		return PackedVector3Array()
	var pts: PackedVector3Array = tether.x.duplicate()
	pts[0] = tether.attach_point()
	pts[-1] = tether.anchor
	var out = PackedVector3Array()
	for i in pts.size() - 1:
		out.append(pts[i])
		out.append_array(FishSchools.tether_curve(pts, i))
		out.append(pts[i + 1])
	return out


func _coherence(t: float):
	for si in fish.schools.size():
		var s = fish.schools[si]
		var sum = 0.0
		var mid = Vector3.ZERO
		for i in s.n:
			mid += s.pos[i] / s.n
		var spread = 0.0
		var alarmed = 0
		for i in s.n:
			if s.alarm[i] > 0.5:
				alarmed += 1
			var best = INF
			for j in s.n:
				if j != i:
					best = min(best, s.pos[i].distance_to(s.pos[j]))
			min_sep = min(min_sep, best)
			sum += best / s.size[i]
			spread += s.pos[i].distance_squared_to(mid) / s.n
		coherence[si].append([t, sum / s.n, sqrt(spread), float(alarmed) / s.n])
		if OS.get_cmdline_user_args().has("outliers") and t < 3.0:
			var far_i = 0
			for i in s.n:
				if s.pos[i].distance_to(mid) > s.pos[far_i].distance_to(mid):
					far_i = i
			print("FISH outlier t=%.1f %s mid=%s fish %d at %s hidden=%d" % [t, s.name, mid, far_i, s.pos[far_i], s.hidden[far_i]])


func _finish():
	done = true
	set_process(false)
	checker.queue_free()
	var total = 0
	for k in ["rov", "terrain", "seabed", "surface", "tether"]:
		total += counts[k]
	total += counts["coral"] + nonfinite
	var n = 0
	for s in fish.schools:
		n += s.n
	print("FISH closest_m rov=%.3f terrain=%.3f seabed=%.3f surface=%.3f tether=%.3f coral=%s" % [closest.rov, closest.terrain,
			closest.seabed, closest.surface, closest.tether, "%.3f" % closest.coral if closest.coral < INF else "none"])
	print("FISH not_drawn_fish_steps=%d fading_fish_steps=%d darted_fish_steps=%d cut_fish_steps=%d forced_steps=%d steps=%d fish_frames_checked=%d min_fish_separation_m=%.3f" % [
			fish.hidden_steps, fish.faded_steps, fish.dart_steps, fish.cut_steps, fish.forced_steps, fish.total_steps, fish_frames, min_sep])
	for si in fish.schools.size():
		var s = fish.schools[si]
		var c: Array = coherence[si]
		var base = c[0]
		var line = ""
		for k in range(0, c.size(), 4):
			line += " %.0f:%.1f/%.2f" % [c[k][0], c[k][1], c[k][2]]
		print("FISH coherence %s (t s: nearest school-mate in body lengths / spread m):%s" % [s.name, line])
		# scattering and re-forming, for each pass through this school: its spread (rms distance from its middle) and
		# nearest school-mate distance in the 2 s before the pass, the most of its fish alarmed and its largest spread
		# from the pass's start to 3 s after its end, and the time from that peak until the spread is back within 1.3x
		# what it was (or the run ends)
		for p in passes:
			if p[2] != si:
				continue
			var t0 = p[0] / 60.0
			var t1 = p[1] / 60.0
			var before = []
			var nn_before = []
			for e in c:
				if e[0] >= t0 - 2.0 and e[0] < t0:
					before.append(e[2])
					nn_before.append(e[1])
			if before.is_empty():
				before = [c[0][2]]
				nn_before = [c[0][1]]
			var b0 = before.reduce(func(x, y): return x + y) / before.size()
			var nn0 = nn_before.reduce(func(x, y): return x + y) / nn_before.size()
			var peak = 0.0
			var peak_t = t0
			var alarmed = 0.0
			for e in c:
				if e[0] >= t0 and e[0] <= t1 + 3.0:
					alarmed = max(alarmed, e[3])
					if e[2] > peak:
						peak = e[2]
						peak_t = e[0]
			var back = -1.0
			for e in c:
				if e[0] > max(peak_t, t1) and back < 0.0 and e[2] <= b0 * 1.3:
					back = e[0] - peak_t
			print("FISH reform %s '%s': before spread %.2f m nn %.1f BL; up to %.0f%% alarmed, peak spread %.2f m (x%.1f); back within 1.3x %s after the peak" % [
					s.name, p[3], b0, nn0, alarmed * 100.0, peak, peak / max(b0, 0.01), "%.1f s" % back if back >= 0.0 else "not within the run"])
	print("FISH penetrations rov=%d terrain=%d seabed=%d surface=%d tether=%d max_depth_m=%.3f fish=%d seconds=%.0f coral=%d nonfinite=%d" % [
			counts.rov, counts.terrain, counts.seabed, counts.surface, counts.tether, max_depth, n, seconds, counts.coral, nonfinite])
	if total > 0 and worst == "":
		print("FISH FAIL non-finite poses")
	elif total > 0:
		print("FISH FAIL worst %s" % worst)
	else:
		print("FISH PASS")
	for b in coral_bodies:
		PhysicsServer3D.free_rid(b)
	for sh in coral_shapes:
		PhysicsServer3D.free_rid(sh)
	PhysicsServer3D.free_rid(coral_space)
	get_tree().quit(1 if total > 0 else 0)


# the height map as an image, raw | dilated, 0.25 m a pixel, -5 m black to -1 m white
func _dump(path: String):
	var w = fish.grid_w
	var d = fish.grid_d
	var img = Image.create(w * 2, d, false, Image.FORMAT_L8)
	for z in d:
		for x in w:
			img.set_pixel(x, z, Color.WHITE * clamp((fish.heights[z * w + x] + 5.0) / 4.0, 0.0, 1.0))
			img.set_pixel(w + x, z, Color.WHITE * clamp((fish.heights_dil[z * w + x] + 5.0) / 4.0, 0.0, 1.0))
	img.save_png(path)
	print("FISH dump %s origin=%s cells=%dx%d" % [path, fish.grid_origin, w, d])
