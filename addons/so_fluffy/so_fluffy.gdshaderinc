// Shared code of the fur shaders. so_fluffy_curls.gdshader defines FUR_CURLS before including this, so that
// straight fur does not pay for curls.

uniform float height = 0;
uniform float normal_strength = 1.0;
uniform vec3 static_direction_local = vec3(0.0,0.0,0.0);
uniform vec3 static_direction_world = vec3(0.0,0.0,0.0);
uniform float h = 0;
uniform float density = 1.0;
uniform bool render_skin = true;
uniform int seed = 0;
uniform float scruffiness = 0.5;
uniform sampler2D heightmap_texture : source_color, filter_nearest;
uniform bool use_heightmap_texture = false;
uniform sampler2D turbulence_texture : filter_linear;
uniform float turbulence_strength = 0.5;
uniform sampler2D jitter_texture : filter_linear;
uniform float jitter_strength = 0;
#ifdef FUR_CURLS
uniform float curls_twist = 24.0;
uniform float curls_fill = 0.7853981634;
#endif



uniform vec3 color: source_color;
uniform sampler2D height_gradient: source_color, filter_nearest;
uniform bool use_height_gradient = false;
uniform bool scale_height_gradient = true;
uniform bool use_albedo_texture = false;
uniform sampler2D albedo_texture : source_color;

uniform bool use_emission = false;
uniform vec3 emission_color: source_color;
uniform float emission_energy_multiplier;
uniform bool use_emission_texture = false;
uniform sampler2D emission_texture : source_color;


uniform sampler2D thickness_curve;
uniform bool use_thickness_curve = false;
uniform float thickness_scale = 1.0;

// physics
// Spring offsets at the strand tips, set once per geometry instance. physics_rot_offset holds Euler angles.
instance uniform vec3 physics_pos_offset = vec3(0.0, 0.0, 0.0);
instance uniform vec3 physics_rot_offset = vec3(0.0, 0.0, 0.0);
// how strongly this shell follows the physics offsets: pow(h, stiffness)
uniform float physics_h = 0.0;

// per-shell constants, precomputed on the CPU so they are not evaluated per pixel
uniform float turbulence_falloff = 1.0; // pow(1.0 - h * 0.5, turbulence_strength)
uniform float height_shade = 0.0; // pow(h, 0.9)

// Gold Noise ©2015 dcerisano@standard3d.com
// - based on the Golden Ratio
// - uniform normalized distribution
// - fastest static noise generator function (also runs at low precision)
// - use with indicated fractional seeding method. 
// @see https://www.shadertoy.com/view/ltB3zD
float gold_noise(vec2 p) {
	p = p + vec2(float(seed), float(seed));
	vec3 p3  = fract(vec3(p.xyx) * .1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// rotation matrix from Euler angles, matching Godot's Basis.from_euler (YXZ order)
mat3 basis_from_euler(vec3 e) {
	vec3 c = cos(e);
	vec3 s = sin(e);
	mat3 rx = mat3(vec3(1.0, 0.0, 0.0), vec3(0.0, c.x, s.x), vec3(0.0, -s.x, c.x));
	mat3 ry = mat3(vec3(c.y, 0.0, -s.y), vec3(0.0, 1.0, 0.0), vec3(s.y, 0.0, c.y));
	mat3 rz = mat3(vec3(c.z, s.z, 0.0), vec3(-s.z, c.z, 0.0), vec3(0.0, 0.0, 1.0));
	return ry * rx * rz;
}

#ifdef FUR_CURLS
// fast atan2 approximation, returns an angle in the range -PI..PI
// @see https://www.shadertoy.com/view/WtyyWD
float atan2_approximation2( float x, float y ) {
	if ( x == 0.0f ) {
		if ( y > 0.0f ) return PI/2.0;
		if ( y == 0.0f ) return 0.0f;
		return -PI/2.0;
	}
	float atan;
	float z = y/x;
	if ( abs( z ) < 1.0f ) {
		atan = z/(1.0f + 0.28f*z*z);
		if ( x < 0.0f ) {
			if ( y < 0.0f ) return atan - PI;
			return atan + PI;
		}
	}
	else {
		atan = PI/2.0 - z/(z*z + 0.28f);
		if ( y < 0.0f ) return atan - PI;
	}
	return atan;
}
#endif

void vertex() {	
	vec3 physics_pos_offset_world = (vec4(physics_pos_offset * physics_h, 0.0) * MODEL_MATRIX).xyz * h * 0.2;
	vec3 direction = static_direction_local + (vec4(static_direction_world, 0.0) * MODEL_MATRIX).xyz;
	VERTEX += (NORMAL * normal_strength + direction * (1.0 - normal_strength)) * height * pow(COLOR.g, 0.7) * h + physics_pos_offset_world;
	if(physics_rot_offset != vec3(0.0)) {
		VERTEX = VERTEX * basis_from_euler(physics_rot_offset * physics_h);
	}
}

void fragment() {	
	vec2 uv = UV * density; // current pixel UV, scaled by density
	
	float ts = 1024.0;
	vec2 xy = uv;
	
	if(turbulence_strength > 0.0) {
		vec2 turbulence = texture(turbulence_texture, uv).xy - vec2(0.5, 0.5);
	
		vec2 displacement = turbulence * turbulence_strength * 0.1;
		xy = xy + displacement * turbulence_falloff;
	}
	
	if(jitter_strength > 0.0) {
		xy = xy + (texture(jitter_texture, UV).xy - vec2(0.5, 0.5)) * jitter_strength / 200.0;
	}
	
	// density noise
	float noise = 0.0;
	
#ifdef FUR_CURLS
	noise = gold_noise(floor(xy * 1024.0));
#else
	if (scruffiness > 0.0) {
		noise = gold_noise(floor(xy * 1024.0));
	}
#endif
	float len = scruffiness <= 0.0 ? 1.0 : pow(noise, scruffiness);
	
	if(use_heightmap_texture) {
		vec3 val = texture(heightmap_texture, UV).rgb; // sample heightmap length texture at original UV - we don't care how far the strand has been displaced
		len *= val.r;
	}
	
	// calculate distance of current pixel from center of texture pixel
	vec2 center = vec2(0.5, 0.5);
	vec2 center_offset = fract(xy * ts) - center;
	float relDist = length(center_offset) / thickness_scale * 2.0;
	
	float thickness;
	if(use_thickness_curve) {
		thickness = texture(thickness_curve, vec2(clamp(h / len, 0.0, 0.99), 0.0)).r * len;
	} else {
		thickness = h;
	}
	
	// calculate curls - circle segments and angle offsets
	bool curl = true;
#ifdef FUR_CURLS
	float a = mod(atan2_approximation2(center_offset.y, center_offset.x) + h * curls_twist + noise * 1024.0, 2.0 * PI);
	curl = a > 0.0 && a < curls_fill;
#endif
	
	if(curl && (len - thickness >= relDist && h < len || (render_skin && h == 0.0))) {
		if(!FRONT_FACING) NORMAL = -NORMAL;
		vec3 col = color;
		
		// sample height gradient
		float grad_h = h;
		if(scale_height_gradient) {
			grad_h /= len;
		}
		
		vec3 height_col;
		if(use_height_gradient) {
			height_col = texture(height_gradient, vec2(grad_h * 0.999, 0.0)).rgb;
		} else {
			height_col = vec3(height_shade);
		}
		col *= height_col;
		
		if(use_albedo_texture) {
			col *= texture(albedo_texture, UV).rgb;
		}
		ALBEDO = col;
		if(use_emission) {
			vec3 emission = emission_color;
			if(use_emission_texture) {
				emission += texture(emission_texture, UV).rgb;
			}
			EMISSION = emission * emission_energy_multiplier;
		}
	} else {
		discard;
	}
}

void light() {
	// LAMBERT
	//DIFFUSE_LIGHT += clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION * LIGHT_COLOR;
	
	// HALF-LAMBERT
	float d = dot(NORMAL, LIGHT) / 2.0 + 0.5;
	DIFFUSE_LIGHT += d * d * ATTENUATION * LIGHT_COLOR;
}
