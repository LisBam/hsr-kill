extends RefCounted

## 征战安全退出与存档恢复。只在规则静止时捕获快照，恢复后交还对局入口。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 判断当前对局是否支持过关斩将临时退出存档；仅离线进行中的单人过关斩将可以预约，局域网、多人局与终局一律拒绝。
func supports_conquest_temporary_exit() -> bool:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null:
		return false
	if str(_host.state.match_mode) != IdentityRules.MODE_CONQUEST:
		return false
	# 存档格式只覆盖“1名玩家+1名敌人”的单人局；多人过关斩将不进入临时退出与恢复流程。
	if _host.conquest_mode.get_player_ids().size() != 1:
		return false
	return _host.network_gateway == null or _host.network_gateway.mode == NetworkGateway.Mode.OFFLINE


## 返回玩家是否已经预约临时退出；界面按钮据此在“临时退出”和“取消临时退出”之间切换。
func is_conquest_temporary_exit_requested() -> bool:
	return _host._conquest_temporary_exit_requested


## 预约过关斩将临时退出。若此刻正处于空闲的出牌询问（没有任何进行中的结算），立即存档退出；
## 否则保持预约，在当前操作结算完成后的最近一个空闲点（出牌询问重建或回合边界）自动生效。
## 返回是否成功预约；重复预约保持已预约状态并同样返回true。
func request_conquest_temporary_exit() -> bool:
	if not supports_conquest_temporary_exit():
		return false
	if _host._conquest_temporary_exit_requested:
		return true
	_host._conquest_temporary_exit_requested = true
	# 空闲询问时机直接生效；常驻出牌询问不属于结算，关闭后可在恢复时原样重建。
	if _try_capture_conquest_temporary_exit_at_play_idle():
		return true
	_host.add_log("已预约临时退出：当前操作结算完成后将自动保存进度并返回主菜单。")
	_host._emit_state()
	return true


## 取消尚未生效的临时退出预约；存档尚未写出，本局继续正常进行。返回是否实际取消了一次预约。
func cancel_conquest_temporary_exit() -> bool:
	if not _host._conquest_temporary_exit_requested:
		return false
	_host._conquest_temporary_exit_requested = false
	if _host.state != null and not _host.state.game_over:
		_host.add_log("已取消临时退出预约，本局继续进行。")
		_host._emit_state()
	return true


## 判断当前是否处于没有任何进行中结算的空闲状态；两类临时退出捕获点共用本判定。
## 覆盖处理区、濒死队列、机缘流程、待办选择与判定、活动卡牌结算、延后技能结算、规则续接、
## 待派发触发、伤害收尾、装备触发队列、回合尾部等待以及独立阶段与额外弃牌阶段。
func _is_conquest_settlement_quiescent() -> bool:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null or _host._conquest_replacement_transition_active:
		return false
	if not _host.state.processing_area.is_empty() or not _host.state.dying_queue.is_empty() or not _host.state.opportunity_state.is_empty():
		return false
	if _host.has_pending_card_choice() or _host.has_pending_judgment_request() or _host._judgment_flow_in_progress:
		return false
	if not _host._active_card_resolutions.is_empty() or not _host._card_use_contexts.is_empty():
		return false
	if not _host._deferred_skill_settlements.is_empty() or _host._rule_continuations.has_pending():
		return false
	if _host.trigger_manager != null and _host.trigger_manager.has_deferred_dispatches():
		return false
	if not _host._queued_equipment_triggers.is_empty():
		return false
	if not _host._active_independent_play_phase.is_empty() or not _host._active_extra_discard_phase.is_empty() or not _host._active_extra_draw_phase.is_empty():
		return false
	return true


## 在回合边界尝试执行已预约的临时退出；条件满足时构建完整存档并发出信号交给界面层保存退出。
## 返回true表示本回合不再开始，界面层会在收到信号后写入存档文件并返回主菜单。
## 额外回合链的进度已随存档保存，因此边界捕获不再区分普通回合与额外回合；
## 换将过渡、处理区残留或任何未排空的结算都表示边界不干净，此时保持预约等待下一个空闲点。
func _try_capture_conquest_temporary_exit(next_turn_player_id: int) -> bool:
	if not _host._conquest_temporary_exit_requested:
		return false
	if not _is_conquest_settlement_quiescent():
		return false
	# 下一回合角色；死亡或无效角色说明边界仍处于死亡结算过渡，交由后续流程继续推进。
	var next_player: PlayerState = _host.state.get_player(next_turn_player_id)
	if next_player == null or not next_player.alive:
		return false
	_host._conquest_temporary_exit_requested = false
	# 旧AI计时器统一作废；存档已经捕获，任何迟到的AI回调都不得再推进本局状态。
	_host._ai_drive_token += 1
	# 完整存档字典；构建过程只读取权威状态，不修改任何规则数据。
	var save_data: Dictionary = _build_conquest_save_data("turn_start", next_turn_player_id)
	_host.add_log("已保存过关斩将进度：第%d关，下一回合由%s开始。" % [_host.conquest_mode.get_level(), next_player.display_name])
	_host.conquest_exit_save_ready.emit(save_data)
	return true


## 在出牌阶段空闲询问点尝试执行已预约的临时退出；每次操作结算完成后重建出牌询问前与玩家直接
## 请求时都会调用。常驻 chooseToUse 不属于结算流程：捕获前以系统响应关闭旧窗口，恢复时按当前
## 合法动作重新创建等价询问，因此存档不需要序列化任何选择请求或事件对象。
func _try_capture_conquest_temporary_exit_at_play_idle() -> bool:
	if not _host._conquest_temporary_exit_requested or _host.state == null:
		return false
	if str(_host.state.current_phase) != "play":
		return false
	# 阶段游标属于另一名角色时，当前play只是旧回合恢复中的表现状态，不能写成中间play_phase存档。
	for lifecycle_key_variant: Variant in _host._started_phase_lifecycles.keys():
		var lifecycle_key: String = str(lifecycle_key_variant)
		if lifecycle_key.ends_with(":phaseUse") and int(lifecycle_key.get_slice(":", 0)) != _host.state.current_player_id:
			return false
	# 多步技能间隔或已排队的阶段切换表示仍有流程在推进；保持预约等待其完成后的下一个空闲点。
	if _host.game_flow_pacer != null and (_host.game_flow_pacer.has_pending_skill_interval() or _host.game_flow_pacer.has_pending("phase_transition")):
		return false
	if not _is_conquest_settlement_quiescent():
		return false
	# 当前行动角色；存档记录其出牌阶段仍在进行，恢复后由同一角色继续本回合。
	var acting_player: PlayerState = _host.state.get_player(_host.state.current_player_id)
	if acting_player == null or not acting_player.alive:
		return false
	if _host._has_active_play_choice():
		_host._cancel_active_play_choice("conquest_temporary_exit")
		if _host.event_scheduler != null:
			_host.event_scheduler.drain()
	_host._conquest_temporary_exit_requested = false
	# 旧AI计时器统一作废；AI行动窗口被关闭后，迟到回调不得向已捕获的存档状态提交动作。
	_host._ai_drive_token += 1
	# 完整存档字典；resume_kind 记录需要回到出牌阶段而不是开始新回合。
	var save_data: Dictionary = _build_conquest_save_data("play_phase", acting_player.player_id)
	_host.add_log("已保存过关斩将进度：第%d关，%s的回合进行中。" % [_host.conquest_mode.get_level(), acting_player.display_name])
	_host.conquest_exit_save_ready.emit(save_data)
	return true


## 构建当前空闲点的完整过关斩将存档字典；所有字段均可被 var_to_str 序列化，不包含节点或回调引用。
## resume_kind 为 turn_start 表示捕获于回合边界（acting_player_id 是尚未开始的下一回合角色），
## 为 play_phase 表示捕获于出牌阶段空闲询问（acting_player_id 是回合进行中的当前角色）。
## 两类捕获点都满足“没有任何进行中的结算”，因此不需要保存事件栈或选择请求；
## 回合与阶段游标（额外回合链、额外出牌阶段、阶段生命周期、本回合用牌记录）统一进入 turn_flow。
func _build_conquest_save_data(resume_kind: String, acting_player_id: int) -> Dictionary:
	# 玩家存档数组；以本人视角加 reveal_private 序列化，包含手牌、装备、判定区与“粮”的完整牌面。
	var players_data: Array = []
	for player: PlayerState in _host.state.players:
		# 单名玩家的权威快照；网络快照缺少的每回合字段与完整历史在此补充，供恢复后技能查询保持一致。
		var player_data: Dictionary = player.to_dict(player.player_id, true)
		# 该玩家存档时**实际安装**的技能实例键；读档据此只装配当时真正拥有的技能。
		# 失去技能是即时生效的一次性事实，若不在存档中记录实际技能集合，读档会把固有技能重新装配，
		# 相当于用一次“存读档”撤销了【留白】的代价；这里记录的是“当前技能”，不是任何不可逆名单。
		# 记录实例键而非技能ID：同名技能的多份实例必须逐份往返，按技能ID去重会让第二份实例在存读档后消失。
		player_data["installed_skill_ids"] = _host.get_installed_skill_keys(player.player_id)
		player_data["slash_count"] = player.slash_count
		player_data["wooden_ox_used"] = player.wooden_ox_used
		player_data["skipped_phases"] = player.skipped_phases.duplicate(true)
		player_data["turn_history"] = player.turn_history.duplicate(true)
		player_data["response_history"] = player.response_history.duplicate(true)
		player_data["damage_history"] = player.damage_history.duplicate(true)
		players_data.append(player_data)
	# 摸牌堆存档；保持数组顺序（末尾为牌堆顶），恢复后摸牌序列与临时退出前完全一致。
	var draw_pile_data: Array = []
	for draw_card: CardInstance in _host.state.draw_pile:
		draw_pile_data.append(draw_card.to_dict())
	# 弃牌堆存档；保持进入顺序，重洗规则依赖该顺序的稳定性。
	var discard_pile_data: Array = []
	for discard_card: CardInstance in _host.state.discard_pile:
		discard_pile_data.append(discard_card.to_dict())
	# 阶段信息与额外回合返回点属于同一空闲快照，读取旧档时仍沿用原键。
	var turn_flow: Dictionary = {
		"extra_play_phase_counts": _host._extra_play_phase_counts.duplicate(true),
		"extra_play_phase_returns_to_finish": _host._extra_play_phase_returns_to_finish.duplicate(true),
		"extra_play_phase_return_points": _host._extra_play_phase_return_points.duplicate(true),
		"active_extra_play_phase_context": _host._active_extra_play_phase_context.duplicate(true),
		"main_phase_play_conversions": _host._main_phase_play_conversions.duplicate(true),
		"active_converted_play_phase_context": _host._active_converted_play_phase_context.duplicate(true),
		"started_phase_lifecycles": _host._started_phase_lifecycles.duplicate(true),
		"cards_used_this_turn_by_player": _host._cards_used_this_turn_by_player.duplicate(true),
		"play_phase_scope_sequence": _host._play_phase_scope_sequence,
	}
	_host._turn_order.capture_into(turn_flow)
	return {
		"save_version": ConquestSaveStore.SAVE_FORMAT_VERSION,
		"saved_at_unix": int(Time.get_unix_time_from_system()),
		"match_mode": IdentityRules.MODE_CONQUEST,
		"deck_id": _host.state.deck_id,
		"random_seed": _host.state.random_seed,
		"rng_state": _host._rng.state,
		"card_next_uid": CardInstance._next_uid,
		"match_options": _host.state.match_options.duplicate(true),
		"conquest_state": _host.state.conquest_state.duplicate(true),
		"round_number": _host.state.round_number,
		"turn_number": _host.state.turn_number,
		"action_sequence": _host.state.action_sequence,
		"resume_kind": resume_kind,
		"next_turn_player_id": acting_player_id,
		"phase_index": _host.state.phase_index,
		"turn_flow": turn_flow,
		"players": players_data,
		"draw_pile": draw_pile_data,
		"discard_pile": discard_pile_data,
		"skill_runtime_states": _capture_skill_runtime_states(),
		"hand_view_as_turn_expiries": _host._hand_view_as_turn_expiries.duplicate(true),
	}


## 捕获全部已安装技能实例的可序列化脚本变量；限定技已用标记、每轮限一次记录等跨回合状态借此进入存档。
## 只保存基础类型与纯数据容器，Object、Callable 等引用类型自动跳过，由恢复流程的 bind/install 重新建立。
func _capture_skill_runtime_states() -> Dictionary:
	# 按玩家分组的技能状态；键为稳定玩家ID，值为“技能ID→脚本变量字典”。
	var result: Dictionary = {}
	for player_id_variant: Variant in _host.skill_instances_by_player.keys():
		# 当前玩家的技能状态集合；没有任何可序列化变量的技能不产生条目。
		var player_states: Dictionary = {}
		var player_skills: Dictionary = _host.skill_instances_by_player[player_id_variant] as Dictionary
		for skill_id_variant: Variant in player_skills.keys():
			# 当前技能实例；卸载竞态下的空实例直接跳过。
			var skill: SkillDefinition = player_skills[skill_id_variant] as SkillDefinition
			if skill == null:
				continue
			# 当前技能的可序列化脚本变量；包含基类的持有者与代次字段，恢复时按同名覆盖。
			var skill_state: Dictionary = {}
			for property: Dictionary in skill.get_property_list():
				if (int(property.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
					continue
				# 当前脚本变量名；引用类型的值会在下方序列化检查中被过滤。
				var property_name: String = str(property.get("name", ""))
				# 当前变量值；数组与字典深复制，防止存档字典与运行实例共享可变容器。
				var property_value: Variant = skill.get(property_name)
				if not _is_persistable_skill_runtime_value(property_value):
					continue
				if property_value is Dictionary:
					skill_state[property_name] = (property_value as Dictionary).duplicate(true)
				elif property_value is Array:
					skill_state[property_name] = (property_value as Array).duplicate(true)
				else:
					skill_state[property_name] = property_value
			if not skill_state.is_empty():
				player_states[str(skill_id_variant)] = skill_state
		if not player_states.is_empty():
			result[int(player_id_variant)] = player_states
	return result


## 判断一个技能脚本变量值是否允许进入存档；只接受空值、布尔、数字、字符串与只含这些类型的数组或字典。
func _is_persistable_skill_runtime_value(value: Variant) -> bool:
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME:
			return true
		TYPE_ARRAY:
			for item_variant: Variant in value as Array:
				if not _is_persistable_skill_runtime_value(item_variant):
					return false
			return true
		TYPE_DICTIONARY:
			for key_variant: Variant in (value as Dictionary).keys():
				if not _is_persistable_skill_runtime_value(key_variant) or not _is_persistable_skill_runtime_value((value as Dictionary)[key_variant]):
					return false
			return true
		_:
			return false


## 把存档中的技能脚本变量写回已重新安装的技能实例；实例或变量已不存在时静默跳过对应条目。
func _apply_skill_runtime_states(saved_states: Dictionary) -> void:
	for player_id_variant: Variant in saved_states.keys():
		# 当前玩家的技能实例表；恢复流程已按存档角色重新安装全部技能。
		var player_skills: Dictionary = _host.skill_instances_by_player.get(int(player_id_variant), {}) as Dictionary
		var saved_player_states: Dictionary = saved_states[player_id_variant] as Dictionary
		for skill_id_variant: Variant in saved_player_states.keys():
			# 目标技能实例；武将或技能目录变化导致缺失时放弃该技能的状态恢复。
			var skill: SkillDefinition = player_skills.get(str(skill_id_variant)) as SkillDefinition
			if skill == null:
				continue
			var skill_state: Dictionary = saved_player_states[skill_id_variant] as Dictionary
			for property_name_variant: Variant in skill_state.keys():
				skill.set(str(property_name_variant), skill_state[property_name_variant])


## 校验一份过关斩将存档能否在当前环境恢复；返回空字符串表示可以恢复，否则返回玩家可读的拒绝原因。
## 深层内容校验覆盖角色与全部实体牌的定义存在性，防止内容更新后的旧存档把无效ID注入运行时。
func get_conquest_resume_validation_error(save_data: Dictionary) -> String:
	if _host.network_gateway != null and _host.network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		return "过关斩将存档仅支持离线继续。"
	if int(save_data.get("save_version", -1)) != ConquestSaveStore.SAVE_FORMAT_VERSION:
		return "存档版本与当前游戏不兼容。"
	if str(save_data.get("match_mode", "")) != IdentityRules.MODE_CONQUEST:
		return "存档不属于过关斩将模式。"
	# 全局数据配置校验；复用普通开局的前置检查，保证武将、卡牌与牌堆数据均已加载。
	var base_validation_error: String = _host.get_match_start_validation_error(2, IdentityRules.MODE_CONQUEST)
	if not base_validation_error.is_empty():
		return base_validation_error
	# 玩家存档数组；过关斩将固定两名规则角色。
	var players_data: Array = save_data.get("players", []) as Array
	if players_data.size() != 2:
		return "存档缺少完整的双方角色数据。"
	# 存档中的合法玩家ID集合；下一回合角色必须属于该集合。
	var player_ids: Array[int] = []
	for player_data_variant: Variant in players_data:
		var player_data: Dictionary = player_data_variant as Dictionary
		player_ids.append(int(player_data.get("player_id", -1)))
		# 存档武将ID；目录缺失说明内容版本不匹配。
		var character_id: String = str(player_data.get("character_id", ""))
		if character_id.is_empty() or GameDatabase.get_character(character_id).is_empty():
			return "存档中的武将在当前版本中不存在。"
		# 该玩家全部区域实体牌；任何一张定义缺失都拒绝恢复。
		for zone_key: String in ["hand", "judgment_area", "wooden_ox_storage"]:
			for card_data_variant: Variant in player_data.get(zone_key, []) as Array:
				if not _is_saved_card_definition_valid(card_data_variant as Dictionary):
					return "存档中的卡牌在当前版本中不存在。"
		for equipment_data_variant: Variant in (player_data.get("equipment", {}) as Dictionary).values():
			if not _is_saved_card_definition_valid(equipment_data_variant as Dictionary):
				return "存档中的卡牌在当前版本中不存在。"
	for pile_key: String in ["draw_pile", "discard_pile"]:
		for card_data_variant: Variant in save_data.get(pile_key, []) as Array:
			if not _is_saved_card_definition_valid(card_data_variant as Dictionary):
				return "存档中的卡牌在当前版本中不存在。"
	if (save_data.get("conquest_state", {}) as Dictionary).is_empty():
		return "存档缺少过关斩将关卡状态。"
	# 恢复类型；turn_start 从下一回合开始，play_phase 回到出牌阶段空闲询问，未知类型一律拒绝。
	var resume_kind: String = str(save_data.get("resume_kind", "turn_start"))
	if resume_kind not in ["turn_start", "play_phase"]:
		return "存档记录的恢复类型无效。"
	# 行动角色稳定ID；两类恢复共用同一字段，必须指向存档中的存活角色。
	var acting_player_id: int = int(save_data.get("next_turn_player_id", -1))
	if not player_ids.has(acting_player_id):
		return "存档缺少有效的行动角色。"
	for player_data_variant: Variant in players_data:
		var acting_player_data: Dictionary = player_data_variant as Dictionary
		if int(acting_player_data.get("player_id", -1)) == acting_player_id and not bool(acting_player_data.get("alive", true)):
			return "存档记录的行动角色已经死亡。"
	return ""


## 判断一条实体牌存档记录的逻辑定义与原始定义是否都仍在卡牌目录中；视为牌恢复需要两个ID同时有效。
func _is_saved_card_definition_valid(card_data: Dictionary) -> bool:
	# 当前逻辑定义ID；手牌视为状态下保存的是临时牌名，同样必须是已登记卡牌。
	var definition_id: String = str(card_data.get("definition_id", ""))
	if definition_id.is_empty() or GameDatabase.get_card(definition_id).is_empty():
		return false
	# 原始定义ID；没有视为效果时为空字符串，存在时必须同样有效。
	var original_definition_id: String = str(card_data.get("original_definition_id", ""))
	return original_definition_id.is_empty() or not GameDatabase.get_card(original_definition_id).is_empty()


## 从存档字典恢复并继续一局过关斩将；成功后直接从存档记录的下一回合角色开始行动。
## 初始化顺序与 start_match 保持一致并复用同一组运行时重建入口，但跳过选将、起始手牌与手气卡流程。
func resume_conquest_match(save_data: Dictionary) -> bool:
	# 恢复前置校验错误；任何错误都在破坏旧对局状态之前同步拒绝，调用方可保留原局或提示玩家。
	var validation_error: String = get_conquest_resume_validation_error(save_data)
	if not validation_error.is_empty():
		_host.action_rejected.emit(validation_error)
		return false
	_host._teardown_previous_match_runtime()
	# 恢复随机源；先写种子再覆盖内部状态，使后续随机序列与临时退出前完全一致。
	_host._rng.seed = int(save_data.get("random_seed", 0))
	_host._rng.state = int(save_data.get("rng_state", 0))
	# 存档中的关卡状态；本地玩家固定为其中记录的过关斩将玩家稳定ID。
	var saved_conquest_state: Dictionary = (save_data.get("conquest_state", {}) as Dictionary).duplicate(true)
	_host.local_human_player_id = int(saved_conquest_state.get("player_id", 0))
	_host.default_player_count = 2
	CardInstance._next_uid = 1
	_host.state = GameState.new()
	# 恢复局的新对局ID；使用存档时间与回合数构造，不消耗已恢复的随机序列。
	_host.state.match_id = "%d-resume%d" % [Time.get_unix_time_from_system(), int(save_data.get("turn_number", 0))]
	_host.state.match_mode = IdentityRules.MODE_CONQUEST
	_host.ai_coordinator.reset_identity_observations()
	_host.state.random_seed = int(save_data.get("random_seed", 0))
	_host.state.deck_id = str(save_data.get("deck_id", _host.default_deck_id))
	# 本局锁定选项从存档恢复；菜单当前设置只影响下一次全新开局，控制全部角色开关保持实时读取。
	var saved_options: Dictionary = (save_data.get("match_options", {}) as Dictionary).duplicate(true)
	_host._all_character_selection_enabled = bool(saved_options.get("all_character_selection_enabled", false))
	_host._custom_character_assignment_enabled = false
	_host._customize_ai_characters_enabled = false
	_host._mulligan_limit = int(saved_options.get("mulligan_limit", 0))
	_host._ai_uses_mulligan_enabled = bool(saved_options.get("ai_uses_mulligan_enabled", false))
	_host._control_all_characters_enabled = _host.network_gateway != null and _host.network_gateway.mode == NetworkGateway.Mode.OFFLINE and _host.local_human_player_id >= 0 and GameSettings.control_all_characters_enabled
	saved_options["control_all_characters_enabled"] = _host._control_all_characters_enabled
	_host._primary_offline_human_player_id = _host.local_human_player_id
	_host._offline_manually_controlled_player_id = -1
	_host._character_replacement_count = int(saved_options.get("character_replacement_count", 0))
	_host._character_candidate_count = int(saved_options.get("character_candidate_count", GameSettings.DEFAULT_CONQUEST_CHARACTER_CANDIDATE_COUNT))
	_host.character_candidate_count = _host._character_candidate_count
	_host.state.match_options = saved_options
	if _host.opportunity_system != null:
		_host.opportunity_system.configure(_host, _host.state, _host._rng, true, false)
	# 阿哈时刻组件与请机会组件同等对待，必须在恢复流程里重配一次：
	# 上方 _teardown_previous_match_runtime() 会调用本组件的 shutdown()，把 _enabled 置为 false 并解绑旧对局状态；
	# 若恢复路径不重新 configure，本局剩余全程都会卡在 _can_trigger_now() 的 _enabled 门禁上，
	# 表现为“场上明明有欢愉技却整轮都不触发阿哈时刻”。
	# 参数与普通开局保持一致（enabled 固定 true，代表该组件对所有模式生效）。
	if _host.ahha_moment_system != null:
		_host.ahha_moment_system.configure(_host, _host.state, _host._rng, true)
	_host._rebuild_match_rule_services_and_root_event()
	_host.character_selection = CharacterSelectionService.new()
	_host.wheel_duel_selection = null
	_host.conquest_mode = ConquestModeService.new()
	_host.ai_character_adjustment = AICharacterAdjustmentService.new()
	_host.starting_hand_mulligan = StartingHandMulliganService.new()
	_host._reset_per_match_progress_state()
	# 恢复双方角色与全部牌区；玩家保持一号位真人，其余角色重新登记基础AI策略。
	# 存档中实际安装的技能ID；读档后只装配这些技能，使存档前后“身上有哪些技能”完全一致。
	# 缺少该字段的旧存档不写入任何条目，装配入口据此按武将完整装配（等价于改动前的行为）。
	var saved_installed_skill_ids_by_player: Dictionary = {}
	for player_data_variant: Variant in save_data.get("players", []) as Array:
		var restored_player: PlayerState = PlayerState.from_authoritative_dict(player_data_variant as Dictionary)
		_host.state.players.append(restored_player)
		# 该玩家的技能记录；只有显式写出字段的存档参与裁剪，旧存档保持完整装配。
		var player_data: Dictionary = player_data_variant as Dictionary
		if player_data.has("installed_skill_ids"):
			saved_installed_skill_ids_by_player[restored_player.player_id] = (player_data.get("installed_skill_ids", []) as Array).duplicate()
		if restored_player.player_id != _host.local_human_player_id:
			_host.ai_coordinator.register_basic_ai(restored_player.player_id)
	for card_data_variant: Variant in save_data.get("draw_pile", []) as Array:
		_host.state.draw_pile.append(CardInstance.from_dict(card_data_variant as Dictionary))
	for card_data_variant: Variant in save_data.get("discard_pile", []) as Array:
		_host.state.discard_pile.append(CardInstance.from_dict(card_data_variant as Dictionary))
	# 实体UID游标下限；from_dict 已按最大恢复UID推进，此处只兜底保证新实体不与存档实体碰撞。
	CardInstance._next_uid = maxi(CardInstance._next_uid, int(save_data.get("card_next_uid", 1)))
	_host.state.conquest_state = saved_conquest_state
	_host.conquest_mode.restore(_host.state, _host._rng)
	_host.state.round_number = int(save_data.get("round_number", 0))
	_host.state.turn_number = int(save_data.get("turn_number", 0))
	_host.state.action_sequence = int(save_data.get("action_sequence", 0))
	# 手牌限时视为到期表；键为实体UID，var_to_str 保留整数键，逐项转换只为防御外部构造的字符串键。
	_host._hand_view_as_turn_expiries.clear()
	var saved_expiries: Dictionary = save_data.get("hand_view_as_turn_expiries", {}) as Dictionary
	for card_uid_variant: Variant in saved_expiries.keys():
		_host._hand_view_as_turn_expiries[int(card_uid_variant)] = (saved_expiries[card_uid_variant] as Dictionary).duplicate(true)
	# 恢复回合与阶段游标；额外回合链、额外出牌阶段、阶段生命周期与本回合用牌记录全部回到捕获时刻。
	_restore_conquest_turn_flow_state(save_data.get("turn_flow", {}) as Dictionary)
	_host._record_runtime_event("identity.start", "mode", {"player_count":_host.state.players.size(), "seed":_host.state.random_seed, "mode":_host.state.match_mode, "resumed_from_save":true})
	# 重新安装武将固有技能与模式技能（按存档记录的实际技能集合裁剪），再补装存档中的获得技能与临时技能，
	# 最后回写全部技能内部状态。
	_host._install_all_character_skills(saved_installed_skill_ids_by_player)
	for restored_player: PlayerState in _host.state.players:
		_reinstall_saved_runtime_skills(restored_player)
	_apply_skill_runtime_states(save_data.get("skill_runtime_states", {}) as Dictionary)
	# 恢复类型与行动角色；turn_start 从下一回合开始，play_phase 由同一角色继续进行中的出牌阶段。
	var resume_kind: String = str(save_data.get("resume_kind", "turn_start"))
	var acting_player_id: int = int(save_data.get("next_turn_player_id", _host.local_human_player_id))
	if resume_kind == "play_phase":
		_host.add_log("继续上次的过关斩将：第%d关，第%d轮，第%d回合的出牌阶段。" % [_host.conquest_mode.get_level(), maxi(_host.state.round_number, 1), _host.state.turn_number])
		_host.state.current_player_id = acting_player_id
		_host.state.current_phase = "play"
		_host.state.phase_index = int(save_data.get("phase_index", 3))
		# 读档进入出牌阶段同样是一次阶段入口：必须清空轮回节额度并颁发新的实例号。
		# 原先该分支直接写 current_phase = "play" 而不重置，会让上一会话的额度被沿用，造成“过度限制”。
		_host._note_play_phase_entered(acting_player_id)
		# 新的回合运行时父事件；旧事件ID属于上一次会话，恢复的阶段生命周期End/After改挂到本事件。
		_host._current_turn_event_id = _host._record_runtime_event("phase", "turn", {"player_id":acting_player_id, "turn_number":_host.state.turn_number, "round_number":_host.state.round_number, "resumed_from_save":true})
		_remap_restored_phase_lifecycle_parents(_host._current_turn_event_id)
		_host._emit_state()
		# 重建常驻出牌询问并按当前操作者继续；真人等待输入，AI角色由统一安全出口重新调度。
		_host._begin_play_choice(acting_player_id)
		_host._emit_state()
		_host._ensure_ai_progress_after_resolution()
		return true
	_host.add_log("继续上次的过关斩将：第%d关，第%d轮，第%d回合。" % [_host.conquest_mode.get_level(), maxi(_host.state.round_number, 1), _host.state.turn_number + 1])
	# 恢复完成后的过渡阶段；与普通开局的回合前窗口保持同名，避免快照短暂显示无效初始化阶段。
	_host.state.current_phase = "round_start"
	_host._emit_state()
	_host._start_turn(acting_player_id)
	return true


## 为一名恢复角色补装存档记录的获得技能与临时技能实例；固有技能已由统一安装入口创建，不会重复订阅。
## 本入口不改写 acquired_skills 或 temporary_skills 记录，存档中的剩余次数与到期轮数保持原值。
func _reinstall_saved_runtime_skills(player: PlayerState) -> void:
	if player == null:
		return
	# 当前玩家技能实例表；固有与模式技能在统一安装入口已经写入。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player.player_id, {}) as Dictionary
	# 待补装技能实例键；获得技能与临时技能共用同一运行时容器，同一实例键只安装一次。
	# 键是实例键而非技能ID：同名技能的多份实例各有独立记录，必须逐份补装，否则读档后只剩首实例。
	var runtime_skill_ids: Array[String] = []
	for skill_id_variant: Variant in player.acquired_skills.keys():
		runtime_skill_ids.append(str(skill_id_variant))
	for skill_id_variant: Variant in player.temporary_skills.keys():
		# 当前临时技能实例键；已在获得技能列表中时不重复登记。
		var temporary_skill_id: String = str(skill_id_variant)
		if not runtime_skill_ids.has(temporary_skill_id):
			runtime_skill_ids.append(temporary_skill_id)
	for skill_id: String in runtime_skill_ids:
		if player_skills.has(skill_id):
			continue
		# 还原后的技能ID；记录里的 skill_id 字段是权威来源，旧存档缺失该字段时回落到实例键还原结果。
		var restored_base_skill_id: String = str((player.acquired_skills.get(skill_id, {}) as Dictionary).get("skill_id", ""))
		if restored_base_skill_id.is_empty():
			restored_base_skill_id = str((player.temporary_skills.get(skill_id, {}) as Dictionary).get("skill_id", ""))
		if restored_base_skill_id.is_empty():
			restored_base_skill_id = SkillDefinition.base_skill_id_of(skill_id)
		# 新技能运行时实例；目录缺失或领袖技一律跳过，对应存档记录保留但不产生实例。
		var skill: SkillDefinition = GameDatabase.create_skill(restored_base_skill_id)
		if skill == null or skill.leader_skill:
			continue
		# 按存档实例键安装：首实例键即技能ID，序号实例保持原有编号，读档后额度与配置仍能对上。
		skill.set_instance_key(skill_id)
		skill.bind(_host, player.player_id)
		player_skills[skill_id] = skill
		skill.install()
	_host.skill_instances_by_player[player.player_id] = player_skills
	# 读档补装获得/临时技能同样可能带来「武将牌始终背面向上」类锁定规则，因此在映射赋值后统一落实。
	_host.enforce_face_down_lock(player.player_id)


## 从存档回填全部回合与阶段游标；额外回合链与额外出牌阶段的进度借此跨会话保留。
## 玩家ID键的字典统一经过整数键转换，防御外部工具以字符串键改写存档。
func _restore_conquest_turn_flow_state(turn_flow: Dictionary) -> void:
	_host._turn_order.restore(turn_flow)
	_host._extra_play_phase_counts = _to_int_keyed_dictionary(turn_flow.get("extra_play_phase_counts", {}) as Dictionary)
	_host._extra_play_phase_returns_to_finish = _to_int_keyed_dictionary(turn_flow.get("extra_play_phase_returns_to_finish", {}) as Dictionary)
	_host._extra_play_phase_return_points = _to_int_keyed_dictionary(turn_flow.get("extra_play_phase_return_points", {}) as Dictionary)
	_host._active_extra_play_phase_context = (turn_flow.get("active_extra_play_phase_context", {}) as Dictionary).duplicate(true)
	_host._main_phase_play_conversions = _to_int_keyed_dictionary(turn_flow.get("main_phase_play_conversions", {}) as Dictionary)
	_host._active_converted_play_phase_context = (turn_flow.get("active_converted_play_phase_context", {}) as Dictionary).duplicate(true)
	_host._started_phase_lifecycles = (turn_flow.get("started_phase_lifecycles", {}) as Dictionary).duplicate(true)
	_host._cards_used_this_turn_by_player = _to_int_keyed_dictionary(turn_flow.get("cards_used_this_turn_by_player", {}) as Dictionary)
	# 出牌阶段实例号随存档恢复；缺失（旧存档）按0处理，服务侧随即由首个阶段入口重新颁发，不会误清空。
	_host._play_phase_scope_sequence = maxi(int(turn_flow.get("play_phase_scope_sequence", 0)), 0)


## 把任意来源字典的键统一转换为整数玩家ID；容器值深复制，标量值原样保留。
func _to_int_keyed_dictionary(source: Dictionary) -> Dictionary:
	# 转换结果；键冲突时后写入项覆盖，正常存档不会同时存在同值的整数键与字符串键。
	var result: Dictionary = {}
	for key_variant: Variant in source.keys():
		# 当前条目值；数组与字典深复制，防止恢复后的运行时与存档字典共享容器。
		var value: Variant = source[key_variant]
		if value is Dictionary:
			result[int(key_variant)] = (value as Dictionary).duplicate(true)
		elif value is Array:
			result[int(key_variant)] = (value as Array).duplicate(true)
		else:
			result[int(key_variant)] = value
	return result


## 把恢复的阶段生命周期游标重新挂到新建的回合运行时事件；旧父事件ID属于上一次会话不再有效。
func _remap_restored_phase_lifecycle_parents(new_parent_event_id: int) -> void:
	for lifecycle_key_variant: Variant in _host._started_phase_lifecycles.keys():
		# 当前生命周期记录；只更新父事件ID，状态游标与阶段数据保持存档原值。
		var lifecycle: Dictionary = _host._started_phase_lifecycles[lifecycle_key_variant] as Dictionary
		lifecycle["parent_event_id"] = new_parent_event_id
		_host._started_phase_lifecycles[lifecycle_key_variant] = lifecycle
