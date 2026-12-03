extends Node
## Test harness (not part of the game): the reef level with the ROV held still, screenshots from the ROV camera and from a
## free camera behind it at fixed poses (shallow, mid depth, at the reef, over the seabed, looking up at the surface, above
## the water looking down, the ROV lights in a darker spot, looking up at the support boat from beside it, close to
## the coral's gaps and overhangs, and down at the boat's shadow on the sand), shots of shadows (the boat's on the sand
## from beside it and from far off, the ROV's from a free camera above it, under rock overhangs, the lamps at depth), how
## far the view goes (a black and a white post on open sand 10, 20 and 30 m ahead of the ROV camera, with where they are
## on the image, `VISUALS target ...`, for their contrast), the
## sky through Snell's window from just under the surface and the sky above the water, the water as in a snorkeller's
## photo of a clear reef (1.5 m down toward the reef, 12 degrees up and level), the light shafts (looking up
## toward the sun at three depths, the darker column under the boat, a long level view to the visibility, and a short
## sequence of frames 0.1 s apart as they wander and flicker with the waves), the bubbles a ventilating thruster blows
## onto the camera's dome for 2.5 s and over the seconds after (frames 0.4 s apart with the ROV held still, 30 degrees
## up, the same again 0.05 s apart from 4.75 s on as some come off and rise, then 0.25 s apart level with it going forward
## once the blowing stops, the same bubbles each run), a short sequence of consecutive frames while the camera glides over
## shadows (for the shimmer of shadow edges), then the average frame time over a few seconds at one pose, also with the
## dome covered in bubbles; the fish schools (scripts/fx/fish_schools.gd, started again with a fixed seed for each):
## the damselfish over the reef from 3.5 m off, a close-up of a few of them, and the vehicle driving at 0.8 m/s into
## the fusiliers' school, frames 0.5 s apart from the vehicle camera with a free camera beside and above after each, as
## they flee, split round it and close up behind; and the frame time with a school in view. Prints VISUALS lines
## (`VISUALS shot NAME ...` once each image is on screen, `VISUALS fps=...`).
## For repeatable images run it with `--fixed-fps 60`, so the shaders' TIME and the particles advance by the same step
## every frame, and every pose waits a fixed number of frames.
## Args after `--`: out=DIR (default user://visuals; native only, the web driver takes its own screenshots), hold=S (stop
## drawing and wait S real seconds after each shot, for screenshots taken by a web driver), only=NAME[,NAME] (just
## those poses), freeenv=world (the free camera shows the level's WorldEnvironment, like BlueSim's third-person camera,
## instead of the ROV camera's environment), nofps (skip the frame time measurement), fps_s=S (measure for S s, default 3),
## glide=N (frames in the shimmer sequence, default 36; 0 skips it), shafts=N (frames in the shafts' sequence, default 8;
## 0 skips it), bubbles=N (frames in the dome bubbles' sequence with the ROV still, default 15; 0 skips both),
## fishshots=N (frames in the fish's flee sequence, default 10; 0 skips the fish poses). fish=N is the schools' own.
## only=fish_video: the fish in real time for a screencast (run it without --fixed-fps, hold=0), no shots, a
## `VISUALS mark NAME` line as each part starts and the schools' per-frame `FISHLOG` lines (scripts/fx/fish_schools.gd),
## timed from it; videoshots=S[,S...] (natively) saves each part's frame S seconds after its mark (out/NAME_at_S.png).
var rov: RigidBody3D
var cam: Camera3D
var ext: Camera3D
var level: Node
var out := "user://visuals"
var hold_s := 0.0
var only: PackedStringArray = []
# only=fish_video, natively: seconds after each part's mark at which to save its frame (out/NAME_at_S.png)
var video_shots: Array = []
var free_world_env := false
var measure_fps := true
var fps_s := 3.0
var glide_frames := 36
var shaft_frames := 8
var bubble_frames := 15
var fish_frames := 10
var bubbles: GPUParticles3D
var blower: Blower
var moving := Vector3.ZERO  # m/s, the ROV going along, for the moving bubbles' sequence
var gliding := false
var hold: Transform3D
var holding := false
var cam_offset: Vector3
var web := OS.has_feature("web")

const SETTLE_FRAMES = 150  # after moving the ROV: the particles it carries re-emitted around it, the shadows updated
const FREE_FRAMES = 12  # after switching to the free camera at the same pose
const CREVICE = Vector3(-4.3, -1.7, -5.2)
const CREVICE_YAW = 128.0
# the visibility shots: the ROV camera 1.2 m over the flat sand at z 3 (about -4.0 from x -34 to 34), level along +x,
# at a black and a white post (1 m wide, 3 m tall, 1.8 m apart) these many metres ahead
const VISIBILITY_FROM = Vector3(-26.0, -2.8, 3.0)
const VISIBILITY_TARGETS = [10, 20, 30]
const POST_SIZE = Vector3(1.0, 3.0, 1.0)
const POST_GAP = 1.8
# the light shafts: the sun, seen from in the water, at yaw -65 (toward +x+z), 70 degrees up
const SUN_YAW = -65.0
# the photo-matching shots: where from, and which way
const MATCH_FROM = Vector3(-14.0, 2.03, -10.0)
const MATCH_YAW = 12.0
# the dome bubbles' sequences: 1.5 m down, toward the work pad and the wreck, blown on for this long
const BUBBLES_FROM = Vector3(-6.0, 2.03, 0.0)
const BUBBLES_BLOW_S = 2.5
const BUBBLES_SEED = 7
# the fish schools' seed, for the fish poses; the poses: name, the ROV camera, what it looks at and where the school
# is put (the damselfish live round (5.1, -7.9) at the reef's east end, the fusiliers round (2, 1) over the sand),
# which school; where the vehicle starts its drive into the fusiliers, heading +x
const FISH_SEED = 11
const FISH_POSES = [["fish_reef", Vector3(2.6, -0.2, -4.8), Vector3(4.6, -0.6, -7.0), "chromis"],
		["fish_close", Vector3(3.9, -0.7, -6.4), Vector3(4.7, -0.9, -7.4), "chromis"]]
const FISH_FLEE_FROM = Vector3(-3.0, -1.3, 1.0)
# where the fusiliers are put for the drive, 5 m ahead of it
const FISH_FLEE_SCHOOL = Vector3(2.0, -1.3, 1.0)


# keeps the thrusters' bubbles blowing onto the dome while on, after the vehicle's own physics step, which stops them
# when its thrusters take in no air
class Blower:
	extends Node
	var bubbles: GPUParticles3D
	var on := false

	func _init(dome_bubbles: GPUParticles3D):
		bubbles = dome_bubbles
		process_physics_priority = 100

	func _physics_process(_delta):
		if on:
			bubbles.blow(1.0)


func _enter_tree():
	if not Globals.active_level:
		ProjectSettings.load_resource_pack("res://levels/reef.pck")
		Globals.active_level = "res://custom_level.tscn"
		Globals.active_vehicle = "bluerovheavy"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("out="): out = a.substr(4)
		if a.begins_with("hold="): hold_s = float(a.substr(5))
		if a.begins_with("only="): only = a.substr(5).split(",")
		if a == "freeenv=world": free_world_env = true
		if a == "nofps": measure_fps = false
		if a.begins_with("fps_s="): fps_s = float(a.substr(6))
		if a.begins_with("glide="): glide_frames = int(a.substr(6))
		if a.begins_with("shafts="): shaft_frames = int(a.substr(7))
		if a.begins_with("bubbles="): bubble_frames = int(a.substr(8))
		if a.begins_with("fishshots="): fish_frames = int(a.substr(10))
		if a.begins_with("videoshots="): video_shots = Array(a.substr(11).split(",")).map(func(v): return float(v))
	if not web:
		DirAccess.make_dir_recursive_absolute(out)


func _ready():
	process_priority = 1000
	var base = load("res://levels/baselevel.tscn").instantiate()
	add_child(base)
	await get_tree().process_frame
	await get_tree().process_frame
	rov = get_tree().get_first_node_in_group("vehicles")
	rov.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC; rov.freeze = true
	cam = rov.get_node("Camera3D")
	cam_offset = rov.global_transform.affine_inverse() * cam.global_position
	bubbles = cam.get_node_or_null("DomeBubbles")
	if bubbles:
		blower = Blower.new(bubbles)
		add_child(blower)
	level = base.get_node_or_null("custom_level")
	print("VISUALS renderer=%s driver=%s adapter=%s delta=%.5f surface=%.3f size=%s" % [RenderingServer.get_current_rendering_method(),
		RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name(), get_process_delta_time(),
		Globals.surface_altitude, get_viewport().get_visible_rect().size])
	_describe()
	ext = Camera3D.new()
	ext.name = "VisualsFreeCamera"
	ext.fov = 70; ext.near = 0.05; ext.far = 300
	cam.get_parent().get_parent().add_child(ext)
	await _run()
	print("VISUALS done")
	get_tree().quit()


# what the views are made of, for the survey: the environments of the ROV camera and of the level, and the lights
func _describe():
	for e in [["rov_camera", cam.environment], ["world", get_viewport().world_3d.environment]]:
		var env: Environment = e[1]
		if env == null:
			print("VISUALS env %s none" % e[0]); continue
		print("VISUALS env %s path=%s bg=%d tonemap=%d exposure=%.2f glow=%s/%.2f fog=%s density=%.3f height=%.2f/%.3f color=%s ambient=%d/%s/%.2f sdfgi=%s volfog=%s" % [
			e[0], env.resource_path, env.background_mode, env.tonemap_mode, env.tonemap_exposure, env.glow_enabled, env.glow_intensity,
			env.fog_enabled, env.fog_density, env.fog_height, env.fog_height_density, env.fog_light_color, env.ambient_light_source,
			env.ambient_light_color, env.ambient_light_energy, env.sdfgi_enabled, env.volumetric_fog_enabled])
	var root_cam = get_viewport().get_camera_3d()
	print("VISUALS root_viewport_camera=%s disable_3d=%s" % [root_cam.get_path() if root_cam else "none", get_viewport().disable_3d])
	for l in get_tree().root.find_children("*", "Light3D", true, false):
		if l.is_visible_in_tree():
			print("VISUALS light %s %s energy=%.3f shadow=%s bias=%.3f normal_bias=%.2f blur=%.2f opacity=%.2f size=%.3f" % [l.name,
				l.get_class(), l.light_energy, l.shadow_enabled, l.shadow_bias, l.shadow_normal_bias, l.shadow_blur, l.shadow_opacity,
				l.light_size if not l is DirectionalLight3D else l.light_angular_distance])
		if l is DirectionalLight3D and l.is_visible_in_tree():
			print("VISUALS sun %s dir=%s mode=%d max_distance=%.1f splits=%.2f/%.2f/%.2f blend=%s fade=%.2f pancake=%.1f" % [l.name,
				-l.global_basis.z, l.directional_shadow_mode, l.directional_shadow_max_distance, l.directional_shadow_split_1,
				l.directional_shadow_split_2, l.directional_shadow_split_3, l.directional_shadow_blend_splits,
				l.directional_shadow_fade_start, l.directional_shadow_pancake_size])
	var s = "rendering/lights_and_shadows/"
	print("VISUALS shadow_settings directional_size=%s soft_directional=%s positional_soft=%s atlas=%s 16bits=%s" % [
		ProjectSettings.get_setting(s + "directional_shadow/size"), ProjectSettings.get_setting(s + "directional_shadow/soft_shadow_filter_quality"),
		ProjectSettings.get_setting(s + "positional_shadow/soft_shadow_filter_quality"), ProjectSettings.get_setting(s + "positional_shadow/atlas_size"),
		ProjectSettings.get_setting(s + "directional_shadow/16_bits")])


# the ROV camera at pos, looking along yaw (degrees, 0 = +x, 90 = -z) and pitch (degrees, up positive)
func _place(name: String, pos: Vector3, yaw_deg: float, pitch_deg: float):
	# the ROV's forward is its +z, so turn it a quarter less than the camera's heading
	var b = Basis.from_euler(Vector3(deg_to_rad(-pitch_deg), deg_to_rad(yaw_deg + 90), 0), EULER_ORDER_YXZ)
	hold = Transform3D(b, pos - b * cam_offset)
	holding = true
	rov.global_transform = hold
	rov.set("camera_tilt", 0.0)
	ext.current = false
	cam.current = true
	print("VISUALS pose %s pos=%s yaw=%.1f pitch=%.1f depth=%.2f" % [name, pos, yaw_deg, pitch_deg, Globals.surface_altitude - pos.y])


# a free camera 2.5 m behind and 0.8 m above the ROV camera, looking at a point 6 m ahead of it, so the ROV is in view
func _free_behind():
	var fwd = -cam.global_basis.z
	var flat = Vector3(fwd.x, 0, fwd.z)
	flat = flat.normalized() if flat.length() > 0.1 else Vector3(1, 0, 0)
	ext.global_position = cam.global_position - flat * 2.5 + Vector3(0, 0.8, 0)
	ext.look_at(cam.global_position + fwd * 6.0, Vector3.UP if abs(fwd.y) < 0.95 else flat)
	ext.environment = null if free_world_env else cam.environment
	ext.current = true


# the free camera at `at`, looking at `target` (world)
func _free_at(at: Vector3, target: Vector3):
	ext.global_position = at
	ext.look_at(target, Vector3.UP)
	ext.environment = null if free_world_env else cam.environment
	ext.current = true


func _lights(on: bool):
	rov.set_spotlights_energy(4.5 if on else 0.0)
	rov.get_node("scatterlight").light_energy = 0.0225 if on else 0.0
	for g in rov.light_glows:
		if on and g.get_parent() == null: rov.add_child(g)
		if not on and g.get_parent() != null: rov.remove_child(g)


func _physics_process(_delta):
	if holding:
		rov.global_transform = hold
		rov.linear_velocity = Vector3.ZERO; rov.angular_velocity = Vector3.ZERO


func _restart_particles():
	for p in rov.find_children("*", "GPUParticles3D", true, false):
		if p.emitting: p.restart()


func _wait(frames: int):
	for i in frames: await get_tree().process_frame


func _shot(name: String, frames: int):
	await _wait(frames)
	await RenderingServer.frame_post_draw
	var c: Camera3D = ext if ext.current else cam
	var p = out.path_join(name + ".png")
	if not web:
		get_viewport().get_texture().get_image().save_png(p)
	if hold_s > 0:
		# keep this image on the canvas while the driver takes its screenshot
		RenderingServer.render_loop_enabled = false
	print("VISUALS shot ", name, " file=", "" if web else p, " frame=%d cam=%s cam_y=%.3f depth=%.3f at=%s" % [Engine.get_process_frames(), c.name,
		c.global_position.y, Globals.surface_altitude - c.global_position.y, c.global_position])
	if hold_s > 0:
		var t = Time.get_ticks_msec() + int(hold_s * 1000)
		while Time.get_ticks_msec() < t: await get_tree().process_frame
		RenderingServer.render_loop_enabled = true


# free_from/free_to: where the free camera is and what it looks at, relative to the ROV camera (world axes); by default
# behind and above it (_free_behind)
func _pose(name: String, pos: Vector3, yaw: float, pitch: float, settle := SETTLE_FRAMES, free_from := Vector3.INF, free_to := Vector3.ZERO):
	if only.size() and not name in only:
		return
	_place(name, pos, yaw, pitch)
	await get_tree().physics_frame
	_restart_particles()
	await _shot("rov_" + name, settle)
	if free_from.is_finite():
		_free_at(pos + free_from, pos + free_to)
	else:
		_free_behind()
	await _shot("free_" + name, FREE_FRAMES)


func _run():
	var s = Globals.surface_altitude  # 3.53; the sand around the spawn is at about -4, so the water is ~7.5 m deep
	_lights(false)
	# 1.5 m down, level, toward the work pad and the wreck
	await _pose("shallow_h", Vector3(-6, s - 1.5, 0), 0, 0, SETTLE_FRAMES + 60)
	# 4 m down, level, across the reef toward the wreck
	await _pose("mid_h", Vector3(-4, s - 4.0, -6), 35, 0)
	# 1.4 m over the sand, at the coral heads a few metres ahead
	await _pose("reef", Vector3(-4, -2.6, -6), 35, -5)
	# 1.4 m over the work pad, pitched down at it
	await _pose("seabed_down", Vector3(2.0, -2.6, -3.0), 20, -30)
	# 3 m down, steeply up at the surface and the sun's side
	await _pose("up", Vector3(-2, s - 3.0, 2), 25, 70)
	# 0.4 m above the water, looking down into it, toward the boat (the lens drops from coming out dry first)
	if not only.size() or "above_down" in only:
		await _pose("above_down", Vector3(-1.0, s + 0.4, 3.0), 180, -30, 480)
	# the ROV lights, in the deepest corner (sand at ~-7.4, 11 m down), pitched down at the slope; off, then on
	await _pose("deep_lights_off", Vector3(33, -6.0, 33), -135, -25)
	_lights(true)
	await _pose("deep_lights_on", Vector3(33, -6.0, 33), -135, -25)
	_lights(false)
	# the free camera with the level's WorldEnvironment (what BlueSim's third-person camera shows), mid depth
	if not only.size() or "worldenv_mid" in only:
		_place("worldenv_mid", Vector3(-4, s - 4.0, -6), 35, 0)
		await _wait(SETTLE_FRAMES)
		_free_behind()
		ext.environment = null
		await _shot("free_worldenv_mid", FREE_FRAMES)
	# 1.8 m down beside the support boat (5.9 m long, across x from -11 to -5 at z 0.6), 40 degrees up at it, so its
	# hull is seen from below and what is above the water near the rim of Snell's window
	await _pose("up_boat", Vector3(-6.5, s - 1.8, 3.8), 110, 40)
	# 1.2 m from the coral heads and table corals of the reef, a little above them and looking down into the gaps
	# between them, where their overhangs shade the sand
	await _pose("crevice", CREVICE, CREVICE_YAW, -22)
	# 2.5 m over the sand beside the boat, down at the shadow the boat casts on it
	await _pose("seabed_hull", Vector3(-5.5, -1.0, 2.5), 130, -28)
	# shadows. The sun comes down from +x+z; in the water it goes (-0.15, -0.94, -0.32), so a shadow lies 0.17 m toward
	# -x and 0.34 m toward -z per metre its caster is above the sand. The boat's shadow on the sand from beside it, low,
	# with the shadow's sides at a few metres; the free camera high above, the whole shadow at once
	await _pose("boat_shadow", Vector3(-4.0, -2.4, -0.2), 172, -18, SETTLE_FRAMES, Vector3(2.0, 3.0, 4.0), Vector3(-6.0, -1.8, -2.5))
	# the ROV 1.2 m over the open sand past the work pad; the free camera up and to the sun's side, down at it and its
	# shadow
	await _pose("rov_shadow", Vector3(4.0, -2.9, 5.5), 200, -20, SETTLE_FRAMES, Vector3(1.6, 1.5, 2.2), Vector3(-0.2, -1.1, -0.4))
	# a metre over the reef's ridge, at the flat rocks stacked on it and the shade under their overhangs
	await _pose("overhang", Vector3(-3.2, -2.0, -6.8), 90, -10, SETTLE_FRAMES, Vector3(1.8, 0.6, 0.2), Vector3(-0.2, -0.4, -2.2))
	# level over the sand, toward the boat's shadow 15 m off, in the haze
	await _pose("far_haze", Vector3(1.7, -3.0, -1.1), 155, -4)
	# the lamps, 7 m down a metre from the coral heads; the free camera beside them, at the shadows they cast
	_lights(true)
	await _pose("lamp_deep", Vector3(-1.8, -3.1, -4.6), 160, -18, SETTLE_FRAMES, Vector3(1.8, 0.6, 0.6), Vector3(-1.8, -1.0, -1.0))
	_lights(false)
	# how far the view goes: a black and a white post on open sand, 10, 20 and 30 m ahead
	for d in VISIBILITY_TARGETS:
		await _target("vis_%d" % d, d)
	# the sky through Snell's window from 0.4 m under the surface, 35 degrees up toward the boat (the free camera a little
	# deeper, behind); then the camera out of the water, 0.5 m above it, the same way 15 degrees up: the sky above it
	await _pose("sky_lookup", Vector3(-3.0, s - 0.4, 3.5), 170, 35, SETTLE_FRAMES, Vector3(1.5, -0.5, 1.5), Vector3(-3.0, 1.2, -1.0))
	if not only.size() or "sky_above" in only:
		await _pose("sky_above", Vector3(-3.0, s + 0.5, 3.5), 170, 15, 480)
	# the look of the water as in a snorkeller's photo of a clear reef: 1.5 m down, over the sand toward the reef, its
	# rocks at the lower right, 12 degrees up (the surface's underside across the top, the blue below it) and level;
	# without the tether, which the photo has none of and which runs across the view from here to the boat
	_tether_visible(false)
	await _pose("match_up", MATCH_FROM, MATCH_YAW, 12)
	await _pose("match_level", MATCH_FROM, MATCH_YAW, 0)
	_tether_visible(true)
	await _shafts()
	await _bubbles()
	await _fish()
	await _fish_video()
	if glide_frames > 0 and (not only.size() or "glide" in only):
		await _glide()
	if measure_fps:
		await _fps()


# shows or hides the tether's meshes (what draws it only; it goes on being simulated)
func _tether_visible(on: bool):
	for n in get_tree().root.find_children("*", "MeshInstance3D", true, false):
		var p = n.get_parent()
		if p and p.get_script() and "tether" in p.get_script().resource_path:
			n.visible = on


# the light shafts: looking up toward the sun 1.5, 4 and 6.5 m down over the open sand by the work pad; beside the
# boat, 3 m down, level across the column of water its hull shades (the free camera further off, the boat and the column
# under it in view); level along the open sand 3 m down, as far as one sees; behind the boat's stern and beside its
# hull, up at it and the column under it; then a sequence of the ROV camera's frames
# 6 frames (0.1 s) apart at mid depth, a little up across the shafts, as they wander and flicker
func _shafts():
	var s = Globals.surface_altitude
	for depth in [1.5, 4.0, 6.5]:
		await _pose("shafts_up_%d" % int(depth * 10), Vector3(3.0, s - depth, 4.0), SUN_YAW, 55,
				SETTLE_FRAMES, Vector3(-2.0, -0.5, 2.0), Vector3(1.0, 2.0, -1.0))
	await _pose("shafts_boat", Vector3(-1.5, s - 3.0, 5.5), 145, 8, SETTLE_FRAMES, Vector3(5.0, -1.0, 4.0), Vector3(-6.0, -0.5, -4.5))
	await _pose("shafts_far", Vector3(-26.0, s - 3.0, 3.0), 0, 6)
	# 2.5 m down 2.5 m behind the boat's stern, 22 degrees up at it, its outboard and its anchor chain, the column it
	# shades going down and away to the right; and 3.5 m down 2 m off its side, 45 degrees up at its hull and the column
	# under it
	await _boat_pose("shafts_stern", 4.5, 0.0, 2.5, 180, 22)
	await _boat_pose("shafts_under", 0.0, -2.0, 3.5, 90, 45)
	if shaft_frames <= 0 or (only.size() and not "shafts_anim" in only):
		return
	_place("shafts_anim", Vector3(-4, s - 4.0, -6), 35, 15)
	await get_tree().physics_frame
	_restart_particles()
	await _wait(SETTLE_FRAMES)
	for i in shaft_frames:
		await _shot("rov_shafts_anim_%02d" % i, 6 if i > 0 else 0)


# the bubbles a ventilating thruster blows onto the dome for BUBBLES_BLOW_S, the same ones each run: with the ROV
# held still 30 degrees up, where the dome faces up enough for them to come off in view, frames 0.4 s apart from 0.4 s
# after the bubbles start, as they land, creep, slide, come off and rise; the same bubbles again, frames 0.05 s apart
# from 4.75 s on, as a few come off and rise out of view within a few tenths of a second, as fast as such bubbles rise; then
# again level with the ROV going forward at 0.3 m/s from when the blowing stops, frames 0.25 s apart, as the water
# going past sweeps them
func _bubbles():
	if bubble_frames <= 0 or not bubbles:
		return
	var blown = int(BUBBLES_BLOW_S * 60)
	# name, pitch (degrees), speed (m/s), frame of the first shot, frames between shots, shots
	for run in [["bubbles", 30, 0.0, 24, 24, bubble_frames], ["bubbles_rise", 30, 0.0, 285, 3, 12],
			["bubbles_move", 0, 0.3, blown, 15, 8]]:
		if only.size() and not run[0] in only:
			continue
		_place(run[0], BUBBLES_FROM, 0, run[1])
		await get_tree().physics_frame
		_restart_particles()
		await _wait(SETTLE_FRAMES)
		bubbles.use_fixed_seed = true
		bubbles.seed = BUBBLES_SEED
		bubbles.restart()
		blower.on = true
		var frame := 0
		for i in run[5]:
			var at = run[3] + i * run[4]
			while frame < at:
				await get_tree().process_frame
				frame += 1
				# by the frames drawn, not the physics ticks, which go on while the web driver takes its screenshots
				hold.origin += moving * get_process_delta_time()
				rov.global_transform = hold
				if frame == blown:
					blower.on = false
					var ahead = -cam.global_basis.z
					moving = Vector3(ahead.x, 0, ahead.z).normalized() * run[2]
			await _shot("rov_%s_%02d" % [run[0], i], 0)
		blower.on = false
		moving = Vector3.ZERO
		bubbles.emitting = false
		bubbles.restart()
		bubbles.emitting = false


# the fish schools, each pose from the same start (seed FISH_SEED, 20 s of swimming before it, then the school moved
# whole to where the pose looks), the poses fixed (the same without the schools, for the shots before them): the
# damselfish over the coral heads at the reef's east end, from 4 m off on the side toward where the vehicle starts, a
# little above them; a close-up of them from 1.3 m off; the vehicle driving at 0.8 m/s along +x into the fusiliers 5 m
# ahead of it over the sand by the work pad (by the frames drawn, as the bubbles' sequence), frames 0.5 s apart from
# 1.5 s on, each followed by the free camera's view from beside and above the vehicle's way
func _fish():
	if fish_frames <= 0:
		return
	var fish = get_tree().root.find_child("FishSchools", true, false)
	if fish:
		while not fish.ready_to_swim:
			await get_tree().process_frame
	for p in FISH_POSES:
		if only.size() and not p[0] in only:
			continue
		if fish:
			fish.reset(FISH_SEED)
			fish.gather(p[3], p[2])
		var d: Vector3 = p[2] - p[1]
		await _pose(p[0], p[1], rad_to_deg(atan2(-d.z, d.x)), rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())), 60,
				Vector3(-d.z, 0.0, d.x).normalized() * 2.5 + Vector3(0, 1.2, 0) - d.normalized() * 1.0, d)
	if only.size() and not "fish_flee" in only:
		return
	if fish:
		fish.reset(FISH_SEED)
		fish.gather("fusilier", FISH_FLEE_SCHOOL)
	var way = Vector3.RIGHT
	var side = Vector3(0, 0, 1)
	_place("fish_flee", FISH_FLEE_FROM, 0, 0)
	await get_tree().physics_frame
	_restart_particles()
	var frame := 0
	moving = way * 0.8
	for i in fish_frames:
		var at = 90 + i * 30
		while frame < at:
			await get_tree().process_frame
			frame += 1
			hold.origin += moving * get_process_delta_time()
			rov.global_transform = hold
		ext.current = false
		cam.current = true
		await _shot("rov_fish_flee_%02d" % i, 0)
		_free_at(cam.global_position + side * 3.0 + Vector3(0, 2.0, 0) - way * 0.5, cam.global_position + way * 2.0)
		await _shot("free_fish_flee_%02d" % i, 1)
		frame += 1
		hold.origin += moving * get_process_delta_time()
		rov.global_transform = hold
	moving = Vector3.ZERO


# the fish in real time (only=fish_video), each part from the same start (seed FISH_SEED) with its school moved whole to
# where it looks: the ROV camera gliding past the damselfish over the coral heads at 0.2 m/s; the vehicle driving at
# 0.8 m/s along +x into the fusiliers and 3 m past them, from its camera, then again from a free camera standing 5.5 m
# off beside their school and 2.3 m above it as they split round it and close up behind; a few damselfish close up (the free
# camera's view narrowed to 22 degrees from 1.3 m off, the vehicle hovering behind it)
func _fish_video():
	if not "fish_video" in only:
		return
	var fish = get_tree().root.find_child("FishSchools", true, false)
	if fish == null:
		return
	while not fish.ready_to_swim:
		await get_tree().process_frame
	# a FISHLOG line a frame for each school (fish_schools.gd), timed from each part's mark
	fish.trace = true
	var reef: Vector3 = FISH_POSES[0][2]
	await _video_part(fish, "video_reef", "chromis", reef, Vector3(1.9, -0.3, -4.2), Vector3(3.1, -0.4, -5.0), reef, 7.0)
	var end = FISH_FLEE_FROM + Vector3.RIGHT * 8.8
	var ahead = FISH_FLEE_FROM + Vector3.RIGHT * 50.0
	await _video_part(fish, "video_drive_rov", "fusilier", FISH_FLEE_SCHOOL, FISH_FLEE_FROM, end, ahead, 11.0)
	# 5.5 m back and 2.3 m over the school, looking down onto the sand: the fish that flee toward the camera stay in the
	# picture rather than swimming out under it, and their backs show against the sand
	await _video_part(fish, "video_drive_free", "fusilier", FISH_FLEE_SCHOOL, FISH_FLEE_FROM, end, ahead, 11.0,
			FISH_FLEE_SCHOOL + Vector3(0.0, 2.3, 5.5), 52.0, FISH_FLEE_SCHOOL + Vector3(0.0, -0.1, 0.5))
	var close_from: Vector3 = FISH_POSES[1][1]
	var close_at: Vector3 = FISH_POSES[1][2]
	var behind = close_from - (close_at - close_from).normalized() * 1.2
	await _video_part(fish, "video_close", "chromis", close_at, behind, behind, close_at, 6.0, close_from, 22.0)


# a part of the fish video: the schools started again, `kind`'s moved to `at`, the ROV camera going from `from` to `to`
# in `seconds` (real time) looking at `look`; the free camera's view instead from `free_from` (at `free_look`, or the
# school), if given
func _video_part(fish: Node, name: String, kind: String, at: Vector3, from: Vector3, to: Vector3, look: Vector3,
		seconds: float, free_from := Vector3.INF, free_fov := 70.0, free_look := Vector3.INF):
	fish.reset(FISH_SEED)
	fish.gather(kind, at)
	_place(name, from, 0, 0)
	_aim(from, look)
	if free_from.is_finite():
		ext.fov = free_fov
		_free_at(free_from, free_look if free_look.is_finite() else at)
	await _wait(30)
	print("VISUALS mark ", name)
	fish.mark(name)
	var t = 0.0
	var shots = video_shots.duplicate()
	while t < seconds:
		await get_tree().process_frame
		t += get_process_delta_time()
		_aim(from.lerp(to, min(t / seconds, 1.0)), look)
		if shots.size() and t >= shots[0] and not web:
			await RenderingServer.frame_post_draw
			var p = out.path_join("%s_at_%.1f.png" % [name, shots[0]])
			get_viewport().get_texture().get_image().save_png(p)
			print("VISUALS videoshot %s t=%.3f file=%s" % [name, t, p])
			shots.pop_front()
	ext.fov = 70


# the ROV camera at pos, looking at look
func _aim(pos: Vector3, look: Vector3):
	var d = look - pos
	var b = Basis.from_euler(Vector3(-atan2(d.y, Vector2(d.x, d.z).length()), atan2(-d.z, d.x) + PI / 2, 0), EULER_ORDER_YXZ)
	hold = Transform3D(b, pos - b * cam_offset)
	rov.global_transform = hold


# a pose by the support boat, wherever the level has it and however it heads (4 m long, its stern 2 m from its middle):
# back m from its middle toward its stern and across m to the side of it that is to the left looking at the stern,
# depth m down, looking turn degrees left of toward the stern
func _boat_pose(name: String, back: float, across: float, depth: float, turn: float, pitch: float):
	var boat: Node3D = get_tree().get_first_node_in_group("boats")
	var stern = Vector3(boat.global_basis.z.x, 0, boat.global_basis.z.z).normalized()
	var side = Vector3.UP.cross(stern)
	var at = boat.global_position + stern * back + side * across
	var look = stern.rotated(Vector3.UP, deg_to_rad(turn))
	await _pose(name, Vector3(at.x, Globals.surface_altitude - depth, at.z), rad_to_deg(atan2(-look.z, look.x)), pitch)


# the ROV camera at VISIBILITY_FROM, level along +x, at a black and a white post standing on the sand `metres` ahead
# (side by side across the view); the ROV camera's shot only. Prints where on the image each post's upper part is
# (from 1.8 m over the sand to its top, where the water is behind it), and the water on either side of the pair, for
# the contrast: `VISUALS target NAME distance=D black=x0,y0,x1,y1 white=... left=... right=...`
func _target(name: String, metres: float):
	if only.size() and not name in only:
		return
	_place(name, VISIBILITY_FROM, 0, 0)
	var posts = Node3D.new()
	posts.name = "VisibilityPosts"
	add_child(posts)
	var rects = {}
	# along the camera's own heading, which is not quite the ROV's
	var ahead = -cam.global_basis.z
	ahead = Vector3(ahead.x, 0.0, ahead.z).normalized()
	var across = Vector3(-ahead.z, 0.0, ahead.x)
	for side in [["black", -0.5, Color(0.04, 0.04, 0.04)], ["white", 0.5, Color(0.8, 0.8, 0.8)]]:
		var at = cam.global_position + ahead * metres + across * side[1] * POST_GAP
		var hit = get_viewport().world_3d.direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(Vector3(at.x, 0.0, at.z), Vector3(at.x, -20.0, at.z)))
		var foot = hit.position.y if hit else -4.0
		var post = MeshInstance3D.new()
		post.mesh = BoxMesh.new()
		post.mesh.size = POST_SIZE
		var material = StandardMaterial3D.new()
		material.albedo_color = side[2]
		material.roughness = 1.0
		post.material_override = material
		posts.add_child(post)
		post.global_position = Vector3(at.x, foot + POST_SIZE.y * 0.5 - 0.1, at.z)
		rects[side[0]] = _screen_rect(Vector3(at.x - POST_SIZE.x * 0.5, foot + 1.8, at.z - POST_SIZE.z * 0.25),
				Vector3(at.x - POST_SIZE.x * 0.5, foot + POST_SIZE.y - 0.25, at.z + POST_SIZE.z * 0.25))
	await get_tree().physics_frame
	_restart_particles()
	await _shot("rov_" + name, SETTLE_FRAMES)
	var b: Rect2 = rects["black"]
	var w: Rect2 = rects["white"]
	var width = max(b.size.x, 3.0)
	var left = Rect2(b.position.x - width * 2.0, b.position.y, width, b.size.y)
	var right = Rect2(w.end.x + width, w.position.y, width, w.size.y)
	print("VISUALS target %s distance=%.1f black=%s white=%s left=%s right=%s" % [name, metres, _rect_text(b), _rect_text(w),
			_rect_text(left), _rect_text(right)])
	posts.queue_free()


# where on the ROV camera's image a box between two world corners is (pixels)
func _screen_rect(a: Vector3, b: Vector3) -> Rect2:
	var r = Rect2(cam.unproject_position(a), Vector2.ZERO)
	for c in [Vector3(a.x, a.y, b.z), Vector3(a.x, b.y, a.z), Vector3(a.x, b.y, b.z), Vector3(b.x, a.y, a.z), b]:
		r = r.expand(cam.unproject_position(c))
	return r


func _rect_text(r: Rect2) -> String:
	return "%d,%d,%d,%d" % [r.position.x, r.position.y, r.end.x, r.end.y]


# the ROV camera gliding 2 cm a frame and turning a little, 1.7 m over the sand by the boat's shadow, with grass
# round it, one shot every frame, without the caustics (which change everything they light every frame): from one frame
# to the next the motion changes the picture smoothly, so whatever in the shadows pops or crawls on its own (a shadow
# map drawn again, a little shifted) stands out in the difference of the differences
func _glide():
	var start = Vector3(-4.2, -2.2, -0.5)
	gliding = true
	_place("glide", start, 175, -30)
	await get_tree().physics_frame
	_restart_particles()
	await _wait(SETTLE_FRAMES)
	for i in glide_frames:
		_place("glide_%02d" % i, start + Vector3(-0.02 * i, 0, -0.012 * i), 175 + 0.1 * i, -30)
		await _shot("rov_glide_%02d" % i, 1)
	gliding = false


# after everything else (the underwater look sets the water's uniforms every frame)
func _process(_delta):
	if gliding:
		RenderingServer.global_shader_parameter_set("water_caustics", 0.0)


# average frame time over fps_s seconds of free rendering at the mid-depth ROV pose (without vsync natively; the
# browser paces frames itself), then the same with the root viewport's own 3D render off, which the ROV view covers,
# then with the ROV moving
func _fps():
	_place("fps", Vector3(-4, Globals.surface_altitude - 4.0, -6), 35, 0)
	await _wait(60)
	var vsync = DisplayServer.window_get_vsync_mode()
	if not web: DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _wait(10)
	var r = await _measure()
	print("VISUALS fps=%.1f frame_ms=%.2f frames=%d seconds=%.2f pose=rov_mid_h vsync=%s%s" % [r[0], r[1], r[2], r[3], "off" if not web else "browser", _fish_cpu()])
	var root_vp = get_viewport()
	var was = root_vp.disable_3d
	root_vp.disable_3d = true
	await _wait(10)
	r = await _measure()
	print("VISUALS fps_noroot3d=%.1f frame_ms=%.2f frames=%d seconds=%.2f (diagnostic: root viewport 3D off)" % [r[0], r[1], r[2], r[3]])
	root_vp.disable_3d = was
	await _wait(10)
	r = await _measure(true)
	print("VISUALS fps_moving=%.1f frame_ms=%.2f frames=%d seconds=%.2f (the ROV moving 1 cm a frame)" % [r[0], r[1], r[2], r[3]])
	if bubbles:
		# the thrusters blowing bubbles onto the dome, for 3 s before and all along
		blower.on = true
		await _wait(180)
		r = await _measure()
		print("VISUALS fps_bubbles=%.1f frame_ms=%.2f frames=%d seconds=%.2f (bubbles blown onto the dome)" % [r[0], r[1], r[2], r[3]])
		blower.on = false
		bubbles.emitting = false
		bubbles.restart()
		bubbles.emitting = false
	# a school in view (the damselfish's pose)
	var d: Vector3 = FISH_POSES[0][2] - FISH_POSES[0][1]
	_place("fps_fish", FISH_POSES[0][1], rad_to_deg(atan2(-d.z, d.x)), rad_to_deg(atan2(d.y, Vector2(d.x, d.z).length())))
	await _wait(60)
	r = await _measure()
	print("VISUALS fps_fish=%.1f frame_ms=%.2f frames=%d seconds=%.2f (the damselfish's school in view)%s" % [r[0], r[1], r[2], r[3], _fish_cpu()])
	if not web: DisplayServer.window_set_vsync_mode(vsync)


# the schools' own time on the CPU over the last measure, ms a frame (" fish_cpu_ms=..."), if there are any
func _fish_cpu() -> String:
	var fish = get_tree().root.find_child("FishSchools", true, false)
	if fish == null or fish.cpu_frames == 0:
		return ""
	return " fish_cpu_ms=%.3f" % [fish.cpu_usec / 1000.0 / fish.cpu_frames]


# move: the ROV goes 1 cm a frame, to and fro, as what follows it (its shadow) is drawn again when it moves
func _measure(move := false) -> Array:
	var fish = get_tree().root.find_child("FishSchools", true, false)
	if fish:
		fish.cpu_usec = 0
		fish.cpu_frames = 0
	var t0 = Time.get_ticks_usec()
	var n = 0
	var from = hold
	while Time.get_ticks_usec() - t0 < int(fps_s * 1e6):
		if move:
			hold = from.translated(Vector3(0.01 * pingpong(n, 100), 0, 0))
			rov.global_transform = hold
		await get_tree().process_frame
		n += 1
	hold = from
	var dt = (Time.get_ticks_usec() - t0) / 1e6
	return [n / dt, 1000.0 * dt / n, n, dt]
