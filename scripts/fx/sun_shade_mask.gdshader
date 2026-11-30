// How much of the sunlight something keeps from the water around each place on one of the sun's depth maps
// (scripts/fx/sun_map.gdshader), blurred, for the light shafts' volume (scripts/fx/water_shaft_volume.gdshader), which
// takes one smooth look at it per stretch of a view instead of a hard yes or no from the map itself. Drawn into a small
// picture (scripts/fx/underwater_look.gd) once each time its map is: the left half blurred a little, the right half a
// lot; in each, its four channels are the share of the map around a place whose first hit is shallower than each of
// four depths (shade_levels), so that a point deeper than them is in its shade. The depths are below the water's surface
// for the level's map, and from just above the vehicle down for the vehicle's.
shader_type canvas_item;
render_mode blend_disabled;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform sampler2D map : hint_default_white, filter_nearest, repeat_disable;
uniform float map_reach = 60.0;
// the map's camera: where it starts, its right and up across the light, the light's way, and m across
uniform vec3 map_start;
uniform vec3 map_right;
uniform vec3 map_up;
uniform vec3 map_down = vec3(0.0, -1.0, 0.0);
uniform float map_span = 36.0;
// m below the surface
uniform vec4 shade_levels = vec4(1.0, 2.5, 5.0, 9.0);
// m, half the width of the little and of the wide blur
uniform float blur_small = 0.4;
uniform float blur_large = 2.5;

const int TAPS = 8;

// how far along the sunlight the first thing in its way is, at a place on the map (its two digits, as in the shafts)
float map_first(vec2 uv) {
	vec2 c = floor(textureLod(map, uv, 0.0).rg * 255.0 + 0.5) - 64.0;
	return (c.r + (c.g + 0.5) / 191.0) / 191.0 * map_reach;
}

void fragment() {
	bool large = UV.x >= 0.5;
	vec2 uv = vec2(fract(UV.x * 2.0), UV.y);
	float blur = large ? blur_large : blur_small;
	vec4 shade = vec4(0.0);
	for (int i = 0; i < TAPS; i++) {
		for (int j = 0; j < TAPS; j++) {
			vec2 at = uv + (vec2(float(i), float(j)) + 0.5 - float(TAPS) * 0.5) / float(TAPS) * 2.0 * blur / map_span;
			if (any(lessThan(at, vec2(0.0))) || any(greaterThan(at, vec2(1.0)))) {
				continue;
			}
			// the first hit there, and its depth
			vec3 hit = map_start + map_right * (at.x - 0.5) * map_span + map_up * (0.5 - at.y) * map_span
					+ map_down * map_first(at);
			shade += step(vec4(water_surface_y - hit.y), shade_levels);
		}
	}
	COLOR = shade / float(TAPS * TAPS);
}
