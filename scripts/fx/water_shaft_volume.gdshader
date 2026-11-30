// The sunlight's shafts in the water around the camera, as a volume: drawn after the water's underside, by a quad that
// covers the screen (scripts/fx/underwater_look.gd, quality medium and high). It cuts each view into a few stretches,
// out to where it meets what is opaque or the surface, and for each adds the light the water scatters toward the camera
// there that the waves focused into shafts (water_shaft_pattern(), taken all along the stretch, at where that light came
// in through the surface, so every point down one line of sunlight gets the same: the shafts run along the light), and
// takes some of the water's glow out where something is in the sunlight's way, so the boat, the rocks' overhangs and
// the ROV leave darker columns under them: soft, as the water makes them, from a blurred picture of how much of each of
// the sun's depth maps (scripts/fx/sun_map.gdshader) around a place is shallower than a few depths
// (scripts/fx/sun_shade_mask.gdshader), the more blurred the longer the stretch runs across it and the deeper, so that
// a stretch is only as dark as the share of it in the shade, and the shade lighter deeper down. The stretches are the
// same along every view, each in front of as much of the water's haze as the next (shorter near the camera, out to as
// far as one sees): what is past the visibility shows no shafts, and the picture holds still, without noise. Brightest
// just under the surface and looking toward the sun, dimmer and softer deeper down; nothing right in front of the camera.
// Premultiplied: the light added, and as alpha the share of what is behind taken out. No screen texture, only the depth
// one, as on the water column pass; the same on Forward+ and the compatibility renderer (web).
shader_type spatial;
render_mode blend_premul_alpha, unshaded, fog_disabled, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// the shade of the sun's depth maps, the level's and the vehicle's (sun_shade_mask.gdshader): each one's picture (the
// little blur on the left, the wide on the right), the matrix to it, m across, the depths below the surface its
// channels are for and where its shade begins, and m, half the wide blur's width
uniform sampler2D shade_mask : hint_default_black, filter_linear, repeat_disable;
uniform sampler2D vehicle_shade_mask : hint_default_black, filter_linear, repeat_disable;
uniform float sun_map_on = 0.0;
uniform mat4 shade_matrix;
uniform float shade_span = 36.0;
uniform vec4 shade_levels = vec4(1.0, 2.5, 5.0, 9.0);
uniform float shade_top = 0.0;
uniform float shade_blur = 2.5;
uniform mat4 vehicle_shade_matrix;
uniform float vehicle_shade_span = 3.0;
uniform vec4 vehicle_shade_levels = vec4(1.0, 2.5, 5.0, 9.0);
uniform float vehicle_shade_top = 0.0;
uniform float vehicle_shade_blur = 0.5;
// per m of depth below where its shade begins, how much of it the water's own light fills in, and from how far below it
// on it is all blurred wide
uniform float shade_fill = 0.05;
uniform float shade_widen = 16.0;
// the picture of the waves' focal points (water_shaft_pattern())
uniform sampler2D shaft_spots : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float shaft_spots_mean = 1.0;

// the stretches along each view (at most 16), from where to where (m from the camera): each in front of as much of the
// water's haze as the next, from where the shafts begin near the camera to as far as one sees (scripts/fx/underwater_look.gd)
uniform int slices = 8;
uniform float slice_ends[17];
// the layers of the shafts' pattern (water_shaft_pattern()): 1 or 2
uniform int layers = 2;
// of the water's glow, the share that is the sunlight it scatters, which the shafts and the shade move about; and how
// much brighter the shafts are looking toward the sun
uniform float strength = 0.5;
uniform float forward_gain = 1.0;
// m: nothing nearer the camera than the first, all of it past the second
uniform float near_begin = 1.0;
uniform float near_end = 4.0;

// of the sunlight, the share something keeps from a stretch of a view at depth z, which crosses run m of a depth map
// around uv on it (from its shade mask): between its two blurs, the wider the longer the run and the deeper below
// where its shade begins (top), less deeper down, and none toward the map's edges and off it
float map_shade(sampler2D mask, vec2 uv, float run, vec4 levels, float top, float blur, float z) {
	float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
	if (edge <= 0.0) {
		return 0.0;
	}
	float below = max(z - top, 0.0);
	float wide = clamp(run / (4.0 * blur) + below / shade_widen, 0.0, 1.0);
	vec2 half_uv = vec2(clamp(uv.x, 0.004, 0.996) * 0.5, uv.y);
	vec4 c = mix(textureLod(mask, half_uv, 0.0), textureLod(mask, half_uv + vec2(0.5, 0.0), 0.0), wide);
	// the share shallower than z, between the depths the channels are for
	float s = c.r * clamp(below / (levels.x - top), 0.0, 1.0);
	s = mix(s, c.g, clamp((z - levels.x) / (levels.y - levels.x), 0.0, 1.0));
	s = mix(s, c.b, clamp((z - levels.y) / (levels.z - levels.y), 0.0, 1.0));
	s = mix(s, c.a, clamp((z - levels.z) / (levels.w - levels.z), 0.0, 1.0));
	return s * exp(-shade_fill * below) * smoothstep(0.0, 0.08, edge);
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	// the camera being out of the water, there is none of it in front
	if (CAMERA_POSITION_WORLD.y > water_surface_y) {
		discard;
	}
	float depth = texture(depth_texture, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	float d = length(view.xyz / view.w);
	vec3 eye = CAMERA_POSITION_WORLD;
	vec3 dir = normalize((INV_VIEW_MATRIX * vec4(view.xyz / view.w, 0.0)).xyz);
	vec3 down = water_sun_direction;
	// along the view, how fast the place the light came in by moves, and where it starts (the sunlight from a point
	// came in at its xz, minus down.xz / down.y times its depth)
	vec2 slant = down.xz / min(down.y, -0.2);
	float eye_depth = water_depth_at(eye.y);
	vec2 entry0 = eye.xz + slant * eye_depth;
	vec2 entry_per_m = dir.xz - slant * dir.y;
	// and on the sun's depth maps, which are orthographic: straight lines there too; and how many m of each one a m
	// along the view crosses
	vec4 sun_clip0 = shade_matrix * vec4(eye, 1.0);
	vec4 sun_clip_per_m = shade_matrix * vec4(dir, 0.0);
	vec2 sun_uv0 = vec2(0.5 + 0.5 * sun_clip0.x, 0.5 - 0.5 * sun_clip0.y);
	vec2 sun_uv_per_m = vec2(0.5 * sun_clip_per_m.x, -0.5 * sun_clip_per_m.y);
	float sun_run_per_m = length(sun_uv_per_m) * shade_span;
	vec4 vehicle_clip0 = vehicle_shade_matrix * vec4(eye, 1.0);
	vec4 vehicle_clip_per_m = vehicle_shade_matrix * vec4(dir, 0.0);
	vec2 vehicle_uv0 = vec2(0.5 + 0.5 * vehicle_clip0.x, 0.5 - 0.5 * vehicle_clip0.y);
	vec2 vehicle_uv_per_m = vec2(0.5 * vehicle_clip_per_m.x, -0.5 * vehicle_clip_per_m.y);
	float vehicle_run_per_m = length(vehicle_uv_per_m) * vehicle_shade_span;
	vec4 flares_a = water_shaft_flares(TIME, 0.0);
	vec4 flares_b = water_shaft_flares(TIME, 1.0);
	vec3 light = vec3(0.0);
	float dimmed = 0.0;
	for (int i = 0; i < slices; i++) {
		float t0 = slice_ends[i];
		float t1 = slice_ends[i + 1];
		// up to what is opaque
		float t = min(t1, d);
		if (t <= t0) {
			break;
		}
		float mid = (t0 + t) * 0.5;
		float z = eye_depth - dir.y * mid;
		// past the surface, looking up, and so are the further ones
		if (z <= 0.0) {
			break;
		}
		float w = (t - t0) / (t1 - t0) * smoothstep(0.0, 0.4, z) * smoothstep(near_begin, near_end, mid);
		float lit = 1.0;
		if (sun_map_on > 0.5) {
			lit = (1.0 - map_shade(shade_mask, sun_uv0 + sun_uv_per_m * mid, sun_run_per_m * (t - t0), shade_levels,
					shade_top, shade_blur, z))
				* (1.0 - map_shade(vehicle_shade_mask, vehicle_uv0 + vehicle_uv_per_m * mid,
					vehicle_run_per_m * (t - t0), vehicle_shade_levels, vehicle_shade_top, vehicle_shade_blur, z));
		}
		// of the sunlight the water scatters here on average, how much the waves focused here, and how much nothing in
		// its way let through: more than that in a shaft, less between them and in the shade
		float here = lit * water_shaft_pattern(shaft_spots, shaft_spots_mean, entry0 + entry_per_m * mid,
				entry_per_m * (t - t0), z, TIME, flares_a, flares_b, layers);
		// and its light, against the light at the camera's depth, which the haze is
		vec3 sun = exp(-water_column_extinction * (z - eye_depth));
		light += sun * (w * max(here - 1.0, 0.0));
		dimmed += w * max(1.0 - here, 0.0) * sun.g;
	}
	// each stretch stands for 1/n of the haze (what is past the furthest is too little to count). Of the haze, the
	// sunlight's share moves into the shafts, and they show more looking toward the sun, which the water scatters forward
	float n = float(slices);
	vec3 haze = water_haze(dir, eye_depth, d);
	float forward = 1.0 + forward_gain * pow(max(dot(dir, -down), 0.0), 4.0);
	ALBEDO = to_buffer_added(haze * (strength * forward / n) * light);
	ALPHA = 1.0 - buffer_factor(vec3(1.0 - clamp(strength * dimmed / n, 0.0, 0.9))).x;
}
