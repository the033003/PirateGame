shader_type spatial;
render_mode depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D DEPTH_TEXTURE : hint_depth_texture, filter_linear_mipmap;

// --- Global wave controls ---
uniform vec2 wind_direction = vec2(1.0, 0.2);
uniform float wind_speed : hint_range(0.0, 4.0) = 0.9;
uniform float wave_height_scale : hint_range(0.0, 4.0) = 1.0;
uniform float wave_choppiness : hint_range(0.0, 2.0) = 0.85;
uniform float global_speed : hint_range(0.0, 3.0) = 1.0;
uniform float wave_clock = -1.0;
uniform float time_offset : hint_range(0.0, 1000.0) = 0.0;

// --- Water appearance ---
uniform vec4 deep_color : source_color = vec4(0.003, 0.040, 0.082, 1.0);
uniform vec4 mid_color : source_color = vec4(0.010, 0.125, 0.215, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.04, 0.30, 0.42, 1.0);
uniform float shallow_depth_fade : hint_range(0.1, 40.0) = 8.0;
uniform float absorption_strength : hint_range(0.0, 5.0) = 1.35;

uniform float roughness : hint_range(0.0, 1.0) = 0.045;
uniform float specular_strength : hint_range(0.0, 2.0) = 0.95;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float fresnel_power : hint_range(0.5, 8.0) = 5.2;
uniform float fresnel_strength : hint_range(0.0, 2.0) = 1.15;
uniform vec4 reflection_tint : source_color = vec4(0.78, 0.90, 1.0, 1.0);
uniform vec4 horizon_tint : source_color = vec4(0.82, 0.90, 0.97, 1.0);

// --- Foam ---
uniform vec4 foam_color : source_color = vec4(0.94, 0.97, 0.99, 1.0);
uniform float foam_amount : hint_range(0.0, 3.0) = 1.25;
uniform float foam_sharpness : hint_range(0.5, 10.0) = 2.2;
uniform float foam_smoothness : hint_range(0.0, 1.0) = 0.38;
uniform float foam_trail_strength : hint_range(0.0, 2.0) = 0.38;

// --- Detail / normal noise ---
uniform float detail_normal_strength : hint_range(0.0, 1.0) = 0.08;
uniform float detail_normal_scale : hint_range(0.1, 30.0) = 2.0;
uniform float detail_normal_speed : hint_range(0.0, 2.0) = 0.24;
uniform float micro_ripple_strength : hint_range(0.0, 1.0) = 0.04;

// --- Subsurface / sun scatter ---
uniform vec4 sss_color : source_color = vec4(0.02, 0.42, 0.46, 1.0);
uniform float sss_strength : hint_range(0.0, 3.0) = 0.35;
uniform float backscatter_strength : hint_range(0.0, 2.0) = 0.25;
uniform float sun_glint_strength : hint_range(0.0, 4.0) = 1.0;

// --- Debug ---
uniform int debug_view : hint_range(0, 4) = 0; // 0=lit,1=normals,2=foam,3=height,4=crest

// --- Interaction (modular, data-driven) ---
// Up to 8 interaction sources. kind: 0=disabled,1=ship/hull,2=wake,3=rock/static,4=generic
const int MAX_INTERACTIONS = 8;
uniform int interaction_count = 0;
uniform vec4 interaction_pos_radius[MAX_INTERACTIONS]; // world x,z, radius, strength
uniform vec4 interaction_vel_kind[MAX_INTERACTIONS];   // vel x,z, kind, wake_age/intensity
uniform float shore_foam_strength : hint_range(0.0, 4.0) = 1.0;
uniform float shore_foam_width : hint_range(0.1, 20.0) = 4.0;
uniform float shore_break_strength : hint_range(0.0, 3.0) = 0.8;
uniform float object_foam_strength : hint_range(0.0, 4.0) = 1.0;
uniform float wake_strength_scale : hint_range(0.0, 4.0) = 1.0;
uniform float interaction_enabled : hint_range(0.0, 1.0) = 1.0;

// Ocean visibility mask (geographical): white = ocean visible, black = no ocean (land/enclosed basin).
uniform sampler2D ocean_mask : filter_linear;
uniform vec2 island_origin_xz = vec2(0.0, 0.0);
uniform vec2 island_size_xz = vec2(1024.0, 1024.0);
uniform bool use_ocean_mask = false;
uniform float ocean_mask_softness : hint_range(0.0, 16.0) = 4.0;

varying vec3 world_pos;
varying float wave_height;
varying float crest_mask;
varying float steepness_mask;
varying vec3 world_normal_out;

const int WAVE_COUNT = 6;

struct Wave {
	vec2 direction;
	float wavelength;
	float steepness;
	float speed;
	float amplitude;
};

// --- Continuous noise (gradient/Perlin-style, quintic fade) ---
// Avoids the blocky "quilt" look of value-noise grids by using gradients.
vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	vec2 r = fract((p3.xx + p3.yz) * p3.zy);
	// Map to [-1,1]
	return r * 2.0 - 1.0;
}

float gnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0); // quintic

	vec2 g00 = hash22(i + vec2(0.0, 0.0));
	vec2 g10 = hash22(i + vec2(1.0, 0.0));
	vec2 g01 = hash22(i + vec2(0.0, 1.0));
	vec2 g11 = hash22(i + vec2(1.0, 1.0));

	float n00 = dot(g00, f - vec2(0.0, 0.0));
	float n10 = dot(g10, f - vec2(1.0, 0.0));
	float n01 = dot(g01, f - vec2(0.0, 1.0));
	float n11 = dot(g11, f - vec2(1.0, 1.0));

	return mix(mix(n00, n10, u.x), mix(n01, n11, u.x), u.y) * 0.9 + 0.5;
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.55;
	mat2 rot = mat2(vec2(0.82, 0.57), vec2(-0.57, 0.82));
	for (int i = 0; i < 4; i++) {
		v += a * gnoise(p);
		p = rot * p * 2.05 + vec2(11.3, 5.7);
		a *= 0.55;
	}
	return v;
}

Wave make_wave(vec2 dir, float wavelength, float steepness, float speed, float amplitude) {
	Wave wv;
	wv.direction = normalize(dir);
	wv.wavelength = wavelength;
	wv.steepness = steepness;
	wv.speed = speed;
	wv.amplitude = amplitude;
	return wv;
}

void get_waves(out Wave waves[WAVE_COUNT]) {
	vec2 wd = wind_direction;
	if (length(wd) < 0.001) {
		wd = vec2(1.0, 0.0);
	}
	wd = normalize(wd);
	vec2 wp = vec2(-wd.y, wd.x);

	// Clear hierarchy: 2 dominant swells, 2 medium, 2 small surface details.
	// Large swells define the silhouette (long wavelength, slow, broad).
	waves[0] = make_wave(wd + wp * 0.08,      140.0, 0.12, 0.72, 1.60); // primary swell
	waves[1] = make_wave(wd - wp * 0.28,       85.0, 0.10, 0.82, 0.75); // secondary swell
	// Medium waves add shape variation without creating competing hills.
	waves[2] = make_wave(wd + wp * 0.45,       32.0, 0.10, 1.05, 0.22);
	waves[3] = make_wave(wd - wp * 0.60,       20.0, 0.09, 1.18, 0.12);
	// Small surface detail (low amplitude; mostly affects normals/lighting).
	waves[4] = make_wave(wd + wp * 0.85,        7.5, 0.07, 1.55, 0.035);
	waves[5] = make_wave(-wp + wd * 0.25,        4.2, 0.05, 1.90, 0.018);
}

vec3 gerstner(vec2 pos_xz, float t, out vec3 normal_out, out float foam_accum, out float steep_accum) {
	Wave waves[WAVE_COUNT];
	get_waves(waves);

	vec3 disp = vec3(0.0);
	float nx = 0.0;
	float ny = 0.0;
	float nz = 0.0;
	foam_accum = 0.0;
	steep_accum = 0.0;

	float speed_factor = global_speed * wind_speed;
	float steepness_scale = wave_choppiness;

	for (int i = 0; i < WAVE_COUNT; i++) {
		Wave wv = waves[i];
		vec2 d = wv.direction;
		float k = TAU / wv.wavelength;
		float amp = wv.amplitude * wave_height_scale;
		float spd = wv.speed * speed_factor;
		float phase = k * dot(d, pos_xz) + t * spd;
		float c = cos(phase);
		float s = sin(phase);
		float q = clamp(wv.steepness * steepness_scale, 0.0, 1.1);

		disp.x += q * amp * d.x * c;
		disp.y += amp * s;
		disp.z += q * amp * d.y * c;

		float wa = k * amp;
		nx += -d.x * wa * c;
		nz += -d.y * wa * c;
		ny += -q * wa * s;

		// Crest/compression signal for foam (stronger on larger, steeper waves).
		float crest = smoothstep(0.35, 1.0, s * 0.5 + 0.5);
		float compression = clamp(q * wa * 6.0, 0.0, 1.0);
		float scale_weight = smoothstep(0.02, 0.35, amp);
		foam_accum += crest * compression * scale_weight * 2.2;
		steep_accum += compression * scale_weight * 0.35;
	}

	normal_out = normalize(vec3(nx, 1.0 + ny, nz));
	return disp;
}

float linearize_scene_depth(vec2 screen_uv, mat4 inv_proj, mat4 inv_view) {
	float d = texture(DEPTH_TEXTURE, screen_uv).r;
	// Godot 4 Vulkan/Forward+: depth is 0..1.
	vec4 ndc = vec4(screen_uv * 2.0 - 1.0, d, 1.0);
	vec4 view_pos = inv_proj * ndc;
	view_pos /= view_pos.w;
	vec4 world_pos4 = inv_view * view_pos;
	return world_pos4.y; // world Y of scene geometry
}

uniform sampler2D coast_map : repeat_disable,filter_linear;
uniform bool has_coast = false;
uniform vec2 coast_center;
uniform float coast_extent = 386.;
float bed_height(vec2 xz){
	return textureLod(coast_map,(xz-coast_center)/coast_extent+.5,0.).r;
}
float swash_phase(vec2 xz,float bed,float t){
	return fract(t/8.8-.139*clamp(bed,-5.,1.)+.042*sin(dot(xz,vec2(.078,.059))+t*.29));
}
void vertex() {
	// Concentrate samples near the camera and stretch the outer ring into fog.
	vec2 grid = VERTEX.xz / 1200.0;
	VERTEX.xz = grid * (180.0 + 2450.0 * dot(grid,grid));
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = (wave_clock < 0.0 ? TIME : wave_clock) + time_offset;

	vec3 n;
	float foam_accum;
	float steep_accum;
	// Pure Gerstner displacement: continuous across the mesh (no lattice/domain-warp seams).
	vec3 disp = gerstner(world_pos.xz, t, n, foam_accum, steep_accum);

	if(has_coast){
		float bed=bed_height(world_pos.xz);
		float shoal=smoothstep(-5.,-.1,bed);
		float ph=swash_phase(world_pos.xz,bed,t);
		float wash=smoothstep(0.,.29,ph)-smoothstep(.36,1.,ph);
		float swash=wave_height_scale*(.91*wash-.28+.065*sin(t*.37));
		disp.y=mix(disp.y,disp.y*.115+swash,shoal);
	}
	VERTEX += disp;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wave_height = disp.y;
	crest_mask = foam_accum;
	steepness_mask = steep_accum;
	world_normal_out = n;

	NORMAL = normalize((MODEL_MATRIX * vec4(n, 0.0)).xyz);
}

void fragment() {
	float t = (wave_clock < 0.0 ? TIME : wave_clock) + time_offset;
	vec3 N = normalize(NORMAL);
	vec3 V = normalize(VIEW);

	// Geographical ocean mask: prevent ocean rendering in land/enclosed depressions.
	if (use_ocean_mask) {
		vec2 muv = (world_pos.xz - island_origin_xz) / max(island_size_xz, vec2(1.0)) + vec2(0.5);
		float m = texture(ocean_mask, clamp(muv, vec2(0.001), vec2(0.999))).r;
		if (m < 0.5) {
			discard;
		}
	}

	// View/fresnel.
	float ndv = clamp(dot(N, V), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, fresnel_power);
	fresnel = clamp(fresnel * fresnel_strength, 0.0, 1.0);

	// Depth-based color (open ocean mostly deep; shallow tint available for future shorelines).
	float scene_depth = texture(DEPTH_TEXTURE, SCREEN_UV).r;
	vec4 depth_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_depth, 1.0);
	depth_view.xyz /= depth_view.w;
	float linear_scene_depth = -depth_view.z;
	vec4 frag_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, FRAGCOORD.z, 1.0);
	frag_view.xyz /= frag_view.w;
	float linear_frag_depth = -frag_view.z;
	float water_depth = max(linear_scene_depth - linear_frag_depth, 0.0);
	// Vertical clearance sets the breaker zone. Optical path length controls
	// transmission, so a grazing view reflects more than a view down into sand.
	float clearance = max(0., world_pos.y - (INV_VIEW_MATRIX * vec4(depth_view.xyz,1.)).y);
	float local_depth = has_coast ? max(0.,world_pos.y-bed_height(world_pos.xz)) : 56.;
	float near_beach = 1.-smoothstep(6.,18.,local_depth);
	// A grazing ray can miss the bottom entirely. Fade to the local
	// bathymetry before calculating absorption to avoid a hard cyan seam.
	clearance = mix(min(clearance,32.),local_depth,near_beach);
	float depth_factor = 1. - exp(-(mix(min(water_depth,36.),clearance*1.65,near_beach) + clearance*.6) / max(shallow_depth_fade,.01));

	vec3 base_water = mix(shallow_color.rgb, deep_color.rgb, depth_factor);
	// Height tint: subtle lift on swell crests (broad, not noisy).
	float height_t = clamp(wave_height * 0.12 + 0.5, 0.0, 1.0);
	vec3 crest_tint = mix(mid_color.rgb, shallow_color.rgb, 0.25);
	base_water = mix(base_water, crest_tint, smoothstep(0.45, 0.9, height_t) * 0.18);
	base_water *= mix(1.0, 0.78, clamp(depth_factor * absorption_strength, 0.0, 1.0));

	// Subsurface approximation on wave faces.
	float facing = clamp(1.0 - world_normal_out.y, 0.0, 1.0);
	float sss = pow(facing, 2.4) * (0.35 + 0.65 * height_t);
	base_water += sss_color.rgb * sss * sss_strength;

	// Analytical micro-ripple normals (no grid noise) for sparkle/texture.
	// Kept subtle: broad swells should read clearly; close-up should not look noisy.
	vec2 wd = wind_direction;
	if (length(wd) < 0.001) wd = vec2(1.0, 0.0);
	wd = normalize(wd);
	vec2 wp = vec2(-wd.y, wd.x);
	float ds = detail_normal_scale;
	float dsp = detail_normal_speed * global_speed * max(wind_speed, 0.2);

	// Two gentle ripple trains (low frequency) instead of many high-frequency layers.
	vec2 ruv1 = world_pos.xz * (0.10 * ds);
	vec2 ruv2 = world_pos.xz * (0.24 * ds);
	vec2 eddy = vec2(gnoise(ruv1*.85+wd*t*.17),gnoise(ruv2*.6-wd*t*.23))-.5;
	ruv1+=eddy*.9;
	ruv2+=eddy.yx*1.4;
	float p1 = dot(ruv1, wd * 1.0 + wp * 0.20) * 6.283 + t * dsp * 0.9;
	float p2 = dot(ruv2, wd * -0.30 + wp * 1.0) * 6.283 - t * dsp * 0.7;
	vec2 rg = vec2(0.0);
	rg += (wd * 1.0 + wp * 0.20) * cos(p1) * 0.65;
	rg += (wd * -0.30 + wp * 1.0) * cos(p2) * 0.35;
	rg += eddy*4. + vec2(sin(p1*2.3+p2),cos(p2*1.6-p1))*0.48;
	float ripple_strength = detail_normal_strength * 3.1 * (1.0-smoothstep(35.,350.,linear_frag_depth));
	vec3 detail_world_n = normalize(vec3(-rg.x * ripple_strength, 1.0, -rg.y * ripple_strength));
	vec3 detail_view_n = normalize((VIEW_MATRIX * vec4(detail_world_n, 0.0)).xyz);
	N = normalize(mix(N, detail_view_n, clamp(0.15 + detail_normal_strength * 0.45, 0.0, 0.45)));
	NORMAL = N;
	ndv = clamp(dot(N, V), 0.0, 1.0);
	fresnel = pow(1.0 - ndv, fresnel_power);
	fresnel = clamp(fresnel * fresnel_strength, 0.0, 1.0);

	// --- Shore / object interaction (modular) ---
	float shore_foam = 0.0;
	float shore_break = 0.0;
	float object_foam = 0.0;
	float wake_trail = 0.0;
	float wet_contact = 0.0;
	if (interaction_enabled > 0.5) {
		// Depth-based shoreline interaction (works with any opaque terrain).
		// Reuse `water_depth` computed from scene depth above.
		if (clearance < shore_foam_width*1.8) {
			vec2 uv = world_pos.xz;
			float drift = fbm(uv*.31+wd*t*.14);
			float lace = gnoise(uv*3.4+drift*3.+t*.24);
			float z = clearance / max(.1,shore_foam_width);
			// Decreasing depth contours travel toward the beach. The leading
			// edge holds a thin white line while bubbles break up behind it.
			float cycle = swash_phase(uv,world_pos.y-local_depth,t);
			float phase = (cycle-.24)*6.283+z*2.1+(drift-.5)*2.7;
			float residue = 1.-smoothstep(.43,.98,cycle);
			float lip = 1.-smoothstep(.015,.11,z+.09*(lace-.5));
			float roller = smoothstep(.70,.99,cos(phase));
			float bubbles = smoothstep(.37,.67,lace*.52+drift*.48);
			float sheet = (1.-smoothstep(.08,.68,z))*bubbles;
			float breaker = roller*(.14+.86*bubbles)*(1.-smoothstep(.14,1.2,z));
			shore_foam = (lip*(.26+.54*bubbles)+sheet*(.34+.42*residue)+breaker*.79)*shore_foam_strength;
			shore_break = breaker*shore_break_strength;
		}

		float shore_noise = interaction_count > 0 ? gnoise(world_pos.xz*.43+t*.14) : .5;
		// Dynamic interaction sources (ships, rocks, wake emitters).
		for (int i = 0; i < MAX_INTERACTIONS; i++) {
			if (i >= interaction_count) { break; }
			vec2 ip = interaction_pos_radius[i].xy;
			float ir = max(interaction_pos_radius[i].z, 0.01);
			float istr = interaction_pos_radius[i].w;
			vec2 ivel = interaction_vel_kind[i].xy;
			int kind = int(interaction_vel_kind[i].z + 0.5);
			float extra = interaction_vel_kind[i].w;
			vec2 dlt = world_pos.xz - ip;
			float dist = length(dlt);
			float nd = dist / ir;
			float radial = 1.0 - smoothstep(0.0, 1.0, nd);
			float spd = length(ivel);

			if (kind == 1) {
				// Hull contact: ring around object + lapping ripple.
				float ring = exp(-pow((nd - 0.75) * 2.8, 2.0));
				float lap = 0.5 + 0.5 * sin(dist * 2.2 - t * (2.0 + spd * 0.2) + shore_noise * 3.0);
				object_foam += (ring * 0.7 + radial * 0.15) * lap * istr * object_foam_strength;
				wet_contact = max(wet_contact, radial * istr);
			} else if (kind == 2) {
				// Wake/trail: elongated behind velocity direction.
				vec2 vdir = spd > 0.01 ? normalize(ivel) : vec2(0.0, 1.0);
				vec2 side = vec2(-vdir.y, vdir.x);
				float behind = -dot(dlt, vdir);
				float lateral = abs(dot(dlt, side));
				float wake_len = ir * (1.5 + spd * 0.35);
				float wake_width = ir * (0.25 + behind / max(wake_len, 0.01) * 0.55);
				float behind_mask = smoothstep(0.0, ir * 0.3, behind) * (1.0 - smoothstep(0.0, wake_len, behind));
				float lateral_mask = 1.0 - smoothstep(0.0, wake_width, lateral);
				float wake_noise = fbm(world_pos.xz * 0.35 - vdir * t * (0.5 + spd * 0.05));
				float wake = behind_mask * lateral_mask * mix(0.4, 1.0, wake_noise) * istr * wake_strength_scale;
				// V-shaped arms
				float arm = exp(-pow((lateral - behind * 0.22) * (1.2 / max(ir, 0.1)), 2.0));
				wake += behind_mask * arm * 0.45 * istr * wake_strength_scale * mix(0.5, 1.0, shore_noise);
				wake_trail += clamp(wake, 0.0, 2.0);
			} else if (kind == 3) {
				// Static rock/obstacle: turbulent ring + splash noise.
				float ring = exp(-pow((nd - 0.82) * 3.2, 2.0));
				float splash = 0.5 + 0.5 * sin(t * 1.6 + nd * 10.0 + shore_noise * 4.0);
				object_foam += (ring * 0.9 + radial * 0.1) * mix(0.5, 1.0, splash) * istr * object_foam_strength;
			} else {
				// Generic radial interaction.
				object_foam += radial * 0.5 * istr * object_foam_strength;
			}
		}
	}

	// Foam: driven by crest/compression from the wave shape, with gentle breakup.
	// Rotate sample domains to avoid axis-aligned/grid-like breakup artifacts.
	vec2 fuv = world_pos.xz;
	vec2 fuv_r = vec2(fuv.x * 0.866 - fuv.y * 0.5, fuv.x * 0.5 + fuv.y * 0.866);
	float foam_noise = fbm(fuv * 0.028 + wd * t * 0.07);
	float foam_noise2 = fbm(fuv_r * 0.085 - wd * t * 0.04 + vec2(13.7, 4.2));
	float breakup = mix(foam_noise, foam_noise2, 0.45);
	float foam_mask = crest_mask * foam_amount;
	foam_mask *= mix(0.68, 1.32, breakup);
	foam_mask += steepness_mask * foam_trail_strength * (0.22 + breakup * 0.60);
	foam_mask = smoothstep(0.16 - foam_smoothness * 0.2, 0.16 + (0.80 / max(foam_sharpness, 0.001)), foam_mask);
	foam_mask = clamp(foam_mask, 0.0, 1.0);
	// Keep foam on upper parts of swells, not in troughs.
	foam_mask *= smoothstep(-0.12, 0.90, wave_height * 0.35 + 0.25);

	// Add shore/object/wake foam (separate sources, combined into visible foam).
	float interaction_foam = clamp(shore_foam + object_foam + wake_trail, 0.0, 2.0);
	float interaction_foam_mask = smoothstep(0.10, 0.75, interaction_foam);
	foam_mask = clamp(max(foam_mask, interaction_foam_mask * 0.86), 0.0, 1.0);

	// Environment integration:
	// Let PBR/sky reflections carry most of the reflected look.
	// Use a subtle horizon tint only to help color cohesion at grazing angles.
	vec3 horizon = mix(reflection_tint.rgb, horizon_tint.rgb, clamp(fresnel * 0.85, 0.0, 1.0));
	vec3 color = base_water;
	// Slight darkening/boost for micro-facet depth.
	color *= mix(0.94, 1.05, clamp(world_normal_out.y * 0.5 + 0.5, 0.0, 1.0));
	// Very subtle cohesion tint (environment reflections remain the main reflection).
	color = mix(color, horizon, fresnel * 0.10 * fresnel_strength);

	// Subtle glint on smooth facing micro-facets.
	float glint = pow(clamp(dot(reflect(-V,N), (VIEW_MATRIX * vec4(0.69468,0.529919,0.48642,0.)).xyz),0.,1.), 180.) * sun_glint_strength * (1.0 - foam_mask);
	color += vec3(1.0, 0.97, 0.92) * glint * 0.10;

	// Shore break tint (shallow turbulent wash).
	color = mix(color, shallow_color.rgb * 1.2 + vec3(0.08, 0.10, 0.08), clamp(shore_break * 0.25, 0.0, 0.35));
	color = mix(color, foam_color.rgb, foam_mask * 0.85);

	// Debug views for diagnosis (emission-only so scene lighting doesn't wash them out).
	// Diagnostics should also disable tonemap/glow for raw measurement.
	if (debug_view == 1) {
		ALBEDO = vec3(0.0);
		EMISSION = N * 0.5 + 0.5;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
	} else if (debug_view == 2) {
		ALBEDO = vec3(0.0);
		EMISSION = vec3(clamp(foam_mask, 0.0, 1.0));
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
	} else if (debug_view == 3) {
		float h = clamp(wave_height * 0.15 + 0.5, 0.0, 1.0);
		ALBEDO = vec3(0.0);
		EMISSION = vec3(h);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
	} else if (debug_view == 4) {
		ALBEDO = vec3(0.0);
		EMISSION = vec3(clamp(crest_mask, 0.0, 1.0));
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		METALLIC = 0.0;
	} else {
		float transmission = exp(-.29*water_depth-.15*clearance);
		ALPHA = clamp(1.-transmission*(1.-fresnel)*(1.-foam_mask),.055,1.) * smoothstep(0.,.11,water_depth);
		ALBEDO = color;
		METALLIC = metallic;
		ROUGHNESS = clamp(mix(roughness, 0.50, foam_mask) + (1.0 - world_normal_out.y) * 0.03 + shore_break * 0.08, 0.02, 1.0);
		SPECULAR = specular_strength * mix(1.0, 0.35, foam_mask);
		EMISSION = foam_color.rgb * foam_mask * 0.02;
	}
}
