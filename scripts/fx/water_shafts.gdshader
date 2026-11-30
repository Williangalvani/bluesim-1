// Shafts of sunlight down from the surface, wherever the camera is, at quality low: thin sheets of light on a grid
// fixed to the world (so they stay put as the camera moves), the grid's cells around the camera taking turns at having
// one (from medium up scripts/fx/water_shaft_volume.gdshader draws the shafts instead). Each runs
// along the refracted sunlight and turns about its length to face the camera; brightest just under the surface and
// looking toward the sun, they fade with depth, with distance (before the visibility) and right in front of the
// camera, and flicker as the waves above them focus the light. scripts/fx/underwater_look.gd builds the mesh: a
// strip of quads per cell of the grid, UV across (-1 to 1) and down (0 to 1) the shaft, UV2.x the cell's number.
shader_type spatial;
render_mode blend_add, unshaded, fog_disabled, depth_draw_never, cull_disabled, shadows_disabled, world_vertex_coords;

#include "res://scripts/fx/water_optics.gdshaderinc"

// cells across the grid, and metres between them
uniform float cells = 6.0;
uniform float spacing = 4.0;
uniform float shaft_length = 14.0;
uniform float strength = 0.5;
// of the cells, how many have a shaft
uniform float density = 0.6;
// the picture of the waves' focal points (water_shaft_pattern())
uniform sampler2D shaft_spots : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float shaft_spots_mean = 1.0;

varying float brightness;
varying float across;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

void vertex() {
	float i = UV2.x;
	vec2 cam = CAMERA_POSITION_WORLD.xz;
	vec3 down = water_sun_direction;
	float camera_depth = water_depth_at(CAMERA_POSITION_WORLD.y);
	// the shafts that cross the camera's depth near it start up-sun of it
	vec2 centre = cam - down.xz / min(down.y, -0.2) * camera_depth;
	vec2 first = floor(centre / spacing) - floor(cells * 0.5);
	vec2 cell = first + vec2(mod(i, cells), floor(i / cells));
	float r = hash(cell);
	float r2 = hash(cell + 17.3);
	vec2 top = (cell + 0.15 + 0.7 * vec2(r, r2)) * spacing;
	float width = mix(0.25, 1.0, hash(cell + 5.1));
	float along = UV.y * shaft_length * mix(0.6, 1.0, r2);
	vec3 point = vec3(top.x, water_surface_y, top.y) + down * along;
	vec3 to_camera = normalize(CAMERA_POSITION_WORLD - point);
	vec3 side = normalize(cross(down, to_camera));
	VERTEX = point + side * UV.x * width * 0.5;
	across = UV.x;
	// a cell without a shaft draws nothing
	float present = step(r * 0.7 + r2 * 0.3, density);
	float d = length(CAMERA_POSITION_WORLD - point);
	// as the waves above it focus the light: the shafts' pattern where it comes in through the surface, as the volume
	// of them (scripts/fx/water_shaft_volume.gdshader) and the caustics have it
	float focus = water_shaft_pattern(shaft_spots, shaft_spots_mean, top, vec2(0.0), water_depth_at(point.y), TIME,
			water_shaft_flares(TIME, 0.0), water_shaft_flares(TIME, 1.0), 2);
	float flicker = 0.35 + 0.45 * min(focus, 3.0);
	float toward_sun = max(dot(-to_camera, -down), 0.0);
	brightness = present * flicker
		* smoothstep(0.0, 0.08, UV.y) * (1.0 - smoothstep(0.55, 1.0, UV.y))
		* smoothstep(2.0, 7.0, d) * (1.0 - smoothstep(water_visibility * 0.55, water_visibility * 0.95, d))
		// toward the grid's edge, where the cells wrap round as the camera moves
		* (1.0 - smoothstep(0.45, 0.95, length(top - centre) / ((cells * 0.5 - 0.5) * spacing)))
		* exp(-0.08 * water_depth_at(point.y))
		* (0.35 + 1.4 * pow(toward_sun, 4.0));
}

void fragment() {
	// on the camera's side of the surface only
	if (CAMERA_POSITION_WORLD.y > water_surface_y) {
		discard;
	}
	float edge = 1.0 - across * across;
	vec3 light = water_sun_color * water_light_at_depth(water_depth_at(CAMERA_POSITION_WORLD.y)) * strength;
	ALBEDO = to_buffer_added(light * brightness * edge * edge);
}
