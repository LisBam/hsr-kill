extends RefCounted
## 局外装饰工厂。SVG 在导入时栅格化；文字始终交给原生控件排版，装饰不接收输入。

## 纸面、标题及金线各自的文字色，固定于对应底材，避免切换战斗主题后失去反差。
const INK := Color("2b2927")
## 深色面板上的主标题使用暖白，避免与纯白图标混淆。
const LIGHT := Color("f2efe9")
## 次级信息与细线使用低饱和金色。
const GOLD := Color("e5c787")
## 列表底色与渐隐末端共用透明度，保留车厢背景的明暗变化。
const GLASS := Color("28292e9e")
## 金线贴图的切片宽度，保留四角星纹的原始比例。
const CORNER := 27
## 次级弹窗的固定边距，横向保留星纹，纵向保留炭黑标题栏与纸面切角。
const DIALOG_EDGE := Vector4(132, 80, 132, 32)
## 纸面弹窗共用的暖金主按钮和次按钮，原生交互信号不变。
const PRIMARY := preload("res://assets/ui/menu/primary.svg")
## 奶白双线按钮，用于取消、返回、设置与离开。
const SECONDARY := preload("res://assets/ui/menu/pill.svg")
## 暖金底材上的深色正文。
const BRONZE := Color("543312")
## 共用页脚底板，适配模式摘要及联机操作。
const PAPER := preload("res://assets/ui/menu/paper.svg")
## 标题分隔花线，尺寸由各页可用宽度决定。
const RULE := preload("res://assets/ui/menu/rule.svg")
## 次按钮使用整张双线底图，零切片使圆头随按钮高度一并缩放。
const PILL_RADIUS := 0
## 按钮贴图的各交互状态，禁用态降低亮度。
const STATES := {"normal":1.0, "hover":1.08, "pressed":0.92, "hover_pressed":1.03, "disabled":0.68}
## 标题共用字重，首次使用后缓存，沿用项目的中英文字形回退。
static var _bold: FontVariation

## 在原始字体基础上加粗；不更改字号与换行策略。
static func bold(control: Control) -> void:
	if _bold == null:
		_bold = Typography.BOLD


	control.add_theme_font_override("font", _bold)

## 返回无默认内边距的静态纹理样式；radius 大于零时只拉伸中间区。
static func texture(art: Texture2D, radius: int = 0) -> StyleBoxTexture:
	# 每个宿主独享边距与调制值，底层纹理由资源缓存共享。
	var box := StyleBoxTexture.new()
	box.texture = art
	box.set_texture_margin_all(radius)
	box.set_content_margin_all(0)
	return box

## 返回纯色薄边样式；圆角和边缘宽度以逻辑像素计。
static func flat(fill: Color, edge: Color, radius: int = 8) -> StyleBoxFlat:
	# 仅在装配或换肤时分配，无逐帧绘制回调。
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = edge
	box.set_border_width_all(1)
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(0)
	return box


## 分开绘制底色和金线。面板自身保留原生布局，前景不参与鼠标拾取或键盘导航。
static func framed(host: Control, fill: Color = GLASS, inset: int = 0, layer: int = 1) -> void:
	# 面板内边距仅影响内容，边框按相同距离向外补偿。
	var backing := flat(fill, Color.TRANSPARENT, 10)
	backing.set_border_width_all(0)
	backing.set_content_margin_all(inset)
	host.add_theme_stylebox_override("panel", backing)
	if host.has_node("GoldOutline"):
		return
	# 单独的九切片线框，防止滚动中的插画遮住底边。
	var outline := Panel.new()
	outline.name = "GoldOutline"
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outline.z_index = layer
	# 透明底图仅绘制金线与角标，不二次加深半透明底板。
	var lines := texture(preload("res://assets/ui/menu/frame.svg"), CORNER)
	lines.set_expand_margin_all(inset)
	outline.add_theme_stylebox_override("panel", lines)
	host.add_child(outline)
	if not host is Container:
		outline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## 次级窗口共用九切片。带 MarginContainer 的场景已为标题留出20像素，动态创建的弹窗自行补足。
static func dialog(host: PanelContainer, title: Label, inset: int = 8) -> void:
	# 角标与标题栏不随弹窗拉伸，仅延展中段纸面。
	var paper := texture(preload("res://assets/ui/menu/dialog.svg"))
	paper.texture_margin_left = DIALOG_EDGE.x
	paper.texture_margin_top = DIALOG_EDGE.y
	paper.texture_margin_right = DIALOG_EDGE.z
	paper.texture_margin_bottom = DIALOG_EDGE.w
	paper.set_content_margin_all(inset)
	paper.content_margin_top = 0 if host.get_child(0) is MarginContainer else 19
	host.add_theme_stylebox_override("panel", paper)
	bold(title)
	title.add_theme_color_override("font_color", Color("f4d99f"))
	title.add_theme_font_size_override("font_size", 23)
	# 标题下方预留纸面接缝，保持短标题和长标题的正文起点一致。
	var gap := StyleBoxEmpty.new()
	gap.content_margin_bottom = 20
	title.add_theme_stylebox_override("normal", gap)
	for check: CheckBox in host.find_children("*", "CheckBox", true, false):
		paper_check(check)
	for scroll: ScrollContainer in host.find_children("*", "ScrollContainer", true, false):
		scrollbar(scroll.get_v_scroll_bar(), true)


## 复选框沿用原有按钮状态与键盘操作，禁用态仍由原生控件单独标识。
static func paper_check(check: CheckBox) -> void:
	check.add_theme_icon_override("checked", preload("res://assets/ui/menu/checked.svg"))
	check.add_theme_icon_override("unchecked", preload("res://assets/ui/menu/unchecked.svg"))
	check.add_theme_icon_override("unchecked_disabled", preload("res://assets/ui/menu/unchecked.svg"))
	check.add_theme_color_override("font_pressed_color", BRONZE)


## 编辑区保持纸面底色，焦点只改变金边，避免输入文字被选中态的亮底淹没。
static func input_field(edit: LineEdit) -> void:
	for state: String in ["normal", "read_only"]:
		# 相同内边距防止输入框获得焦点后文字跳动。
		var box := flat(Color("fffaf0"), Color("c4ac86"), 6)
		box.content_margin_left = 12
		box.content_margin_right = 10
		edit.add_theme_stylebox_override(state, box)
	edit.add_theme_color_override("font_color", INK)
	edit.add_theme_color_override("font_placeholder_color", Color("89775d"))
	edit.add_theme_color_override("caret_color", BRONZE)
	edit.add_theme_color_override("selection_color", Color("cea25877"))

## 追加不可交互的文字装饰，rect 相对宿主左上角，返回标签供动态更新。
static func caption(host: Control, value: String, rect: Rect2, pixels: int, color: Color) -> Label:
	# 使用独立标签避免将双语标题拼进按钮的逻辑文本。
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.text = value
	if value.is_empty() or (value == value.to_upper() and value != value.to_lower()):
		label.add_theme_font_override("font", Typography.CAPTION)
		color = Typography.MUTED if color != Color("87602e") else Typography.GUIDE
	label.add_theme_color_override("font_color", color)
	label.add_theme_font_size_override("font_size", pixels)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	host.add_child(label)
	label.position = rect.position
	label.size = rect.size
	return label

## 生成不参与布局的纹理子节点，rect 使用宿主局部坐标。
static func ornament(host: Control, art: Texture2D, rect: Rect2) -> TextureRect:
	# 忽略原图尺寸，让高分辨率纹理不撑大控件。
	var image := TextureRect.new()
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.texture = art
	host.add_child(image)
	image.position = rect.position
	image.size = rect.size
	return image

## 同步原生文字和单色图标，确保鼠标、触摸和键盘状态下都有足够对比。
static func tint(button: Button, color: Color) -> void:
	button.add_theme_color_override("icon_normal_color", color)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if button.text.is_empty() else HORIZONTAL_ALIGNMENT_LEFT
	for suffix: String in ["", "_hover", "_pressed", "_hover_pressed", "_focus"]:
		button.add_theme_color_override("font" + suffix + "_color", color)
		button.add_theme_color_override("icon" + suffix + "_color", color)
	button.add_theme_color_override("font_disabled_color", Color(color, 0.65))

## 替换按钮状态底图；底边留白用于双语副标题，零表示单行居中。
static func skin(button: Button, art: Texture2D, color: Color, bottom: int = 0, radius: int = 0) -> void:
	for state: String in STATES:
		# 按状态调整亮度，原生按钮继续处理切换、焦点和点击。
		var box := texture(art, radius)
		box.modulate_color = Color.WHITE * float(STATES[state])
		box.content_margin_bottom = bottom
		button.add_theme_stylebox_override(state, box)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	tint(button, color)
	button.add_theme_font_override("font", Typography.BOLD if art == PRIMARY else (Typography.SEMIBOLD if button.toggle_mode else Typography.MEDIUM))

## 金色主操作与白色次操作共用同一套样式，副标题仅装配一次。
static func actions(primary: Button, secondary: Button, subtitle: String) -> void:
	skin(primary, preload("res://assets/ui/menu/primary.svg"), Color("513311"), 13)
	skin(secondary, preload("res://assets/ui/menu/pill.svg"), INK, 0, PILL_RADIUS)
	if not primary.has_node("ActionSubtitle"):
		# 固定在主标题下方，继续存档时可单独更新英文。
		var label := caption(primary, subtitle, Rect2(0, 33, 228, 16), 11, Color("87602e"))
		label.name = "ActionSubtitle"
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_font_override("font", Typography.CAPTION)

## 保留原生滚动条的拖动热区，按底材亮度统一细轨和滑块。
static func scrollbar(bar: VScrollBar, paper: bool) -> void:
	bar.custom_minimum_size.x = 5 if paper else 10
	for state: String in ["scroll", "scroll_focus", "grabber", "grabber_highlight", "grabber_pressed"]:
		# 半透明轨道衬托金色滑块，首尾边距为零使最后一行能够完全滚入。
		var color := Color("c1a474") if paper else Color("d3bf99")
		if state.begins_with("scroll"):
			color = Color("35291320") if paper else Color("fff0c62b")
		elif state != "grabber":
			color = color.lightened(0.18)
		bar.add_theme_stylebox_override(state, flat(color, color, 5))
