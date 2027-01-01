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
	VERTEX+=vec3(.69,.3,.24)*gust*UV.x;
	tint=fract(float(INSTANCE_ID)*.618);
}
void fragment(){
	vec3 albedo=COLOR.rgb;
	vec3 detail;
	if(UV.y>.5){
		vec2 uv=UV2+vec2(tint,.31*tint);
		float mottling=texture(leaf,uv).g;
		detail=texture(leaf_detail,uv).rgb;
		albedo*=mix(vec3(.42,.67,.88),vec3(1.14,1.02,.59),tint)*clamp(.64+3.*mottling,.56,1.55);
		if(UV.y<1.5){
			float x=abs(UV2.x-.5);
			float ribs=cos((UV2.y-x*.22)*160.)*(1.-smoothstep(.006,.03,fwidth(UV2.y)));
			albedo*=1.+.11*ribs+.34*(1.-smoothstep(.0,.04,x));
		}
		EMISSION=albedo*.07;
	}else{
		detail=texture(bark_detail,UV2).rgb;
		albedo=albedo*.36+texture(bark,UV2).rgb*vec3(1.28,1.02,.8);
	}
	// Tangent frame from the UV derivatives, shared by stems and foliage.
	vec3 dx=dFdx(VERTEX),dy=dFdy(VERTEX);
	vec2 u=dFdx(UV2),v=dFdy(UV2);
	vec3 tangent=cross(dy,NORMAL)*u.x+cross(NORMAL,dx)*v.x;
	vec3 bitangent=cross(dy,NORMAL)*u.y+cross(NORMAL,dx)*v.y;
	float inv=inversesqrt(max(1e-14,max(dot(tangent,tangent),dot(bitangent,bitangent))));
	NORMAL=normalize(NORMAL+inv*((detail.x-.5)*tangent+(detail.y-.5)*bitangent));
	ALBEDO=albedo;
	ROUGHNESS=clamp(detail.b,.52,.96);
}
