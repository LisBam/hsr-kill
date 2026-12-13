shader_type canvas_item;

// 以纹理层级为单位，负值保留细线，过低会重新引入锯齿。可在材质中实时调整。
uniform float detail_bias : hint_range(-1.0, 0.0, 0.05) = -0.4;
// 单独传递节点调制色，避免片元阶段重复乘入原纹理，保留离场透明度和禁用暗化。
varying vec4 artwork_tint;

void vertex() {
	artwork_tint = COLOR;
}

void fragment() {
	COLOR = texture(TEXTURE, UV, detail_bias) * artwork_tint;
}
