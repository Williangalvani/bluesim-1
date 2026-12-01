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
// the light the water itself scatters toward the camera, looking level just under the surface (linear)
global uniform vec3 water_scatter_color;
// the way the sunlight goes in the water, refracted at the surface (pointing down), and its colour (linear)
global uniform vec3 water_sun_direction;
global uniform vec3 water_sun_color;
// how bright the caustics the waves focus on what is under them are (0: none)
global uniform float water_caustics;
// the vehicle's lamps, as one: where they are, which way they point, the cosine of their cone's half angle, their
// reach in metres, and their light (linear, times their energy; black while off)
global uniform vec3 water_lamp_position;
global uniform vec3 water_lamp_direction;
global uniform float water_lamp_cone;
global uniform float water_lamp_range;
global uniform vec3 water_lamp_color;
// per metre, what the sunlight and the light of the sky lose on the way down to a point, all of it, grey and colour
global uniform vec3 water_column_extinction;
// m, how far one sees under the water (scripts/fx/water_visibility.gd): a dark thing that far off keeps 1 % of its
// contrast
global uniform float water_visibility;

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

// linear light to add onto what is on screen with blend_add: on the compatibility renderer it adds to sRGB values,
// where the same light shows about 1.6 times brighter over the water's usual darks, so less of it
vec3 to_buffer_added(vec3 linear) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return linear * 1.6;
#else
	return linear;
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

// how much of the lamps' light reaches a point (linear), the water taking its colour along the way
vec3 water_lamp_light(vec3 p) {
	vec3 to = p - water_lamp_position;
	float d = length(to);
	float cone = smoothstep(water_lamp_cone, mix(water_lamp_cone, 1.0, 0.5), dot(to / max(d, 0.001), water_lamp_direction));
	float reach = 1.0 - smoothstep(water_lamp_range * 0.6, water_lamp_range, d);
	return water_lamp_color * cone * reach / (1.0 + d * d) * water_transmittance(d) * exp(-water_fog_density * d);
}

// how deep a point is
float water_depth_at(float y) {
	return max(water_surface_y - y, 0.0);
}

// the colour of the haze looking along dir (unit, world) from a point at depth: brighter toward the surface and the
// sun, darker downward and deeper (the light in the water mostly comes down: from level, e^0.95 times as bright straight
// up, e^-0.95 times straight down); the light it scatters comes from the water around the middle of the view, at most
// 12 m away, so a short look down is not as dark as the deep
vec3 water_haze(vec3 dir, float camera_depth, float d) {
	float depth = max(camera_depth - dir.y * min(d, 12.0) * 0.5, 0.0);
	float up = 0.944 * exp(0.95 * dir.y);
	float toward_sun = max(dot(dir, -water_sun_direction), 0.0);
	vec3 sun = water_sun_color * (0.35 * pow(toward_sun, 6.0) + 0.6 * pow(toward_sun, 40.0));
	return (water_scatter_color * up + sun) * water_light_at_depth(depth);
}

// Godot's fog amount for a point d metres from the camera (exponential fog, no height fog)
float water_fog_amount(float d) {
	return 1.0 - exp(-d * water_fog_density);
}

// how much of the water's own haze is in front of what is d metres away, by colour: as much as the water took out of
// the light from it, grey and colour, so that a thing keeps exp(-attenuation * d) of its contrast
vec3 water_haze_amount(float d) {
	return 1.0 - exp(-d * water_fog_density) * water_transmittance(d);
}

vec2 water_hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return fract(sin(p) * 43758.5453);
}

// one layer of caustics: the bright web along the edges of drifting cells, 1 on a line and fading to 0 in a cell
float water_caustic_layer(vec2 p, float t, float sharpness) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	float f1 = 8.0;
	float f2 = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = 0.5 + 0.45 * sin(t + 6.2831 * water_hash2(cell + g));
			vec2 r = g + o - f;
			float dd = dot(r, r);
			if (dd < f1) {
				f2 = f1;
				f1 = dd;
			} else if (dd < f2) {
				f2 = dd;
			}
		}
	}
	return exp(-(sqrt(f2) - sqrt(f1)) * sharpness);
}

// the caustics at a point of the world, where the light that reaches it came in through the surface: two layers
// drifting their own ways, brightest where their webs cross; wider and softer deeper down
float water_caustics_at(vec3 world, float t) {
	float depth = water_depth_at(world.y);
	vec2 entry = world.xz + water_sun_direction.xz / min(water_sun_direction.y, -0.2) * depth;
	float spread = 1.0 + 0.08 * depth;
	float sharpness = 16.0 / spread;
	vec2 p = entry * 1.25 / spread;
	// bend the cells' straight edges into the curves the waves draw
	p += 0.22 * vec2(sin(p.y * 2.1 + t * 0.7), sin(p.x * 1.9 - t * 0.6));
	float a = water_caustic_layer(p + vec2(0.11, 0.07) * t, t * 0.9, sharpness);
	float b = water_caustic_layer(p * 1.31 + vec2(3.7, 1.3) - vec2(0.05, 0.13) * t, t * 1.1 + 2.0, sharpness);
	return a * b * 3.0 + 0.35 * (a + b);
}

// a little noise to break up the banding of smooth dark gradients in an 8- or 10-bit buffer
float water_dither(vec2 frag) {
	return fract(52.9829189 * fract(dot(frag, vec2(0.06711056, 0.00583715)))) - 0.5;
}

// the light shafts' pattern where the sunlight came in through the surface (entry, world xz, along a stretch of a view
// `along` m long there) to a depth, from the picture of the waves' focal points (spots, made by
// scripts/fx/underwater_look.gd: a point to each of its 8x8 cells, off its middle, each in one of four
// channels that flare and fade at their own pace as the waves pass; mean, the mean of its channels added up). Two layers
// of it, drifting their own ways with the waves (as the caustics' do), taken in all along the stretch (the filtering
// along the gradient does that), and wider and softer the deeper, as the focus is lost; flares, how bright each layer's
// four channels are at the time t (water_shaft_flares()), and layers, 1 for the first alone (fewer shafts, half the
// work) or 2. 1 on average, 0 between the shafts
float water_shaft_pattern(sampler2D spots, float mean, vec2 entry, vec2 along, float depth, float t, vec4 flares_a,
		vec4 flares_b, int layers) {
	// the picture's cells are 1 / 0.6 m across under the surface, a little wider deeper
	float scale = 0.6 / 8.0 / (1.0 + 0.04 * depth);
	float blur = (1.0 - exp(-0.06 * depth)) * 0.035;
	vec2 a_along = along * scale;
	vec2 a_side = length(a_along) > 1e-5 ? normalize(vec2(-a_along.y, a_along.x)) * blur : vec2(blur, 0.0);
	vec4 a = textureGrad(spots, entry * scale + vec2(0.015, 0.009) * t, a_along, a_side);
	if (layers < 2) {
		return dot(a, flares_a) * 2.0 / mean;
	}
	vec4 b = textureGrad(spots, entry * scale * 1.7 + vec2(0.37, 0.61) - vec2(0.006, 0.019) * t, a_along * 1.7, a_side * 1.7);
	return (dot(a, flares_a) + dot(b, flares_b)) / mean;
}

// how bright the four channels of the focal points' picture are at the time t, for the first layer of the shafts'
// pattern (layer 0) or the second (1): each from 0 to 1, at its own pace
vec4 water_shaft_flares(float t, float layer) {
	return 0.5 + 0.5 * sin(t * mix(vec4(1.1, 1.7, 2.3, 1.4), vec4(1.5, 1.2, 1.9, 2.6), layer)
			+ mix(vec4(0.0, 2.1, 4.2, 1.3), vec4(3.3, 0.7, 5.1, 2.4), layer));
}
