extends RefCounted
# A small reef fish's mesh, from 3d-modeller's models (imports/fish/*.glb, CC0; see its README): nose along -z, up +y,
# in metres, each its species' own length. Here it is scaled to one body length and moved along z so the nose is at
# z -0.5 and the tail fin's tips at +0.5; the instances scale it to each fish's length (m).
# The vertex colour: rgb the fish's colour (linear: its markings, countershading and eyes are all in it), alpha how much
# that part of it bends with the tail (0 on the front 15% of its length, growing to 1 at the tail fin's tips).

const FILES = {
	"chromis": "res://imports/fish/blue_chromis.glb",
	"anthias": "res://imports/fish/anthias.glb",
	"fusilier": "res://imports/fish/fusilier.glb",
	"sergeant": "res://imports/fish/sergeant_major.glb",
}


static func make(species: String) -> ArrayMesh:
	var root: Node = load(FILES[species]).instantiate()
	var source: Mesh = root.find_children("*", "MeshInstance3D", true, false)[0].mesh
	var arrays = source.surface_get_arrays(0)
	root.free()
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var z0 = INF
	var z1 = -INF
	for p in v:
		z0 = min(z0, p.z)
		z1 = max(z1, p.z)
	# to one body length, its middle at the origin (the scale is the same every way, so the normals stay as they are)
	var k = 1.0 / (z1 - z0)
	var mid = (z0 + z1) * 0.5
	for i in v.size():
		v[i] = Vector3(v[i].x, v[i].y, v[i].z - mid) * k
	var out = []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = v
	out[Mesh.ARRAY_NORMAL] = arrays[Mesh.ARRAY_NORMAL]
	out[Mesh.ARRAY_COLOR] = arrays[Mesh.ARRAY_COLOR]
	out[Mesh.ARRAY_INDEX] = arrays[Mesh.ARRAY_INDEX]
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return mesh
