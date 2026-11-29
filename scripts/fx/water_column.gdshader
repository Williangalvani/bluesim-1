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
	vec3 kept = water_transmittance(d) * water_light_at_depth(water_depth_at(world.y));
	// and the haze is the water's own, by where the view goes
	vec3 dir = normalize(world - CAMERA_POSITION_WORLD);
	vec3 haze = water_haze(dir, water_depth_at(CAMERA_POSITION_WORLD.y), d);
	color = to_buffer(surface * kept * (1.0 - fog) + haze * fog);
	ALBEDO = color + water_dither(FRAGCOORD.xy) / 255.0;
}
