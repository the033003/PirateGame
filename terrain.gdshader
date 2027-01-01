shader_type spatial;
uniform sampler2D grass : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D sand : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
varying vec3 p;
varying vec3 n;
void vertex(){
	p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	n=NORMAL;
}
void fragment(){
	vec3 weights=pow(abs(normalize(n)),vec3(4.));
	weights/=dot(weights,vec3(1.));
	vec3 r=texture(rock,p.zy/7.).rgb*weights.x+texture(rock,p.xz/7.).rgb*weights.y+texture(rock,p.xy/7.).rgb*weights.z;
	float patchiness=texture(grass,p.xz/65.).g;
	float h=p.y+patchiness*7.+r.r*3.;
	float steep=1.-smoothstep(.57,.82,n.y+patchiness*.32-r.r*.24);
	vec3 g=texture(grass,p.xz/4.).rgb*vec3(.58,.87,.47)*(.55+patchiness*4.);
	vec3 s=texture(sand,p.xz/5.).rgb*vec3(1.15,.94,.64);
	float dry=smoothstep(.25,2.,p.y);
	ALBEDO=mix(mix(s*(.48+.52*dry),g,smoothstep(3.6,6.,h)),r*vec3(.85,.83,.79),steep);
	ROUGHNESS=mix(.38,.93,dry);
}
