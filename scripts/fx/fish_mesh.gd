extends RefCounted
# A small reef fish's mesh, made here (no asset): one body length long along -z (nose at z -0.5, the tail fin's tips at
# +0.5), the body a loft of elliptic rings, a forked tail fin, a dorsal and an anal fin and two pectoral fins. The
# instances scale it to each fish's length (m).
# UV.x: 0 at the nose to 1 at the tail fin's tips, along the body (the shader bends the body in a travelling wave along
# it, and lays out the colour pattern along it); UV.y: -1 at the belly to 1 at the back, over the body's height there.
# UV2.x: the part, 0 the body, 1 the tail fin, 2 the dorsal and anal fins, 3 the pectoral fins.
#
# shape: height (body depth / length), width (/ length), fork (0 a square tail, 1 a deep fork), fin (the dorsal fin's
# height / body depth)

const RINGS = [0.0, 0.03, 0.09, 0.18, 0.3, 0.44, 0.58, 0.7, 0.78]
const SEGMENTS = 10
# where the body ends (the caudal peduncle) and the tail fin begins, along UV.x
const PEDUNCLE = 0.78


static func make(height: float, width: float, fork: float, fin: float) -> ArrayMesh:
	var st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings = []
	for s in RINGS:
		var h = _profile(s) * height * 0.5
		var w = _profile(s) * width * 0.5
		# the back rises a little more than the belly drops, as in most reef fish
		var lift = h * 0.12
		var ring = []
		for k in SEGMENTS:
			var a = TAU * k / SEGMENTS
			var y = cos(a) * h + lift
			var x = sin(a) * w
			var n = Vector3(sin(a) / max(w, 1e-4), cos(a) / max(h, 1e-4), 0.0).normalized()
			# the head's rings lean forward
			if s < 0.2:
				n = (n + Vector3(0, 0, -(0.2 - s) * 4.0)).normalized()
			ring.append([Vector3(x, y, s - 0.5), n, Vector2(s, cos(a))])
		rings.append(ring)
	# the nose
	var nose = [Vector3(0, height * 0.02, -0.5), Vector3(0, 0, -1), Vector2(0, 0)]
	for k in SEGMENTS:
		var a = rings[1][k]
		var b = rings[1][(k + 1) % SEGMENTS]
		_tri(st, nose, b, a, 0)
	for r in range(1, rings.size() - 1):
		for k in SEGMENTS:
			var a0 = rings[r][k]
			var a1 = rings[r][(k + 1) % SEGMENTS]
			var b0 = rings[r + 1][k]
			var b1 = rings[r + 1][(k + 1) % SEGMENTS]
			_tri(st, a0, a1, b0, 0)
			_tri(st, a1, b1, b0, 0)
	# the peduncle's end, closed
	var last = rings[-1]
	var end = [Vector3(0, last[0][0].y * 0.5, PEDUNCLE - 0.5), Vector3(0, 0, 1), Vector2(PEDUNCLE, 0)]
	for k in SEGMENTS:
		_tri(st, end, last[k], last[(k + 1) % SEGMENTS], 0)
	# the tail fin: from the peduncle up and down to the lobes' tips, the fork between them
	var ped_h = _profile(PEDUNCLE) * height * 0.5
	var tip_h = height * 0.62
	var notch = lerp(1.0, 0.86, fork)
	var t_top = Vector3(0, tip_h, 0.5)
	var t_bot = Vector3(0, -tip_h * 0.92, 0.5)
	var t_mid = Vector3(0, 0, notch - 0.5)
	var p_top = Vector3(0, ped_h * 1.1, PEDUNCLE - 0.5 - 0.01)
	var p_bot = Vector3(0, -ped_h * 0.9, PEDUNCLE - 0.5 - 0.01)
	_fin(st, [p_top, t_top, t_mid], height, 1)
	_fin(st, [p_top, t_mid, p_bot], height, 1)
	_fin(st, [p_bot, t_mid, t_bot], height, 1)
	# the dorsal fin along the back, and the anal fin under the rear of the body
	var back = func(s): return _profile(s) * height * 0.5 * 1.12
	var d0 = Vector3(0, back.call(0.3) * 0.95, -0.2)
	var d1 = Vector3(0, back.call(0.7) * 0.95, 0.2)
	var d_top = Vector3(0, back.call(0.42) + height * fin, -0.06)
	var d_back = Vector3(0, back.call(0.7) + height * fin * 0.55, 0.24)
	_fin(st, [d0, d_top, d1], height, 2)
	_fin(st, [d_top, d_back, d1], height, 2)
	var a0 = Vector3(0, -_profile(0.55) * height * 0.45, 0.05)
	var a1 = Vector3(0, -_profile(0.74) * height * 0.45, 0.24)
	var a_tip = Vector3(0, -_profile(0.6) * height * 0.5 - height * fin * 0.45, 0.2)
	_fin(st, [a0, a1, a_tip], height, 2)
	# the pectoral fins, behind the gills, angled back and out
	for side in [-1.0, 1.0]:
		var root = Vector3(side * width * 0.42, -height * 0.05, -0.27)
		var root2 = Vector3(side * width * 0.42, -height * 0.16, -0.25)
		var tip = Vector3(side * (width * 0.42 + height * 0.18), -height * 0.2, -0.13)
		_fin(st, [root, tip, root2], height, 3)
	st.index()
	return st.commit()


# the body's depth along it, 0 to 1: a blunt head, the deepest a third of the way back, narrowing to the peduncle
static func _profile(s: float) -> float:
	if s <= 0.0:
		return 0.0
	var u = clamp(s / PEDUNCLE, 0.0, 1.0)
	var front = pow(sin(clamp(u / 0.4, 0.0, 1.0) * PI * 0.5), 0.6)
	var rear = 1.0 - 0.78 * smoothstep(0.4, 1.0, u)
	return front * rear


static func _tri(st: SurfaceTool, a, b, c, part: int):
	for v in [a, b, c]:
		st.set_normal(v[1])
		st.set_uv(v[2])
		st.set_uv2(Vector2(part, 0))
		st.add_vertex(v[0])


# a fin: a flat triangle, drawn from both sides (the material does not cull), its normal sideways; UV.y as on the body
# at the same height
static func _fin(st: SurfaceTool, points: Array, height: float, part: int):
	var n = (points[1] - points[0]).cross(points[2] - points[0]).normalized()
	if n.length() < 0.5:
		n = Vector3.RIGHT
	for p in points:
		st.set_normal(n)
		st.set_uv(Vector2(p.z + 0.5, clamp(p.y / max(height * 0.5, 1e-4), -1.5, 1.5)))
		st.set_uv2(Vector2(part, 0))
		st.add_vertex(p)
