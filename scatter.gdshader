shader_type spatial;
render_mode cull_disabled;
uniform sampler2D stone_map : source_color,repeat_enable,filter_linear_mipmap;
varying vec3 p;
varying float shade;
void vertex(){
	float seed=fract(float(INSTANCE_ID)*.75488);
	VERTEX.y+=.18*sin(VERTEX.x*3.6+seed*6.)+.065*VERTEX.z;
	VERTEX.xz*=1.+.11*cos(VERTEX.y*4.1+seed*9.);
	p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	shade=.8+.28*fract(float(INSTANCE_ID)*.618);
}
void fragment(){
	vec3 n=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
	if(dot(n,VIEW)<0.) n=-n;
	vec3 w=abs(mat3(INV_VIEW_MATRIX)*n);
	w*=w;
	vec3 uv=p*.29;
	vec3 face=texture(stone_map,uv.zy).rgb*w.x+texture(stone_map,uv.xz).rgb*w.y+texture(stone_map,uv.xy).rgb*w.z;
	float joint=fract(p.y*.83+p.x*.093+sin(p.z*.53)*.095+face.r*.52);
	float seam=smoothstep(.0,.07,min(joint,1.-joint));
	float exposure=smoothstep(.05,1.1,p.y);
	ALBEDO=(face*vec3(1.,1.44,1.83)+vec3(.023,.022,.02))*shade*mix(.71,1.,seam)*mix(.45,1.,exposure);
	ROUGHNESS=mix(.36,.88,exposure);
	NORMAL=n;
}
