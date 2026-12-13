extends RefCounted

## 选将界面专用的静态贴图与文字。只读取界面已知的身份，不查询其他玩家私有数据。
const ART := preload("res://scripts/ui/menu_art.gd")
## 标题中身份、间隔点和座次共用的亮金色。
## 实际高亮跟随注册表的身份色，标题与铭牌按同一身份取色。
## 公开身份和本地标题共用显示词。
const NAMES := {"leader":"领袖", "loyalist":"忠臣", "rebel":"反贼", "renegade":"内奸", "landlord":"地主", "peasant":"农民", "blue":"蓝方", "red":"红方"}
## 九切片保留按钮的两侧星饰和圆角。
const CONFIRM := preload("res://assets/ui/battle/select_confirm.svg")
## 未选中时的切角底框。
const CHOICE := preload("res://assets/ui/battle/choice.svg")
## 选中时的明金底框。
const SELECTED := preload("res://assets/ui/battle/choice_selected.svg")
## 仅领袖使用带王冠的红色铭牌。
const CROWN := preload("res://assets/ui/battle/leader.svg")
## 其余身份使用可着色底板。
const BADGE := preload("res://assets/ui/battle/identity.svg")
## 无冠铭牌的金属边框不随身份色变化。
const EDGE := preload("res://assets/ui/battle/badge_edge.svg")
## 自选底栏的金线从左侧标签延伸至确认按钮右端。
const RULE_COLOR := Color("b69e7177")


## 由座次行发起绘制，隐藏自选时自动隐藏分隔线。
static func divider(row: Control, frame: Control) -> void:
	# 分隔线在候选区和座次行之间居中。
	var center := Vector2(frame.size.x * 0.5 - row.position.x, -9)
	for side: int in [-1, 1]:
		row.draw_line(center + Vector2(side * 12, 0), center + Vector2(side * (frame.size.x * 0.5 - 30), 0), RULE_COLOR)
	row.draw_texture_rect(preload("res://assets/ui/menu/spark.svg"), Rect2(center - Vector2.ONE * 7, Vector2.ONE * 14), false)


## 铭牌属于左侧公开武将。普通身份按注册表颜色压暗底板，并保留浅色文字对比。
static func badge(label: Label, identity: String) -> void:
	# 当前身份色来自共用色板，未知身份使用中性色。
	var tone := BattleUIStyle.get_color("identity_" + identity, Typography.MUTED)
	# 每个标签单独持有样式，防止换身份时改动共享贴图。
	var banner := ART.texture(CROWN if identity == "leader" else BADGE)
	banner.content_margin_top = 10
	if identity != "leader":
		banner.modulate_color = tone.darkened(0.24)
	label.text = NAMES.get(identity, "未知")
	label.add_theme_stylebox_override("normal", banner)
	label.add_theme_color_override("font_color", Color("ffe6ac") if identity == "leader" else tone.lightened(0.8))
	label.add_theme_font_override("font", Typography.BOLD)
	label.add_theme_font_size_override("font_size", 17)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	# 边框只挂载一次，切换身份时仅更新显隐。
	var rim := label.get_node_or_null("BadgeEdge") as TextureRect
	if rim == null:
		rim = ART.ornament(label, EDGE, Rect2(0, 0, 148, 46))
		rim.name = "BadgeEdge"
	rim.visible = identity != "leader"


## 原生按钮保留按键与禁用逻辑，未选武将的提示仍用清晰的金棕底色。
static func button(host: Button, confirm: bool, selected: bool = false) -> void:
	host.set_meta("selection_skin", true)
	host.add_theme_font_override("font", Typography.SEMIBOLD)
	host.add_theme_font_size_override("font_size", 18 if confirm else 15)
	for state: String in ART.STATES:
		# 确认按钮只伸展中央，座次和身份按钮使用相同宽度的切角。
		var face := ART.texture(CONFIRM if confirm else (SELECTED if selected else CHOICE))
		face.texture_margin_left = 30 if confirm else 9
		face.texture_margin_right = face.texture_margin_left
		if state == "hover" or state == "hover_pressed":
			face.modulate_color = Color(1.2, 1.16, 1.08)
		elif state == "pressed" and not selected:
			face.modulate_color = Color(0.85, 0.85, 0.85)
		elif state == "disabled" and not confirm and not selected:
			face.modulate_color = Color(1, 1, 1, 0.45)
		host.add_theme_stylebox_override(state, face)
	# 保留键盘聚焦边框，避免鼠标离开时覆盖切角。
	var ink := Color("523413") if selected else Color("ffe8b8")
	ART.tint(host, ink)
	host.add_theme_color_override("font_disabled_color", ink if confirm or selected else Typography.MUTED)
	host.add_theme_color_override("font_focus_color", ink)
	host.queue_redraw()
