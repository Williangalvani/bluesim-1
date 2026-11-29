// The water between the camera and what it sees, and above what it sees: drawn over the opaque scene, before anything
// transparent, by a quad that covers the screen (scripts/fx/underwater_look.gd). Godot's fog already greys and hazes
// things with distance; this takes the colour out on top of it, red first, then green, both along the view and down
// the water column the light came through from the surface, so the deep is blue-green and darker and the near view
// stays crisp. The haze Godot's fog puts in is the environment's one colour; this one is lighter looking up and toward
// the sun, and darker looking down and deeper.
shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_nearest, repeat_disable;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// the caustics' shadow map (scripts/fx/caustic_shadow_map.gdshader, scripts/fx/underwater_look.gd): how far along the
// sunlight, from where its camera starts, the light first meets something, as a fraction of its reach; the matrix to
// its picture, where and which way it looks, its texel in m and how far behind the first hit a point is in its shade
uniform sampler2D caustic_map : hint_default_white, filter_nearest, repeat_disable;
uniform float caustic_map_on = 0.0;
uniform mat4 caustic_map_matrix;
uniform vec3 caustic_map_start;
uniform vec3 caustic_map_direction = vec3(0.0, -1.0, 0.0);
uniform float caustic_map_reach = 40.0;
uniform float caustic_map_texel = 0.1;
uniform float caustic_map_bias = 0.12;

// the crevices' darkening: how many looks round a point in the depth (0: none), how far (m), and how much darker the
// most hemmed-in spots get
uniform int crevice_taps = 0;
uniform float crevice_radius = 0.4;
uniform float crevice_strength = 0.75;

// how open a point is to the water's light around it (1 in the open, less in a crevice, under an overhang, at the foot
// of a rock), from what is nearer the camera within crevice_radius in front of it in the depth picture, looked at
// crevice_taps times on a spiral turned by a noise of the pixel, which the 2x2 average after this smooths out
float crevice_openness(vec3 view_point, vec3 view_normal, vec2 uv0, vec2 frag, mat4 projection, mat4 inv_projection) {
	float reach_uv = crevice_radius * projection[1][1] * 0.5 / max(-view_point.z, 0.05);
	vec2 aspect = vec2(projection[0][0] / projection[1][1], 1.0);
	float turn = fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) * 6.2831;
	float closed = 0.0;
	for (int i = 0; i < crevice_taps; i++) {
		float a = turn + float(i) * 2.39996;
		float r = (float(i) + 0.5) / float(crevice_taps);
		vec2 uv = uv0 + vec2(cos(a), sin(a)) * aspect * reach_uv * r;
		float depth = textureLod(depth_texture, uv, 0.0).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		vec3 ndc = vec3(uv, depth) * 2.0 - 1.0;
#else
		vec3 ndc = vec3(uv * 2.0 - 1.0, depth);
#endif
		vec4 v = inv_projection * vec4(ndc, 1.0);
		vec3 to = v.xyz / v.w - view_point;
		float dist = length(to);
		// what rises in front of the surface hems it in, the nearer the more; what is far behind it (a blade of grass
		// in front of the sand metres behind) does not
		closed += clamp(dot(to, view_normal) / max(dist, 0.001) - 0.15, 0.0, 1.0) * (1.0 - smoothstep(crevice_radius, crevice_radius * 2.0, dist));
	}
	return 1.0 - closed / float(crevice_taps);
}

// how much of the sunlight the caustics are made of reaches a point (1 where nothing is in its way, off the map too),
// from four looks round it in the shadow map, for a soft edge
float caustic_light(vec3 world, vec3 normal) {
	if (caustic_map_on < 0.5) {
		return 1.0;
	}
	// a little off the surface, so it does not shade itself
	vec3 p = world + normal * caustic_map_texel * 1.5;
	vec4 clip = caustic_map_matrix * vec4(p, 1.0);
	vec2 uv = vec2(0.5 + 0.5 * clip.x / clip.w, 0.5 - 0.5 * clip.y / clip.w);
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return 1.0;
	}
	float along = dot(p - caustic_map_start, caustic_map_direction) - caustic_map_bias;
	vec2 texel = vec2(1.0) / vec2(textureSize(caustic_map, 0));
	float lit = 0.0;
	for (int i = 0; i < 4; i++) {
		vec2 o = vec2(float(i & 1), float(i >> 1)) * 2.0 - 1.0;
		vec2 c = texture(caustic_map, uv + o * texel * 1.2).rg;
		// its two bytes, as written
		c = floor(c * 255.0 + 0.5);
		float first = (c.r + c.g / 255.0) / 255.0 * caustic_map_reach;
		lit += step(along, first);
	}
	return lit * 0.25;
}

void vertex() {
	// a 2x2 quad straight onto the screen, whatever the camera
	POSITION = vec4(VERTEX.xy, 0.5, 1.0);
}

void fragment() {
	// the camera being out of the water, the other side of the surface is the water's own shader's to draw
	if (CAMERA_POSITION_WORLD.y > water_surface_y) {
		discard;
	}
	vec3 color = texture(screen_texture, SCREEN_UV).rgb;
	float depth = texture(depth_texture, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view.xyz /= view.w;
	float d = length(view.xyz);
	vec3 world = (INV_VIEW_MATRIX * vec4(view.xyz, 1.0)).xyz;
	// take Godot's fog back out, which each renderer mixes in its own space (Forward+ linear, the compatibility
	// renderer sRGB), to put it back in linear on both: what is left is the light off the surface, losing its colour
	float fog = water_fog_amount(d);
	vec3 surface = from_buffer(max(color - to_buffer(water_fog_color) * fog, vec3(0.0)) / max(1.0 - fog, 0.001));
	float far = step(0.999, d / 600.0);
	vec3 normal = normalize(cross(dFdy(world), dFdx(world)));
	normal *= sign(dot(normal, CAMERA_POSITION_WORLD - world));
	// darker in the crevices, under overhangs and between the rocks and corals, where less of the water's light gets
	// in; up close only, where they show
	float openness = 1.0;
	if (crevice_taps > 0 && d < 16.0) {
		vec3 view_normal = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
		openness = crevice_openness(view.xyz, view_normal, SCREEN_UV, FRAGCOORD.xy, PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
	}
	// over each 2x2 block of pixels, which the GPU shades together, the average: the noise of the spiral's turn goes
	vec2 odd = mod(floor(FRAGCOORD.xy), 2.0);
	openness += dFdx(openness) * (0.5 - odd.x);
	openness += dFdy(openness) * (0.5 - odd.y);
	if (crevice_taps > 0 && d < 16.0) {
		surface *= mix(1.0, clamp(openness, 0.0, 1.0), crevice_strength * (1.0 - smoothstep(10.0, 16.0, d)));
	}
	// the caustics, on whatever faces the sun, fading with depth, and before they shimmer into a blur in the distance
	if (water_caustics > 0.0 && far < 0.5) {
		float facing = clamp(dot(normal, -water_sun_direction) * 1.4, 0.0, 1.0);
		float fade = water_caustics * facing * exp(-0.06 * water_depth_at(world.y)) * (1.0 - smoothstep(10.0, 28.0, d));
		if (fade > 0.002) {
			fade *= caustic_light(world, normal);
		}
		if (fade > 0.002) {
			float c = water_caustics_at(world, TIME);
			surface *= 1.0 + fade * (c - 0.25);
		}
	}
	// the light from above lost its colour on the way down; the lamps' light did not come that way, so where they
	// outshine the daylight the colour stays (their own path through the water is in water_lamp_light())
	vec3 daylight = water_light_at_depth(water_depth_at(world.y));
	vec3 lamp = water_lamp_light(world);
	float lamp_share = dot(lamp, vec3(0.3, 0.5, 0.2)) / (dot(lamp, vec3(0.3, 0.5, 0.2)) + dot(daylight, vec3(0.3, 0.5, 0.2)) * 0.5 + 0.001);
	vec3 kept = water_transmittance(d) * mix(daylight, vec3(1.0), lamp_share);
	// and the haze is the water's own, by where the view goes
	vec3 dir = normalize(world - CAMERA_POSITION_WORLD);
	vec3 haze = water_haze(dir, water_depth_at(CAMERA_POSITION_WORLD.y), d);
	color = to_buffer(surface * kept * (1.0 - fog) + haze * fog);
	ALBEDO = color + water_dither(FRAGCOORD.xy) / 255.0;
}
