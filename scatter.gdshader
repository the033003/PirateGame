shader_type spatial;
uniform bool foliage;
varying vec3 local;
varying float shade;
void vertex(){
	local=VERTEX;
	float k=dot(VERTEX,vec3(4.1,5.2,3.9))+float(INSTANCE_ID);
	VERTEX*=1.+.19*sin(k)*cos(k*2.4);
	shade=.66+.3*fract(float(INSTANCE_ID)*.618);
}
void fragment(){
	float m=local.y*.5+.5;
	vec3 leaf=mix(vec3(.009,.044,.019),vec3(.16,.35,.028),m*m);
	vec3 stone=mix(vec3(.055,.044,.038),vec3(.32,.29,.23),m);
	ALBEDO=(foliage?leaf:stone)*shade;
	ROUGHNESS=.85;
	NORMAL=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
}
