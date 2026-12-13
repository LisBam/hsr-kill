extends HBoxContainer

## 武将悬停、技能按钮和右键详情共用的标题行，文字先排版，余量留给渐隐线。
const RULE := preload("res://assets/ui/battle/skill_rule.tres")
## 轮回标记的字号，小于技能名以区分状态与名称。
const BADGE_SIZE := 13
## 小字号中文相对标题的光学校正量，正值向下，默认 1 个逻辑像素。
const BADGE_OFFSET := 1
## 内容间距同时控制技能名与标记之间的留白。
const GAP := 8
## 动态复用的轮回标记。
var _badge := Label.new()
## 轮回次数后面的发动限制，窄窗口允许独立换行。
var _limits := Label.new()
## 装饰仅占用剩余空间，不参与文字最小宽度测量。
var _line := Control.new()
## 原有标题标签保持可供主题更新和自动化读取。
var _title: Label


func _init(label: Label) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", GAP)
	_title = label
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.add_theme_font_override("font", Typography.SEMIBOLD)
	add_child(_title)
	_badge.name = "RoundBadge"
	_badge.add_theme_font_override("font", Typography.SEMIBOLD)
	_badge.add_theme_font_size_override("font_size", BADGE_SIZE)
	_badge.add_theme_color_override("font_color", Color("ffdea0"))
	# 低明度琥珀底与金色细边衬托数字，避免与可点击按钮混淆。
	var face := StyleBoxFlat.new()
	face.bg_color = Color("453929")
	face.border_color = Color("b69761")
	face.set_border_width_all(1)
	face.set_corner_radius_all(5)
	face.content_margin_left = GAP
	face.content_margin_right = GAP
	# 保持原有上下内距总和，框和文字同步下移，不改变标题行高。
	face.content_margin_top = face.border_width_top + BADGE_OFFSET
	face.content_margin_bottom = face.border_width_bottom - BADGE_OFFSET
	face.expand_margin_top = -BADGE_OFFSET
	face.expand_margin_bottom = BADGE_OFFSET
	_badge.add_theme_stylebox_override("normal", face)
	_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_limits.add_theme_font_size_override("font_size", BADGE_SIZE)
	_limits.add_theme_color_override("font_color", Typography.MUTED)
	_limits.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_limits.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_limits.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_line.draw.connect(_draw_rule)
	for item: Control in [_badge, _limits, _line]:
		item.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(item)


## 只处理轮回技能的标准后缀，正文中的卡名、普通括号和技能名原文不参与替换。
func display(value: String, reincarnation: bool, decorated: bool) -> void:
	# 标题协议为“技能名（轮回N；次数）”，单独标记轮回数字，保留其余限制词。
	var start := value.rfind("（轮回") if reincarnation and value.ends_with("）") else -1
	# 分号只划分轮回与限制说明，后续多项限制保持原顺序。
	var parts := value.substr(start + 1).trim_suffix("）").split("；", true, 1) if start >= 0 else PackedStringArray()
	_badge.visible = not parts.is_empty() and parts[0].trim_prefix("轮回").is_valid_int()
	_limits.visible = _badge.visible and parts.size() > 1
	_badge.text = parts[0] if _badge.visible else ""
	_limits.text = parts[1] if _limits.visible else ""
	_title.text = value.left(start) if _badge.visible else value
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if _title.text.length() > 10 else TextServer.AUTOWRAP_OFF
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _title.autowrap_mode != TextServer.AUTOWRAP_OFF or (not decorated and not _badge.visible) else Control.SIZE_SHRINK_BEGIN
	_line.visible = decorated and not _limits.visible and _title.autowrap_mode == TextServer.AUTOWRAP_OFF


## 单颗菱形接一根向右淡出的细线，短行直接省略。
func _draw_rule() -> void:
	if _line.size.x < 36:
		return
	# 对齐物理像素，避免细线在奇数行高下模糊。
	var y := floorf(_line.size.y * 0.5)
	_line.draw_colored_polygon(PackedVector2Array([Vector2(1,y), Vector2(4,y-3), Vector2(7,y), Vector2(4,y+3)]), Color("c9a978"))
	_line.draw_texture_rect(RULE, Rect2(7, y, _line.size.x - 7, 1), false)
