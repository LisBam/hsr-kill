extends "res://tests/damage_sequence_test.gd"

## 技能库有序二元组，包括同名技能分属两人。覆盖安装、同场查询、反序卸载和订阅回收。
func _run() -> void:
	_reset_controller()
	# 固定遍历顺序，便于按技能标识复现失败。
	var ids: Array = GameDatabase.skill_scripts.keys()
	ids.sort()
	_check(not ids.is_empty(), "skill registry is empty")
	# 完整跑完的组合数必须等于注册数的平方。
	var count: int = 0
	for left_id: String in ids:
		if _failed:
			break
		_reset_controller()
		# 左侧常驻技能先装配，右侧每次卸载后必须恢复原有的订阅身份集合。
		var left: SkillDefinition = _mount(0, left_id)
		_check(left.get_metadata().has("audio"), "skill missing audio declaration " + left_id)
		# 保存订阅身份，检测误删和重复安装。
		var registrations: Dictionary = _controller.trigger_manager._active_registration_ids.duplicate()
		for right_id: String in ids:
			# 右侧由另一座位承载，包括同名技能。
			var right: SkillDefinition = _mount(1, right_id)
			# 错误标签保留安装顺序。
			var label: String = "%s/%s" % [left_id, right_id]
			_check(left != right and _controller.get_skill_instance(0, left_id) == left and _controller.get_skill_instance(1, right_id) == right, label + " lookup")
			_unmount(1, right_id, right)
			_check(_controller.get_skill_instance(1, right_id) == null and _controller.get_skill_instance(0, left_id) == left, label + " ownership")
			_check(_controller.trigger_manager._active_registration_ids == registrations, label + " subscriptions")
			_check_clean(label)
			if _failed:
				break
			count += 1
		_unmount(0, left_id, left)
	_check(count == ids.size() * ids.size(), "incomplete skill pairs %d" % count)
	# 同时遍历两个动态定义的完整配置池，避免样本配置掩盖漏注册。
	var variants: int = _test_composed_variants()
	_controller.free()
	if not _failed:
		print("SKILL_PAIR_MATRIX_PASS skills=%d ordered_pairs=%d configurations=%d" % [ids.size(), count, variants])
	get_tree().quit(1 if _failed else 0)


## 组合技能没有无参数形式，每组配置都要在 install 前写入正式实例数据。
func _test_composed_variants() -> int:
	_reset_controller()
	# 以注册表为准计数，不锁死未来可扩充的池大小。
	var count: int = 0
	for kind: String in [ZhuruComposePools.KIND_JINCHENG, ZhuruComposePools.KIND_QUEXIAN]:
		for timing: Dictionary in ZhuruComposePools.get_timing_entries():
			for effect: Dictionary in ZhuruComposePools.get_effects(kind):
				# 读取实际时机订阅，卸载后核对没有遗漏。
				var baseline: Dictionary = _controller.trigger_manager._active_registration_ids.duplicate()
				var instance: SkillDefinition = _mount(0, kind, timing.key, effect.key)
				_check(_controller.trigger_manager._active_registration_ids.size() > baseline.size(), "%s/%s not installed" % [timing.key, effect.key])
				_unmount(0, kind, instance)
				_check(_controller.trigger_manager._active_registration_ids == baseline, "%s/%s not removed" % [timing.key, effect.key])
				count += 1
	_check(count > 0, "empty composed skill pools")
	return count


## 直接验证装配接口，不通过获取动作绕过领袖技限制。
func _mount(owner_id: int, skill_id: String, timing: String = "", effect: String = "") -> SkillDefinition:
	# 即使两侧采用同一个定义也创建两个独立的运行时实例。
	var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
	skill.set_instance_key(skill_id)
	skill.bind(_controller, owner_id)
	_controller.skill_instances_by_player[owner_id] = {skill_id:skill}
	if skill is ComposedSkillBase:
		_controller.state.get_player(owner_id).runtime_skill_data[skill_id] = {
			ComposedSkillBase.RUNTIME_KEY_TIMING:timing if not timing.is_empty() else ZhuruComposePools.get_timing_entries()[0].key,
			ComposedSkillBase.RUNTIME_KEY_EFFECT:effect if not effect.is_empty() else ZhuruComposePools.get_effects(skill_id)[0].key,
		}
	skill.install()
	return skill


## 先走技能自己的卸载流程，再移除所有者索引。
func _unmount(owner_id: int, skill_id: String, skill: SkillDefinition) -> void:
	skill.uninstall()
	_controller.skill_instances_by_player[owner_id].erase(skill_id)
	_controller.state.get_player(owner_id).runtime_skill_data.erase(skill_id)
