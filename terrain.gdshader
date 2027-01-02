shader_type spatial;
#include "res://stone.gdshaderinc"
uniform sampler2D grass : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D rock : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D sand : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
// Packed OpenGL normal XY and roughness. All coordinates are in metres.
uniform sampler2D grass_surface : repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D rock_surface : repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D sand_surface : repeat_enable,filter_linear_mipmap_anisotropic;
varying vec3 p;
varying vec3 n;
void vertex(){
	p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	n=NORMAL;
}
void fragment(){
	vec3 up=normalize(n);
	vec3 w=pow(abs(up),vec3(5.));
	w/=dot(w,vec3(1.));
	vec3 uv=strata_uv(p);
	vec3 stone=texture(rock,uv.zy).rgb*w.x+texture(rock,uv.xz).rgb*w.y+texture(rock,uv.xy).rgb*w.z;
	vec3 sx=texture(rock_surface,uv.zy).rgb;
	vec3 sy=texture(rock_surface,uv.xz).rgb;
	vec3 sz=texture(rock_surface,uv.xy).rgb;
	vec3 rock_bump=vec3(0.,sx.g-.5,sx.r-.5)*w.x+vec3(sy.r-.5,0.,sy.g-.5)*w.y+vec3(sz.r-.5,sz.g-.5,0.)*w.z;
	float bed=sin(p.y*1.44+p.x*.12+sin(p.z*.4)*.6+stone.r*8.+texture(grass,p.xz/27.).r*8.);
	float patch=texture(grass,p.xz/52.).g;
	float green=smoothstep(2.25,3.65,p.y+patch*9.-1.35+stone.r*2.);
	float cliff=1.-smoothstep(.62,.81,up.y+patch*.48+bed*.047-stone.r*.63);
	vec3 meadow=texture(grass,p.xz/3.).rgb*vec3(.39,1.08,.39)*(.62+patch*3.);
	vec3 beach=texture(sand,p.xz/3.7).rgb*vec3(1.57,1.54,1.28);
	beach=mix(beach,vec3(.58,.42,.265),.34);
	float dry=smoothstep(.02,.86,p.y+patch*.44);
	vec3 surface=mix(texture(sand_surface,p.xz/3.7).rgb,texture(grass_surface,p.xz/3.).rgb,green);
	vec3 bump=mix(vec3(surface.r-.5,0.,surface.g-.5)*.68,rock_bump*1.4,cliff);
	NORMAL=normalize(NORMAL+mat3(VIEW_MATRIX)*bump);
	float fleck=texture(rock,p.xz*.064+p.y*.03).r;
	vec3 strata=mineral(p,up,stone,fleck)*.86;
	ALBEDO=mix(mix(beach*mix(.39,1.,dry),meadow,green),strata,cliff);
	ROUGHNESS=mix(.28,clamp(mix(surface.b,dot(w,vec3(sx.b,sy.b,sz.b)),cliff),.52,.96),dry);
}
