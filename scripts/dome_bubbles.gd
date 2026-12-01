extends GPUParticles3D
# Bubbles from the thrusters' wash that land on the camera's dome and stay there however the vehicle moves, growing a
# little, until they creep and slide along it, up with their buoyancy or out with the water going past, and come off it
# to rise as free bubbles in the water (scripts/fx/dome_bubble_life.gdshader)

const BUBBLE_SHADER = preload("res://scripts/fx/dome_bubble.gdshader")
const LIFE_SHADER = preload("res://scripts/fx/dome_bubble_life.gdshader")
const DOME_DISTANCE = 0.055  # m, from the camera, just past its near plane
const RADIUS = 0.00325  # m, of the biggest bubble before its scale
const SUN_ENERGY = 0.75  # the sun's light_energy at which the glints are as bright as the shader draws them
const SUN_SEARCH_INTERVAL = 1.0  # s, between searches for the sun while there is none
const FLOW_SMOOTHING = 0.15  # s, over which the camera's velocity is followed, for the water going past the dome

# the scene's sun, which the glints are of, searched for again if it goes
var _sun: DirectionalLight3D
var _sun_search_wait := 0.0  # s, until the next search for the sun
var _last_position := Vector3.INF
var _flow := Vector3.ZERO  # m/s, the water's velocity past the camera


func _init():
	name = "DomeBubbles"
	process_material = ShaderMaterial.new()
	process_material.shader = LIFE_SHADER
	process_material.set_shader_parameter("dome_distance", DOME_DISTANCE)
	process_material.set_shader_parameter("radius", RADIUS)
	var material = ShaderMaterial.new()
	material.shader = BUBBLE_SHADER
	# after the water and the light shafts (priority 1), which are further away
	material.render_priority = 2
	material.set_shader_parameter("surface_altitude", Globals.surface_altitude)
	# the shader turns it to face the camera and draws the bubble's sphere on it
	draw_pass_1 = QuadMesh.new()
	draw_pass_1.size = Vector2(2 * RADIUS, 2 * RADIUS)
	draw_pass_1.material = material
	# in the camera's frame, which the shader moves the free ones in against the camera's motion
	local_coords = true
	# a step every frame, at the camera's transform that frame
	fixed_fps = 0
	interpolate = false
	amount = 80
	# longer than a bubble stays on the dome and then rises in view
	lifetime = 10.0
	emitting = false


func _process(delta):
	_follow_camera(delta)
	var material = draw_pass_1.material as ShaderMaterial if draw_pass_1 else null
	if not material or not is_visible_in_tree():
		return
	# the camera's underwater fog, as thick as the water's visibility makes it, kept as it was while the camera is out
	# of the water, where the shader hides the bubbles
	var camera = get_parent() as Camera3D
	if camera and camera.environment and camera.environment.fog_enabled:
		material.set_shader_parameter("fog_density", camera.environment.fog_density)
	if not is_instance_valid(_sun):
		_sun_search_wait -= delta
		if _sun_search_wait <= 0:
			_sun = _find_sun()
			# straight away when a found sun goes, otherwise not every frame
			_sun_search_wait = 0.0 if _sun else SUN_SEARCH_INTERVAL
	var direction = Vector3.UP
	var colour = Vector3.ONE
	if _sun and _sun.is_visible_in_tree():
		direction = _sun.global_transform.basis.z.normalized()
		var energy = clamp(_sun.light_energy / SUN_ENERGY, 0.0, 2.0)
		# its hue, as white as it can be, so a tinted sun does not dim the glints
		var hue = Vector3(_sun.light_color.r, _sun.light_color.g, _sun.light_color.b)
		var peak = max(hue.x, hue.y, hue.z)
		colour = hue / peak * energy if peak > 0.0 else Vector3.ZERO
	material.set_shader_parameter("light_direction", direction)
	material.set_shader_parameter("light_colour", colour)


# where the camera is this frame, and how fast the water goes past it
func _follow_camera(delta: float):
	var at = global_transform
	if _last_position.is_finite() and delta > 0.0:
		var velocity = (at.origin - _last_position) / delta
		_flow = _flow.lerp(-velocity, 1.0 - exp(-delta / FLOW_SMOOTHING))
	_last_position = at.origin
	process_material.set_shader_parameter("camera_transform", Projection(at))
	process_material.set_shader_parameter("to_camera", Projection(at.affine_inverse()))
	process_material.set_shader_parameter("water_flow", _flow)


# the first sun shining in the scene, if there is one
func _find_sun() -> DirectionalLight3D:
	for light in get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		if light.is_visible_in_tree():
			return light
	return null


# intensity is how much air the thrusters are taking in, from 0 to 1
func blow(intensity: float):
	emitting = intensity >= 0.05
	if emitting:
		amount_ratio = min(intensity * 2, 1)
