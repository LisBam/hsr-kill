extends RefCounted

## 纯数据的候选组合协议。材料按集合匹配，目标按顺序匹配，任何查询均不修改输入。


## 从本地或 JSON 数组复制整数身份，保留排列顺序。
static func _ids(values: Array) -> Array[int]:
	# 新副本防止归一化或排序改写技能提供的数组。
	var ids: Array[int] = []
	for value: Variant in values:
		ids.append(int(value))
	return ids


## 生成按 UID 数值升序、逗号分隔的稳定键。排序只作用于副本，不能改变玩家点击顺序。
static func material_key(card_uids: Array) -> String:
	# 物理材料无序，网络恢复后可能是浮点数，先还原为整数。
	var sorted_ids: Array[int] = _ids(card_uids)
	sorted_ids.sort()
	# 以字符串为键，兼容本地和网络传输。
	var parts: PackedStringArray = []
	for uid: int in sorted_ids:
		parts.append(str(uid))
	return ",".join(parts)


## 界面可选前缀：已选牌必须能扩充成某一合法整组。显式空白名单没有可选前缀。
static func can_extend(context: Dictionary, selected: Array[int]) -> bool:
	if not context.has("valid_card_combinations"):
		return true
	for option: Array in context.valid_card_combinations:
		if contains_materials(option, selected):
			return true
	return false


## 比较整数身份，不改变选择顺序。同一 UID 不能由同一材料重复满足。
static func contains_materials(option: Array, selected: Array[int]) -> bool:
	# 使用临时集合记录未匹配的材料，点击次序不影响匹配。
	var available: Dictionary = {}
	for value: Variant in option:
		available[int(value)] = true
	for uid: int in selected:
		if not available.erase(uid):
			return false
	return true


## 缺少白名单表示不限制，显式空数组则没有合法组合。数量及实体所有权由调用方另行复核。
static func allows_cards(context: Dictionary, selected: Array[int]) -> bool:
	if not context.has("valid_card_combinations"):
		return true
	# 固定选择只排序一次；与整组材料精确比对，不能只检查每张牌是否出现。
	var expected: Array[int] = selected.duplicate()
	expected.sort()
	for candidate: Array in context.valid_card_combinations:
		# 输入组合可能来自 JSON，不直接比较弱类型数组。
		var ids: Array[int] = _ids(candidate)
		ids.sort()
		if ids == expected:
			return true
	return false


## 单材料映射、多材料映射、通用有序目标依次判定。声明映射后，未命中材料必须拒绝。
static func target_options(context: Dictionary, cards: Array) -> Variant:
	# 单卡映射同时接受原整数与序列化字符串键。
	var single: Dictionary = context.get("target_combinations_by_card_id", {})
	# 复合材料按无序键定位，映射值内部的目标顺序必须保持。
	var multiple: Dictionary = context.get("target_combinations_by_card_combination", {})
	# 只枚举当前材料真正允许的有序组合，空数组不放行。
	var options: Array = []
	if not single.is_empty():
		if cards.size() != 1:
			return []
		options = single.get(str(cards[0]), single.get(cards[0], []))
	elif not multiple.is_empty():
		if cards.is_empty():
			return []
		options = multiple.get(material_key(cards), [])
	elif context.has("valid_target_combinations"):
		options = context.valid_target_combinations
	else:
		return null
	return options


## 只有未声明组合限制时才允许任意候选排列。显式空集合不能放行。
static func allows_targets(context: Dictionary, selected: Array[int], cards: Array[int]) -> bool:
	# 目标列表与动作枚举使用同一定位顺序，避免权限校验与展示分歧。
	var options: Variant = target_options(context, cards)
	if options == null:
		return true
	for option: Array in options:
		if _ids(option) == selected:
			return true
	return false


## 返回指定数量的材料候选。显式牌组优先，再应用枚举预算；否则唯一合法解可能被不合法的前缀挤掉。
static func cards(candidates: Array, count: int, limit: int, context: Dictionary) -> Array:
	# 物理牌用请求中的原始顺序排列，以保持 AI 同分时的选择稳定。
	var ids: Array[int] = []
	for candidate: Dictionary in candidates:
		ids.append(int(candidate.get("uid", -1)))
	if not context.has("valid_card_combinations"):
		return enumerate_ids(ids, count, limit)
	# 候选位置为排序依据，避免依赖内容字典顺序。
	var positions: Dictionary = {}
	for index: int in range(ids.size()):
		positions[ids[index]] = index
	# 去重后的合法组合，键为候选位置数组，值为与之对应的 UID 数组。
	var matches: Dictionary = {}
	for option: Array in context.valid_card_combinations:
		if option.size() != count:
			continue
		# 不存在的候选、重复材料均不能占用枚举预算。
		var indices: Array[int] = []
		for value: Variant in option:
			# -1 表示请求中不存在该材料。
			var index: int = int(positions.get(int(value), -1))
			if index < 0 or indices.has(index):
				break
			indices.append(index)
		if indices.size() != count:
			continue
		indices.sort()
		# 排序后恢复请求顺序，不能把白名单本身的顺序当成优先级。
		var selection: Array[int] = []
		for index: int in indices:
			selection.append(ids[index])
		matches[indices] = selection
	# Godot 数组按元素逐项比较，与无白名单的字典序一致。
	var keys: Array = matches.keys()
	keys.sort()
	# 只截取合法组合，不截取原始候选。
	var result: Array = []
	for index: int in range(mini(limit, keys.size())):
		result.append(matches[keys[index]])
	return result


## 从候选按原顺序枚举定长组合。迭代游标只占用与选择数成正比的临时空间，零选返回一个空组合。
static func enumerate_ids(values: Array, count: int, limit: int) -> Array:
	# 每个结果独立持有整数序列；预算耗尽立即停止。
	var result: Array = []
	if count < 0 or count > values.size() or limit <= 0:
		return result
	# 每位记录其在候选中的索引，初始为连续前缀。
	var indices: Array = range(count)
	while result.size() < limit:
		# 当前一组候选，不与下一次游标推进共享数组。
		var selected: Array[int] = []
		for index: int in indices:
			selected.append(int(values[index]))
		result.append(selected)
		# 最右侧仍可递增的位置；负值表示已经得到最后一个组合。
		var pivot: int = count - 1
		while pivot >= 0 and int(indices[pivot]) >= values.size() - count + pivot:
			pivot -= 1
		if pivot < 0:
			break
		indices[pivot] += 1
		for index: int in range(pivot + 1, count):
			indices[index] = int(indices[index - 1]) + 1
	return result
