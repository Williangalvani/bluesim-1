extends Node
# How the water looks through the cameras that show it: the vehicle's camera, and the third-person camera beside it
# in the same view, which used the level's own WorldEnvironment and so looked nothing like it. Both get the vehicle
# camera's underwater environment (scenery/underwaterEnvironment.tres) below the surface, and the camera waterline's
# sky above it.
# Everything here works the same on the compatibility renderer (the web build) as on Forward+: no SDFGI, volumetric fog
# or screen-space effects.

const CameraWaterline = preload("res://scripts/camera_waterline.gd")

var camera: Camera3D
var underwater_environment: Environment
var surface_environment: Environment


func _init(vehicle_camera: Camera3D):
	camera = vehicle_camera
	underwater_environment = camera.environment
	surface_environment = CameraWaterline.make_surface_environment()


func _process(_delta):
	_share_with_other_cameras()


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
