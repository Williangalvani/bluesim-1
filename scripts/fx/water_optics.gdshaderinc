// The water's optics, shared by the shaders that draw it (scripts/fx/underwater_look.gd sets these every frame; the
// global uniforms are declared in project.godot). Colours are linear.
//
// The scene's colours are in different spaces on the two renderers: Forward+ draws linear values into a float buffer,
// the compatibility renderer (web) sRGB-encoded ones, and it reads a shader's ALBEDO the same way. So a shader works
// out its light in linear and hands it over with to_buffer(), and takes what is on screen with from_buffer().

// world height of the water's surface
global uniform float water_surface_y;
// per metre, what the water takes out of the light on top of the environment's grey fog: red goes first, then green
global uniform vec3 water_absorption;
// the environment's fog: its colour (linear) and density, which Godot mixes into everything opaque
global uniform vec3 water_fog_color;
global uniform float water_fog_density;
// per metre, what the sunlight and the light of the sky lose on the way down to a point, all of it, grey and colour
global uniform vec3 water_column_extinction;

vec3 srgb_to_linear_ext(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

vec3 linear_to_srgb_ext(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

vec3 to_buffer(vec3 linear) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return linear_to_srgb_ext(linear);
#else
	return linear;
#endif
}

vec3 from_buffer(vec3 c) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return srgb_to_linear_ext(c);
#else
	return c;
#endif
}

// a factor that scales linear light, for scaling what is on screen (sRGB-encoded on the compatibility renderer)
vec3 buffer_factor(vec3 f) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return pow(max(f, vec3(0.0)), vec3(1.0 / 2.2));
#else
	return f;
#endif
}

// how much of the light survives d metres of water, by colour, on top of the grey fog
vec3 water_transmittance(float d) {
	return exp(-water_absorption * d);
}

// how much of the light from above is left at a depth
vec3 water_light_at_depth(float depth) {
	return exp(-water_column_extinction * depth);
}

// how deep a point is
float water_depth_at(float y) {
	return max(water_surface_y - y, 0.0);
}

// Godot's fog amount for a point d metres from the camera (exponential fog, no height fog)
float water_fog_amount(float d) {
	return 1.0 - exp(-d * water_fog_density);
}

// a little noise to break up the banding of smooth dark gradients in an 8- or 10-bit buffer
float water_dither(vec2 frag) {
	return fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) - 0.5;
}
