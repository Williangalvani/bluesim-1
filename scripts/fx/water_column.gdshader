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
// the sun's depth maps (scripts/fx/sun_map.gdshader, scripts/fx/underwater_look.gd), the level's and the vehicle's:
// how far along the sunlight, from where its camera starts, the light first meets something, as a fraction of their
// reach; for each the matrix to its picture, where it starts, its picture's right and up in the world, m across and its
// texel in m. Which way the sunlight goes, and how far behind the first hit a point of the level is in its shade
uniform sampler2D sun_map : hint_default_white, filter_nearest, repeat_disable;
uniform sampler2D vehicle_map : hint_default_white, filter_nearest, repeat_disable;
uniform float sun_map_on = 0.0;
uniform mat4 sun_map_matrix;
uniform vec3 sun_map_start;
uniform vec3 sun_map_right = vec3(1.0, 0.0, 0.0);
uniform vec3 sun_map_up = vec3(0.0, 0.0, -1.0);
uniform float sun_map_span = 36.0;
uniform float sun_map_texel = 0.07;
uniform mat4 vehicle_map_matrix;
uniform vec3 vehicle_map_start;
uniform vec3 vehicle_map_right = vec3(1.0, 0.0, 0.0);
uniform vec3 vehicle_map_up = vec3(0.0, 0.0, -1.0);
uniform float vehicle_map_span = 3.0;
uniform float vehicle_map_texel = 0.02;
uniform vec3 sun_map_direction = vec3(0.0, -1.0, 0.0);
uniform float sun_map_reach = 60.0;
uniform float sun_map_bias = 0.08;
// the soft shadow: looks round a point for what shades it, and looks to filter its edge; how fast the penumbra widens
// with the gap to what casts the shade, and its widest (m); per metre of that gap and of depth, how much of the shade the
// water's own light fills in
uniform int sun_search_taps = 6;
uniform int sun_filter_taps = 10;
uniform float sun_softness = 0.04;
uniform float sun_penumbra_max = 0.6;
uniform float sun_fill = 0.03;
uniform float sun_fill_depth = 0.008;
// how Godot lights what is on screen, without its sun shadows (linear): the sun's light and the way toward it (above
// the water, as Godot's sun shines), and the even ambient light
uniform vec3 sun_direct = vec3(0.0);
uniform vec3 sun_toward = vec3(0.0, 1.0, 0.0);
uniform vec3 ambient_light = vec3(0.3);

// the environment's exposure, which the compatibility renderer scales the light and its fog by as it draws, before
// this pass reads them
uniform float buffer_exposure = 1.0;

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

// how far along the sunlight the first thing in the sun's way is, at a place in a depth map (its two digits, as written)
float sun_map_at(sampler2D map, vec2 uv) {
	vec2 c = floor(textureLod(map, uv, 0.0).rg * 255.0 + 0.5) - 64.0;
	return (c.r + (c.g + 0.5) / 191.0) / 191.0 * sun_map_reach;
}

// how much of the sun one depth map lets reach a point under the water, PCSS-like: first a look round it, as far as a
// penumbra from the surface down could reach, for what is between it and the sun; then, as wide as the gap between the
// point and that (sharp at a rock's foot, wide under the boat), how much of the light gets past. Each look is compared
// with where the receiving surface itself is there, by its slope across the light, so a slope does not shade itself.
// x: the sun's share (1 where nothing is in its way, off the map too), y: m from the point up to what shades it
vec2 sun_light(sampler2D map, mat4 to_map, vec3 start, vec3 right, vec3 up, float span, float texel, float bias,
		vec3 world, vec3 normal, float turn) {
	vec3 p = world + normal * texel * 0.75;
	vec4 clip = to_map * vec4(p, 1.0);
	vec2 uv = vec2(0.5 + 0.5 * clip.x, 0.5 - 0.5 * clip.y);
	vec2 rim = min(uv, 1.0 - uv);
	if (min(rim.x, rim.y) < 0.0) {
		return vec2(1.0, 0.0);
	}
	float along = dot(p - start, sun_map_direction);
	vec3 slope = -normal / min(dot(normal, sun_map_direction), -0.25);
	// below the surface, and up to 2 m above it, where the boat's cabin is
	float below = max(water_surface_y + 2.0 - p.y, 0.0) / max(-sun_map_direction.y, 0.2);
	float search = clamp(below * sun_softness, texel * 1.5, min(sun_penumbra_max, span * 0.25));
	float blockers = 0.0;
	float blocker_along = 0.0;
	for (int i = 0; i < sun_search_taps; i++) {
		float a = turn + float(i) * 2.39996;
		vec2 o = vec2(cos(a), sin(a)) * sqrt((float(i) + 0.5) / float(sun_search_taps)) * search;
		float first = sun_map_at(map, uv + vec2(o.x, -o.y) / span);
		if (first < along + dot(slope, right * o.x + up * o.y) - bias) {
			blockers += 1.0;
			blocker_along += first;
		}
	}
	if (blockers < 0.5) {
		return vec2(1.0, 0.0);
	}
	float gap = max(along - blocker_along / blockers, 0.0);
	float penumbra = clamp(gap * sun_softness, texel * 0.75, min(sun_penumbra_max, span * 0.25));
	float lit = 0.0;
	for (int i = 0; i < sun_filter_taps; i++) {
		float a = turn * 1.618 + float(i) * 2.39996;
		vec2 o = vec2(cos(a), sin(a)) * sqrt((float(i) + 0.5) / float(sun_filter_taps)) * penumbra;
		float first = sun_map_at(map, uv + vec2(o.x, -o.y) / span);
		lit += step(along + dot(slope, right * o.x + up * o.y) - bias, first);
	}
	lit /= float(sun_filter_taps);
	// and none toward the map's rim, where it ends
	return vec2(mix(1.0, lit, smoothstep(0.0, 0.05, min(rim.x, rim.y))), gap);
}

// the contact shadows: how many looks along the light (0: none), how far (m), and how thick what is in front of the
// light at most is taken to be (m)
uniform int contact_taps = 0;
uniform float contact_length = 0.3;
uniform float contact_thickness = 0.12;
// how much of the sun they take, at most (some of it gets round so small a thing)
uniform float contact_strength = 0.8;

// whether what is small and near shades a point from the sun (a blade of grass on the sand, a pebble, the ROV's skids),
// which the depth maps' texels are too coarse to: a few looks in the depth picture, from the point toward the sun,
// for something in front of the ray, but not by more than it would be thick. 1: lit, 0: shaded
float contact_light(vec3 view_point, vec3 view_normal, vec3 toward, mat4 projection, mat4 inv_projection) {
	vec3 from = view_point + view_normal * 0.02;
	float shaded = 0.0;
	for (int i = 0; i < contact_taps; i++) {
		vec3 q = from + toward * contact_length * (float(i) + 1.0) / float(contact_taps);
		vec4 clip = projection * vec4(q, 1.0);
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
			break;
		}
		float depth = textureLod(depth_texture, uv, 0.0).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
		vec3 ndc = vec3(uv, depth) * 2.0 - 1.0;
#else
		vec3 ndc = vec3(uv * 2.0 - 1.0, depth);
#endif
		vec4 v = inv_projection * vec4(ndc, 1.0);
		float in_front = v.z / v.w - q.z;
		if (in_front > 0.01 && in_front < contact_thickness) {
			// the nearer along the ray, the darker
			shaded = max(shaded, 1.0 - float(i) / float(contact_taps));
		}
	}
	return 1.0 - shaded;
}

// how much of the sun's light is kept at a point: the share that gets there, and what the water between it and what
// shades it scatters back into the shade (the longer that gap and the deeper, the more); from both maps
// x: kept, y: the sun's share alone (for the caustics)
vec2 sun_kept(vec3 world, vec3 normal, vec2 frag) {
	float turn = fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) * 6.2831;
	vec2 level = sun_light(sun_map, sun_map_matrix, sun_map_start, sun_map_right, sun_map_up, sun_map_span, sun_map_texel,
			sun_map_bias, world, normal, turn);
	vec2 vehicle = sun_light(vehicle_map, vehicle_map_matrix, vehicle_map_start, vehicle_map_right, vehicle_map_up,
			vehicle_map_span, vehicle_map_texel, vehicle_map_texel * 1.5, world, normal, turn);
	float fill = sun_fill_depth * water_depth_at(world.y);
	float kept = (1.0 - (1.0 - level.x) * exp(-sun_fill * level.y - fill)) * (1.0 - (1.0 - vehicle.x) * exp(-sun_fill * vehicle.y - fill));
	return vec2(kept, level.x * vehicle.x);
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
	// take Godot's fog back out, which both renderers mix into the light in linear (the compatibility renderer then
	// scales it by the exposure and stores it sRGB-encoded), to put the water's back: what is left is the light off the
	// surface, losing its colour. Far off nearly all of it is fog, so the fog taken out must be the fog put in
	float fog = water_fog_amount(d);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 fogged = water_fog_color * buffer_exposure;
#else
	vec3 fogged = water_fog_color;
#endif
	vec3 surface = max(from_buffer(color) - fogged * fog, vec3(0.0)) / max(1.0 - fog, 0.001);
	// the background, where nothing was drawn: as far off as the far plane, at whichever end of the depth range is the
	// further (the depth may be reversed)
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 end_a = INV_PROJECTION_MATRIX * vec4(ndc.xy, -1.0, 1.0);
#else
	vec4 end_a = INV_PROJECTION_MATRIX * vec4(ndc.xy, 0.0, 1.0);
#endif
	vec4 end_b = INV_PROJECTION_MATRIX * vec4(ndc.xy, 1.0, 1.0);
	float far = step(0.999 * max(length(end_a.xyz / end_a.w), length(end_b.xyz / end_b.w)), d);
	vec3 normal = normalize(cross(dFdy(world), dFdx(world)));
	normal *= sign(dot(normal, CAMERA_POSITION_WORLD - world));
	// darker in the crevices, under overhangs and between the rocks and corals, where less of the water's light gets
	// in; up close only, where they show
	float openness = 1.0;
	if (crevice_taps > 0 && d < 16.0) {
		vec3 view_normal = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
		openness = crevice_openness(view.xyz, view_normal, SCREEN_UV, FRAGCOORD.xy, PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
	}
	// the sun's shade
	vec2 sun = vec2(1.0);
	if (sun_map_on > 0.5 && far < 0.5) {
		sun = sun_kept(world, normal, FRAGCOORD.xy);
		// up close, what the maps are too coarse for
		if (contact_taps > 0 && d < 12.0 && sun.y > 0.01 && dot(normal, sun_map_direction) < 0.0) {
			vec3 view_normal = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
			vec3 toward = normalize((VIEW_MATRIX * vec4(-sun_map_direction, 0.0)).xyz);
			float contact = contact_light(view.xyz, view_normal, toward, PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
			contact = mix(1.0, contact, contact_strength * (1.0 - smoothstep(8.0, 12.0, d)));
			sun *= contact;
		}
	}
	// over each 2x2 block of pixels, which the GPU shades together, the average: the noise of the spirals' turn goes
	vec2 odd = mod(floor(FRAGCOORD.xy), 2.0);
	vec3 shades = vec3(openness, sun);
	shades += dFdx(shades) * (0.5 - odd.x);
	shades += dFdy(shades) * (0.5 - odd.y);
	openness = shades.x;
	if (crevice_taps > 0 && d < 16.0) {
		surface *= mix(1.0, clamp(openness, 0.0, 1.0), crevice_strength * (1.0 - smoothstep(10.0, 16.0, d)));
	}
	float sunlit = clamp(shades.z, 0.0, 1.0);
	// Godot lit it with the whole sun: in the shade, take out what of it is not kept, and so with the even light, and
	// the lamps', left
	float sun_share = clamp(shades.y, 0.0, 1.0);
	if (sun_share < 0.999) {
		vec3 direct = sun_direct * max(dot(normal, sun_toward), 0.0);
		vec3 rest = ambient_light + water_lamp_light(world);
		surface *= (rest + direct * sun_share) / (rest + direct + 0.0001);
	}
	// the caustics, on whatever faces the sun and is not in its shade, fading with depth, and before they shimmer into
	// a blur in the distance, or the water hides them
	if (water_caustics > 0.0 && far < 0.5) {
		float facing = clamp(dot(normal, -water_sun_direction) * 1.4, 0.0, 1.0);
		float fade = water_caustics * facing * sunlit * exp(-0.06 * water_depth_at(world.y))
			* (1.0 - smoothstep(min(10.0, water_visibility * 0.4), min(28.0, water_visibility * 1.1), d));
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
	// where nothing was drawn, the water itself, as far as it goes
	color = to_buffer(mix(surface * kept * (1.0 - fog) + haze * water_haze_amount(d), haze, far));
	ALBEDO = color + water_dither(FRAGCOORD.xy) / 255.0;
}
