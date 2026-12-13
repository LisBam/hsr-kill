shader_type canvas_item;
render_mode unshaded;

// 以逻辑像素计算到切角的距离。外侧画布给辉光留白，不参与容器的最小尺寸。
uniform vec2 extent;
uniform float margin = 22.0;
// 仅控制画面，不改变下方控件的命中区域。
uniform float unfold : hint_range(0.05, 1.0) = 1.0;
uniform float laser : hint_range(0.0, 1.0) = 0.0;
// 扫描波峰的纵向位置，负数时停留在画布外。
uniform float scan = -100.0;
// 呼吸与巡航共用本次显示的时钟。
uniform float elapsed;

float stroke(float d, float width) {
	return 1.0 - smoothstep(width - 0.65, width + 0.65, abs(d));
}

void fragment() {
	vec2 p = (UV - 0.5) * extent;
	vec2 h = extent * 0.5 - margin;
	h.y *= unfold;
	vec2 q = abs(p) - h;
	float cut = min(16.0, h.y * 0.75);
	float d = max(max(q.x, q.y), (q.x + q.y + cut) * 0.707107);
	vec3 cyan = vec3(0.0, 0.941, 1.0);
	vec3 violet = vec3(0.722, 0.302, 1.0);
	float diagonal = UV.x + UV.y * 0.48;
	vec3 edge = mix(cyan, violet, smoothstep(0.3, 0.95, abs(UV.x - UV.y) * 1.2));
	// 细磨砂颗粒、暗蓝底和对角光晕在同一遍内合成。
	float grain = fract(52.982 * fract(dot(floor(p), vec2(0.06711, 0.00584)))) - 0.5;
	vec4 ink = mix(vec4(0.02745, 0.04706, 0.09412, 0.91), vec4(0.04314, 0.07451, 0.149, 0.88), UV.y);
	ink.rgb += vec3(0.034, 0.042, 0.11) + grain * 0.015;
	ink.rgb += cyan * 0.068 * exp(-6.0 * abs(diagonal - 0.28));
	ink.rgb += violet * 0.105 * exp(-5.0 * abs(diagonal - 0.55));
	ink.rgb += vec3(0.14, 0.45, 0.72) * 0.04 * step(2.0, mod(p.y, 3.0));
	float band = abs(p.y + h.y - scan);
	ink.rgb += cyan * 0.12 * (1.0 - smoothstep(0.0, 44.0, band));
	ink.rgb += edge * 0.15 * exp(-abs(d + 6.0) / 9.0);
	ink.rgb = mix(ink.rgb, mix(edge, vec3(0.69,0.92,1.0), 0.45), 0.72 * stroke(d + 6.0, 0.8));
	// 直边及斜边按各自弧长拼接，巡航光点过四个角时也保持等速。
	vec2 side = h - cut;
	float quarter = side.x + side.y + cut * 1.414214;
	float s = min(abs(p.x), side.x) + clamp((q.x - q.y + cut) * 0.707107, 0.0, cut * 1.414214) + max(side.y - abs(p.y), 0.0);
	if (p.y > 0.0) { s = 2.0 * quarter - s; }
	if (p.x < 0.0) { s = 4.0 * quarter - s; }
	float gap = mod(elapsed * 270.0 - s + 9.0, quarter * 4.0) - 9.0;
	float pulse = exp(-abs(gap) / (gap > 0.0 ? 38.0 : 2.0));
	float glow = 0.4 + 0.15 * sin(elapsed * 6.283185 / 2.8);
	vec4 aura = vec4(edge, glow * exp(-abs(d) / 6.0));
	ink = mix(aura, ink, 1.0 - smoothstep(-1.0, 0.2, d));
	ink = mix(ink, vec4(mix(edge, vec3(0.6,0.88,1.0),0.25), 0.74), stroke(d, 0.95));
	ink += vec4(0.6, 0.95, 1.0, 0.8) * pulse * exp(-abs(d) / 2.5);
	float beam = laser * (1.0 - smoothstep(-2.0, 1.0, q.x));
	COLOR *= mix(ink, vec4(cyan, 1.0), beam * max(stroke(p.y, 1.0), 0.5 * exp(-abs(p.y) / 6.0)));
}
