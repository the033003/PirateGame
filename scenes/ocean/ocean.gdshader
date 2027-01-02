shader_type spatial;
render_mode depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D DEPTH_TEXTURE : hint_depth_texture, filter_linear_mipmap;

#include "res://scenes/ocean/swell.gdshaderinc"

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

float linearize_scene_depth(vec2 screen_uv, mat4 inv_proj, mat4 inv_view) {
	float d = texture(DEPTH_TEXTURE, screen_uv).r;
	// Godot 4 Vulkan/Forward+: depth is 0..1.
	vec4 ndc = vec4(screen_uv * 2.0 - 1.0, d, 1.0);
	vec4 view_pos = inv_proj * ndc;
	view_pos /= view_pos.w;
	vec4 world_pos4 = inv_view * view_pos;
	return world_pos4.y; // world Y of scene geometry
}

#include "res://scenes/ocean/surf.gdshaderinc"

// World-space transom samples: position, seconds since passage, drive.
uniform int wash_count = 0;
uniform vec4 wash_path[18];
uniform vec4 wash_zone;
uniform vec4 wash_shape = vec4(0.); // half beam, drive, bow and stern Z
uniform float wash_center;

bool in_wash(vec2 p) {
	return all(greaterThanEqual(p,wash_zone.xy)) && all(lessThanEqual(p,wash_zone.zw));
}

// Offset from the closest transom track, time since passage and strength.
vec4 closest_wash(vec2 p) {
	vec4 trail=vec4(0.);
	float nearest=1e8;
	for (int i=1; i<wash_count; i++) {
		vec4 a=wash_path[i-1], b=wash_path[i];
		vec2 d=b.xy-a.xy;
		float along=clamp(dot(p-a.xy,d)/max(.0001,dot(d,d)),0.,1.);
		vec2 delta=p-a.xy-along*d;
		float r=dot(delta,delta);
		if (r<nearest) {
			nearest=r;
			trail=vec4(delta,mix(a.zw,b.zw,along));
		}
	}
	return trail;
}

float wash_span(float age,float drive) {
	return wash_shape.x+age*(.85+1.68*drive);
}

// Positive leading crest, hollow and a smaller following roller.
// The second component is the cross-wave slope for the water normal.
vec2 roller_profile(float x, float width) {
	vec3 q=(x+vec3(0.,1.7,3.4)*width)/(width*vec3(1.,1.2,1.15));
	vec3 h=vec3(.51,-.24,.19)*exp(-q*q);
	return vec2(dot(h,vec3(1.)),dot(h,-2.*q/(width*vec3(1.,1.2,1.15))));
}

void vertex() {
	// Concentrate samples near the camera and stretch the outer ring into fog.
	vec2 grid = VERTEX.xz / 1200.0;
	VERTEX.xz = grid * (71.0 + 520.0 * dot(grid,grid) + 2040.0 * pow(dot(grid,grid),2.0));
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
		if(shoal>0.){
			vec2 xz=world_pos.xz;
			float swash=shore_surface(xz,bed,t,wave_height_scale);
			disp.y=mix(disp.y,disp.y*.115+swash,shoal);
			// Shade the steep front and gentler trailing face independently
			// of the offshore Gerstner normals.
			vec2 dx=vec2(.22,0.);
			float east=shore_surface(xz+dx,bed_height(xz+dx),t,wave_height_scale);
			float north=shore_surface(xz+dx.yx,bed_height(xz+dx.yx),t,wave_height_scale);
			vec2 slope=clamp((vec2(east,north)-swash)/.22,vec2(-.65),vec2(.65));
			n=normalize(vec3(n.x-slope.x*shoal,1.,n.z-slope.y*shoal));
		}
	}
	vec2 surface_xz=world_pos.xz+disp.xz;
	if (wash_count>1 && in_wash(surface_xz)) {
		vec4 trail=closest_wash(surface_xz);
		float age=trail.z;
		float radius=length(trail.xy);
		float energy=trail.w*smoothstep(.0,.32,age)*(1.-smoothstep(.45,5.,age));
		if (has_coast) energy*=1.-smoothstep(-2.,-.15,bed_height(surface_xz));
		vec2 ridge=roller_profile(radius-wash_span(age,trail.w),.96+.18*age)*energy*wake_strength_scale;
		disp.y+=ridge.x;
		n.xz-=ridge.y*trail.xy/max(.1,radius);
		n=normalize(n);
	}
	VERTEX += disp;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wave_height = disp.y;
	crest_mask = foam_accum;
	steepness_mask = steep_accum;
	world_normal_out = n;

	NORMAL = normalize((MODEL_MATRIX * vec4(n, 0.0)).xyz);
}

// World-space bubbles: rings, translucent cores and a bright curved rim.
// Each cell has an independent lifetime. Fade out before subpixel flicker.
vec2 foam_cells(vec2 uv,float pressure,float footprint){
	uv.x+=.43*mod(floor(uv.y),2.);
	vec2 cell=floor(uv);
	vec2 seed=hash22(cell)*.5+.5;
	vec2 q=fract(uv)-.5-(seed-.5)*.38;
	float dist=length(q);
	float size=fract(seed.x*13.3+seed.y*5.);
	float radius=.07+.205*size*size;
	float life=smoothstep(seed.y*.97,seed.y*.97+.12,pressure);
	float edge=1.-smoothstep(.025,.056+footprint,abs(dist-radius));
	float core=1.-smoothstep(radius*.54,radius,dist);
	float sparkle=1.-smoothstep(.02,.095+footprint,length(q-vec2(-.48,.66)*radius));
	return vec2(edge*.78+sparkle,core)*life*(1.-smoothstep(.15,.55,footprint));
}

// The ship supplies a strip of local centerline and half-beam samples.
uniform vec2 hull_limits = vec2(0.);
uniform mat4 world_to_hull;
uniform sampler2D hull_widths : filter_linear, repeat_disable;

float ship_wash(vec3 pos, float warp) {
	float density = 0.;
	if (wash_shape.y>0.) {
		vec3 p = (world_to_hull*vec4(pos,1.)).xyz;
		float u = (p.z-wash_shape.z)/(wash_shape.w-wash_shape.z);
		if (u<=1. && p.z>wash_shape.z-3.5) {
			vec2 edge = vec2(wash_center,wash_shape.x);
			if (hull_limits.y>hull_limits.x)
				edge = textureLod(hull_widths,vec2((max(u,0.)*255.+.5)/256.,.5),0.).rg;
			float gap = abs(p.x-edge.x)-edge.y;
			// Round the foam around the stem and taper it before the sampling limit.
			float ahead=max(0.,wash_shape.z-p.z);
			gap=length(vec2(max(gap,0.),ahead))+min(gap,0.);
			float nose=1.-smoothstep(.0,2.3,ahead);
			float flare = 1.-smoothstep(.15,.63,u);
			density = wash_shape.y*nose*(.62+.64*flare)*smoothstep(-.24,.04,gap)
				*(1.-smoothstep(.1,.95+flare,abs(gap+warp-.34)));
		}
	}
	if (wash_count>1) {
		vec4 trail = closest_wash(pos.xz);
		float age=trail.z;
		float span=wash_span(age,trail.w);
		float side=length(trail.xy)+warp*(.72+age*.64);
		float arms=1.-smoothstep(.08,.89+age*.44,abs(side-span));
		float echo=1.-smoothstep(.0,.62+age*.2,abs(side-span+1.48+age*.19));
		float churn=(1.-smoothstep(.2,span+.65,side))*(1.-smoothstep(0.,3.8,age));
		float fade=1.-smoothstep(.45,5.,age);
		density=max(density,(.86*arms+.27*echo+.72*churn)*trail.w*fade);
	}
	return density;
}

void fragment() {
	if (hull_limits.y > hull_limits.x) {
		vec3 local = (world_to_hull * vec4(world_pos,1.)).xyz;
		float t = (local.z-hull_limits.x)/(hull_limits.y-hull_limits.x);
		if (t>0. && t<1. && local.y>-.18 && local.y<1.5) {
			vec2 section = texture(hull_widths,vec2((t*255.+.5)/256.,.5)).rg;
			if (abs(local.x-section.x)<section.y*.96) discard;
		}
	}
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
	float foam_light = 0.;
	float pixel_size = max(length(dFdx(world_pos.xz)),length(dFdy(world_pos.xz)));
	float shore_break = 0.0;
	float object_foam = 0.0;
	float wake_trail = 0.0;
	float wet_contact = 0.0;
	if (interaction_enabled > 0.5) {
		if (clearance < shore_foam_width*2.2) {
			vec2 xz=world_pos.xz;
			float bed=world_pos.y-local_depth;
			float z=clearance/max(.1,shore_foam_width);
			float cycle=swash_phase(xz,bed,t);
			float ft=front_time(xz,bed,t);
			float age=fract(ft+.5)-.5;
			float power=break_zone(bed)*front_gain(ft)*min(1.,breaker_height*6.)*min(1.,wave_height_scale*2.);
			vec2 dx=vec2(.55,0.);
			vec2 gradient=vec2(bed_height(xz+dx)-bed_height(xz-dx),
				bed_height(xz+dx.yx)-bed_height(xz-dx.yx));
			vec2 inland=gradient/max(.05,length(gradient));
			// Advection follows the local beach normal and reverses on the ebb.
			float surge=sin(6.283185*(cycle-.106));
			vec2 flow=xz-inland*(.47*surge+.09*sin(ft*6.283185));
			float drift=fbm(flow*.59+wd*t*.083);
			vec2 warped=flow+vec2(drift-.5,gnoise(flow*.87-wd*t*.09)-.5)*.48;
			float lace=fbm(warped*2.65+wp*t*.12);
			float churn=age+.066*(drift-.5)+.038*(lace-.5);
			float roller=smoothstep(-.045,.005,churn)*(1.-smoothstep(.005,.105,churn));
			float trace=smoothstep(-.04,.02,churn)*(1.-smoothstep(.035,.43,churn));
			float lip=1.-smoothstep(.008,.114,z+.12*(lace-.5)+.11*(drift-.5));
			// A rock occludes the submerged sand much sooner than the
			// height field predicts. Break the contact foam into small eddies.
			float contact=(1.-smoothstep(.025,.42,water_depth))*
				smoothstep(.08,.29,local_depth)*smoothstep(.25,.59,lace+.22*(drift-.5));
			lip=max(lip,contact*(.58+.42*roller));
			float sheet=(1.-smoothstep(.03,.53,z))*(.42+.5*(1.-smoothstep(.4,.95,cycle)));
			float density=clamp((roller*.66+trace*.52)*power+lip*.74+sheet*.57,0.,1.);
			float flecks=gnoise(warped*9.+drift+wd*t*.37);
			float coverage=smoothstep(.63,.91,density*.64+drift*.35+lace*.41+flecks*.09);
			float fine=0.;
			if(pixel_size<.075 && density>.016){
				float patch_pressure=density*(.54+.8*lace)+.4*(flecks-.5);
				// Break up the regular spacing of the larger pockets.
				vec2 froth=warped+vec2(flecks-.5,gnoise(warped*5.2+drift)-.5)*.084;
				vec2 cells=foam_cells(mat2(vec2(.57,-.82),vec2(.82,.57))*froth*8.9,
					patch_pressure,pixel_size*8.9);
				vec2 micro=foam_cells(mat2(vec2(.8,.6),vec2(-.6,.8))*warped*19.8,
					patch_pressure*1.56,pixel_size*19.8);
				fine=cells.x*.64+micro.x*.59-cells.y*.44-micro.y*.3;
				foam_light=(cells.x+micro.x)*density*.17*min(1.,shore_foam_strength);
			}
			float turbid=clamp(.21*density+.69*coverage+.17*lip+.18*roller*power,0.,1.)*(.87+.19*flecks);
			shore_foam=clamp(turbid+fine*smoothstep(.02,.32,density),0.,1.)*shore_foam_strength;
			shore_break=power*(roller+.56*trace)*shore_break_strength;
			base_water=mix(base_water,vec3(.105,.56,.52),.27*trace*power);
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

	if ((wash_count>1 || wash_shape.y>0.) && in_wash(world_pos.xz)) {
		vec2 flow=world_pos.xz-wd*t*.19;
		float swirl=gnoise(flow*.76)-.5;
		float wash=ship_wash(world_pos,swirl*1.14)*wake_strength_scale*smoothstep(.02,.42,local_depth);
		if (wash>.005) {
			vec2 warped=flow+vec2(swirl,gnoise(flow*1.14+t*.17)-.5)*.51;
			float lace=fbm(warped*2.65+wp*t*.12);
			float froth=smoothstep(.48,1.,lace+wash*.44+swirl*.39);
			vec2 bubbles=foam_cells(warped*8.9,wash+.21,pixel_size*8.9);
			float cover=clamp(wash*(.16+.88*froth+.64*bubbles.x-.49*bubbles.y+.21*(gnoise(warped*9.+t*.32)-.5)),0.,1.);
			shore_foam=max(shore_foam,cover);
			foam_light+=.16*cover*bubbles.x;
			base_water=mix(base_water,vec3(.105,.56,.52),min(.48,wash*.49));
			shore_break+=wash*.46;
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
	float interaction_foam = clamp(object_foam + wake_trail, 0.0, 2.0);
	float interaction_foam_mask = smoothstep(0.10, 0.75, interaction_foam);
	foam_mask = clamp(max(max(foam_mask, interaction_foam_mask * 0.86),shore_foam), 0.0, 1.0);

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
		EMISSION = foam_color.rgb * (foam_mask * 0.035+foam_light);
	}
}
