shader_type spatial;

uniform vec3 deep_color: source_color = vec3(0.10, 0.30, 0.42);
uniform vec3 pale_color: source_color = vec3(0.62, 0.82, 0.90);
uniform vec3 frost_color: source_color = vec3(0.74, 0.82, 0.90);

varying vec3 inside;
varying float along;
varying flat float seed;

#include "res://game/shared/shaders/noise.gdshaderinc"

void vertex() {
	seed = hash1(float(INSTANCE_ID) + 5.0);
	along = UV.y;
	inside = (MODEL_MATRIX * vec4(VERTEX, 0.0)).xyz;
}

void fragment() {
	vec3 ray = mat3(INV_VIEW_MATRIX) * VIEW;
	float veil = fbm(inside * 0.9 - ray * 0.5 + seed * 40.0, 4, 2.2);
	float feather = fbm(inside * vec3(3.0, 1.2, 3.0) - ray * 0.9 + seed * 9.0, 3, 2.2);
	float clear = smoothstep(0.30, 0.72, veil);
	vec3 ice = mix(deep_color, pale_color, clamp(clear * 0.8 + along * 0.35, 0.0, 1.0));
	ice += vec3(0.10, 0.13, 0.14) * smoothstep(0.55, 0.75, feather);
	// Buried in frost at the foot, glowing where the tip is thin enough to let light through.
	float frost = 1.0 - smoothstep(0.02, 0.24, along + (feather - 0.5) * 0.25);
	float grazing = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = mix(ice, frost_color, frost);
	EMISSION = (ice * vec3(0.06, 0.14, 0.17) * (0.4 + along) + vec3(0.06, 0.12, 0.20) * grazing) * (1.0 - frost);
	ROUGHNESS = mix(0.14 + 0.2 * clear, 0.9, frost);
	SPECULAR = mix(0.6, 0.1, frost);
	BACKLIGHT = ice * 0.5 * along;
}
