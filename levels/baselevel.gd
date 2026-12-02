extends Control

# in metres; the water fog hides anything further away, and each shadow split redraws every multimesh whole
const SUN_SHADOW_DISTANCE = 30
const LEVEL_GOD_RAYS = preload("res://scripts/fx/level_god_rays.gdshader")
const FishSchools = preload("res://scripts/fx/fish_schools.gd")
# m under BlueSim's surface where whatever grows up from a level's seabed ends at the most (the waves' troughs are a few
# cm down, and the water's underside must not cut through it)
const PLANT_CLEARANCE = 0.35

func _enter_tree():
	_choose_level()
	# the support boat (vehicles/boat) sits 5 m astern of where the vehicle starts, the tether paid out from its
	# TetherAnchor and its anchor on the seabed ahead of the bow; the benches place their own, and the pool has no room
	var boat = get_node_or_null("ViewportCamera/SubViewport/Boat")
	if boat and (_tether_bench_requested() or _tether_bench_requested("spoolbench") or Globals.active_level == "res://levels/pool.tscn"):
		boat.get_parent().remove_child(boat)
		boat.free()


# the web build boots straight into this scene, so the page URL picks the level the menu would; this runs before
# the vehicle's _ready, which only connects to the autopilot once it is the active vehicle, and before Globals' _ready
func _choose_level():
	# tether benchmark (rope/tether_bench.gd) run natively: boot the reef like the web build, with no autopilot link
	if not OS.has_feature("web") and ("tetherbench" in OS.get_cmdline_user_args() or "spoolbench" in OS.get_cmdline_user_args()) and not Globals.active_level:
		Globals.active_vehicle = "bench"
		ProjectSettings.load_resource_pack("res://levels/reef.pck")
		Globals.active_level = "res://custom_level.tscn"
		return
	if not OS.has_feature("web") or Globals.active_level:
		return
	if JavaScriptBridge.eval("new URLSearchParams(location.search).has('maptiles')"):
		get_tree().root.add_child.call_deferred(load("res://tools/map_tiles.gd").new())
		queue_free()
		return
	Globals.active_vehicle = "bluerovheavy"
	# ?level=NAME starts the custom level packed as res://levels/NAME.pck
	var level = JavaScriptBridge.eval("new URLSearchParams(location.search).get('level') ?? 'reef'")
	ProjectSettings.load_resource_pack("res://levels/" + level.get_file() + ".pck")
	Globals.active_level = "res://custom_level.tscn"

func _ready():
	if is_queued_for_deletion():
		return
	# the water is BlueSim's, not the level's, so custom levels get buoyancy too
	var environment = Node3D.new()
	environment.set_script(preload("res://scripts/environment.gd"))
	add_child(environment)
	var level = load(Globals.active_level).instantiate()
	for sun in level.find_children("*", "DirectionalLight3D", true, false):
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = min(sun.directional_shadow_max_distance, SUN_SHADOW_DISTANCE)
	add_child(level)
	_use_bluesim_god_rays(level)
	_keep_plants_under_water(level)
	_draw_3d_in_root(false)
	if _tether_bench_requested():
		add_child(load("res://rope/tether_bench.gd").new())
	elif _tether_bench_requested("spoolbench"):
		add_child(load("res://rope/spool_bench.gd").new())
	elif Globals.active_level != "res://levels/pool.tscn" and FishSchools.requested_count() != 0:
		# schools of reef fish round where the vehicle starts (?fish=0: none)
		add_child(FishSchools.new())


# a level's light shafts (the reef's UnderwaterFX/GodRays) start at the surface it was built with, and were drawn before
# BlueSim's water, which hid them wherever its underside is in view; redraw them from BlueSim's surface, over the water
func _use_bluesim_god_rays(level: Node):
	for rays in level.find_children("GodRays", "GeometryInstance3D", true, false):
		var old = rays.material_override
		if not old is ShaderMaterial:
			continue
		var m = ShaderMaterial.new()
		m.shader = LEVEL_GOD_RAYS
		m.render_priority = 1
		for p in ["tint", "strength", "near_fade_begin", "near_fade_end", "far_fade_begin", "far_fade_end"]:
			var v = old.get_shader_parameter(p)
			if v != null:
				m.set_shader_parameter(p, v)
		m.set_shader_parameter("surface_y", Globals.surface_altitude)
		m.set_shader_parameter("floor_y", (rays.global_transform * rays.get_aabb()).position.y)
		rays.material_override = m


# a level built for a higher surface (the reef's was 3.4 m above BlueSim's) has plants that stand out of the water: its
# tallest kelp did, by up to 6 m. Shorten those, in height only and from their foot, to end under the surface. Only
# what is drawn alone: a MultiMesh's instances (the reef's kelp, seagrass, corals) that stand on the bottom, more than
# a metre down, and are taller than a metre; and none of a MultiMesh with collision shapes of its own (a kelp that pushes
# back, like the reef's v10 KelpZones, whose shapes would no longer match), which is reported and left as it is
func _keep_plants_under_water(level: Node):
	var top_y = Globals.surface_altitude - PLANT_CLEARANCE
	var shortened = 0
	for plants in level.find_children("*", "MultiMeshInstance3D", true, false):
		var mm: MultiMesh = plants.multimesh
		if mm == null or mm.mesh == null or mm.transform_format != MultiMesh.TRANSFORM_3D:
			continue
		var shape = mm.mesh.get_aabb()
		var solid = not plants.find_children("*", "CollisionObject3D", true, false).is_empty()
		for i in mm.instance_count:
			var t = mm.get_instance_transform(i)
			var placed = plants.global_transform * t
			var foot = placed.origin.y
			var top = (placed * shape).end.y
			if top <= top_y or foot > Globals.surface_altitude - 1.0 or top - foot < 1.0:
				continue
			if solid:
				push_warning("%s: instance %d stands %.2f m out of the water, and has collision shapes: left as it is" % [plants.name, i, top - Globals.surface_altitude])
				continue
			t.basis = t.basis * Basis.from_scale(Vector3(1, (top_y - foot) / (top - foot), 1))
			mm.set_instance_transform(i, t)
			shortened += 1
	if shortened:
		print("level: %d plants shortened to end %.2f m under the surface" % [shortened, PLANT_CLEARANCE])


# everything this scene shows of the 3D world is drawn by the SubViewports it holds (ViewportCamera's covers the whole
# window), but the level's own camera (the reef's PreviewCamera) is current in the root viewport, which drew the whole
# level a second time every frame under them; the menu the desktop build comes back to has its own 3D, so give it back
func _draw_3d_in_root(on: bool):
	get_viewport().disable_3d = not on


func _exit_tree():
	_draw_3d_in_root(true)


func _tether_bench_requested(key := "tetherbench") -> bool:
	if OS.has_feature("web"):
		return JavaScriptBridge.eval("new URLSearchParams(location.search).has('%s')" % key)
	return key in OS.get_cmdline_user_args()
