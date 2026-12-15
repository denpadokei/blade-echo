shader_type canvas_item;
// Hit-flash shader (V2 contract §2, §6.2).
// Mixes the sprite's texture colour toward flash_color by `flash` while preserving alpha.
uniform float flash : hint_range(0.0, 1.0) = 0.0;
uniform vec4 flash_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

void fragment() {
	vec4 c = texture(TEXTURE, UV) * COLOR;
	COLOR = vec4(mix(c.rgb, flash_color.rgb, flash), c.a);
}
