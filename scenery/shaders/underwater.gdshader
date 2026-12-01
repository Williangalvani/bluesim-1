/*
Realistic Water Shader for GODOT 3.1.1

Copyright (c) 2019 UnionBytes, Achim Menzel (alias AiYori)

Permission is hereby granted, free of charge, to any person obtaining a copy of this 
software and associated documentation files (the \"Software\"), to deal in the Software
without restriction, including without limitation the rights to use, copy, modify,
merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so, subject to the following
conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE
OR OTHER DEALINGS IN THE SOFTWARE.

-- UnionBytes <https://www.unionbytes.de/>
-- YouTube: <https://www.youtube.com/user/UnionBytes>
*/


// For this shader min. GODOT 3.1.1 is required, because 3.1 has a depth buffer bug!
shader_type 	spatial;
render_mode 	cull_disabled,diffuse_burley,specular_disabled, blend_mix, fog_disabled;

// BlueSim: the water's optics (surface height, haze, sun), shared with the other water shaders
#include "res://scripts/fx/water_optics.gdshaderinc"


// Wave settings:
uniform float	wave_speed		 = 0.5; // Speed scale for the waves
uniform vec4	wave_a			 = vec4(1.0, 1.0, 0.35, 3.0); 	// xy = Direction, z = Steepness, w = Length
uniform	vec4	wave_b			 = vec4(1.0, 0.6, 0.30, 1.55);	// xy = Direction, z = Steepness, w = Length
uniform	vec4	wave_c			 = vec4(1.0, 1.3, 0.25, 0.9); 	// xy = Direction, z = Steepness, w = Length

// Surface settings:
uniform vec2 	sampler_scale 	 = vec2(0.25, 0.25); 			// Scale for the sampler
uniform vec2	sampler_direction= vec2(0.05, 0.04); 			// Direction and speed for the sampler offset

uniform sampler2D uv_sampler : hint_anisotropy; 						// UV motion sampler for shifting the normalmap
uniform vec2 	uv_sampler_scale = vec2(0.25, 0.25); 			// UV sampler scale
uniform float 	uv_sampler_strength = 0.04; 					// UV shifting strength

uniform sampler2D normalmap_a_sampler : hint_normal;			// Normalmap sampler A
uniform sampler2D normalmap_b_sampler : hint_normal;			// Normalmap sampler B

uniform sampler2D foam_sampler : hint_default_black;					// Foam sampler
uniform float 	foam_level 		 = 0.5;							// Foam level -> distance from the object (0.0 - 0.5)
// Volume settings:
uniform float 	refraction 		 = 0.075;						// Refraction of the water
uniform float	alpha_factor 	 = 1.0;

uniform vec4 	ambient_color : source_color;						// Color for deep places in the water, medium to dark blue
uniform vec4 	color_shallow : source_color;						// Color for lower places in the water, bright blue - green
uniform vec4 	color_deep : source_color;						// Color for lower places in the water, bright blue - green
uniform vec4 	color_sky : source_color = vec4(0.55, 0.72, 0.85, 1.0);	// Reflected sky, seen from above the water

// Projector for the water caustics:
uniform mat4	projector;										// Projector matrix, mostly the matric of the sun / directlight
uniform sampler2DArray caustic_sampler : hint_default_black;			// Caustic sampler, (Texture array with 16 Textures for the animation)


// BlueSim: what is above the water, drawn over a clear background by a camera just above the surface
// (scripts/fx/underwater_look.gd, from quality medium; sky_view_on is 0 while it does not draw), and the matrix from the
// world to its picture; Snell's window shows it over the sky it paints
uniform sampler2D sky_view : hint_default_transparent, filter_linear, repeat_disable;
uniform mat4 sky_view_matrix;
uniform float sky_view_on = 0.0;
// BlueSim: the sky above the water, which Snell's window shows: the colours (linear) and curve of the sky the camera
// sees out of the water (scripts/camera_waterline.gd, make_surface_environment), and what the underwater camera's
// tonemapping needs so that it shows that sky's colour and not a washed-out one (scripts/fx/underwater_look.gd sets them)
uniform vec3 sky_top = vec3(0.0513, 0.214, 0.6867);
uniform vec3 sky_horizon = vec3(0.4799, 0.6422, 0.7874);
uniform float sky_curve = 0.15;
uniform vec3 sky_gain = vec3(1.0);
// BlueSim: how much brighter than the sky above the water shows, the window's sky is overhead and at its rim (the
// horizon), seen with the exposure of a camera under the water
uniform float window_top = 1.0;
uniform float window_horizon = 1.0;
// BlueSim: the ripples on the underside, from a seamless normal map of them (scripts/fx/underwater_look.gd): what to
// scale its slopes by, m across it in its two layers, and how fast each drifts (its widths per second)
uniform sampler2D ripples : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float ripple_gain = 0.0;
uniform vec2 ripple_tiles = vec2(2.6, 1.1);
uniform vec2 ripple_drift_a = vec2(0.0);
uniform vec2 ripple_drift_b = vec2(0.0);

// Vertex -> Fragment:
varying float 	vertex_height;									// Height of the water surface
varying vec3 	vertex_normal;									// Vertex normal -> Needed for refraction calculation
varying vec3 	vertex_binormal;								// Vertex binormal -> Needed for refraction calculation
varying vec3 	vertex_tangent;									// Vertex tangent -> Needed for refraction calculation

varying mat4 	inv_mvp; 										// Inverse ModelViewProjection matrix -> Needed for caustic projection


// Wave function:
vec4 wave(vec4 parameter, vec2 position, float time, inout vec3 tangent, inout vec3 binormal)
{
	float	wave_steepness	 = parameter.z;
	float	wave_length		 = parameter.w;

	float	k				 = 2.0 * 3.14159265359 / wave_length;
	float 	c 				 = sqrt(9.8 / k);
	vec2	d				 = normalize(parameter.xy);
	float 	f 				 = k * (dot(d, position) - c * time);
	float 	a				 = wave_steepness / k;
	
			tangent			+= normalize(vec3(1.0-d.x * d.x * (wave_steepness * sin(f)), d.x * (wave_steepness * cos(f)), -d.x * d.y * (wave_steepness * sin(f))));
			binormal		+= normalize(vec3(-d.x * d.y * (wave_steepness * sin(f)), d.y * (wave_steepness * cos(f)), 1.0-d.y * d.y * (wave_steepness * sin(f))));

	return vec4(d.x * (a * cos(f)), a * sin(f) * 0.25, d.y * (a * cos(f)), 0.0);
}


// Vertex shader:
void vertex()
{
	float	time			 = TIME * wave_speed;
	
	vec4	vertex			 = vec4(VERTEX, 1.0);
	vec3	vertex_position  = (MODEL_MATRIX * vertex).xyz;
	
			vertex_tangent 	 = vec3(0.0, 0.0, 0.0);
		 	vertex_binormal  = vec3(0.0, 0.0, 0.0);
	
			vertex 			+= wave(wave_a, vertex_position.xz, time, vertex_tangent, vertex_binormal);
			vertex 			+= wave(wave_b, vertex_position.xz, time, vertex_tangent, vertex_binormal);
			vertex 			+= wave(wave_c, vertex_position.xz, time, vertex_tangent, vertex_binormal);
	
			vertex_position  = vertex.xyz;
	
			vertex_height	 = (PROJECTION_MATRIX * MODELVIEW_MATRIX * vertex).z;
	
			TANGENT			 = vertex_tangent;
			BINORMAL		 = vertex_binormal;
			vertex_normal	 = normalize(cross(vertex_binormal, vertex_tangent));
			NORMAL			 = vertex_normal;
		
			UV				 = vertex.xz * sampler_scale;
	
			VERTEX			 = vertex.xyz;
			
			inv_mvp = inverse(PROJECTION_MATRIX * MODELVIEW_MATRIX);
}


// Fragment shader:
void fragment()
{
	// Calculation of the UV with the UV motion sampler
	vec2	uv_offset 					 = sampler_direction * TIME;
	vec2 	uv_sampler_uv 				 = UV * uv_sampler_scale + uv_offset;
	vec2	uv_sampler_uv_offset 		 = uv_sampler_strength * texture(uv_sampler, uv_sampler_uv).rg * 2.0 - 1.0;
	vec2 	uv 							 = UV + uv_sampler_uv_offset;
	
	// Normalmap:
	vec3 	normalmap					 = texture(normalmap_a_sampler, uv - uv_offset*2.0).rgb * 0.75;		// 75 % sampler A
			normalmap 					+= texture(normalmap_b_sampler, uv + uv_offset).rgb * 0.25;			// 25 % sampler B
	
	// Refraction UV:
	vec3	ref_normalmap				 = normalmap * 2.0 -1.0;
			ref_normalmap				 = normalize(vertex_tangent*ref_normalmap.x + vertex_binormal*ref_normalmap.y + vertex_normal*ref_normalmap.z);
	
		// Set all values:
	vec3 world_view = (INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz;
	if (FRONT_FACING) {
		// seen from below (BlueSim): the sky through Snell's window overhead, bright, with the sun in it, and outside
		// it, past the critical angle, the water below mirrored by total internal reflection; all of it rippled
		// by the normal maps and the ripples, and hazed with distance like the rest of the water (Godot's fog is off for this)
		vec2 ripple = (normalmap.rg * 2.0 - 1.0) * 0.22;
		// and the ripples' slopes, two layers drifting their own ways; the finer they are on screen the more the
		// mipmaps average them out, as the eye does, so the far surface is the smoother mirror
		vec2 at_xz = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xz;
		vec3 ra = texture(ripples, at_xz / ripple_tiles.x + ripple_drift_a * TIME).rgb * 2.0 - 1.0;
		vec3 rb = texture(ripples, at_xz.yx / ripple_tiles.y + ripple_drift_b * TIME).rgb * 2.0 - 1.0;
		ripple += (ra.xy / max(ra.z, 0.1) + rb.yx / max(rb.z, 0.1)) * ripple_gain * 0.7071;
		// the surface's normal, facing down into the water
		vec3 n = normalize(vec3(ripple.x, -1.0, ripple.y));
		vec3 to_camera = normalize(world_view);
		vec3 up_ray = -to_camera;
		vec3 through = refract(up_ray, n, 1.33);
		float cos_i = max(dot(to_camera, n), 0.0);
		// how much of the light from above comes through: Fresnel on the air side of the window, none past it
		float sin_t = 1.33 * sqrt(max(1.0 - cos_i * cos_i, 0.0));
		float cos_t = sqrt(max(1.0 - sin_t * sin_t, 0.0));
		float transmitted = (1.0 - (0.02 + 0.98 * pow(1.0 - cos_t, 5.0))) * smoothstep(1.0, 0.93, sin_t);
		// the sky, as the camera sees it out of the water (its procedural sky: pale at the horizon, blue overhead, as
		// bright), and the sun's disc and glare where it is in the air
		vec3 to_sun_water = -water_sun_direction;
		vec2 sun_across = to_sun_water.xz * 1.33;
		vec3 to_sun = vec3(sun_across.x, sqrt(max(1.0 - dot(sun_across, sun_across), 0.0)), sun_across.y);
		vec3 sky_dir = normalize(through + vec3(0.0, 0.001, 0.0));
		// as the procedural sky does: the top's colour but near the horizon (0 there, 1 overhead). The sky is a few
		// times brighter than the water the camera's exposure is set for: overhead it keeps its blue (sky_gain), the
		// pale horizon, brighter still and squeezed into the window's rim, burns to white
		float elevation = 1.0 - acos(clamp(sky_dir.y, 0.0, 1.0)) / (PI * 0.5);
		vec3 sky = mix(sky_horizon * window_horizon, sky_top * sky_gain * window_top,
				clamp(1.0 - pow(1.0 - elevation, 1.0 / sky_curve), 0.0, 1.0));
		float sun_dot = max(dot(sky_dir, to_sun), 0.0);
		sky += vec3(1.0, 0.95, 0.85) * (8.0 * pow(sun_dot, 400.0) + 0.8 * pow(sun_dot, 12.0));
		// what stands above the water, where the view through the window meets it: seen from the camera at the surface,
		// as if it were a few metres on along the bent ray (near enough for the boat beside the view, and the waves
		// move it about more than the difference)
		if (sky_view_on > 0.5) {
			vec3 at = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz + normalize(through) * 6.0;
			vec4 clip = sky_view_matrix * vec4(at, 1.0);
			if (clip.w > 0.0) {
				vec2 ndc = clip.xy / clip.w;
				vec2 uv = vec2(0.5 + 0.5 * ndc.x, 0.5 - 0.5 * ndc.y);
				vec4 above = texture(sky_view, uv);
				// its picture fades out at its edges, where the painted sky alone goes on
				vec2 inside = smoothstep(vec2(0.0), vec2(0.06), uv) * smoothstep(vec2(0.0), vec2(0.06), 1.0 - uv);
				// the side of it that faces the water is not as bright as the sky behind it: even a white hull shows
				// against the window, a shade darker
				vec3 lit = srgb_to_linear_ext(above.rgb) * 1.05;
				sky = mix(sky, lit, above.a * inside.x * inside.y);
			}
		}
		// the water under the surface, mirrored
		vec3 mirrored = reflect(up_ray, n);
		vec3 below = water_haze(mirrored, 0.0, 30.0);
		// the ripples' crests catch more light than their troughs, and the light from the window's edge reflects off
		// the slopes just outside it
		float crest = normalmap.r * normalmap.g;
		sky *= 0.8 + 0.5 * crest;
		below *= 0.85 + 0.6 * crest * crest;
		float rim = smoothstep(0.9, 1.0, sin_t) * (1.0 - smoothstep(1.0, 1.12, sin_t));
		below += vec3(0.3, 0.6, 0.7) * rim * (0.1 + 0.4 * crest);
		vec3 surface_color = mix(below, sky, transmitted);
		// the water between the camera and the surface
		float d = length(VERTEX);
		float fog = water_fog_amount(d);
		vec3 haze = water_haze(up_ray, water_depth_at(CAMERA_POSITION_WORLD.y), d);
		vec3 seen = surface_color * water_transmittance(d) * (1.0 - fog) + haze * water_haze_amount(d);
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		EMISSION = to_buffer(seen);
		ALPHA = 1.0;
	} else {
		// seen from above, the plane faces away: the water's colour under the sky's reflection, which takes over at
		// grazing angles, rippled by the same normal maps
		float reflection = 0.25 + 0.75 * pow(1.0 - abs(dot(ref_normalmap, world_view)), 3.0);
		ALBEDO = vec3(0.0);
		EMISSION = mix(color_deep.rgb * 0.6, color_sky.rgb, reflection) * (0.8 + 0.4 * normalmap.g);
		ALPHA = mix(0.9, 1.0, reflection);
	}
}
