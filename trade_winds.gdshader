shader_type sky;
render_mode use_half_res_pass;

float hash2(vec2 p){
	vec3 a=fract(p.xyx*vec3(.1031,.0973,.1099));
	a+=dot(a,a.yzx+33.33);
	return fract((a.x+a.y)*a.z);
}
float cloud(vec2 p){
	vec2 i=floor(p), f=fract(p);
	f=f*f*(3.-2.*f);
	return mix(mix(hash2(i),hash2(i+vec2(1,0)),f.x),
		mix(hash2(i+vec2(0,1)),hash2(i+vec2(1)),f.x),f.y);
}
void sky(){
	vec3 d=EYEDIR;
	if(AT_HALF_RES_PASS){
		vec2 p=d.xz/max(.045,d.y+.04)*1.25;
		float m=0.;
		float a=.52;
		float lit=0.;
		vec2 toward=LIGHT0_DIRECTION.xz*.14;
		for(int i=0;i<6;i++){
			m+=a*cloud(p);
			lit+=a*cloud(p+toward);
			toward=mat2(vec2(1.67,1.22),vec2(-1.22,1.67))*toward;
			p=mat2(vec2(1.67,1.22),vec2(-1.22,1.67))*p+3.1;
			a*=.5;
		}
		COLOR=vec3(m,lit,0.);
	}else{
		float sun=max(dot(d,LIGHT0_DIRECTION),0.);
		float h=max(d.y,0.);
		vec3 air=mix(vec3(.84,.88,.91),vec3(.026,.193,.49),1.-exp(-4.2*h));
		float m=HALF_RES_COLOR.r;
		float light=smoothstep(-.11,.14,m-HALF_RES_COLOR.g);
		vec3 vapor=mix(vec3(.27,.38,.54),vec3(1.24,1.18,1.06),light);
		vapor+=vec3(.41,.33,.24)*(1.-smoothstep(.5,.68,m))*light;
		COLOR=mix(air,vapor,smoothstep(.51,.62,m)*smoothstep(.01,.14,h));
		COLOR+=vec3(1.,.84,.58)*(.65*pow(sun,12.)+3.*pow(sun,450.)+15.*smoothstep(.99988,.99995,sun));
	}
}
