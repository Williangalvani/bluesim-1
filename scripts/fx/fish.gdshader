// The schools' fish (scripts/fx/fish_schools.gd): one MultiMesh per school, its mesh a model one body length long
// along -z, the nose at z -0.5 and the tail fin's tips at +0.5 (scripts/fx/fish_mesh.gd), each instance scaled to its
// fish's length. The model's vertex colour is its colour (linear, the markings and eyes in it) and, in alpha, how much
// each part of it bends with the tail.
// Each instance is where the school's last step left its fish; from there the fish goes on swimming along its
// heading, turning at the rate it was turning, for the time since (`elapsed`, which the script never lets past what its
// clearances allow for), so the fish move smoothly between the steps. The body bends in a wave that runs back along
// it, growing toward the tail as the model's alpha says, as fast as the tail beats (a beat for every 0.7 body lengths
// swum, and at least `beat_min` a second), the phase handed on from step to step. Fish(_schools.gd) works out the same
// pose on the CPU (drawn_transform()), for the penetration test.
// A fish the script cannot put clear fades out where it was last drawn and in again where it is clear (`fade`, the
// data's second row): dithered, each pixel drawn or not, so it stays in the opaque pass with the other fish.
// Lit as anything else under the water (Godot's fog, and from medium up the water column pass's colour and caustics,
// which read its depth): the model's colours, each fish a little lighter or darker, a silvery belly and lower flanks
// (where the body faces down) that mirror the water's light around them; the tail fin a little see-through looking
// (the water's colour through it).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform float elapsed = 0.0;
// per instance (by INSTANCE_ID, in the first row): x the speed in body lengths a second, y the tail beat's phase at the step
// (radians), z the fish's own variation (0-1), w the turn rate (radians a second, left positive); in the second row x
// how much of it is drawn (1 all, 0 none)
uniform sampler2D fish_data : filter_nearest, repeat_disable;
// the body's wave: the tail's sideways swing, in body lengths, and how much of a wave is along the body
uniform float swing = 0.09;
uniform float wavelength = 1.1;
uniform float beat_min = 1.5;
uniform float beat_max = 16.0;
// the belly's mirror of the water's light, and how much each fish's colour varies
uniform float silver = 0.5;
uniform float variation = 0.15;
uniform float roughness = 0.45;

varying float up;
varying float own;
varying float fade;
varying vec3 world_normal;
varying vec3 world_position;

void vertex() {
	vec4 data = texelFetch(fish_data, ivec2(INSTANCE_ID, 0), 0);
	float speed = data.x;
	float turn = data.w;
	float beat = clamp(speed / 0.7, beat_min, beat_max);
	float phase = data.y + TAU * beat * elapsed;
	// 0 at the nose to 1 at the tail fin's tips
	float s = VERTEX.z + 0.5;
	// the wave grows from a little behind the head to the tail, as the model's alpha (0 to 1) says; the head swings a
	// little the other way
	float a = swing * (0.08 + 0.92 * COLOR.a) - swing * 0.12 * (1.0 - s) * (1.0 - s);
	float w = phase - TAU * s / wavelength;
	float side = a * sin(w);
	VERTEX.x += side;
	// the surface turns with the bend
	float slope = a * cos(w) * TAU / wavelength;
	NORMAL = normalize(NORMAL + vec3(0.0, 0.0, -NORMAL.x * slope));
	// on from the step: turned by turn * elapsed about the fish's up, and moved along the chord of that arc
	float yaw = turn * elapsed;
	float c = cos(yaw);
	float sn = sin(yaw);
	mat3 r = mat3(vec3(c, 0.0, -sn), vec3(0.0, 1.0, 0.0), vec3(sn, 0.0, c));
	float half_yaw = yaw * 0.5;
	vec3 chord = vec3(-sin(half_yaw), 0.0, -cos(half_yaw)) * speed * elapsed;
	VERTEX = r * VERTEX + chord;
	NORMAL = r * NORMAL;
	// which way the body faces, up (1) or down (-1), in the fish's own frame (no UVs on the models)
	up = NORMAL.y * inversesqrt(max(dot(NORMAL, NORMAL), 1e-8));
	own = data.z;
	fade = texelFetch(fish_data, ivec2(INSTANCE_ID, 1), 0).x;
	world_normal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float v = (own - 0.5) * 2.0 * variation;
	// the belly and the lower flanks, where the body faces down (the fins, facing sideways, a little)
	// (no branches, no smoothstep with its edges reversed: with them the web build on ANGLE's Vulkan backend drew a fish
	// now and then as huge black shards; the per-instance data's texture, not custom data, is what stopped it altogether)
	float pale = 1.0 - smoothstep(-0.5, 0.3, up);
	// the tail fin (the part that bends most), a little see-through looking
	float fin = smoothstep(0.65, 1.0, COLOR.a);
	ALBEDO = COLOR.rgb * (1.0 + v * mix(1.0, 0.5, pale));
	ROUGHNESS = mix(roughness, 0.7, fin);
	SPECULAR = 0.5;
	METALLIC = 0.0;
	// the belly's scales mirror the water's light around the fish (what makes them hard to see from the side); the
	// tail fin lets some of the water's light through
	float depth = max(water_surface_y - world_position.y, 0.0);
	vec3 light = water_scatter_color * water_light_at_depth(depth);
	vec3 n = world_normal * inversesqrt(max(dot(world_normal, world_normal), 1e-8));
	float side_on = 1.0 - abs(n.y);
	vec3 mirror = light * silver * pale * (0.4 + 0.6 * side_on) * (1.0 - fin);
	vec3 through = light * 0.2 * fin;
	EMISSION = to_buffer_added(mirror + through);
	// fading: a pixel is drawn where the fade is over a screen-space noise (interleaved gradient noise), none at 0, all
	// at 1; through the alpha scissor (no blending)
	float noise = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	ALPHA = clamp(0.5 + fade * 1.01 - 0.005 - noise, 0.0, 1.0);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
