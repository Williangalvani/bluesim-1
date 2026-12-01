// The life of a bubble the thrusters' wash leaves on the camera's dome (scripts/dome_bubbles.gd), in the camera's frame:
// it lands somewhere on the dome and stays, held by where its rim wets the dome, slowly growing as the air in the water
// around it comes out into it. Its buoyancy, along the dome, and the water going past the moving dome push it; while
// the push is weaker than its hold it only creeps, and once it is stronger, as the bubble grows and its rim gives way,
// it slides, up the dome or out with the flow. Where the dome faces upward enough, or the flow tears at it, it comes
// off and rises as a free bubble in the water, as fast as a bubble its size does, wobbling from side to side, and the
// vehicle leaves it behind as it moves; it is gone once out of the camera's view.
//
// The dome is drawn, as before, as the flat patch dome_distance in front of the camera, just past its near plane, which
// from the camera looks the same as the curved dome; which way along the dome is up is worked out on the curved one.
// Each particle keeps: CUSTOM.x its age, CUSTOM.y how long it has been free (0 while on the dome), CUSTOM.z its size
// when it landed, CUSTOM.w a random number of its own (which the bubbles' shader uses too); VELOCITY its direction from
// the camera while on the dome and its velocity in the world once free; USERDATA1.xyz where it is in the world once free.
shader_type particles;
render_mode disable_velocity, disable_force;

// the emitter's global transform (the camera's) and its inverse, this frame
uniform mat4 camera_transform;
uniform mat4 to_camera;
// m/s, the water's velocity past the camera, in the world
uniform vec3 water_flow;
// m, half the patch of the dome the bubbles land on, at dome_distance (the camera's view)
uniform vec2 extents = vec2(0.08, 0.04);
uniform float dome_distance = 0.055;
// m, of the real dome, round the camera, for how far an angle along it is
uniform float dome_radius = 0.05;
// m, of the quad at scale 1 (scripts/dome_bubbles.gd's RADIUS)
uniform float radius = 0.00325;
uniform float scale_min = 0.1;
uniform float scale_max = 0.35;
// s, the longest a bubble stays on the dome, so it is off and gone before its particle is emitted again
uniform float hold_max = 7.0;
// s, the longest a free bubble is followed
uniform float free_max = 2.5;

uint hash(uint x) {
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = (x >> uint(16)) ^ x;
	return x;
}

float rand_from_seed(inout uint seed) {
	seed = hash(seed);
	return float(seed % uint(65536)) / 65535.0;
}

// four more random numbers of the bubble's own, from CUSTOM.w
vec4 traits(float id) {
	return fract(sin(vec4(id * 91.7 + 1.3, id * 47.3 + 7.1, id * 13.9 + 3.7, id * 71.1 + 5.9)) * 43758.5453);
}

// how big it is, at age s on the dome: from nothing as it lands, then growing by up to `grow` of its size
float size_at(float landed, float age, float grow) {
	return landed * smoothstep(0.0, 0.2, age) * (1.0 + grow * (1.0 - exp(-age / 3.0)));
}

mat4 placed(vec3 at, float size) {
	return mat4(vec4(size, 0.0, 0.0, 0.0), vec4(0.0, size, 0.0, 0.0), vec4(0.0, 0.0, size, 0.0), vec4(at, 1.0));
}

void start() {
	uint seed = hash(NUMBER + uint(1) + RANDOM_SEED);
	vec2 at = vec2(rand_from_seed(seed), rand_from_seed(seed)) * 2.0 - 1.0;
	VELOCITY = normalize(vec3(at * extents, -dome_distance));
	CUSTOM = vec4(0.0, 0.0, mix(scale_min, scale_max, rand_from_seed(seed)), rand_from_seed(seed));
	USERDATA1 = vec4(0.0);
	TRANSFORM = placed(VELOCITY * dome_distance / -VELOCITY.z, 0.0);
}

void process() {
	// how much it grows, how firmly it holds on, how long its hold takes to give way, where its wobble starts
	vec4 own = traits(CUSTOM.w);
	float age = CUSTOM.x + DELTA;
	CUSTOM.x = age;
	vec3 up = normalize(mat3(to_camera) * vec3(0.0, 1.0, 0.0));
	if (CUSTOM.y == 0.0) {
		float size = size_at(CUSTOM.z, age, mix(0.2, 0.5, own.x));
		float r_mm = radius * size * 1000.0;
		// buoyancy over the hold of its rim, as a bubble's volume does over its rim's length: a bubble of 0.9 mm pushes
		// as hard as an average one holds
		float bond = r_mm * r_mm / 0.8;
		vec3 n = VELOCITY;
		// the water speeds up round the dome to half as fast again as it comes at it, along it
		vec3 flow = mat3(to_camera) * water_flow;
		vec3 flow_along = 1.5 * (flow - dot(flow, n) * n);
		vec3 push = bond * (up - dot(up, n) * n) + 2.0 * r_mm * flow_along;
		float hold = mix(0.6, 1.4, own.y) * max(1.0 - age / mix(5.0, 9.0, own.z), 0.0);
		float strength = length(push);
		// m/s: a creep, then a slide
		float speed = 0.004 * strength + 0.02 * max(strength - hold, 0.0);
		vec3 slide = push / max(strength, 1e-5) * speed;
		n = normalize(n + slide * DELTA / dome_radius);
		VELOCITY = n;
		vec3 at = n * dome_distance / max(-n.z, 0.05);
		TRANSFORM = placed(at, size);
		// gone round the dome out of view
		if (n.z > -0.3) {
			ACTIVE = false;
		}
		float lift = bond * dot(up, n) + r_mm * length(flow_along);
		if (lift > 1.5 * hold + 0.3 || age > hold_max) {
			// off, at the dome's velocity (the camera's) and a little out from it
			USERDATA1.xyz = (camera_transform * vec4(at, 1.0)).xyz;
			VELOCITY = -water_flow + mat3(camera_transform) * (slide + 0.03 * n);
			CUSTOM.y = 1e-4;
		}
	} else {
		float loose = CUSTOM.y + DELTA;
		CUSTOM.y = loose;
		float size = size_at(CUSTOM.z, age - loose, mix(0.2, 0.5, own.x));
		float r_mm = radius * size * 1000.0;
		// as fast as a bubble its size rises, about 0.1 m/s per mm across, up to the 0.28 m/s of the bigger ones, which
		// rise wobbling to and fro and round
		float rise = clamp(0.2 * r_mm, 0.1, 0.28);
		float turn = 6.0 * TAU * loose + own.w * TAU;
		vec3 wobble = 0.35 * rise * smoothstep(0.5, 1.0, r_mm) * vec3(cos(turn), 0.0, 0.6 * sin(turn));
		// the water stops its own speed in a few hundredths of a second
		vec3 velocity = mix(vec3(0.0, rise, 0.0) + wobble, VELOCITY, exp(-DELTA / 0.05));
		vec3 position = USERDATA1.xyz + velocity * DELTA;
		vec3 at = (to_camera * vec4(position, 1.0)).xyz;
		// the dome coming at it pushes it aside, out from the middle
		if (at.z > -dome_distance && at.z < -0.01) {
			vec2 out_from = length(at.xy) > 1e-4 ? normalize(at.xy) : vec2(0.0, 1.0);
			at.xy += out_from * (at.z + dome_distance);
			at.z = -dome_distance;
			position = (camera_transform * vec4(at, 1.0)).xyz;
		}
		USERDATA1.xyz = position;
		VELOCITY = velocity;
		TRANSFORM = placed(at, size);
		if (loose > free_max || at.z > -0.01 || abs(at.y) > -at.z || abs(at.x) > -1.7 * at.z) {
			ACTIVE = false;
		}
	}
}
