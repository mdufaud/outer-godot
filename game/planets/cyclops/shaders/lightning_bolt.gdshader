shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

uniform vec3 color: source_color = vec3(0.72, 0.95, 0.90);
uniform float brightness = 0.0;

void fragment() {
	if (brightness <= 0.01) {
		discard;
	}
	ALBEDO = mix(color, vec3(1.0), 0.4) * brightness * 9.0;
}
