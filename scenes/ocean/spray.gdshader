shader_type spatial;
render_mode unshaded,skip_vertex_transform,cull_disabled,depth_draw_never;
#include "res://scenes/ocean/swell.gdshaderinc"
#include "res://scenes/ocean/surf.gdshaderinc"

varying float opacity;
vec2 random_pair(vec2 v){
	vec3 q=fract(v.xyx*vec3(.1031,.103,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.xx+q.yz)*q.zy);
}

void vertex(){
	// Three independent droplets per patch. Snap the emitter grid to the
	// world so moving the camera never drags a splash across the beach.
	vec2 eye=INV_VIEW_MATRIX[3].xz;
	int index=INSTANCE_ID/3;
	vec2 cell=floor(eye/.52)+vec2(float(index%48),float(index/48))-24.;
	vec2 jitter=random_pair(cell+float(INSTANCE_ID%3)*45.7);
	vec2 xz=(cell+jitter)*.52;
	float bed=bed_height(xz);
	float t=wave_clock+time_offset;
	float ft=front_time(xz,bed,t);
	float power=break_zone(bed)*front_gain(ft)*min(1.,breaker_height*6.)*min(1.,wave_height_scale*2.);
	vec2 rand=random_pair(cell+jitter*79.+floor(ft+.5));
	float age=fract(ft+.024-rand.x*.051)*4.4;
	float speed=(1.1+rand.y*.98)*sqrt(power);
	float life=speed*2./9.81;
	vec2 quad=VERTEX.xy;
	VERTEX=vec3(0.,0.,1.);
	opacity=0.;
	if(power>.12 && age<life && distance(xz,eye)<12.){
		vec2 dx=vec2(.55,0.);
		vec2 slope=vec2(bed_height(xz+dx)-bed_height(xz-dx),
			bed_height(xz+dx.yx)-bed_height(xz-dx.yx));
		vec2 current=slope/max(.05,length(slope));
		float launch=t-age;
		vec3 normal;
		float foam,steep;
		vec3 water=gerstner(xz,launch,normal,foam,steep);
		float height=shore_surface(xz,bed,launch,wave_height_scale)+.115*water.y;
		vec2 pos=xz+water.xz+age*(current*(1.1+rand.x)+.64*(jitter-.5));
		vec3 center=vec3(pos.x,height+age*(speed-4.905*age),pos.y);
		VERTEX=(VIEW_MATRIX*vec4(center,1.)).xyz;
		VERTEX.xy+=quad*(.018+.032*jitter.y)*vec2(1.,1.+.42*abs(speed-9.81*age));
		opacity=smoothstep(.0,.14,age/life)*(1.-smoothstep(.6,1.,age/life))
			*(1.-smoothstep(7.,12.,distance(xz,eye)))*power;
	}
}
void fragment(){
	float r=length(UV-.5);
	ALBEDO=vec3(.82,.98,1.)*(.69+.51*(1.-UV.y));
	ALPHA=opacity*(1.-smoothstep(.23,.5,r));
}
