extends RefCounted
# How far one sees under the water, and the water's optics that follow from it (scripts/fx/underwater_look.gd hands
# them to the shaders, scripts/camera_waterline.gd draws no further under the water than they let one see).
#
# Visibility: m, from the `visibility=` user argument, else the web page's ?visibility=, else the project setting
# bluesim/visuals/visibility_m (default 25 m, clear tropical reef water), clamped to 5-80 m.
#
# A dark thing seen level through water of beam attenuation c (per metre) keeps exp(-c * d) of its contrast against the
# water behind it, d metres away; by about 1 % it is gone, so it is seen up to ln(100) / c = 4.6 / c (the sighting
# range of a black target, 4-5 / c). Clear tropical water has c of 0.15-0.2 per metre in the green, where the eye and
# the camera's luminance mostly are: 23-31 m, and a Secchi depth of 25-35 m. So the green's c is 4.6 / visibility.
# Of it, what the water itself absorbs (red first, then green, little of the blue: Jerlov type I-IA ocean water, over
# each sRGB primary's band) is the same whatever the visibility; the rest is what the particles in it scatter, grey.
# Godot's fog carries the grey part and the blue's absorption, water_absorption what the red and green lose on top.
# The light from above loses its colour on the way down by the same absorption, over the down-welling light's mean
# cosine, and a little by what the particles scatter back up.

const SETTING = "bluesim/visuals/visibility_m"
const DEFAULT = 25.0
const NEAREST = 5.0
# the clearest ocean water (the green's c of pure water and little else) is seen to some 75-80 m
const FURTHEST = 80.0
# of a thing's contrast, how much is left where it is no longer seen
const CONTRAST_LEFT = 0.01
# per metre, what the water itself absorbs, red, green, blue
const ABSORPTION = Vector3(0.21, 0.055, 0.025)
# per metre, what the clearest water scatters at least
const PURE_SCATTERING = 0.002
# of what the particles scatter, the share that goes back up, and the down-welling light's mean cosine
const BACKSCATTER = 0.02
const DOWNWELLING_COSINE = 0.85
# the cameras under the water draw this many times the visibility far: a dark thing there keeps 0.06 % of its contrast
const FAR = 1.6

static var _metres := -1.0


static func metres() -> float:
	if _metres > 0.0:
		return _metres
	var v = str(ProjectSettings.get_setting(SETTING, DEFAULT))
	if OS.has_feature("web"):
		var page = JavaScriptBridge.eval("new URLSearchParams(location.search).get('visibility') ?? ''")
		if page:
			v = str(page)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("visibility="):
			v = a.substr(11)
	_metres = clamp(float(v), NEAREST, FURTHEST) if v.is_valid_float() else DEFAULT
	return _metres


# per metre, what the particles in the water scatter, grey
static func scattering() -> float:
	return max(-log(CONTRAST_LEFT) / metres() - ABSORPTION.y, PURE_SCATTERING)


# per metre, the beam attenuation, by colour
static func attenuation() -> Vector3:
	return ABSORPTION + Vector3.ONE * scattering()


# per metre, Godot's fog: the grey part of the attenuation, the blue's
static func fog_density() -> float:
	return attenuation().z


# per metre, what the red and the green lose on top of the fog
static func absorption() -> Vector3:
	return attenuation() - Vector3.ONE * fog_density()


# per metre, what the light from above loses on its way down, by colour
static func column_extinction() -> Vector3:
	return (ABSORPTION + Vector3.ONE * scattering() * BACKSCATTER) / DOWNWELLING_COSINE


# m, how far a camera under the water draws
static func far() -> float:
	return metres() * FAR
