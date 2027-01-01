shader_type spatial;
uniform bool foliage;
uniform sampler2D stone_map : source_color,repeat_enable,filter_linear_mipmap;
varying vec3 local;
varying float shade;
void vertex(){
	local=VERTEX;
	float k=dot(VERTEX,vec3(4.1,5.2,3.9))+float(INSTANCE_ID);
	if(foliage){
		VERTEX*=1.+.25*sin(k)*cos(k*2.4);
	}else{
		// Flatten tops and chip corners into jointed outcrops.
		VERTEX=sign(VERTEX)*pow(abs(VERTEX),vec3(.71,.46,.76));
		VERTEX.xz*=1.-.16*VERTEX.y+.11*sin(k);
		VERTEX.y+=.09*cos(k)+.15*VERTEX.x;
	}
	shade=.66+.3*fract(float(INSTANCE_ID)*.618);
}
void fragment(){
	float m=local.y*.5+.5;
	vec3 leaf=mix(vec3(.009,.044,.019),vec3(.16,.35,.028),m*m);
	vec3 stone=mix(vec3(.055,.044,.038),vec3(.32,.29,.23),m);
	vec3 grain=texture(stone_map,local.xy*.41+local.z*.24).rgb;
	ALBEDO=(foliage?leaf:stone*(.54+grain*vec3(4.,6.,8.)))*shade;
	ROUGHNESS=.85;
	NORMAL=normalize(cross(dFdx(VERTEX),dFdy(VERTEX)));
}
