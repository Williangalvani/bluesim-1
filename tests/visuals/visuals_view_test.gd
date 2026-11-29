extends Node
## Test harness (not part of the game): the reef level with the ROV held still, screenshots from the ROV camera and from a
## free camera behind it at fixed poses (shallow, mid depth, at the reef, over the seabed, looking up at the surface, above
## the water looking down, the ROV lights in a darker spot, looking up at the support boat from beside it, close to
## the coral's gaps and overhangs, and down at the boat's shadow on the sand), then the average frame time over a few
## seconds at one pose. Prints VISUALS lines (`VISUALS shot NAME ...` once each image is on screen, `VISUALS fps=...`).
## For repeatable images run it with `--fixed-fps 60`, so the shaders' TIME and the particles advance by the same step
## every frame, and every pose waits a fixed number of frames.
## Args after `--`: out=DIR (default user://visuals; native only, the web driver takes its own screenshots), hold=S (stop
## drawing and wait S real seconds after each shot, for screenshots taken by a web driver), only=NAME[,NAME] (just
## those poses), freeenv=world (the free camera shows the level's WorldEnvironment, like BlueSim's third-person camera,
## instead of the ROV camera's environment), nofps (skip the frame time measurement), fps_s=S (measure for S s, default 3).
var rov: RigidBody3D
var cam: Camera3D
var ext: Camera3D
var level: Node
var out := "user://visuals"
var hold_s := 0.0
var only: PackedStringArray = []
var free_world_env := false
var measure_fps := true
var fps_s := 3.0
var hold: Transform3D
var holding := false
var cam_offset: Vector3
var web := OS.has_feature("web")

const SETTLE_FRAMES = 150  # after moving the ROV: the particles it carries re-emitted around it, the shadows updated
const FREE_FRAMES = 12  # after switching to the free camera at the same pose
const CREVICE = Vector3(-4.3, -1.7, -5.2)
const CREVICE_YAW = 128.0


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
	if not web:
		DirAccess.make_dir_recursive_absolute(out)


func _ready():
	var base = load("res://levels/baselevel.tscn").instantiate()
	add_child(base)
	await get_tree().process_frame
	await get_tree().process_frame
	rov = get_tree().get_first_node_in_group("vehicles")
	rov.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC; rov.freeze = true
	cam = rov.get_node("Camera3D")
	cam_offset = rov.global_transform.affine_inverse() * cam.global_position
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
			print("VISUALS light %s %s energy=%.3f shadow=%s" % [l.name, l.get_class(), l.light_energy, l.shadow_enabled])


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
	print("VISUALS shot ", name, " file=", "" if web else p, " frame=%d cam=%s cam_y=%.3f depth=%.3f" % [Engine.get_process_frames(), c.name,
		c.global_position.y, Globals.surface_altitude - c.global_position.y])
	if hold_s > 0:
		var t = Time.get_ticks_msec() + int(hold_s * 1000)
		while Time.get_ticks_msec() < t: await get_tree().process_frame
		RenderingServer.render_loop_enabled = true


func _pose(name: String, pos: Vector3, yaw: float, pitch: float, settle := SETTLE_FRAMES):
	if only.size() and not name in only:
		return
	_place(name, pos, yaw, pitch)
	await get_tree().physics_frame
	_restart_particles()
	await _shot("rov_" + name, settle)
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
	if measure_fps:
		await _fps()


# average frame time over fps_s seconds of free rendering at the mid-depth ROV pose (without vsync natively; the
# browser paces frames itself), then the same with the root viewport's own 3D render off, which the ROV view covers
func _fps():
	_place("fps", Vector3(-4, Globals.surface_altitude - 4.0, -6), 35, 0)
	await _wait(60)
	var vsync = DisplayServer.window_get_vsync_mode()
	if not web: DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	await _wait(10)
	var r = await _measure()
	print("VISUALS fps=%.1f frame_ms=%.2f frames=%d seconds=%.2f pose=rov_mid_h vsync=%s" % [r[0], r[1], r[2], r[3], "off" if not web else "browser"])
	var root_vp = get_viewport()
	var was = root_vp.disable_3d
	root_vp.disable_3d = true
	await _wait(10)
	r = await _measure()
	print("VISUALS fps_noroot3d=%.1f frame_ms=%.2f frames=%d seconds=%.2f (diagnostic: root viewport 3D off)" % [r[0], r[1], r[2], r[3]])
	root_vp.disable_3d = was
	if not web: DisplayServer.window_set_vsync_mode(vsync)


func _measure() -> Array:
	var t0 = Time.get_ticks_usec()
	var n = 0
	while Time.get_ticks_usec() - t0 < int(fps_s * 1e6):
		await get_tree().process_frame
		n += 1
	var dt = (Time.get_ticks_usec() - t0) / 1e6
	return [n / dt, 1000.0 * dt / n, n, dt]
