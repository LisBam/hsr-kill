shader_type canvas_item;
render_mode unshaded;

// 只在开关的短暂故障帧取样当前弹窗，避免常驻屏幕拷贝及文字重采样。
uniform sampler2D frame : hint_screen_texture, repeat_disable, filter_nearest;
// 偏移按逻辑像素换算，横向切片只开启一至两帧。
uniform vec2 extent;
uniform float shift;
uniform bool slice;

void fragment() {
	vec2 step_uv = vec2(dFdx(SCREEN_UV.x) / max(dFdx(UV.x), 0.000001) / extent.x, 0.0);
	float shake = slice && (abs(UV.y - 0.32) < 0.023 || abs(UV.y - 0.78) < 0.012) ? -1.7 : 0.0;
	vec2 st = SCREEN_UV + step_uv * shake * shift;
	vec3 left = texture(frame, st - step_uv * shift).rgb;
	vec3 right = texture(frame, st + step_uv * shift).rgb;
	vec3 glitch = vec3(right.r, left.g, max(left.b, right.b));
	COLOR = vec4(glitch, 0.79 * min(abs(shift), 1.0));
}
