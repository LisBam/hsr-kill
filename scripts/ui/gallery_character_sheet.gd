extends AudioStreamPlayer

## 图鉴试听独占一个音轨，切换技能时截断前一句，不打断战斗音效。
const ART := preload("res://scripts/ui/menu_art.gd")
## 标题两侧共用的四芒星。
const STAR := preload("res://assets/ui/menu/spark.svg")
## 设计稿在项目逻辑坐标中的尺寸。
const SHEET_SIZE := Vector2(760, 480)
## 资料卡与武将牌同宽，底部对齐技能区。
const FACTS_RECT := Rect2(0, 254, 182, 102)
## 正文两侧缩进与金色竖条、分隔线的端点对齐。
const PADDING := Vector4(21, 8, 16, 11)
## 音频目录只在详情存续期间缓存已解码的资源。
var catalog := AudioCatalog.new()
## 每个技能独立记录下一句，切换武将或关闭时重置。
var cursors: Dictionary = {}


func _ready() -> void:
	bus = AudioVoicePlayer.SFX_BUS_NAME


## 复用原有弹窗的焦点、遮罩和关闭事件。角色页独有装饰挂在标题下，退出时释放。
func decorate(panel: PanelContainer, title: Label, close: Button) -> void:
	panel.custom_minimum_size = SHEET_SIZE
	panel.add_theme_stylebox_override("panel", ART.texture(preload("res://assets/ui/menu/character_sheet.svg")))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	title.add_theme_font_size_override("font_size", 24)
	# 左侧为星标留出空位，底部为英文副标留白。
	var space := StyleBoxEmpty.new()
	space.content_margin_left = 26
	title.add_theme_stylebox_override("normal", space)
	# 使用字体实际宽度定位右星标，兼容不同长度的武将名。
	var width := Typography.BOLD.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
	ART.ornament(title, STAR, Rect2(1, 8, 18, 18))
	ART.ornament(title, STAR, Rect2(32 + width, 8, 18, 18))
	ART.caption(title, "CHARACTER DETAILS", Rect2(2, 31, 242, 17), 11, Typography.MUTED)
	close.text = ""
	close.custom_minimum_size = Vector2(48, 48)
	close.tooltip_text = "关闭"
	for state: String in ART.STATES:
		close.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	close.icon = preload("res://assets/ui/menu/character_close.svg")
	close.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for suffix: String in ["", "_focus", "_hover", "_pressed", "_hover_pressed"]:
		close.add_theme_color_override("icon" + suffix + "_color", Color.WHITE)
	close.add_theme_color_override("icon_hover_color", Color(1.35, 1.25, 1.15))


## 牌面下方的三项资料来自静态定义，避免将局内临时体力变化写进图鉴。
func facts(area: Control, values: Array) -> void:
	# 纸面边框与分隔线共用单张贴图。
	var paper := ART.ornament(area, preload("res://assets/ui/menu/character_facts.svg"), FACTS_RECT)
	for index: int in range(3):
		# 行中心与底图上的星标对齐。
		var y := 11 + index * 29
		ART.caption(paper, ["势力", "性别", "体力上限"][index], Rect2(31, y, 78, 23), 14, Typography.GUIDE)
		# 右对齐的属性值不随标签长度移动。
		var value := ART.caption(paper, str(values[index]), Rect2(84, y, 82, 23), 14, Typography.INK)
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.add_theme_font_override("font", Typography.SEMIBOLD)


## 技能卡只拉伸中间的纸面，保留上方标题线、侧边金条与下方切角。
func attach_entry(list: VBoxContainer, entry: VBoxContainer, label: Label, character: String, skill: String, data: Dictionary) -> void:
	# 行高交给正文自然换行和外层滚动容器决定。
	var frame := PanelContainer.new()
	# 九切片的上边界位于标题装饰下方。
	var paper := ART.texture(preload("res://assets/ui/menu/skill_entry.svg"), 14)
	paper.texture_margin_top = 45
	paper.content_margin_left = PADDING.x
	paper.content_margin_top = PADDING.y
	paper.content_margin_right = PADDING.z
	paper.content_margin_bottom = PADDING.w
	frame.add_theme_stylebox_override("panel", paper)
	list.add_child(frame)
	frame.add_child(entry)
	# 名称与试听共用一行，按钮始终贴右。
	var row := HBoxContainer.new()
	entry.add_child(row)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_override("font", Typography.SEMIBOLD)
	row.add_child(label)
	# 音源别名和数量来自技能定义，禁用音频或没有配音时保留灰态。
	var audio: Variant = data.get("audio", true)
	# 目录按数字序号返回已有素材，跳过缺号。
	var pool: Array[String] = []
	if audio:
		pool = catalog.resolve_skill_voice_pool(str(audio) if audio is String else skill, character)
		if (audio is float or audio is int) and int(audio) > 0:
			pool = pool.slice(0, int(audio))
	# 每个技能只绑定自己的播放列表，不接入战斗随机抽取逻辑。
	var button := Button.new()
	button.name = "Voice_" + skill
	button.icon = preload("res://assets/ui/menu/skill_voice.svg")
	button.disabled = pool.is_empty()
	button.tooltip_text = "暂无台词" if button.disabled else "播放台词"
	button.mouse_default_cursor_shape = Control.CURSOR_ARROW if button.disabled else Control.CURSOR_POINTING_HAND
	for state: String in ART.STATES:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	button.add_theme_color_override("icon_hover_color", Color(1.25, 1.16, 1.04))
	button.add_theme_color_override("icon_pressed_color", Typography.GOLD)
	button.add_theme_color_override("icon_disabled_color", Color(1, 1, 1, 0.35))
	button.pressed.connect(play_next.bind(skill, pool))
	row.add_child(button)


## 一次点击仅播放一句。损坏资源最多尝试一轮，成功后再推进游标。
func play_next(skill: String, pool: Array[String]) -> void:
	if GameSettings.audio_muted:
		return
	for offset: int in range(pool.size()):
		# 按技能分别循环，快速点击时用新片段替换旧片段。
		var index := (int(cursors.get(skill, 0)) + offset) % pool.size()
		# 仅在玩家点击时解码。
		var clip := catalog.load_stream(pool[index])
		if clip != null:
			stream = clip
			play()
			cursors[skill] = (index + 1) % pool.size()
			return


## 离开资料页后释放本次试听的音频引用。
func reset_preview() -> void:
	stop()
	stream = null
	cursors.clear()
	catalog.clear_cache()
