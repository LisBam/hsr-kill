extends SceneTree

## 检验字体来源、四档字重及常用牌面符号，确保导出后不依赖系统字体。
func _initialize() -> void:
	for style in ["Regular", "Medium", "SemiBold", "Bold", "Caption"]:
		# 每个字重均应直接绑定项目内的拉丁与中文字体文件。
		var face := load("res://assets/fonts/%s.tres" % style) as FontVariation
		# 中文回退必须覆盖战斗符号，并禁用系统补字。
		var han := face.fallbacks[0] as FontVariation
		if face.base_font.allow_system_fallback or han.base_font.allow_system_fallback:
			quit(1)
			return
		for glyph in "崩铁杀联机设置牌♠♥♣♦●★×…":
			if not face.base_font.has_char(glyph.unicode_at(0)) and not han.base_font.has_char(glyph.unicode_at(0)):
				printerr("缺字 ", glyph)
				quit(1)
				return
	print("TYPOGRAPHY_PASS")
	quit()
