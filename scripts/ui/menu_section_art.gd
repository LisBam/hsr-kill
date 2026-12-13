extends RefCounted
## 联机资料与图鉴共用的标题栏、内容框及编辑框。显隐和分类完全由所在页面管理。
const ART := preload("res://scripts/ui/menu_art.gd")
## 分类英文与数据库分类键对应，切换分类时更新。
const CAPTIONS := {"characters":"CHARACTER CARDS", "game_cards":"GAME CARDS", "opportunities":"OPPORTUNITY CARDS"}
## 七列武将牌的居中留白，由图鉴原生滚动条单独保留右侧净空。
## 完整末行的下边距。停在底端时卡片和前景内框之间保留可见空隙。
const END_INSET := 16.0
## 牌面悬停会升至100层，列表渐隐和边框依次排在它之上。
const EDGE_LAYER := 110

## 应用深色玻璃底板并在标题下保留英文；不复制屏幕，也不对背景执行实时模糊。
static func section(frame: PanelContainer, side: PanelContainer, detail: PanelContainer, title: Label, online: bool) -> void:
	frame.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	# 标题栏边距按两页实际高度分配，内容由各自的容器排版。
	var bar := ART.flat(Color("24242ab5"), Color("b6aa93a1"), 10)
	bar.content_margin_left = 11
	bar.content_margin_right = 11
	bar.content_margin_top = 6 if online else 8
	bar.content_margin_bottom = bar.content_margin_top
	side.add_theme_stylebox_override("panel", bar)
	ART.framed(detail, ART.GLASS, 0, EDGE_LAYER + 1)
	title.add_theme_color_override("font_color", ART.LIGHT)
	title.size_flags_vertical = Control.SIZE_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	# 首行与右侧按钮文字基线对齐。
	var top := StyleBoxEmpty.new()
	top.content_margin_top = 5
	title.add_theme_stylebox_override("normal", top)
	ART.bold(title)
	if not title.has_node("English"):
		ART.ornament(title, ART.RULE, Rect2(97, 14, 118 if online else 85, 14))
		ART.caption(title, "MULTIPLAYER SETTINGS" if online else "CARD DATABASE", Rect2(0, 32, 215, 18), 12, ART.GOLD).name = "English"
		if not online:
			ART.caption(title, "", Rect2(0, 49, 185, 16), 11, Color("c2b59c")).name = "Category"

## 分类按钮通过原生选中态决定底图，保持所有文字和指示线均不拦截点击。
static func tab(button: Button, profile: bool = false) -> void:
	# 武将、游戏牌和机缘牌使用相同的选中纹理，资料页用浅金色底图。
	var art := preload("res://assets/ui/menu/profile.svg") if profile else preload("res://assets/ui/menu/category.svg")
	if button.button_pressed:
		ART.skin(button, art, ART.LIGHT)
	else:
		for state: String in ART.STATES:
			button.add_theme_stylebox_override(state, ART.flat(Color("403931da") if state == "hover" else Color("242323cc"), Color("94846a")))
	# 分类名称及说明沿用场景文案，跟随底材切换颜色。
	var labels := button.get_child(0) as VBoxContainer
	labels.alignment = BoxContainer.ALIGNMENT_CENTER
	labels.get_child(0).add_theme_color_override("font_color", Color("372714") if profile else ART.LIGHT)
	labels.get_child(1).add_theme_color_override("font_color", Color("60492c") if profile else Color("e3d5ba"))
	labels.get_child(0).add_theme_font_override("font", Typography.SEMIBOLD)
	button.get_child(1).self_modulate.a = 0.0

## 搜索框使用暗底放大镜，昵称使用浅底编辑图标。文字区域避开图标与清除键。
static func field(edit: LineEdit, search: bool) -> void:
	for state: String in ["normal", "focus"]:
		# 焦点边框保持输入区尺寸稳定。
		var box := ART.flat(Color("191b1ec4") if search else Color("f6efe1"), Color("94866d") if search else Color("bc9d6d"))
		box.content_margin_left = 39 if search else 13
		box.content_margin_right = 12
		if state == "focus":
			box.border_color = Color("eac887")
			box.shadow_size = 6
			box.shadow_color = Color("dfbb7544")
		edit.add_theme_stylebox_override(state, box)
	edit.add_theme_color_override("font_color", ART.LIGHT if search else ART.INK)
	edit.add_theme_color_override("font_placeholder_color", Color("d1be9a"))
	edit.add_theme_color_override("caret_color", ART.GOLD if search else ART.INK)
	if search and not edit.has_node("Glass"):
		ART.ornament(edit, preload("res://assets/ui/menu/search.svg"), Rect2(12, 11, 18, 18)).name = "Glass"
	elif not search:
		edit.right_icon = preload("res://assets/ui/menu/edit.svg")

## 只对图鉴插画反向补偿卡框的纵向比例。保持覆盖式裁切，避免拉伸人物和影响牌面点击区。
## 图鉴以完整展示为先，保留原牌框和命中区域，空余空间由两边均分。
static func fit_portrait(view: Node) -> void:
	# 插画使用项目已有 TextureRect，取实际可见范围作为裁切边界。
	var artwork := view.get_node("Artwork") as TextureRect
	artwork.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
