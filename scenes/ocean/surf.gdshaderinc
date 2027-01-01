// Heights in metres. Keep in step with shore_surface() in ocean_controller.gd.
uniform sampler2D coast_map : repeat_disable,filter_linear;
uniform bool has_coast = false;
uniform vec2 coast_center;
uniform float coast_extent = 386.;
uniform float breaker_height : hint_range(0.,.35) = .19;

float bed_height(vec2 xz){
	return textureLod(coast_map,(xz-coast_center)/coast_extent+.5,0.).r;
}
float swash_phase(vec2 xz,float bed,float t){
	return fract(t/8.8-.139*clamp(bed,-5.,1.)+.042*sin(dot(xz,vec2(.078,.059))+t*.29));
}
// Two spilling fronts per wash. Their speed varies along the depth contours.
float front_time(vec2 xz,float bed,float t){
	return t/4.4-.48*bed-.46+.057*sin(dot(xz,vec2(.25,-.17))+t*.36)
		+.026*sin(dot(xz,vec2(.41,.53))-.42*t);
}
float break_zone(float bed){
	return smoothstep(-1.85,-.76,bed)*(1.-smoothstep(-.20,.15,bed));
}
float front_gain(float ft){
	return .79+.21*cos(3.14159265*floor(ft+.5));
}
float shore_surface(vec2 xz,float bed,float t,float scale){
	float ph=swash_phase(xz,bed,t);
	float wash=smoothstep(0.,.29,ph)-smoothstep(.36,1.,ph);
	float ft=front_time(xz,bed,t);
	float age=fract(ft+.5)-.5;
	float ridge=smoothstep(-.075,.006,age)*(1.-smoothstep(.006,.19,age));
	float crest=breaker_height*break_zone(bed)*front_gain(ft)*ridge;
	return scale*(.91*wash-.28+.065*sin(t*.37)+crest/.56);
}
