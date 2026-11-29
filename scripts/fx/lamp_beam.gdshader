// The glow of a lamp's beam in the water: its light scattered back by the water along a cone from the lamp, brightest
// near the lamp and down the middle of the cone, losing its red with distance, and fading where the beam meets
// something rather than cutting through it. scripts/fx/underwater_look.gd puts one on each of the vehicle's lamps (a
// cone mesh, narrow end at the lamp, along y from -length / 2 to length / 2) and hides it while the lamps are off.
shader_type spatial;
render_mode blend_add, unshaded, fog_disabled, depth_draw_never, cull_disabled, shadows_disabled;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
uniform float beam_length = 6.0;
uniform float strength = 0.09;

varying float along;

void vertex() {
	along = VERTEX.y / beam_length + 0.5;
}

void fragment() {
	if (CAMERA_POSITION_WORLD.y > water_surface_y) {
		discard;
	}
	// the cone's middle, where the view goes through more of it, against its edges
	float through = abs(dot(normalize(NORMAL), normalize(VIEW)));
	// how far behind the beam the scene is here
	float depth = texture(depth_texture, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 scene = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	scene.xyz /= scene.w;
	float behind = clamp((-scene.z + VERTEX.z) / 0.6, 0.0, 1.0);
	float metres = along * beam_length;
	vec3 light = water_lamp_color * 0.5 * water_transmittance(metres) * exp(-water_fog_density * metres);
	float shape = through * through * smoothstep(0.0, 0.06, along) * exp(-3.0 * along);
	ALBEDO = to_buffer_added(light * strength * shape * behind);
}
