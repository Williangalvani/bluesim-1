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
#     (scripts/fx/marine_snow.gdshader); Godot's sun shadows a little blurred and lighter; light shafts as sheets on a
#     grid round the camera (scripts/fx/water_shafts.gdshader), 5x5 cells, with the level's own (the reef's GodRays)
#   medium: + soft bloom (the environment's glow, levels 4-6), the water column pass (scripts/fx/water_column.gdshader), colour lost per pixel with distance and depth,
#     and caustics on everything under the water in place of the level's own (the reef's are on its sand alone);
#     the light shafts as a volume (scripts/fx/water_shaft_volume.gdshader), 6 stretches along each view and one
#     layer of their pattern, in place of the sheets and the level's own; 1500 specks of snow
#   high: 14 stretches along each view for the shafts and two layers of their pattern, 3000 specks, glow level 3 too
# The shafts come down along the refracted sunlight from where the waves focus it at the surface, drift and flicker as
# the waves pass (water_shaft_pattern(), scripts/fx/water_optics.gdshaderinc, which also drives the sheets' flicker),
# dim and widen with depth, and fade out before the visibility; from medium up whatever is in the sunlight's way in
# the sun's depth maps (the boat, the rocks' overhangs, the ROV) leaves a darker column of water under it, soft-edged
# and lighter deeper down, from a blurred picture of each map made whenever it is drawn
# (scripts/fx/sun_shade_mask.gdshader).
# From medium up the water column pass also darkens the crevices, the gaps between rocks and corals and what is under
# their overhangs, from the depth around each point (6 looks at medium, 10 at high, within 0.4 m)
# From medium up the sun's shadows under the water are soft, as the water makes them, and the caustics are not drawn in
# them. Orthographic cameras looking down along the sunlight in the water draw what they meet first into depth maps
# (scripts/fx/sun_map.gdshader): the level around and ahead of the view, 36 m across, 512 px every half second at
# medium, 1024 px six times a second at high; the vehicle, which moves, into one of its own, 3 m across, 128 px (256 at
# high), whenever it has moved (every other frame at most at medium). Both are kept on whole texels as they follow (so
# shadow edges do not crawl). The water column pass takes the sun's light out of what is in their shade, with a
# penumbra as wide as the gap between the shade and what casts it (sharp at a rock's foot, wide and soft under the
# boat), and lighter the longer that gap is, as the water between them scatters light into it. Godot's own (hard) sun
# shadows are hidden while the view is under the water there, and shown above it and at low. Up close (within 12 m),
# what is too small for the maps' texels (a blade of grass on the sand, a pebble, the ROV's skids) casts a short contact
# shadow, from a few looks along the light in the depth picture (6 at medium, 8 at high, over 0.3 m).
# Snell's window (scenery/shaders/underwater.gdshader) is broken up at its rim by the ripples on the surface (a baked
# seamless normal map laid twice over, drifting), which let the bright sky near the horizon through in white glints
# past it, and mirror the water below between them; it shows the sky it paints at low; from medium up, also what is
# above the water as a small camera at the surface above the view sees it, every other frame at medium (256 px),
# every frame at high (320 px), only while the view is under the water and looks up enough to see the window.
# At every quality floating hulls (the support boat's, group "boats") are lit from below under the water rather than
# flat (scripts/fx/hull_underwater.gdshader), with the caustics' shimmer on them from medium up.
# At every quality the vehicle's lamps keep the colour of what they light (the water column pass), light up the snow in
# their beams, and glow along them in the water (scripts/fx/lamp_beam.gdshader), and cast soft-edged shadows (at low,
# the first lamp only); and the image gets a little darker deeper down, as the exposure of a camera that does not adapt
# all the way would.
# How far one sees under the water (scripts/fx/water_visibility.gd, default 25 m) sets how fast the water takes the
# contrast and the colour out along a view, and down from the surface, the same at every quality: at low through
# Godot's fog alone, as thick as the green's attenuation, from medium up the grey part of it in Godot's fog and the
# colour on top in the water column pass. The caustics, the light shafts and the level's god rays fade out before it;
# BlueSim's cameras draw no further than 1.6 times it under the water (all of their range above it).

const CameraWaterline = preload("res://scripts/camera_waterline.gd")
const WATER_COLUMN_SHADER = preload("res://scripts/fx/water_column.gdshader")
const WATER_SHAFTS_SHADER = preload("res://scripts/fx/water_shafts.gdshader")
const WATER_SHAFT_VOLUME_SHADER = preload("res://scripts/fx/water_shaft_volume.gdshader")
const MARINE_SNOW_SHADER = preload("res://scripts/fx/marine_snow.gdshader")
const LAMP_BEAM_SHADER = preload("res://scripts/fx/lamp_beam.gdshader")
const HULL_SHADER = preload("res://scripts/fx/hull_underwater.gdshader")
const SUN_MAP_SHADER = preload("res://scripts/fx/sun_map.gdshader")
const SUN_SHADE_MASK_SHADER = preload("res://scripts/fx/sun_shade_mask.gdshader")
const WaterVisibility = preload("res://scripts/fx/water_visibility.gd")

enum Quality { LOW, MEDIUM, HIGH }
const QUALITY_SETTING = "bluesim/visuals/quality"
# the effects only BlueSim's own cameras see (not the Ping360's, whose cull mask is layers 1-2)
const FX_LAYER = 1 << 19
# what stands above the water and shows through Snell's window from below (the boats), as well as on its own layers
const ABOVE_WATER_LAYER = 1 << 18
# the quad that writes the sun's depth map (only the map's camera draws it, see sun_map.gdshader)
const SUN_MAP_LAYER = 1 << 17
# the vehicle's meshes, which the sun's depth map of the level leaves out and its own draws
const VEHICLE_LAYER = 1 << 16
# the vehicle's lights, which neither depth map draws
const LIGHTS_LAYER = 1 << 15

# the water's own glow looking level just under the surface (sRGB), as a camera exposed for the water shows clear
# tropical reef water 1-2 m down (a snorkeller's photo: teal, the green a little under the blue, next to no red);
# Godot's fog gets it as it is at the camera's depth
const SCATTER_COLOR = Color(0.045, 0.455, 0.555)
# of the sun's light, how much shows as the bright haze toward it
const SUN_HAZE = 0.6
# water's refractive index, for the way the sunlight goes once in it
const WATER_IOR = 1.33
# the sun's depth map: m across, m of reach along the sunlight, m above the surface (at its corners) it starts from, and
# m from the light's first hit at which a point is in its shade (on top of half a texel)
const SUN_MAP_SPAN = 36.0
const SUN_MAP_REACH = 60.0
const SUN_MAP_ABOVE = 4.0
const SUN_MAP_BIAS = 0.04
# how far the view may go from the level's map's middle before it is drawn again (m)
const SUN_MAP_STRAY = 6.0
# m across the vehicle's map, around the vehicle, and how far it moves (m) or turns (radians) before it is drawn again
const VEHICLE_MAP_SPAN = 3.0
const VEHICLE_MAP_MOVE = 0.005
const VEHICLE_MAP_TURN = 0.005
# the shade the light shafts' volume takes from each map (scripts/fx/sun_shade_mask.gdshader): px across its picture's
# each half; the depths its channels are for (m below the surface; for the vehicle's, below the vehicle) and where the
# shade begins; and m, half the width of its little and of its wide blur
const SHADE_MASK_CELLS = 128
const SHADE_LEVELS = Vector4(1.0, 2.5, 5.0, 9.0)
const SHADE_TOP = 0.0
const SHADE_BLUR = Vector2(0.4, 2.5)
const VEHICLE_SHADE_MASK_CELLS = 32
const VEHICLE_SHADE_LEVELS = Vector4(0.0, 0.3, 0.8, 2.0)
const VEHICLE_SHADE_TOP = -0.3
const VEHICLE_SHADE_BLUR = Vector2(0.08, 0.5)
# the sun's shadows under the water: how fast their penumbra widens with the gap to what casts them (the tangent of the
# half angle the sunlight comes from once the water has spread it, the sun's own disc being a tenth of that), the
# widest it gets (m), and per metre of that gap, and of depth, how much of the shade the water's own light fills in
const SUN_SOFTNESS = 0.04
const SUN_PENUMBRA_MAX = 0.6
const SUN_FILL = 0.03
const SUN_FILL_DEPTH = 0.008
# the small things' contact shadows, up close: looks along the light at medium and at high (0: none)
const CONTACT_TAPS_MEDIUM = 6
const CONTACT_TAPS_HIGH = 8
# at low, Godot's own sun shadows, which have no penumbra that widens: blurred all alike, and lightened, as the water's
# light fills them in (this much of the sun kept in them)
const LOW_SHADOW_BLUR = 2.5
const LOW_SHADOW_OPACITY = 0.75
# m, how far Godot's sun shadows reach while hidden
const HIDDEN_SHADOW_DISTANCE = 0.1
# the sky in Snell's window, by colour: the underwater camera tonemaps with AgX, which shows a saturated sky blue paler
# and greener than the surface camera's linear tonemapping shows it; these make it come out as the sky above the water
# does (measured through each renderer's pipeline, quality low to high: the sky's top colour displays as above the water)
const WINDOW_SKY_GAIN_COMPATIBILITY = Vector3(0.544, 0.530, 1.523)
const WINDOW_SKY_GAIN = Vector3(1.043, 0.681, 1.145)
# how much brighter the sky in Snell's window is than the sky above the water shows, overhead and at the window's rim,
# where the horizon is: the camera under the water is exposed for the water, which is several times darker
const WINDOW_TOP = 1.0
const WINDOW_HORIZON = 3.5
# Snell's window's view of what is above the water: degrees across, and tilted toward the view at most; m above the
# water
const SKY_VIEW_FOV = 140.0
const SKY_VIEW_TILT = 20.0
const SKY_VIEW_HEIGHT = 0.1
# the ripples on the surface's underside (on top of the waves): a seamless picture of their slopes, px across, laid
# twice over, each this many m across and drifting this way (m/s, about the phase speed of its waves); and their rms
# slope along each way (Cox and Munk's for a light breeze of 2-3 m/s)
const RIPPLES_PX = 256
const RIPPLE_TILES = Vector2(2.6, 1.1)
const RIPPLE_DRIFT_A = Vector2(0.21, 0.13)
const RIPPLE_DRIFT_B = Vector2(-0.09, 0.16)
const RIPPLE_SLOPE = 0.1
# how bright the water column pass's caustics are
const CAUSTICS = 1.3
# the light shafts: at low, sheets of light on a grid of this many cells across round the camera
# (scripts/fx/water_shafts.gdshader); from medium up, the shafts as a volume (scripts/fx/water_shaft_volume.gdshader),
# taken in over this many stretches along each view
const SHAFT_CELLS_LOW = 5
const SHAFT_SLICES_MEDIUM = 6
const SHAFT_SLICES_HIGH = 14
# m from the camera where the volume's shafts begin
const SHAFT_NEAR = 1.0
# the picture of the waves' focal points the shafts' pattern comes from: cells across, and pixels across a cell
const SHAFT_SPOTS_CELLS = 8
const SHAFT_SPOTS_CELL_PX = 16
# m, the lamps' beams in the water
const BEAM_LENGTH = 6.0
# how soft the lamps' shadows are (Godot's shadow blur)
const LAMP_SHADOW_BLUR = 1.5
# how much darker the image gets from 5 m to 15 m down
const DEEP_EXPOSURE = 0.8
# the compatibility renderer adds up lights on sRGB values, so the lamps light more there than on Forward+; at quality
# low, with no glow, it draws into an 8-bit buffer as well, which clips them sooner
const COMPATIBILITY_LAMPS = 0.72
const COMPATIBILITY_LAMPS_LOW = 0.45

static var _quality := -1

var camera: Camera3D
var underwater_environment: Environment
var surface_environment: Environment
var quality: int
var water_column: MeshInstance3D
var shafts: MeshInstance3D
var shaft_volume: MeshInstance3D
var snow: MeshInstance3D
var lamps: Array[SpotLight3D] = []
var lamp_colors := {}
var beams: Array[MeshInstance3D] = []
var exposure: float
# what is above the water, for Snell's window: the camera at the surface and its picture, and the water's materials
var sky_view: SubViewport
var sky_camera: Camera3D
var sky_frame := 0
var water_materials: Array[ShaderMaterial] = []
# the sun's depth maps, the level's and the vehicle's; the frames since the level's was drawn, and where around
var sun_map: SubViewport
var vehicle_map: SubViewport
# and the shade the shafts' volume takes from each
var shade_masks := {}
var sun_map_age := 1 << 20
var sun_map_center := Vector3.INF
# where the vehicle was when its map was drawn, and the frames since
var vehicle_map_pose := Transform3D(Basis(), Vector3.INF)
var vehicle_map_age := 0
# the way the sunlight goes in the water
var sun_down := Vector3.DOWN
# the level's suns and their colours as the level set them, their shadows' opacity and reach while hidden, and the
# environment's ambient light
var suns := {}
var sun_shadows := {}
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
	exposure = underwater_environment.tonemap_exposure
	# without the water column pass, Godot's fog alone takes the contrast out, as fast as the water does in the green
	underwater_environment.fog_density = WaterVisibility.fog_density() if quality >= Quality.MEDIUM \
			else WaterVisibility.attenuation().y


func _ready():
	print("underwater look: quality %s on %s, visibility %.1f m" % [Quality.keys()[quality].to_lower(),
			RenderingServer.get_current_rendering_method(), WaterVisibility.metres()])
	if quality >= Quality.MEDIUM:
		water_column = _screen_quad(WATER_COLUMN_SHADER, RenderingServer.MATERIAL_RENDER_PRIORITY_MIN)
		water_column.material_override.set_shader_parameter("crevice_taps", 10 if quality == Quality.HIGH else 6)
		camera.add_child(water_column)
		# a soft bloom round what is brighter than white: the sun in Snell's window, the window itself, the shafts, the
		# lamps. The compatibility renderer also needs glow on to draw into a float buffer and tonemap once at the end
		# like Forward+; without it a pass that reads the screen would tonemap twice
		_bloom(underwater_environment, quality)
	if quality >= Quality.MEDIUM:
		shaft_volume = _screen_quad(WATER_SHAFT_VOLUME_SHADER, 1)
		var slices = SHAFT_SLICES_HIGH if quality == Quality.HIGH else SHAFT_SLICES_MEDIUM
		shaft_volume.material_override.set_shader_parameter("slices", slices)
		shaft_volume.material_override.set_shader_parameter("slice_ends", _slice_ends(slices))
		shaft_volume.material_override.set_shader_parameter("near_begin", SHAFT_NEAR)
		# the shafts' pattern's second layer at high only
		shaft_volume.material_override.set_shader_parameter("layers", 2 if quality == Quality.HIGH else 1)
		camera.add_child(shaft_volume)
	else:
		shafts = _shafts(SHAFT_CELLS_LOW)
		camera.add_child(shafts)
	var spots = _shaft_spots()
	var shafts_material: ShaderMaterial = (shaft_volume if shaft_volume else shafts).material_override
	shafts_material.set_shader_parameter("shaft_spots", spots[0])
	shafts_material.set_shader_parameter("shaft_spots_mean", spots[1])
	if quality >= Quality.MEDIUM:
		_make_sky_view(320 if quality == Quality.HIGH else 256)
		_make_sun_maps(1024 if quality == Quality.HIGH else 512, 256 if quality == Quality.HIGH else 128)
		_keep_vehicle_apart()
	snow = _snow([600, 1500, 3000][quality])
	camera.add_child(snow)
	for lamp in camera.get_parent().get_children():
		if lamp is SpotLight3D and lamp.visible:
			lamps.append(lamp)
			lamp_colors[lamp] = lamp.light_color
			if RenderingServer.get_current_rendering_method() == "gl_compatibility":
				lamp.light_color = lamp.light_color * (COMPATIBILITY_LAMPS_LOW if quality == Quality.LOW else COMPATIBILITY_LAMPS)
			beams.append(_beam(lamp))
			lamp.add_child(beams[-1])
			# soft-edged shadows, as the water scatters their light too; at low, only the first lamp's
			lamp.shadow_blur = LAMP_SHADOW_BLUR
			if quality == Quality.LOW and lamps.size() > 1:
				lamp.set_meta("no_shadow", true)
				lamp.shadow_enabled = false
	# Forward+'s AgX takes more of the colour out than the compatibility renderer's: give some back, so the desktop
	# looks like the web
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		underwater_environment.adjustment_enabled = true
		underwater_environment.adjustment_saturation = 1.2
	_find_suns.call_deferred()
	if shaft_volume:
		_hide_level_god_rays.call_deferred()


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


# where the volume's stretches along a view begin and end (m from the camera): each in front of as much of the water's
# haze as the next, from SHAFT_NEAR to where 0.5 % of it is left, past as far as one sees
static func _slice_ends(slices: int) -> PackedFloat32Array:
	var c = 4.60517 / WaterVisibility.metres()
	var covered = 1.0 - exp(-c * SHAFT_NEAR)
	var ends = PackedFloat32Array()
	ends.resize(17)
	for i in slices + 1:
		var u = covered + (1.0 - covered) * float(i) / slices
		ends[i] = -log(1.0 - u * 0.995) / c
	return ends


# the picture of the waves' focal points for the shafts' pattern (water_shaft_pattern(),
# scripts/fx/water_optics.gdshaderinc), and the mean of its four channels added up: a spot to each of its cells, off
# its middle, as bright as a random share of the brightest, in one of the channels at random (each flares at its own
# pace); it tiles, and has mipmaps for the filtering along the views. The same every time
static func _shaft_spots() -> Array:
	const WIDTH = 0.15
	var size = SHAFT_SPOTS_CELLS * SHAFT_SPOTS_CELL_PX
	var random = RandomNumberGenerator.new()
	random.seed = 360
	var sums = PackedFloat32Array()
	sums.resize(size * size * 4)
	var reach = int(ceil(WIDTH * 3.0 * SHAFT_SPOTS_CELL_PX))
	for cy in SHAFT_SPOTS_CELLS:
		for cx in SHAFT_SPOTS_CELLS:
			var channel = random.randi() % 4
			var spot = (Vector2(cx, cy) + Vector2(0.5, 0.5) + Vector2(random.randf_range(-0.28, 0.28),
					random.randf_range(-0.28, 0.28))) * SHAFT_SPOTS_CELL_PX
			var bright = random.randf_range(0.5, 1.0)
			var w = WIDTH * SHAFT_SPOTS_CELL_PX
			for y in range(int(spot.y) - reach, int(spot.y) + reach + 2):
				for x in range(int(spot.x) - reach, int(spot.x) + reach + 2):
					var r = Vector2(x + 0.5, y + 0.5) - spot
					var i = (posmod(y, size) * size + posmod(x, size)) * 4 + channel
					sums[i] += bright * exp(-r.length_squared() / (w * w))
	var bytes = PackedByteArray()
	bytes.resize(sums.size())
	var total = 0
	for i in sums.size():
		bytes[i] = clampi(roundi(sums[i] * 255.0), 0, 255)
		total += bytes[i]
	var image = Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, bytes)
	image.generate_mipmaps()
	return [ImageTexture.create_from_image(image), float(total) / 255.0 / (size * size)]


# the surface's ripples: a seamless fractal noise as their heights (each octave half as high and twice as fine, so the
# slope is about the same at every scale, as it is over the short waves' range), as a normal map with its mipmaps;
# and the rms of its slopes along each way, to scale them by
static func _ripples() -> Array:
	var noise = FastNoiseLite.new()
	noise.seed = 1729
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 6.0 / RIPPLES_PX
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 2
	noise.fractal_lacunarity = 2.0
	noise.fractal_gain = 0.5
	var image = noise.get_seamless_image(RIPPLES_PX, RIPPLES_PX)
	image.convert(Image.FORMAT_RGBA8)
	image.bump_map_to_normal_map(4.0)
	# over every 7th pixel, enough for the rms
	var sum = 0.0
	var n = 0
	var data = image.get_data()
	for i in range(0, data.size(), 28):
		var z = max(data[i + 2] / 127.5 - 1.0, 0.1)
		sum += pow((data[i] / 127.5 - 1.0) / z, 2) + pow((data[i + 1] / 127.5 - 1.0) / z, 2)
		n += 1
	image.generate_mipmaps()
	return [ImageTexture.create_from_image(image), sqrt(sum / n / 2.0)]


# a cone along the lamp's light, narrow end at the lamp
static func _beam(lamp: SpotLight3D) -> MeshInstance3D:
	var cone = CylinderMesh.new()
	cone.bottom_radius = 0.03
	cone.top_radius = tan(deg_to_rad(lamp.spot_angle) * 0.55) * BEAM_LENGTH
	cone.height = BEAM_LENGTH
	cone.radial_segments = 24
	cone.rings = 6
	cone.cap_top = false
	cone.cap_bottom = false
	var node = MeshInstance3D.new()
	node.mesh = cone
	node.material_override = ShaderMaterial.new()
	node.material_override.shader = LAMP_BEAM_SHADER
	node.material_override.set_shader_parameter("beam_length", BEAM_LENGTH)
	node.material_override.render_priority = 3
	node.layers = FX_LAYER
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# the cylinder's +y (its wide end) along the light's -z
	node.transform = Transform3D(Basis(Vector3.RIGHT, -PI / 2), Vector3(0, 0, -BEAM_LENGTH / 2))
	node.visible = false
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


# a level's own light shafts (the reef's UnderwaterFX/GodRays, levels/baselevel.gd), which the shafts' volume draws
# from medium up, in the sunlight's way down rather than straight down, and shaded by what is in it
func _hide_level_god_rays():
	for rays in get_tree().root.find_children("GodRays", "GeometryInstance3D", true, false):
		rays.visible = false


func _find_suns():
	for sun in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		suns[sun] = sun.light_color
		if quality == Quality.LOW:
			sun.shadow_blur = LOW_SHADOW_BLUR
			sun.shadow_opacity = LOW_SHADOW_OPACITY
	for boat in get_tree().get_nodes_in_group("boats"):
		_shade_hull(boat, quality)
		for shown in boat.find_children("*", "VisualInstance3D", true, false):
			shown.layers |= ABOVE_WATER_LAYER
	# the water's surface, whose underside is Snell's window
	for mesh in get_tree().root.find_children("*", "MeshInstance3D", true, false):
		var material = mesh.material_override
		if material is ShaderMaterial and material.shader and material.shader.resource_path.ends_with("underwater.gdshader") \
				and not material in water_materials:
			water_materials.append(material)
	# the sky in Snell's window is the sky above the water, as blue as the camera sees it out of the water
	var above_sky = surface_environment.sky.sky_material as ProceduralSkyMaterial
	if above_sky:
		var top = above_sky.sky_top_color.srgb_to_linear() * above_sky.sky_energy_multiplier
		var horizon = above_sky.sky_horizon_color.srgb_to_linear() * above_sky.sky_energy_multiplier
		_set_water("sky_top", Vector3(top.r, top.g, top.b))
		_set_water("sky_horizon", Vector3(horizon.r, horizon.g, horizon.b))
		_set_water("sky_curve", above_sky.sky_curve)
		_set_water("sky_gain", WINDOW_SKY_GAIN_COMPATIBILITY if RenderingServer.get_current_rendering_method() == "gl_compatibility" \
				else WINDOW_SKY_GAIN)
	if sky_view:
		_set_water("sky_view", sky_view.get_texture())
	_set_water("window_top", WINDOW_TOP)
	_set_water("window_horizon", WINDOW_HORIZON)
	var ripples = _ripples()
	_set_water("ripples", ripples[0])
	_set_water("ripple_gain", RIPPLE_SLOPE / ripples[1])
	_set_water("ripple_tiles", RIPPLE_TILES)
	_set_water("ripple_drift_a", RIPPLE_DRIFT_A / RIPPLE_TILES.x)
	_set_water("ripple_drift_b", RIPPLE_DRIFT_B / RIPPLE_TILES.y)
	if quality >= Quality.MEDIUM:
		_find_level_caustics()


# a boat's opaque glTF materials (flat colours, no textures) in the hull shader, which lights them under the water;
# what is see-through (the windshield) or textured keeps its own
static func _shade_hull(boat: Node, level: int):
	var shaded = {}
	for mesh in boat.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		for i in mesh.mesh.get_surface_count():
			var material = mesh.get_active_material(i)
			if not material is StandardMaterial3D or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
					or material.albedo_texture != null:
				continue
			if not shaded.has(material):
				var hull = ShaderMaterial.new()
				hull.shader = HULL_SHADER
				hull.resource_name = material.resource_name
				hull.set_shader_parameter("albedo", material.albedo_color)
				hull.set_shader_parameter("roughness", material.roughness)
				hull.set_shader_parameter("metallic", material.metallic)
				hull.set_shader_parameter("specular", material.metallic_specular)
				hull.set_shader_parameter("shimmer", 1.0 if level >= Quality.MEDIUM else 0.0)
				shaded[material] = hull
			mesh.set_surface_override_material(i, shaded[material])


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
	if sky_view:
		_update_sky_view()
	if sun_map:
		_update_sun_maps()


# Godot's own sun shadows, hidden while the view is under the water and the pass draws the sun's shadows: not off (the
# compatibility renderer lights a sun without shadows in another pass, and the scene comes out darker), but clear, and
# drawn over a few cm only, which leaves almost nothing in their pass
func _hide_sun_shadows(hide: bool):
	for sun in suns:
		if not is_instance_valid(sun) or not sun.shadow_enabled or (sun.shadow_opacity == 0.0) == hide:
			continue
		if hide:
			sun_shadows[sun] = [sun.shadow_opacity, sun.directional_shadow_max_distance]
			sun.shadow_opacity = 0.0
			sun.directional_shadow_max_distance = HIDDEN_SHADOW_DISTANCE
		else:
			sun.shadow_opacity = sun_shadows[sun][0]
			sun.directional_shadow_max_distance = sun_shadows[sun][1]


# an orthographic camera looking down along the sunlight in the water, span m across, over a quad that writes how far
# along it the first thing it meets is (the layers it draws are its own, which the quad needs to know it)
func _make_depth_map(map_name: String, size: int, span: float, layers: int) -> SubViewport:
	var map = SubViewport.new()
	map.name = map_name
	map.size = Vector2i(size, size)
	map.msaa_3d = Viewport.MSAA_DISABLED
	map.positional_shadow_atlas_size = 0
	map.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var eye = Camera3D.new()
	eye.projection = Camera3D.PROJECTION_ORTHOGONAL
	eye.size = span
	eye.near = 0.0
	eye.far = SUN_MAP_REACH
	eye.cull_mask = layers
	var env = Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	eye.environment = env
	map.add_child(eye)
	var quad = _screen_quad(SUN_MAP_SHADER, RenderingServer.MATERIAL_RENDER_PRIORITY_MAX)
	quad.layers = SUN_MAP_LAYER
	quad.material_override.set_shader_parameter("map_layers", layers)
	quad.material_override.set_shader_parameter("map_far", SUN_MAP_REACH)
	eye.add_child(quad)
	add_child(map)
	return map


# the sun's two depth maps: the level's, all of it but the vehicle, and the vehicle's, which moves
func _make_sun_maps(size: int, vehicle_size: int):
	sun_map = _make_depth_map("SunDepthMap", size, SUN_MAP_SPAN,
			((1 << 20) - 1) & ~FX_LAYER & ~ABOVE_WATER_LAYER & ~VEHICLE_LAYER & ~LIGHTS_LAYER)
	vehicle_map = _make_depth_map("VehicleSunDepthMap", vehicle_size, VEHICLE_MAP_SPAN, VEHICLE_LAYER | SUN_MAP_LAYER)
	_set_maps("sun_map", sun_map.get_texture())
	_set_maps("vehicle_map", vehicle_map.get_texture())
	if shaft_volume:
		shade_masks[sun_map] = _make_shade_mask(sun_map, SHADE_MASK_CELLS, SHADE_BLUR, "shade")
		shade_masks[vehicle_map] = _make_shade_mask(vehicle_map, VEHICLE_SHADE_MASK_CELLS, VEHICLE_SHADE_BLUR,
				"vehicle_shade")
	_set_maps("sun_map_on", 0.0)
	_set_maps("sun_map_reach", SUN_MAP_REACH)
	var column: ShaderMaterial = water_column.material_override
	column.set_shader_parameter("sun_search_taps", 8 if quality == Quality.HIGH else 6)
	column.set_shader_parameter("sun_filter_taps", 16 if quality == Quality.HIGH else 10)
	column.set_shader_parameter("contact_taps", CONTACT_TAPS_HIGH if quality == Quality.HIGH else CONTACT_TAPS_MEDIUM)
	column.set_shader_parameter("sun_softness", SUN_SOFTNESS)
	column.set_shader_parameter("sun_penumbra_max", SUN_PENUMBRA_MAX)
	column.set_shader_parameter("sun_fill", SUN_FILL)
	column.set_shader_parameter("sun_fill_depth", SUN_FILL_DEPTH)


# the shade the shafts' volume takes from a depth map: a small picture of it blurred (sun_shade_mask.gdshader), drawn
# whenever the map is, after it (it comes after it in the tree), and which the volume finds as prefix + "_mask" and so
# on
func _make_shade_mask(map: SubViewport, cells: int, blur: Vector2, prefix: String) -> SubViewport:
	var mask = SubViewport.new()
	mask.name = map.name + "Shade"
	mask.size = Vector2i(cells * 2, cells)
	mask.disable_3d = true
	mask.transparent_bg = true
	mask.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var rect = ColorRect.new()
	rect.size = Vector2(mask.size)
	rect.material = ShaderMaterial.new()
	rect.material.shader = SUN_SHADE_MASK_SHADER
	rect.material.set_shader_parameter("map", map.get_texture())
	rect.material.set_shader_parameter("map_reach", SUN_MAP_REACH)
	rect.material.set_shader_parameter("blur_small", blur.x)
	rect.material.set_shader_parameter("blur_large", blur.y)
	mask.add_child(rect)
	add_child(mask)
	shaft_volume.material_override.set_shader_parameter(prefix + "_mask", mask.get_texture())
	shaft_volume.material_override.set_shader_parameter(prefix + "_blur", blur.y)
	mask.set_meta("prefix", prefix)
	return mask


# the vehicle is drawn into its own map, every frame, and not into the level's, which is drawn seldom: its meshes on
# their own layer rather than the first, which every camera that shows them draws too
func _keep_vehicle_apart():
	var vehicle = camera.get_parent()
	for shown in vehicle.find_children("*", "VisualInstance3D", true, false):
		_to_vehicle_layer(shown)
	# what it shows only at times (its lamps' glow)
	vehicle.child_entered_tree.connect(_to_vehicle_layer)


# a mesh of the vehicle onto its own layer; a light (its lamps) onto one neither depth map draws: a light that casts
# shadows breaks the picture of a camera whose viewport has no room for them, and they light nothing a map needs
func _to_vehicle_layer(shown: Node):
	if shown is Light3D:
		shown.layers = LIGHTS_LAYER
	elif shown is GeometryInstance3D and shown.layers & 1:
		shown.layers = (shown.layers & ~1) | VEHICLE_LAYER


# a depth map's camera, from above the water down along the sunlight to center, on a whole number of its texels across
# the light (a map shifted by part of a texel would rasterise every edge a little differently, and they would crawl);
# and where the water column pass finds it (uniforms named prefix + "_matrix" and so on)
func _aim_depth_map(map: SubViewport, center: Vector3, down: Vector3, prefix: String):
	var eye: Camera3D = map.get_child(0)
	# its near plane is square to the slanting light, so lower toward the sun's side: high enough that at the map's
	# corners too it is above the water and what stands out of it (it would cut them away, and what is under them would
	# be taken for what shades it)
	var rise = eye.size * 0.7072 * Vector2(down.x, down.z).length() / -down.y
	var start = center - down * ((Globals.surface_altitude + SUN_MAP_ABOVE + rise - center.y) / -down.y)
	var side = Vector3.RIGHT if abs(down.x) < 0.9 else Vector3.FORWARD
	var basis = Basis.looking_at(down, side.cross(down).normalized())
	var texel = eye.size / map.size.x
	var across = Vector2(start.dot(basis.x), start.dot(basis.y))
	var snapped = (across / texel).round() * texel
	start += basis.x * (snapped.x - across.x) + basis.y * (snapped.y - across.y)
	eye.global_transform = Transform3D(basis, start)
	map.render_target_update_mode = SubViewport.UPDATE_ONCE
	_set_maps(prefix + "_matrix", eye.get_camera_projection() * Projection(eye.global_transform.affine_inverse()))
	_set_maps(prefix + "_start", start)
	_set_maps(prefix + "_right", basis.x)
	_set_maps(prefix + "_up", basis.y)
	_set_maps(prefix + "_span", eye.size)
	_set_maps(prefix + "_texel", texel)
	if shade_masks.has(map):
		_draw_shade_mask(shade_masks[map], eye, center)


# a shade mask drawn again, over its map as it is now aimed; the depths its channels are for, the level's below the
# surface, the vehicle's below the vehicle
func _draw_shade_mask(mask: SubViewport, eye: Camera3D, center: Vector3):
	var vehicle = mask == shade_masks.get(vehicle_map)
	var below = Globals.surface_altitude - center.y if vehicle else 0.0
	var levels = (VEHICLE_SHADE_LEVELS if vehicle else SHADE_LEVELS) + Vector4.ONE * below
	var top = (VEHICLE_SHADE_TOP if vehicle else SHADE_TOP) + below
	var material: ShaderMaterial = mask.get_child(0).material
	material.set_shader_parameter("map_start", eye.global_position)
	material.set_shader_parameter("map_right", eye.global_basis.x)
	material.set_shader_parameter("map_up", eye.global_basis.y)
	material.set_shader_parameter("map_down", -eye.global_basis.z)
	material.set_shader_parameter("map_span", eye.size)
	material.set_shader_parameter("shade_levels", levels)
	mask.render_target_update_mode = SubViewport.UPDATE_ONCE
	var prefix: String = mask.get_meta("prefix")
	var volume: ShaderMaterial = shaft_volume.material_override
	volume.set_shader_parameter(prefix + "_matrix",
			eye.get_camera_projection() * Projection(eye.global_transform.affine_inverse()))
	volume.set_shader_parameter(prefix + "_span", eye.size)
	volume.set_shader_parameter(prefix + "_levels", levels)
	volume.set_shader_parameter(prefix + "_top", top)


# a uniform of the sun's depth maps, for the water column pass, which reads them; the shafts' volume reads their shade
# masks, and needs to know only whether they are on
func _set_maps(parameter: String, value):
	water_column.material_override.set_shader_parameter(parameter, value)
	if shaft_volume and parameter == "sun_map_on":
		shaft_volume.material_override.set_shader_parameter(parameter, value)


# while the view is under the water: the level's map around and ahead of it, drawn again every half second at medium
# (a sixth at high) or once the view has gone far from its middle; the vehicle's around the vehicle
func _update_sun_maps():
	var view = camera.get_viewport()
	var eye = view.get_camera_3d() if view else null
	var under = eye != null and eye.global_position.y < Globals.surface_altitude
	_hide_sun_shadows(under)
	var column: ShaderMaterial = water_column.material_override
	if not under:
		sun_map.render_target_update_mode = SubViewport.UPDATE_DISABLED
		vehicle_map.render_target_update_mode = SubViewport.UPDATE_DISABLED
		sun_map_age = 1 << 20
		vehicle_map_pose.origin = Vector3.INF
		_set_maps("sun_map_on", 0.0)
		return
	var down = sun_down if sun_down.y < -0.2 else Vector3.DOWN
	var ahead = -eye.global_basis.z
	var flat = Vector3(ahead.x, 0.0, ahead.z)
	var center = eye.global_position + (flat.normalized() * SUN_MAP_SPAN / 6.0 if flat.length() > 0.01 else Vector3.ZERO)
	sun_map_age += 1
	var stray = Vector2(center.x - sun_map_center.x, center.z - sun_map_center.z).length()
	if sun_map_age >= (10 if quality == Quality.HIGH else 30) or stray > SUN_MAP_STRAY:
		sun_map_age = 0
		sun_map_center = center
		_aim_depth_map(sun_map, center, down, "sun_map")
		_set_maps("sun_map_bias", SUN_MAP_BIAS + SUN_MAP_SPAN / sun_map.size.x * 0.5)
	else:
		sun_map.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if shade_masks:
			shade_masks[sun_map].render_target_update_mode = SubViewport.UPDATE_DISABLED
	# the vehicle's, as soon as it has moved or turned a little (at medium, every other frame at most); while it holds
	# still, as it was
	var vehicle: Node3D = camera.get_parent()
	var moved = vehicle.global_transform.origin.distance_to(vehicle_map_pose.origin) > VEHICLE_MAP_MOVE \
			or vehicle.global_basis.get_rotation_quaternion().angle_to(vehicle_map_pose.basis.get_rotation_quaternion()) > VEHICLE_MAP_TURN
	vehicle_map_age += 1
	if (moved or sun_map_age == 0) and (quality == Quality.HIGH or vehicle_map_age >= 2):
		vehicle_map_age = 0
		vehicle_map_pose = vehicle.global_transform
		_aim_depth_map(vehicle_map, vehicle.global_position, down, "vehicle_map")
	else:
		vehicle_map.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if shade_masks:
			shade_masks[vehicle_map].render_target_update_mode = SubViewport.UPDATE_DISABLED
	_set_maps("sun_map_direction", down)
	# the light the pass takes out where the sun is shaded, and what stays (linear, as Godot lights with them)
	var direct = Vector3.ZERO
	var toward = Vector3.UP
	for sun in suns:
		if is_instance_valid(sun) and sun.is_visible_in_tree():
			var c = suns[sun].srgb_to_linear() * sun.light_energy
			direct = Vector3(c.r, c.g, c.b)
			toward = sun.global_basis.z
			break
	# a light of energy 1 lights a surface facing it pi times as much as an ambient light of energy 1 does
	var ambient = underwater_environment.ambient_light_color.srgb_to_linear() * underwater_environment.ambient_light_energy / PI
	column.set_shader_parameter("sun_direct", direct)
	column.set_shader_parameter("sun_toward", toward)
	column.set_shader_parameter("ambient_light", Vector3(ambient.r, ambient.g, ambient.b))
	_set_maps("sun_map_on", 1.0)


# a camera just above the water, looking up, that draws only what stands above it (ABOVE_WATER_LAYER) over a clear
# background, which the water's underside composites over the sky it paints in Snell's window. Wide (140 degrees) and
# tilted toward where the view looks, up to just above the horizon; its picture covers the window but its rim, where
# the painted sky alone shows. The sun is on the level's layers, not this camera's, so it draws no shadow map of its
# own: what it shows is lit by the sky's even light and, for the boats, the sun their hull shader adds
func _make_sky_view(size: int):
	sky_view = SubViewport.new()
	sky_view.name = "AboveWaterView"
	sky_view.size = Vector2i(size, size)
	sky_view.transparent_bg = true
	sky_view.msaa_3d = Viewport.MSAA_DISABLED
	sky_view.positional_shadow_atlas_size = 0
	sky_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	sky_camera = Camera3D.new()
	sky_camera.cull_mask = ABOVE_WATER_LAYER
	sky_camera.fov = SKY_VIEW_FOV
	sky_camera.near = 0.05
	sky_camera.far = 150.0
	var env = Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.85, 1.0)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	sky_camera.environment = env
	sky_view.add_child(sky_camera)
	add_child(sky_view)


func _update_sky_view():
	var view = camera.get_viewport()
	var eye = view.get_camera_3d() if view else null
	var looking = eye != null and eye.global_position.y < Globals.surface_altitude \
			and -eye.global_basis.z.y > -0.15 and eye.global_position.y > Globals.surface_altitude - 60.0
	if not looking:
		sky_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_set_water("sky_view_on", 0.0)
		return
	sky_frame += 1
	if quality < Quality.HIGH and sky_frame % 2 == 0 and sky_frame > 1:
		sky_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	var ahead = -eye.global_basis.z
	var flat = Vector3(ahead.x, 0.0, ahead.z)
	var up = Vector3.UP
	if flat.length() > 0.05:
		up = up.rotated(flat.normalized().cross(Vector3.UP).normalized(), -deg_to_rad(SKY_VIEW_TILT) * clamp(flat.length() * 1.5, 0.0, 1.0))
	var at = Vector3(eye.global_position.x, Globals.surface_altitude + SKY_VIEW_HEIGHT, eye.global_position.z)
	sky_camera.global_transform = Transform3D(Basis.looking_at(up, flat.normalized() if flat.length() > 0.05 else Vector3.FORWARD), at)
	sky_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var to_view = sky_camera.get_camera_projection() * Projection(sky_camera.global_transform.affine_inverse())
	_set_water("sky_view_matrix", to_view)
	_set_water("sky_view_on", 1.0)


func _set_water(parameter: String, value):
	for material in water_materials:
		material.set_shader_parameter(parameter, value)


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
	sun_down = sun_direction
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
	_set_lamps()
	# a camera that does not adapt all the way: a little darker deeper down
	env.tonemap_exposure = exposure * lerp(1.0, DEEP_EXPOSURE, smoothstep(5.0, 15.0, depth))
	if water_column:
		water_column.material_override.set_shader_parameter("buffer_exposure", env.tonemap_exposure)
	# without the water column pass, Godot's own glow toward the sun
	env.fog_sun_scatter = 0.15 if quality == Quality.LOW else 0.0
	RenderingServer.global_shader_parameter_set("water_surface_y", Globals.surface_altitude)
	RenderingServer.global_shader_parameter_set("water_absorption", WaterVisibility.absorption())
	RenderingServer.global_shader_parameter_set("water_column_extinction", WaterVisibility.column_extinction())
	RenderingServer.global_shader_parameter_set("water_fog_density", WaterVisibility.fog_density() if env.fog_enabled else 0.0)
	RenderingServer.global_shader_parameter_set("water_visibility", WaterVisibility.metres())
	var fog = env.fog_light_color.srgb_to_linear() * env.fog_light_energy
	RenderingServer.global_shader_parameter_set("water_fog_color", Vector3(fog.r, fog.g, fog.b))
	if quality == Quality.LOW:
		# without the water column pass, the light everything gets is the light at the camera's depth
		env.ambient_light_color = _tinted(ambient_color, left)
		for sun in suns:
			if is_instance_valid(sun):
				sun.light_color = _tinted(suns[sun], left)


# the vehicle's lamps, as one light for the water shaders, and their beams while they are on
func _set_lamps():
	var position = Vector3.ZERO
	var direction = Vector3.ZERO
	var color = Color(0, 0, 0)
	var cone = 0.5
	var reach = 10.0
	for lamp in lamps:
		position += lamp.global_position / lamps.size()
		direction += -lamp.global_basis.z
		color += lamp_colors[lamp].srgb_to_linear() * lamp.light_energy
		cone = cos(deg_to_rad(lamp.spot_angle))
		reach = lamp.spot_range
	for beam in beams:
		beam.visible = color.get_luminance() > 0.001
	RenderingServer.global_shader_parameter_set("water_lamp_position", position)
	RenderingServer.global_shader_parameter_set("water_lamp_direction", direction.normalized() if direction else Vector3.FORWARD)
	RenderingServer.global_shader_parameter_set("water_lamp_cone", cone)
	RenderingServer.global_shader_parameter_set("water_lamp_range", reach)
	RenderingServer.global_shader_parameter_set("water_lamp_color", Vector3(color.r, color.g, color.b))


# the way light going toward `toward` (down, from the air) goes on in the water
static func _refracted(toward: Vector3) -> Vector3:
	var across = Vector2(toward.x, toward.z) / WATER_IOR
	var down = sqrt(max(1.0 - across.length_squared(), 0.0))
	return Vector3(across.x, -down, across.y)


static func _light_at_depth(depth: float) -> Vector3:
	var k = WaterVisibility.column_extinction()
	return Vector3(exp(-k.x * depth), exp(-k.y * depth), exp(-k.z * depth))


static func _tinted(color: Color, by: Vector3) -> Color:
	var linear = color.srgb_to_linear()
	return Color(linear.r * by.x, linear.g * by.y, linear.b * by.z).linear_to_srgb()


# the other cameras in the vehicle camera's view that have no environment of their own (BlueSim's third-person camera),
# by which side of the surface they are on, and as far as one sees there
func _share_with_other_cameras():
	var view = camera.get_viewport()
	var other = view.get_camera_3d() if view else null
	if other == null or other == camera or not other.is_in_group("cameras"):
		return
	if other.environment != null and other.environment != underwater_environment and other.environment != surface_environment:
		return
	var above = other.global_position.y > Globals.surface_altitude
	other.environment = surface_environment if above else underwater_environment
	if not other.has_meta("far_above_water"):
		other.set_meta("far_above_water", other.far)
	var far_above = other.get_meta("far_above_water")
	other.far = far_above if above else min(far_above, WaterVisibility.far())
