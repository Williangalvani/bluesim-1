extends Node
# How the water looks through the cameras that show it: the vehicle's camera, and the third-person camera beside it
# in the same view, which used the level's own WorldEnvironment and so looked nothing like it. Both get the vehicle
# camera's underwater environment (scenery/underwaterEnvironment.tres) below the surface, and the camera waterline's
# sky above it.
# Everything here works the same on the compatibility renderer (the web build) as on Forward+: no SDFGI, volumetric fog
# or screen-space effects. The shaders it sets up share the water's optics through the water_* global shader uniforms
# (project.godot, scripts/fx/water_optics.gdshaderinc), which it sets every frame.
#
# Quality: low | medium | high, from the `quality=` user argument, else the web page's ?quality=, else the project
# setting bluesim/visuals/quality, else (auto) medium on the web and high on the desktop.
#   low: the environment alone, its light dimmed and tinted by the camera's depth; 600 specks of marine snow
#     (scripts/fx/marine_snow.gdshader)
#   medium: + soft bloom (the environment's glow, levels 4-6), the water column pass (scripts/fx/water_column.gdshader), colour lost per pixel with distance and depth,
#     and caustics on everything under the water in place of the level's own (the reef's are on its sand alone);
#     light shafts around the camera (scripts/fx/water_shafts.gdshader), 6x6 cells; 1500 specks of snow
#   high: 8x8 cells of shafts, 3000 specks, glow level 3 too

const CameraWaterline = preload("res://scripts/camera_waterline.gd")
const WATER_COLUMN_SHADER = preload("res://scripts/fx/water_column.gdshader")
const WATER_SHAFTS_SHADER = preload("res://scripts/fx/water_shafts.gdshader")
const MARINE_SNOW_SHADER = preload("res://scripts/fx/marine_snow.gdshader")

enum Quality { LOW, MEDIUM, HIGH }
const QUALITY_SETTING = "bluesim/visuals/quality"
# the effects only BlueSim's own cameras see (not the Ping360's, whose cull mask is layers 1-2)
const FX_LAYER = 1 << 19

# per metre, what the water takes out of the light on top of the grey fog along a view: red first, then green
const ABSORPTION = Vector3(0.1, 0.02, 0.0)
# per metre, what the light from above loses on its way down, grey and colour
const COLUMN_EXTINCTION = Vector3(0.12, 0.04, 0.025)

# the water's own glow looking level just under the surface (sRGB); Godot's fog gets it as it is at the camera's depth
const SCATTER_COLOR = Color(0.05, 0.41, 0.52)
# of the sun's light, how much shows as the bright haze toward it
const SUN_HAZE = 0.6
# water's refractive index, for the way the sunlight goes once in it
const WATER_IOR = 1.33
# how bright the water column pass's caustics are
const CAUSTICS = 1.3

static var _quality := -1

var camera: Camera3D
var underwater_environment: Environment
var surface_environment: Environment
var quality: int
var water_column: MeshInstance3D
var shafts: MeshInstance3D
var snow: MeshInstance3D
# the level's suns and their colours as the level set them, and the environment's ambient light
var suns := {}
# the level's own caustics, which the water column pass's replace
var level_caustics: Array[ShaderMaterial] = []
var ambient_color: Color
var ambient_energy: float


static func get_quality() -> int:
	if _quality >= 0:
		return _quality
	var q = str(ProjectSettings.get_setting(QUALITY_SETTING, "auto"))
	if OS.has_feature("web"):
		var page = JavaScriptBridge.eval("new URLSearchParams(location.search).get('quality') ?? ''")
		if page:
			q = str(page)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("quality="):
			q = a.substr(8)
	match q:
		"low": _quality = Quality.LOW
		"medium": _quality = Quality.MEDIUM
		"high": _quality = Quality.HIGH
		_: _quality = Quality.MEDIUM if OS.has_feature("web") else Quality.HIGH
	return _quality


func _init(vehicle_camera: Camera3D):
	camera = vehicle_camera
	underwater_environment = camera.environment
	surface_environment = CameraWaterline.make_surface_environment()
	ambient_color = underwater_environment.ambient_light_color
	ambient_energy = underwater_environment.ambient_light_energy
	quality = get_quality()


func _ready():
	print("underwater look: quality %s on %s" % [Quality.keys()[quality].to_lower(), RenderingServer.get_current_rendering_method()])
	if quality >= Quality.MEDIUM:
		water_column = _screen_quad(WATER_COLUMN_SHADER, RenderingServer.MATERIAL_RENDER_PRIORITY_MIN)
		camera.add_child(water_column)
		# a soft bloom round what is brighter than white: the sun in Snell's window, the window itself, the shafts, the
		# lamps. The compatibility renderer also needs glow on to draw into a float buffer and tonemap once at the end
		# like Forward+; without it a pass that reads the screen would tonemap twice
		_bloom(underwater_environment, quality)
	if quality >= Quality.MEDIUM:
		shafts = _shafts(8 if quality == Quality.HIGH else 6)
		camera.add_child(shafts)
	snow = _snow([600, 1500, 3000][quality])
	camera.add_child(snow)
	# Forward+'s AgX takes more of the colour out than the compatibility renderer's: give some back, so the desktop
	# looks like the web
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		underwater_environment.adjustment_enabled = true
		underwater_environment.adjustment_saturation = 1.2
	_find_suns.call_deferred()


static func _bloom(env: Environment, level: int):
	env.glow_enabled = true
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_intensity = 0.55
	env.glow_strength = 1.0
	env.glow_bloom = 0.015
	env.glow_hdr_threshold = 0.95
	env.glow_hdr_scale = 2.0
	# wide and soft: the smaller levels only at high
	for i in 7:
		env.set_glow_level(i, 0.0)
	env.set_glow_level(2, 0.6 if level == Quality.HIGH else 0.0)
	env.set_glow_level(3, 1.0)
	env.set_glow_level(4, 1.0)
	env.set_glow_level(5, 0.7)


# a quad that covers the screen of every camera that draws FX_LAYER (its shader puts it there)
static func _screen_quad(shader: Shader, priority: int) -> MeshInstance3D:
	var quad = MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	quad.mesh.size = Vector2(2, 2)
	quad.material_override = ShaderMaterial.new()
	quad.material_override.shader = shader
	quad.material_override.render_priority = priority
	quad.layers = FX_LAYER
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.extra_cull_margin = 16384
	quad.ignore_occlusion_culling = true
	return quad


# the light shafts' mesh: a strip down each cell of a cells x cells grid, which their shader places around the camera
static func _shafts(cells: int) -> MeshInstance3D:
	const SEGMENTS = 10
	var vertices = PackedVector3Array()
	var uv = PackedVector2Array()
	var uv2 = PackedVector2Array()
	var indices = PackedInt32Array()
	for i in cells * cells:
		var first = vertices.size()
		for s in SEGMENTS + 1:
			for x in [-1.0, 1.0]:
				vertices.append(Vector3.ZERO)
				uv.append(Vector2(x, float(s) / SEGMENTS))
				uv2.append(Vector2(i, 0))
		for s in SEGMENTS:
			var a = first + s * 2
			indices.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	var node = _fx_mesh(vertices, uv, uv2, indices, WATER_SHAFTS_SHADER)
	node.material_override.set_shader_parameter("cells", float(cells))
	# over the water's underside, like the level's shafts
	node.material_override.render_priority = 1
	return node


# the marine snow's mesh: a quad per speck, which its shader places round the camera
static func _snow(count: int) -> MeshInstance3D:
	var vertices = PackedVector3Array()
	var uv = PackedVector2Array()
	var uv2 = PackedVector2Array()
	var indices = PackedInt32Array()
	for i in count:
		var first = vertices.size()
		for c in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
			vertices.append(Vector3.ZERO)
			uv.append(c)
			uv2.append(Vector2(i, 0))
		indices.append_array([first, first + 1, first + 2, first + 1, first + 3, first + 2])
	var node = _fx_mesh(vertices, uv, uv2, indices, MARINE_SNOW_SHADER)
	# after the shafts
	node.material_override.render_priority = 2
	return node


static func _fx_mesh(vertices, uv, uv2, indices, shader: Shader) -> MeshInstance3D:
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node = MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = ShaderMaterial.new()
	node.material_override.shader = shader
	node.layers = FX_LAYER
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	node.top_level = true
	return node


func _find_suns():
	for sun in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		suns[sun] = sun.light_color
	if quality >= Quality.MEDIUM:
		_find_level_caustics()


# an additive pass after a level's material, with a caustics shader (the reef's sand has one)
func _find_level_caustics():
	for mesh in get_tree().root.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for i in mesh.get_surface_override_material_count():
			var material = mesh.get_active_material(i)
			var pass_material = material.next_pass if material else null
			if pass_material is ShaderMaterial and pass_material.shader and "caustic" in pass_material.shader.code.to_lower() \
					and not pass_material in level_caustics:
				level_caustics.append(pass_material)


func _process(_delta):
	_share_with_other_cameras()
	_set_optics()


func _set_optics():
	var env = underwater_environment
	var depth = max(Globals.surface_altitude - camera.global_position.y, 0.0)
	var scatter = SCATTER_COLOR.srgb_to_linear()
	RenderingServer.global_shader_parameter_set("water_scatter_color", Vector3(scatter.r, scatter.g, scatter.b))
	var sun_direction = Vector3(0, -1, 0)
	var sun_color = Vector3.ZERO
	for sun in suns:
		if is_instance_valid(sun) and sun.is_visible_in_tree():
			sun_direction = _refracted(-sun.global_basis.z)
			var c = suns[sun].srgb_to_linear() * sun.light_energy * SUN_HAZE
			sun_color = Vector3(c.r, c.g, c.b)
			break
	RenderingServer.global_shader_parameter_set("water_sun_direction", sun_direction)
	RenderingServer.global_shader_parameter_set("water_sun_color", sun_color)
	# Godot's fog, which everything transparent and the background still get, in the haze's colour looking level
	var left = _light_at_depth(depth)
	var level = Color(scatter.r * left.x, scatter.g * left.y, scatter.b * left.z) * 0.94
	env.fog_light_color = level.linear_to_srgb()
	env.fog_light_energy = 1.0
	env.background_color = env.fog_light_color
	RenderingServer.global_shader_parameter_set("water_caustics", CAUSTICS if quality >= Quality.MEDIUM else 0.0)
	# the level's switches its effects back on as the camera goes back under, so every frame
	for material in level_caustics:
		material.set_shader_parameter("strength", 0.0)
	# without the water column pass, Godot's own glow toward the sun
	env.fog_sun_scatter = 0.15 if quality == Quality.LOW else 0.0
	RenderingServer.global_shader_parameter_set("water_surface_y", Globals.surface_altitude)
	RenderingServer.global_shader_parameter_set("water_absorption", ABSORPTION)
	RenderingServer.global_shader_parameter_set("water_column_extinction", COLUMN_EXTINCTION)
	RenderingServer.global_shader_parameter_set("water_fog_density", env.fog_density if env.fog_enabled else 0.0)
	var fog = env.fog_light_color.srgb_to_linear() * env.fog_light_energy
	RenderingServer.global_shader_parameter_set("water_fog_color", Vector3(fog.r, fog.g, fog.b))
	if quality == Quality.LOW:
		# without the water column pass, the light everything gets is the light at the camera's depth
		env.ambient_light_color = _tinted(ambient_color, left)
		for sun in suns:
			if is_instance_valid(sun):
				sun.light_color = _tinted(suns[sun], left)


# the way light going toward `toward` (down, from the air) goes on in the water
static func _refracted(toward: Vector3) -> Vector3:
	var across = Vector2(toward.x, toward.z) / WATER_IOR
	var down = sqrt(max(1.0 - across.length_squared(), 0.0))
	return Vector3(across.x, -down, across.y)


static func _light_at_depth(depth: float) -> Vector3:
	return Vector3(exp(-COLUMN_EXTINCTION.x * depth), exp(-COLUMN_EXTINCTION.y * depth), exp(-COLUMN_EXTINCTION.z * depth))


static func _tinted(color: Color, by: Vector3) -> Color:
	var linear = color.srgb_to_linear()
	return Color(linear.r * by.x, linear.g * by.y, linear.b * by.z).linear_to_srgb()


# the other cameras in the vehicle camera's view that have no environment of their own (BlueSim's third-person camera),
# by which side of the surface they are on
func _share_with_other_cameras():
	var view = camera.get_viewport()
	var other = view.get_camera_3d() if view else null
	if other == null or other == camera or not other.is_in_group("cameras"):
		return
	if other.environment != null and other.environment != underwater_environment and other.environment != surface_environment:
		return
	other.environment = surface_environment if other.global_position.y > Globals.surface_altitude else underwater_environment
