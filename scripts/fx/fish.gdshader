// The schools' fish (scripts/fx/fish_schools.gd): one MultiMesh per school, its mesh one body length long along -z
// (scripts/fx/fish_mesh.gd), each instance scaled to its fish's length.
// Each instance is where the school's last step left its fish; from there the fish goes on swimming along its
// heading, turning at the rate it was turning, for the time since (`elapsed`, which the script never lets past what its
// clearances allow for), so the fish move smoothly between the steps. The body bends in a wave that runs back along
// it, growing toward the tail, as fast as the tail beats (a beat for every 0.7 body lengths swum, and at least
// `beat_min` a second), the phase handed on from step to step. Fish(_schools.gd) works out the same pose on the CPU
// (drawn_transform()), for the penetration test.
// Lit as anything else under the water (Godot's fog, and from medium up the water column pass's colour and caustics,
// which read its depth): a darker back and a pale, silvery belly that mirrors the water's light around it, the
// species' markings, dark eyes; fins a little see-through looking (paler, the water's colour through them).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform float elapsed = 0.0;
// per instance (by INSTANCE_ID, in the first row): x the speed in body lengths a second, y the tail beat's phase at the step
// (radians), z the fish's own variation (0-1), w the turn rate (radians a second, left positive)
uniform sampler2D fish_data : filter_nearest, repeat_disable;
// the body's wave: the tail's sideways swing, in body lengths, and how much of a wave is along the body
uniform float swing = 0.09;
uniform float wavelength = 1.1;
uniform float beat_min = 1.5;
uniform float beat_max = 16.0;
uniform vec3 back_color : source_color = vec3(0.2, 0.5, 0.5);
uniform vec3 belly_color : source_color = vec3(0.8, 0.85, 0.8);
uniform vec3 fin_color : source_color = vec3(0.4, 0.6, 0.6);
uniform vec3 tail_color : source_color = vec3(0.4, 0.6, 0.6);
// a stripe along the back (fusiliers' yellow), and dark bars across the body (sergeant majors')
uniform vec3 stripe_color : source_color = vec3(1.0, 0.85, 0.2);
uniform float stripe = 0.0;
uniform float bars = 0.0;
uniform float bar_count = 5.0;
// the belly's mirror of the water's light, and how much each fish's colour varies
uniform float silver = 0.5;
uniform float variation = 0.15;
uniform float roughness = 0.45;

varying float part;
varying float along;
varying float up;
varying float own;
varying vec3 world_normal;
varying vec3 world_position;

void vertex() {
	vec4 data = texelFetch(fish_data, ivec2(INSTANCE_ID, 0), 0);
	float speed = data.x;
	float turn = data.w;
	float beat = clamp(speed / 0.7, beat_min, beat_max);
	float phase = data.y + TAU * beat * elapsed;
	float s = UV.x;
	// the wave grows from a little behind the head to the tail; the head swings a little the other way
	float a = swing * (0.08 + 0.92 * s * s) - swing * 0.12 * (1.0 - s) * (1.0 - s);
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
	part = UV2.x;
	along = s;
	up = UV.y;
	own = data.z;
	// (a hidden fish's basis is zero)
	world_normal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float v = (own - 0.5) * 2.0 * variation;
	vec3 back = back_color * (1.0 + v);
	vec3 belly = belly_color * (1.0 + v * 0.5);
	// countershaded: dark above, pale below, a soft line between them a little above the middle
	// (no branches on the fish's parts, no smoothstep with its edges reversed: with them the web build on ANGLE's Vulkan
	// backend drew a fish now and then as huge black shards; the per-instance data's texture, not custom data, is what
	// stopped it altogether)
	float pale = 1.0 - smoothstep(-0.25, 0.35, up);
	vec3 body = mix(back, belly, pale);
	body = mix(body, stripe_color, stripe * (1.0 - smoothstep(0.0, 0.2, abs(up - 0.42))) * smoothstep(0.15, 0.3, along));
	float b = smoothstep(0.55, 0.8, sin(TAU * bar_count * (along - 0.18) / 0.62));
	body = mix(body, vec3(0.04, 0.05, 0.06), bars * b * step(0.18, along) * step(along, 0.8) * smoothstep(-0.6, 0.0, up));
	float fin = step(0.5, part);
	vec3 color = mix(body, mix(tail_color, fin_color, step(1.5, part)), fin);
	// the eye: dark, ringed paler
	float eye = length(vec2((along - 0.1) * 1.4, up - 0.28));
	color = mix(color, mix(vec3(0.02), belly, smoothstep(0.045, 0.07, eye)), (1.0 - fin) * (1.0 - step(0.075, eye)));
	ALBEDO = color;
	ROUGHNESS = mix(roughness, 0.7, fin);
	SPECULAR = 0.5;
	METALLIC = 0.0;
	// the belly's scales mirror the water's light around the fish (what makes them hard to see from the side); fins
	// let some of the water's light through
	float depth = max(water_surface_y - world_position.y, 0.0);
	vec3 light = water_scatter_color * water_light_at_depth(depth);
	vec3 n = world_normal * inversesqrt(max(dot(world_normal, world_normal), 1e-8));
	float side_on = 1.0 - abs(n.y);
	vec3 mirror = light * silver * pale * (0.4 + 0.6 * side_on) * (1.0 - fin);
	vec3 through = light * 0.35 * fin;
	EMISSION = to_buffer_added(mirror + through);
}
