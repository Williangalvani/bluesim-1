// Marine snow: specks of stuff drifting in the water all round the camera. Each is a little round sprite at a place of
// its own in a box that wraps round the camera, so there are always as many about wherever it goes, without emitting
// anything; they sink slowly and sway, glow with the water's light at their depth, and fade out right at the lens and
// into the haze. scripts/fx/underwater_look.gd builds the mesh: a quad per speck, UV its corner (-1 to 1), UV2.x its
// number.
shader_type spatial;
render_mode blend_add, unshaded, fog_disabled, depth_draw_never, cull_disabled, shadows_disabled, world_vertex_coords;

#include "res://scripts/fx/water_optics.gdshaderinc"

// m, the box's side
uniform float box = 6.0;
uniform float brightness = 6.0;

varying float glow;
varying vec3 lamp;
varying vec2 corner;

// an integer hash (PCG), since sin() of a large number has too few bits in a float to tell thousands of specks apart
float pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return float((word >> 22u) ^ word) / 4294967295.0;
}

vec3 hash3(uint n) {
	return vec3(pcg(n * 3u), pcg(n * 3u + 1u), pcg(n * 3u + 2u));
}

void vertex() {
	uint i = uint(UV2.x);
	vec3 r = hash3(i);
	vec3 r2 = hash3(i + 100000u);
	float t = TIME;
	// sinking at 1-4 cm/s, swaying a few cm
	vec3 drift = vec3(0.05 * sin(t * (0.2 + 0.3 * r2.x) + r.y * 30.0), -(0.01 + 0.03 * r2.y) * t,
		0.05 * sin(t * (0.15 + 0.3 * r2.z) + r.z * 30.0));
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 place = cam + mod(r * box + drift - cam, box) - box * 0.5;
	float d = length(place - cam);
	// 1.5-5 mm across, but never less than ~2.5 px, so the far ones dim instead of shimmering
	float size = mix(0.0015, 0.005, r2.x * r2.x) * 0.5;
	float pixel = d * 0.003;
	float shown = max(size, pixel);
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	VERTEX = place + (right * UV.x + up * UV.y) * shown;
	corner = UV;
	// in the lamps' beams the specks light up: what makes the beams show in the water
	lamp = water_lamp_light(place) * (0.5 + r.y);
	glow = (size / shown)
		* smoothstep(0.15, 0.6, d) * (1.0 - smoothstep(box * 0.35, box * 0.5, d))
		* (1.0 - water_fog_amount(d))
		* (0.5 + r.x)
		// none above the surface
		* step(place.y, water_surface_y);
}

void fragment() {
	if (CAMERA_POSITION_WORLD.y > water_surface_y) {
		discard;
	}
	float round = 1.0 - smoothstep(0.3, 1.0, length(corner));
	vec3 light = (water_scatter_color * 1.6 + water_sun_color * 0.6)
		* water_light_at_depth(water_depth_at(CAMERA_POSITION_WORLD.y));
	ALBEDO = to_buffer_added((light * brightness + lamp * 3.0) * glow * round);
}
