shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Each linear map holds value, tangent-space normal XY and roughness.
// Tint and material family travel with each vertex, including generated hulls.
uniform sampler2D oak : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D alloy : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D canvas : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D hemp : filter_linear_mipmap_anisotropic, repeat_enable;


void fragment() {
	float family = COLOR.a;
	vec4 detail;
	float metal = 0.;
	float relief = .74;
	vec2 uv = UV;
	if (family > .875) {
		detail = texture(oak, uv*vec2(.32, .82));
	} else if (family > .625) {
		detail = texture(alloy, uv*1.6);
		metal = .58;
	} else if (family > .375) {
		detail = texture(canvas, uv*1.7);
		relief = .48;
	} else {
		detail = texture(hemp, uv*vec2(6.,1.));
		relief = .92;
	}
	ALBEDO = COLOR.rgb * detail.r * 1.12;
	METALLIC = metal;
	ROUGHNESS = min(1.,detail.a+metal*.28);
	NORMAL_MAP = vec3(detail.gb,1.);
	NORMAL_MAP_DEPTH = relief;
}
