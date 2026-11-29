// A floating hull's own material (the support boat's, vehicles/boat), as the glTF's flat colour gave it, but lit the way
// a hull is under the water (scripts/fx/underwater_look.gd puts it in place of the boat's opaque materials). The sun
// does not reach under a hull, and the environment's ambient light is the same from every side, so under the water a
// hull showed as one flat blue: here the light that comes up from the water below and around it lights it instead,
// strongest on what faces down and close to the surface, with the shimmer of the caustics the waves focus, and a rim
// where it turns away from the view. Above the water it is the plain material. Fog, haze and the colour the water
// takes away are the water column pass's, as for everything else.
shader_type spatial;
render_mode cull_back;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
// how much of the water's glow from below lights the hull, and how much rim it has
uniform float upwelling = 1.4;
uniform float rim = 0.6;
// m, half the hull's beam (its local x): the light under it fades from its chines in toward the keel
uniform float half_beam = 1.15;
// the layer of the camera at the surface that shows what is above the water through Snell's window, which has no sun of
// its own (scripts/fx/underwater_look.gd, ABOVE_WATER_LAYER)
uniform uint above_water_layer = 262144u;
// how much the caustics move on it (0 at quality low, where the level's own caustics are left)
uniform float shimmer = 1.0;

varying vec3 world_position;
varying vec3 world_normal;
varying float across;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	across = abs(VERTEX.x) / half_beam;
}

void fragment() {
	ALBEDO = albedo.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	SPECULAR = specular;
	float depth = water_surface_y - world_position.y;
	if (CAMERA_VISIBLE_LAYERS == above_water_layer) {
		// seen through Snell's window: that camera leaves out the level's sun, and its shadow map, so the sun is here
		// (where it is in the air, from the way its light goes in the water), unshadowed
		vec2 across_sun = -water_sun_direction.xz * 1.33;
		vec3 to_sun = vec3(across_sun.x, sqrt(max(1.0 - dot(across_sun, across_sun), 0.0)), across_sun.y);
		float sun = max(dot(normalize(world_normal), to_sun), 0.0);
		EMISSION = to_buffer_added(albedo.rgb * water_sun_color / 0.6 * sun * 0.8);
	} else {
		// a hand's width under the surface the water's light takes over (the waterline itself bobs with the waves)
		float under = smoothstep(-0.02, 0.08, depth);
		if (under > 0.0) {
			vec3 n = normalize(world_normal);
			vec3 to_camera = normalize(CAMERA_POSITION_WORLD - world_position);
			vec3 light = water_scatter_color * water_light_at_depth(max(depth, 0.0));
			// the water glows all round, more from below where the sand throws the sunlight back up; the light under a
			// hull is brightest near the waterline, where it also comes in from the sides
			float below = 0.45 + 0.55 * clamp(-n.y, 0.0, 1.0);
			float near_surface = mix(0.7, 1.15, exp(-depth * 1.5));
			// and it comes in under it from the sides: the middle of the bottom, along the keel, is in the hull's own shade
			float shade = mix(0.45, 1.1, smoothstep(0.05, 1.0, across));
			// the sunlight the waves focus on the sand, thrown back up: soft, slow, moving patches, not the sharp web
			// they draw on the sand
			float patches = 1.0;
			if (shimmer > 0.0) {
				float c = water_caustics_at(world_position * 0.35, TIME * 0.5);
				patches = mix(1.0, 0.7 + 0.8 * smoothstep(0.1, 1.4, c), shimmer * clamp(-n.y, 0.0, 1.0));
			}
			// paint seen in the water's blue-green light loses some of its own colour
			vec3 paint = mix(albedo.rgb, vec3(dot(albedo.rgb, vec3(0.3, 0.5, 0.2))), 0.5);
			vec3 lit = paint * light * upwelling * below * near_surface * shade * patches;
			// the edge of the hull against the brighter water behind it
			float edge = pow(1.0 - clamp(dot(n, to_camera), 0.0, 1.0), 3.0);
			lit += light * rim * edge;
			EMISSION = to_buffer_added(lit * under);
			ALBEDO = mix(albedo.rgb, paint, under) * mix(1.0, 0.7, under);
			// the environment's even ambient light is what made the hull flat: less of it under the water, where the
			// water's light above stands in for it
			AO = mix(1.0, 0.45, under);
			AO_LIGHT_AFFECT = 0.0;
		}
	}
}
