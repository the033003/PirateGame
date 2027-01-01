shader_type spatial;
render_mode cull_disabled;
varying float tint;
varying float bark_height;
void vertex(){
	vec3 p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	float gust=sin(dot(p.xz,vec2(.32,.23))+TIME*1.55)+.33*sin(p.z*1.7+TIME*3.1);
	VERTEX+=vec3(.69,.3,.24)*gust*UV.x;
	bark_height=VERTEX.y;
	tint=fract(float(INSTANCE_ID)*.618);
}
void fragment(){
	vec3 albedo=COLOR.rgb;
	if(UV.y>.5){
		albedo*=mix(vec3(.34,.57,.9),vec3(1.14,1.02,.59),tint);
		EMISSION=albedo*.085;
	}else{
		albedo*=.89+.11*sin(bark_height*28.);
	}
	ALBEDO=albedo;
	ROUGHNESS=.84;
}
