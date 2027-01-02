vec3 strata_uv(vec3 p){
	vec3 uv=p*.18;
	uv.y+=.026*p.x+.044*sin(p.z*.58);
	return uv;
}

// Continuous across the heightfield and all rock meshes. A second,
// much larger sample breaks up the repeating fine stone texture.
vec3 mineral(vec3 p, vec3 n, vec3 grain, float fleck){
	float grit=dot(grain,vec3(.52,.36,.12));
	float ash=smoothstep(.046,.235,grit);
	float deposit=smoothstep(.044,.24,fleck+.22*grit);
	float sky=smoothstep(-.16,.8,n.y);
	vec3 grey=vec3(.127,.14,.15);
	vec3 limestone=vec3(.435,.361,.267);
	vec3 stone=mix(grey,limestone,.16+.47*deposit+.25*sky);
	stone*=.66+.57*ash;
	float band=p.y*.39+p.x*.053+.13*sin(p.z*.44)+.09*sin(p.y*1.7)+.25*fleck+.13*grit;
	float aa=max(.003,fwidth(band));
	float line=abs(fract(band)-.5);
	float face=(1.-abs(n.y))*(1.-smoothstep(.04,.22,aa));
	float joint=1.-smoothstep(.002,.022+aa,line);
	stone*=1.-face*(.14*smoothstep(.23,.48,line)+.52*joint)*deposit;
	stone+=vec3(.08,.064,.048)*face*(1.-smoothstep(.002,.022+aa,abs(line-.039)))*deposit;
	float tide=1.-smoothstep(.32,1.18,p.y+.9*grit+.43*fleck);
	stone=mix(stone,stone*vec3(.36,.43,.49),tide);
	float moss=smoothstep(.51,.92,n.y+grit*.83)*smoothstep(.11,.23,fleck+.29*grit)*smoothstep(2.,5.,p.y);
	return mix(stone,vec3(.081,.122,.036)*(.66+ash),.92*moss);
}
