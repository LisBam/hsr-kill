extends ColorRect

## 卡牌列表的底边装饰。渐隐只覆盖可滚动牌面，不接管滚动、选牌或异步加载。
const SECTION := preload("res://scripts/ui/menu_section_art.gd")
## 窄条复用菜单背景纹理，随实际滚动窗口定位。
const EDGE_SHADER := preload("res://assets/shaders/menu_grid_fade.gdshader")
## 参考画布的下沿渐隐高度，逻辑像素。加大会让第二排更早融入背景。
const EDGE_HEIGHT := 38.0
## 绑定的列表，仅读取裁切矩形和滚动范围。
var _scroll: ScrollContainer
## 共用的背景图，按 KEEP_ASPECT_COVERED 的中心裁切方式换算采样区域。
var _background: TextureRect


## 父控件与列表共用同一内容坐标系。布局调整时重新定位，滚动时只更新透明度。
func bind(scroll: ScrollContainer, background: TextureRect) -> void:
	name = "GridBottomFade"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = SECTION.EDGE_LAYER
	_scroll = scroll
	_background = background
	# 两个列表分别持有裁切参数，共享背景纹理和着色器程序。
	var edge := ShaderMaterial.new()
	edge.shader = EDGE_SHADER
	edge.set_shader_parameter("carriage", background.texture)
	edge.set_shader_parameter("carriage_tint", background.self_modulate)
	edge.set_shader_parameter("panel_fill", SECTION.ART.GLASS)
	material = edge
	_scroll.item_rect_changed.connect(_layout_edge)
	_background.item_rect_changed.connect(_layout_edge)
	_scroll.visibility_changed.connect(_layout_edge)
	_scroll.get_v_scroll_bar().changed.connect(_layout_edge)
	_scroll.get_v_scroll_bar().value_changed.connect(_refresh_opacity)
	_layout_edge()


## 将渐隐锚定在滚动窗口末端，避开右侧拖块并兼容非16:9窗口。
func _layout_edge() -> void:
	if not _scroll.is_visible_in_tree() or minf(_background.size.x, _background.size.y) <= 0.0:
		hide()
		return
	# 视口与背景的比例决定铺满后超出窗口的裁边量。
	var ratios := _background.size / _background.texture.get_size()
	# 整张贴图的实际画布尺寸，包含被窗口裁掉的部分。
	var extent := _background.texture.get_size() * maxf(ratios.x, ratios.y)
	# 直接传递中心点和尺寸，避免在每个片元中重复计算裁切比例。
	var center := _background.get_global_rect().get_center()
	(material as ShaderMaterial).set_shader_parameter("cover_rect", Vector4(center.x, center.y, extent.x, extent.y))
	# 取滚动窗口的真实右边界，拖条保持原始亮度。
	var bar := _scroll.get_v_scroll_bar()
	size = Vector2(maxf(0.0, _scroll.size.x - bar.size.x), minf(EDGE_HEIGHT, _scroll.size.y))
	global_position = _scroll.global_position + Vector2(0, _scroll.size.y - size.y)
	_refresh_opacity(bar.value)


## 接近末行时按剩余距离收起渐隐，空结果和无需滚动的列表不绘制。
func _refresh_opacity(value: float) -> void:
	# 剩余滚动量在最后一段渐隐高度内归一到0至1。
	var bar := _scroll.get_v_scroll_bar()
	self_modulate.a = clampf((bar.max_value - bar.page - value) / EDGE_HEIGHT, 0.0, 1.0)
	visible = _scroll.is_visible_in_tree() and self_modulate.a > 0.0
