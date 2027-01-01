shader_type spatial;
uniform sampler2D stone_map : source_color,repeat_enable,filter_linear_mipmap_anisotropic;
uniform sampler2D surface_map : repeat_enable,filter_linear_mipmap_anisotropic;
varying vec3 p;
void vertex(){
	p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
}
void fragment(){
	vec3 face=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
	if(dot(face,VIEW)<0.) face=-face;
	vec3 n=normalize(mat3(INV_VIEW_MATRIX)*mix(face,NORMAL,.22));
	vec3 w=pow(abs(n),vec3(4.));
	w/=dot(w,vec3(1.));
	vec3 uv=p*.26;
	uv.y+=.025*p.x+.068*sin(p.z*.48);
	vec3 grain=texture(stone_map,uv.zy).rgb*w.x+texture(stone_map,uv.xz).rgb*w.y+texture(stone_map,uv.xy).rgb*w.z;
	vec3 a=texture(surface_map,uv.zy).rgb;
	vec3 b=texture(surface_map,uv.xz).rgb;
	vec3 c=texture(surface_map,uv.xy).rgb;
	vec3 micro=vec3(0.,a.g-.5,a.r-.5)*w.x+vec3(b.r-.5,0.,b.g-.5)*w.y+vec3(c.r-.5,c.g-.5,0.)*w.z;
	float fleck=texture(stone_map,p.xz*.064+p.y*.03).r;
	float wet=1.-smoothstep(.12,1.28,p.y+fleck*.65);
	float lichen=smoothstep(.67,.95,n.y)*smoothstep(.102,.24,fleck)*smoothstep(1.,4.,p.y);
	vec3 basalt=grain*vec3(1.03,1.55,2.)+vec3(.023,.023,.025);
	vec3 iron=grain*vec3(1.6,1.65,1.48);
	vec3 stone=mix(basalt,iron,smoothstep(.075,.23,fleck));
	ALBEDO=mix(stone,vec3(.125,.155,.056),lichen*.82)*COLOR.r*COLOR.g*(1.-.54*wet);
	ROUGHNESS=mix(clamp(dot(w,vec3(a.b,b.b,c.b)),.64,.96),.28,wet);
	NORMAL=normalize(mat3(VIEW_MATRIX)*(n+micro*1.27));
}
