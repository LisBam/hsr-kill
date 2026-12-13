shader_type canvas_item;
render_mode unshaded;

// 底片延伸到热区之外十像素，悬停、锁定及按压都不改变布局。
uniform vec2 extent;
uniform float margin = 10.0;
// 普通、确认、取消三种材质，各自保留可用和禁用态。
uniform int role = 0;
uniform bool disabled = false;
// 交互通道由节点的短 Tween 控制，选中态常驻无脚本轮询。
uniform float hover = 0.0;
uniform float pressed = 0.0;
uniform float selected = 0.0;
uniform float sweep = 1.5;

float stroke(float v, float w) {
	return 1.0 - smoothstep(w - 0.6, w + 0.6, abs(v));
}

void fragment() {
	vec2 half_size = extent * 0.5 - margin;
	vec2 p = (UV - 0.5) * extent;
	vec2 inset = half_size - abs(p);
	float cut = min(8.0, half_size.x * 0.28);
	float d = min(min(inset.x, inset.y), (inset.x + inset.y - cut) * 0.707107);
	vec3 cyan = vec3(0.0, 0.941, 1.0);
	vec3 edge = vec3(0.31, 0.63, 0.78);
	vec3 base = mix(vec3(0.108, 0.236, 0.36), vec3(0.069, 0.1, 0.233), UV.y);
	float intensity = max(max(selected, hover), pressed);
	if (role == 2) {
		edge = mix(vec3(0.57, 0.56, 0.97), vec3(1.0, 0.18, 0.58), abs(UV.x - UV.y));
		base += vec3(0.097, 0.0, 0.111);
	} else if (role == 1 && !disabled) {
		edge = vec3(1.0, 0.849, 0.5);
		base = mix(vec3(0.16, 0.53, 0.61), vec3(0.09, 0.22, 0.38), UV.y);
	}
	edge = mix(edge, cyan, intensity);
	edge = mix(edge, vec3(0.93, 1.0, 1.0), pressed * 0.86);
	base += vec3(0.04, 0.32, 0.35) * selected * (1.12 - UV.y);
	base = mix(base, cyan, 0.1 * hover);
	base += edge * exp(-abs(d) * 0.20) * (0.09 + intensity * 0.15);
	float t = UV.x + (UV.y - 0.5) * 0.17;
	float sheen = abs(t - sweep);
	if (role == 1 && !disabled) {
		sheen = min(sheen, abs(t - mod(TIME, 2.45) * 1.9 + 0.25));
	}
	base += vec3(0.45, 0.89, 1.0) * 0.21 * (1.0 - smoothstep(0.0, 0.15, sheen));
	// 两组对角断线及内侧细轨。紧凑点数牌只保留对角断线。
	float diag = step(p.x * p.y, 0.0);
	float tab = diag * (1.0 - smoothstep(cut, cut + 3.0, min(inset.x, inset.y) + max(inset.x, inset.y) * 0.46));
	base = mix(base, edge, stroke(d - 3.8, 0.53) * (0.17 + tab * 0.6));
	base = mix(base, edge, stroke(d - 0.8, 0.78 + tab * 0.72 + selected * 0.23));
	float halo = max(intensity, role == 1 && !disabled ? 0.82 : 0.0);
	vec4 ink = mix(vec4(cyan, 0.35 * halo * (1.0 - smoothstep(0.0, margin, abs(d)))), vec4(base, 1.0), smoothstep(-0.55, 0.6, d));
	// 四角独立于倒角轮廓，锁定时内收两像素。
	vec2 corner = inset + 4.0 - 2.0 * selected;
	float bracket = stroke(min(corner.x, corner.y), 0.92) * (1.0 - smoothstep(7.0, 8.0, max(corner.x, corner.y)));
	ink = mix(ink, vec4(0.47, 1.0, 1.0, 1.0), bracket * selected);
	if (disabled) { ink.rgb = mix(ink.rgb, vec3(0.11,0.15,0.23), 0.53); }
	COLOR *= ink;
}
