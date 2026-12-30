shader_type spatial;
render_mode unshaded, cull_disabled;

// One pass for ceramic panels, service strips, vaulted ceiling and portal.
uniform sampler2D concrete : repeat_enable, filter_linear_mipmap;
uniform float night_factor = 0.0;

float stripe(float distance_to_line, float half_width, float aa) {
	return 1.0 - smoothstep(half_width-aa, half_width+aa, abs(distance_to_line));
}

void fragment() {
	float s = UV.x;
	float h = UV.y;
	vec2 aa = max(fwidth(UV)*0.6, vec2(0.001));
	float lamp = abs(mod(s + 6., 12.) - 6.);
	float pool = exp(-0.12*lamp*lamp);
	float grain = texture(concrete, UV*vec2(.21,.31)).r;
	vec3 light = vec3(1.0, .84, .63);
	vec3 col;
	if (UV2.x < .5) {
		float panel = stripe(mod(s+1.,2.)-1.,.014,aa.x) + stripe(mod(h+.24,.48)-.24,.008,aa.y);
		col = vec3(.41,.46,.48) * (.58 + .37*pool) * (1.0-.22*min(panel,1.0));
		col *= .72 + .35*smoothstep(.3,3.5,h);
		col += light*pool*.23*smoothstep(.0,4.,h);
		col = mix(col,vec3(.025,.22,.29),stripe(h-1.36,.16,aa.y));
		col = mix(col,vec3(.10,.63,.69),stripe(h-1.63,.035,aa.y));
		col = mix(vec3(.11,.13,.14), col, smoothstep(.52,.55,h));
		col += vec3(1.0,.50,.09)*stripe(h-.42,.065,aa.y)*stripe(lamp,.36,aa.x);
	} else if (UV2.x < 1.5) {
		float radial = h / UV2.y;
		float strip = h-UV2.y*.64;
		float led = stripe(lamp,1.55,aa.x);
		col = vec3(.095,.106,.124) * (.77+.40*radial);
		col *= 1.-.25*stripe(mod(s+1.5,3.)-1.5,.045,aa.x);
		col += light * (.23*pool+.055)*exp(-abs(strip)*1.5);
		col *= 1.-.75*stripe(strip,.22,aa.y);
		col += light*led*(2.35*stripe(strip,.105,aa.y)+.72*exp(-abs(strip)*5.0));
	} else if (UV2.x > 7.5) {
		// Tiled splitter sides. Amber reflectors lead up to the black nose.
		float joint = stripe(mod(s,2.)-1.,.016,aa.x) + stripe(mod(h,.48)-.24,.01,aa.y);
		col = vec3(.24,.27,.30)*(.83+.33*pool)*(1.-.35*min(joint,1.));
		col = mix(col,vec3(.075,.085,.095),stripe(h-1.35,.34,aa.y));
		col += vec3(1.2,.62,.055)*stripe(h-1.35,.14,aa.y);
		col += light*stripe(h-.42,.055,aa.y)*stripe(mod(s,3.)-1.5,.34,aa.x);
	} else if (UV2.x > 6.5) {
		// Additional light rails across the wide shared vault.
		float across = (h-.5)*UV2.y;
		float rail = abs(mod(across+3.,6.)-3.);
		col = vec3(.085,.098,.115) * (1.-.23*stripe(mod(s+1.5,3.)-1.5,.05,aa.x));
		col += light*pool*.18*exp(-rail);
		col += light*stripe(lamp,1.55,aa.x)*stripe(rail,.10,aa.y*UV2.y);
	} else if (UV2.x > 5.5) {
		// Reflective split arrows, two red edge lights and a yellow skirt.
		float x = abs(s);
		float edge = UV2.y-x;
		float y = abs(h-2.15);
		float arrow = stripe(mod(edge-.83*y+.2, .78)-.39, .15, aa.x+aa.y);
		col = vec3(.36,.39,.41)*(1.-.45*night_factor);
		col *= 1.-.25*stripe(mod(h, .6)-.3,.012,aa.y);
		if (y < .99) {
			col = vec3(.032,.041,.054)+vec3(1.5,.87,.11)*arrow*step(.10,edge);
		}
		if (h < 1.02) {
			col = mix(vec3(.055,.058,.065),vec3(.96,.57,.035),step(.5,fract((x+h)*1.38)));
		}
		col += vec3(2.4,.09,.012)*stripe(edge-.20,.13,aa.x)*stripe(h-3.46,.20,aa.y);
		col += vec3(1.3,.70,.13)*stripe(h-4.07,.054,aa.y);
	} else {
		col = vec3(.51,.54,.55) * (1.-.66*night_factor);
		if (UV2.x < 2.5 && h < 2.6) {
			col = mix(vec3(.055,.065,.068), vec3(.94,.63,.08), step(.5,fract((h-s)*1.7)));
		}
		if (UV2.x < 3.5) {
			col *= 1.-.40*stripe(h-6.48,.09,aa.y);
			col += vec3(.06,.61,.54)*stripe(h-6.13,.036,aa.y);
		} else {
			col *= .68 - .1*stripe(mod(s+1.5,3.)-1.5,.018,aa.x);
			if (UV2.x > 4.5) {
				float warning = step(.5,fract(.7*(s+h)));
				col = mix(vec3(.085,.09,.105), vec3(.94,.56,.06)*warning, stripe(h-1.1,.64,aa.y));
				col += vec3(1.6,.08,.02)*stripe(abs(s)-1.6,.32,aa.x)*stripe(h-2.25,.14,aa.y);
			}
		}
	}
	col *= .80+.32*grain;
	ALBEDO = OUTPUT_IS_SRGB ? col : col*col;
}
