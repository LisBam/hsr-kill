extends RefCounted

## 每次打开设置重新读取曲库，只列出文件名，空目录保留禁用提示。
static func refresh(option: OptionButton, scene_id: String) -> void:
	# 只枚举资源，不预加载整套音乐。
	var catalog := AudioCatalog.new()
	# 完整路径作为选项元数据，不依赖列表序号。
	var pool := catalog.resolve_bgm_pool(scene_id)
	option.clear()
	option.disabled = pool.is_empty()
	if pool.is_empty():
		option.add_item("暂无音乐")
	else:
		for path: String in pool:
			option.add_item(catalog.get_bgm_display_name(path))
			option.set_item_metadata(option.item_count - 1, path)
		option.select(pool.find(AudioCatalog.selected_bgm(pool, str(GameSettings.bgm_tracks.get(scene_id, "")))))


## 选择只影响当前设置项对应的场景。
static func select_track(index: int, option: OptionButton, scene_id: String) -> void:
	if not option.disabled:
		GameSettings.set_bgm_track(scene_id, str(option.get_item_metadata(index)))
