shader_type spatial;
render_mode cull_disabled;
uniform sampler2D bark : source_color,repeat_enable,filter_linear_mipmap;
uniform sampler2D bark_detail : repeat_enable,filter_linear_mipmap;
uniform sampler2D leaf : source_color,repeat_enable,filter_linear_mipmap;
uniform sampler2D leaf_detail : repeat_enable,filter_linear_mipmap;
varying float tint;
void vertex(){
	vec3 p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	float gust=sin(dot(p.xz,vec2(.32,.23))+TIME*1.55)+.33*sin(p.z*1.7+TIME*3.1);
	float flex=COLOR.a>.43 ? (COLOR.a-.45)*.32 : max(COLOR.a-.36,0.)*1.2;
	VERTEX+=vec3(.69,.3,.24)*gust*flex;
	tint=fract(dot(MODEL_MATRIX[3].xz,vec2(.318,.219)));
}
void fragment(){
	float tag=COLOR.a;
	vec3 albedo=COLOR.rgb;
	vec3 detail=vec3(.5,.5,.82);
	ALPHA=1.;
	ALPHA_SCISSOR_THRESHOLD=.38;
	if(!FRONT_FACING) NORMAL=-NORMAL;
	if(tag>.43){
		vec4 blade=texture(leaf,UV);
		ALPHA=blade.a;
		detail=texture(leaf_detail,UV*3.).rgb;
		albedo*=blade.rgb*mix(vec3(.89,1.08,1.15),vec3(1.55,1.21,.85),tint);
		EMISSION=albedo*.12;
		BACKLIGHT=albedo*.38;
	}else if(tag<.19){
		vec2 uv=UV*vec2(1.,.55);
		detail=texture(bark_detail,uv).rgb;
		albedo=albedo*.46+texture(bark,uv).rgb*vec3(1.11,.96,.82);
		if(tag>.09){
			float ring=UV.y*4.4+.16*sin(UV.x*12.56)+detail.r*.2;
			albedo*=1.14-.42*(1.-smoothstep(.01,.11+fwidth(ring),abs(fract(ring)-.5)))*(1.-smoothstep(.08,.48,fwidth(ring)));
		}
	}else if(tag<.29){
		float radius=length(UV-.5);
		albedo*=.92+.08*sin(radius*145.+sin(UV.x*13.))-.46*smoothstep(.43,.46,radius);
	}
	// Tangent frame from the UV derivatives, shared by stems and foliage.
	vec3 dx=dFdx(VERTEX),dy=dFdy(VERTEX);
	vec2 u=dFdx(UV),v=dFdy(UV);
	vec3 tangent=cross(dy,NORMAL)*u.x+cross(NORMAL,dx)*v.x;
	vec3 bitangent=cross(dy,NORMAL)*u.y+cross(NORMAL,dx)*v.y;
	float inv=inversesqrt(max(1e-14,max(dot(tangent,tangent),dot(bitangent,bitangent))));
	NORMAL=normalize(NORMAL+inv*((detail.x-.5)*tangent+(detail.y-.5)*bitangent));
	ALBEDO=albedo;
	ROUGHNESS=clamp(detail.b,.52,.96);
}
