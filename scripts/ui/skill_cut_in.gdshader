shader_type canvas_item;
render_mode unshaded;

// 屏幕副本只用于柔化牌桌。立绘颜色来自本地透明全幅画，遮罩与主体共用同一坐标。
uniform sampler2D table : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D portrait : source_color, filter_linear_mipmap, repeat_disable;
// 归一化进度 0~1，默认首帧剪影。时间由暂停期间仍工作的组件推进。
uniform float phase : hint_range(0.0, 1.0) = 0.0;
// 立绘宽高占屏幕比例，由组件按原图纵横比写入。
uniform vec2 extent = vec2(1.0);

void fragment() {
	float t = phase;
	vec2 p = UV - 0.5;
	vec3 base = textureLod(table, SCREEN_UV, 2.1).rgb;
	float vignette = smoothstep(0.26, 0.69, length(p));
	vec3 bg = mix(base * 0.29, vec3(0.013, 0.027, 0.065), 0.4 + vignette * 0.4);
	// 先由稍大的近景落定，再轻微推近，末段缩回并让技能名多停留数帧。
	float retreat = smoothstep(0.68, 0.82, t);
	vec2 uv = p / extent + 0.5;
	// 原画不一定包含 mipmap，按屏幕像素覆盖范围采样，降低细线移动时的闪烁。
	vec2 sample_step = fwidth(uv) * 0.25;
	vec4 art = (texture(portrait, uv + sample_step) + texture(portrait, uv - sample_step)
		+ texture(portrait, uv + vec2(sample_step.x, -sample_step.y))
		+ texture(portrait, uv + vec2(-sample_step.x, sample_step.y))) * 0.25;
	// 画幅之外只显示牌桌，不延展原图边缘像素。
	art.a *= step(max(abs(uv.x - 0.5), abs(uv.y - 0.5)), 0.5);
	float reveal = smoothstep(0.025, 0.17, t + 0.06 * (uv.x - 0.5));
	vec3 ink = mix(vec3(0.019, 0.055, 0.115), art.rgb, reveal);
	vec3 scene = mix(bg, ink, art.a * (1.0 - retreat));
	COLOR = vec4(scene, 1.0 - smoothstep(0.80, 0.97, t));
}
