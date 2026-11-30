// The sun's view of the water, for its shadows and the caustics' under the water: drawn by a quad that covers the
// picture of an orthographic camera looking down along the sunlight in the water (scripts/fx/underwater_look.gd), it
// writes how far along the sunlight the first thing it meets is, from the camera, as a fraction of the camera's reach in
// two bytes (red the high digit, green the low). The water column pass (scripts/fx/water_column.gdshader) shades what is
// further along than that, softly (under the boat, the rocks, the table corals' tops, the ROV), and draws no caustics
// there. Only that camera draws it: every other camera sees the quad's layer too, and gets it pushed out of its view.
shader_type spatial;
render_mode unshaded, fog_disabled, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled;

#include "res://scripts/fx/water_optics.gdshaderinc"

uniform sampler2D depth_texture : hint_depth_texture, filter_nearest, repeat_disable;
// the cull mask of the camera that draws the map (its own, which no other camera has)
uniform uint map_layers = 0u;
// m, the camera's reach
uniform float map_far = 60.0;

void vertex() {
	if (CAMERA_VISIBLE_LAYERS == map_layers) {
		POSITION = vec4(VERTEX.xy, 0.5, 1.0);
	} else {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
}

void fragment() {
	float depth = texture(depth_texture, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	float along = clamp(-view.z / view.w / map_far, 0.0, 0.9999);
	// two digits of 191 each, as bytes 64-254: the compatibility renderer does not keep the darkest quarter of a byte
	// as it is written (16 comes back 12, 48 comes back 47), so neither digit goes there
	float high = floor(along * 191.0);
	float low = floor(fract(along * 191.0) * 191.0);
	vec3 bytes = vec3(64.0 + high, 64.0 + low, 0.0) / 255.0;
	// so that the picture's bytes are exactly these: the compatibility renderer stores what it is given (without glow,
	// as here, its values are already sRGB-encoded), Forward+ encodes its linear values to sRGB at the end
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ALBEDO = bytes;
#else
	ALBEDO = srgb_to_linear_ext(bytes);
#endif
}
