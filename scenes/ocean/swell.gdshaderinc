// --- Global wave controls ---
uniform vec2 wind_direction = vec2(1.0, 0.2);
uniform float wind_speed : hint_range(0.0, 4.0) = 0.9;
uniform float wave_height_scale : hint_range(0.0, 4.0) = 1.0;
uniform float wave_choppiness : hint_range(0.0, 2.0) = 0.85;
uniform float global_speed : hint_range(0.0, 3.0) = 1.0;
uniform float wave_clock = -1.0;
uniform float time_offset : hint_range(0.0, 1000.0) = 0.0;

const int WAVE_COUNT = 6;

struct Wave {
	vec2 direction;
	float wavelength;
	float steepness;
	float speed;
	float amplitude;
};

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
