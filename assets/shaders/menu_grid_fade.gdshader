shader_type canvas_item;
render_mode unshaded;

// 只在列表下沿采样一次已有车厢贴图，避免抓取屏幕或合成整页离屏缓冲。
uniform sampler2D carriage : source_color, filter_linear, repeat_disable;
// 背景中心和等比铺满后的实际尺寸，单位为画布逻辑像素。
uniform vec4 cover_rect;
// 车厢色调与内容底板颜色，直接取自同一页的表现参数。
uniform vec4 carriage_tint : source_color;
uniform vec4 panel_fill : source_color;
// 在顶点阶段定位背景，分辨率变化和页面滑入时保持纹理对齐。
varying vec2 carriage_uv;

void vertex() {
	carriage_uv = ((MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy - cover_rect.xy) / cover_rect.zw + 0.5;
}

void fragment() {
	vec3 base = texture(carriage, carriage_uv).rgb * carriage_tint.rgb;
	COLOR = vec4(mix(base, panel_fill.rgb, panel_fill.a), COLOR.a * smoothstep(0.0, 0.92, UV.y));
}
