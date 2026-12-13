extends Node

## 拉丁字形优先使用 Barlow，中文由同字重 Noto Sans SC 提供。资源在所有场景间共享。
const REGULAR := preload("res://assets/fonts/Regular.tres")
## 表单、列表及普通操作使用500。
const MEDIUM := preload("res://assets/fonts/Medium.tres")
## 600用于导航、牌名与局部分区。
const SEMIBOLD := preload("res://assets/fonts/SemiBold.tres")
## 主标题与关键操作使用700，字距增加1像素。
const BOLD := preload("res://assets/fonts/Bold.tres")
## 全大写副标与编号使用600，字距增加2像素。
const CAPTION := preload("res://assets/fonts/Caption.tres")
## 多行说明的目标基线间距相对于字号的比例，排除竖排牌名和其他特殊排版。
const LEADING := 1.45
## 两类表面各自使用的主色、辅助色和强调色，不改变玩法识别色。
const LIGHT := Color("f2efe9")
## 深底副标与次级说明。
const MUTED := Color("b8b2a6")
## 浅底正文。
const INK := Color("2b2927")
## 浅底说明。
const SECONDARY := Color("6e6a63")
## 深底高亮。
const GOLD := Color("e5c787")
## 浅底高亮。
const GUIDE := Color("9e7b3b")


## 场景和运行时创建的控件共用同一套规则，避免在刷新或逐帧处理中遍历树。
func _ready() -> void:
	get_tree().node_added.connect(_on_added)


## 显式指定的牌面字号、竖排行距及专用字体由原组件维护。
func _on_added(node: Node) -> void:
	if node is RichTextLabel:
		_set_leading(node, "normal_font_size", "line_separation")
	elif node is Label:
		if node.label_settings != null:
			return
		if node.name.ends_with("Title") or node.name.ends_with("Heading"):
			node.add_theme_font_override("font", BOLD if node.get_theme_font_size("font_size") >= 24 else SEMIBOLD)
		elif node.autowrap_mode != TextServer.AUTOWRAP_OFF or node.name.ends_with("Description") or node.name.ends_with("Timestamp"):
			node.add_theme_font_override("font", REGULAR)
			_set_leading(node, "font_size", "line_spacing")


## Godot 的行距为额外间隔，扣除字体的原生高度后再取整。
func _set_leading(control: Control, size_key: String, spacing_key: String) -> void:
	# 使用控件实际字号以适配图鉴、规则说明、对局记录及技能正文。
	var pixels := control.get_theme_font_size(size_key)
	control.add_theme_constant_override(spacing_key, roundi(pixels * LEADING - REGULAR.get_height(pixels)))
