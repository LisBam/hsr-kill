extends RefCounted

## 额外出牌、摸牌与弃牌阶段的请求、插入及回到原阶段的规则。复用标准阶段生命周期。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 将指定存活角色加入额外完整回合队列；技能侧应通过 `who.addPhase()` 调用本端口。
func add_phase(player_id: int, reason: String = "", allow_out_of_game: bool = false) -> bool:
	if not _host._turn_order.enqueue(_host.state, player_id, allow_out_of_game):
		return false
	# 此处只发布已受理的登记；真正执行前仍需复核角色是否在场。
	var player: PlayerState = _host.state.get_player(player_id)
	_host.add_log("%s获得了一个额外的回合。" % _host.format_player_state_log_name(player))
	return true


## 将当前角色本回合尚未执行的四个主要阶段直接转换为出牌阶段；转换不产生跳过时机，也不登记额外阶段。
func convert_current_turn_main_phases_to_play(player_id: int, reason: String = "") -> bool:
	# 阶段转换角色；只允许当前回合仍存活在场的角色在结束阶段前建立本回合转换规则。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or player.out_of_game or _host.state.game_over or _host.state.current_player_id != player_id or _get_effective_rule_phase() == "finish":
		return false
	# 转换阶段集合；复制统一主要阶段目录，避免技能侧维护判定、摸牌、出牌、弃牌四份硬编码。
	var converted_phases: Array[String] = RuleTimingCatalog.MAIN_PHASES.duplicate()
	_host._main_phase_play_conversions[player_id] = converted_phases
	# 转换原因只进入可回放运行时事件，不输出“跳过”或“额外阶段”日志，避免混淆阶段定义。
	_host._record_runtime_event("mainPhaseConversion", "phase", {"player_id":player_id, "target_phase":"play", "reason":reason}, {"converted_phases":converted_phases.duplicate()}, _host._current_turn_event_id)
	return true


## 判断指定原主要阶段是否在当前回合被直接转换为出牌阶段；普通出牌阶段本身无需特殊调度上下文。
func _is_main_phase_converted_to_play(player_id: int, phase_name: String) -> bool:
	if not RuleTimingCatalog.is_main_phase(phase_name):
		return false
	return (_host._main_phase_play_conversions.get(player_id, []) as Array).has(phase_name)


## 返回指定角色当前能否排队额外出牌阶段；阶段必须仍属于该角色的当前回合或其正在执行的额外弃牌阶段。
func can_add_play_phase(player_id: int) -> bool:
	# 获得阶段的角色；失效、阵亡、离场或终局后都不能继续加入阶段队列。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or player.out_of_game or _host.state.game_over or _host.state.current_player_id != player_id:
		return false
	# 当前回合在结束阶段前均可登记后续出牌阶段；实际执行点由现有阶段流程统一消费。
	return _get_effective_rule_phase() in ["start", "judgment", "draw", "play", "discard", "finish"]


## 为指定角色排队一个额外出牌阶段；当前角色可在出牌阶段或弃牌阶段触发点登记。
func add_play_phase(player_id: int, reason: String = "") -> bool:
	# 获得额外出牌阶段的角色；公开查询统一处理存活、离场、终局、回合归属与阶段边界。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if not can_add_play_phase(player_id):
		return false
	_host._extra_play_phase_counts[player_id] = int(_host._extra_play_phase_counts.get(player_id, 0)) + 1
	# 当前规则阶段；普通选择会把公开阶段临时写为choice，因此必须读取选择保存的resume_phase才能保留真实插入点。
	var source_phase: String = _get_effective_rule_phase()
	# 本次额外出牌阶段的明确后继；额外阶段内再次获得阶段时继承当前阶段原本的最终去向。
	var return_point: String = _resolve_extra_play_phase_return_point(source_phase)
	# 当前角色的后继队列；与次数队列保持一一对应，多个额外阶段可以拥有不同的最终去向。
	var return_points: Array = (_host._extra_play_phase_return_points.get(player_id, []) as Array).duplicate()
	return_points.append(return_point)
	_host._extra_play_phase_return_points[player_id] = return_points
	# 弃牌阶段获得的额外出牌阶段完成后直接进入结束阶段，不能再次执行一个普通弃牌阶段。
	if return_point == "finish":
		_host._extra_play_phase_returns_to_finish[player_id] = true
	_host.add_log("%s获得了一个额外的出牌阶段。" % _host.format_player_state_log_name(player))
	return true


## 执行一个可属于非当前回合角色的独立额外出牌阶段；阶段结束后通过稳定技能上下文交回创建者。
func request_extra_play_phase(player_id: int, source_id: int, reason: String, completion_context: Dictionary) -> bool:
	if _host.state == null or _host.state.game_over or not _host._active_independent_play_phase.is_empty():
		return false
	# 阶段角色；死亡或离场角色不能获得新的独立出牌阶段。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 原回合角色；独立阶段完成后必须恢复其结束阶段，而不是按阶段角色座次推进正常下家。
	var original_player_id: int = _host.state.current_player_id
	# 原公开阶段；通常为finish，仍完整保存以支持其他可复用规则入口。
	var original_phase: String = _host.state.current_phase
	# 原阶段索引；恢复后界面与阶段守卫继续使用原回合位置。
	var original_phase_index: int = _host.state.phase_index
	_host._active_independent_play_phase = {
		"phase_id":_host._next_inserted_phase_id,
		"player_id":player_id,
		"source_id":source_id,
		"reason":reason,
		"parent_event_id":_host.state.current_event_id,
		"completion_context":completion_context.duplicate(true),
		"original_player_id":original_player_id,
		"original_phase":original_phase,
		"original_phase_index":original_phase_index,
		"original_ai_action_count":_host._ai_actions_this_turn,
	}
	_host._next_inserted_phase_id += 1
	# 新阶段使用独立AI行动额度；递增驱动令牌会令旧角色尚未执行的异步动作安全失效。
	_host._ai_drive_token += 1
	_host._ai_actions_this_turn = 0
	_host.state.current_player_id = player_id
	_start_independent_extra_play_phase()
	return true


## 建立独立额外出牌阶段的完整phaseUse生命周期，并复用普通出牌合法性、界面与AI入口。
func _start_independent_extra_play_phase(change_completed: bool = false) -> void:
	if _host._active_independent_play_phase.is_empty() or _host.state == null or _host.state.game_over:
		return
	# 阶段角色ID；活动上下文是唯一来源，不能从原回合角色推断。
	var player_id: int = int(_host._active_independent_play_phase.get("player_id", -1))
	# 阶段角色状态；等待开始期间失效时直接结束本阶段并恢复原回合。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		_complete_active_independent_play_phase(true)
		return
	# 阶段来源角色；用于phaseChange与完成日志追溯技能效果来源。
	var source_id: int = int(_host._active_independent_play_phase.get("source_id", -1))
	# 前一公开阶段；通常是发动者的结束阶段。
	var previous_phase: String = _host.state.current_phase
	if not change_completed:
		_host._change_phase_then("phaseChange", player_id, source_id, player_id, {"from_phase":previous_phase, "to_phase":"play", "extra_phase":true, "independent_phase":true}, int(_host._active_independent_play_phase.get("parent_event_id", -1)), Callable(self, "_start_independent_extra_play_phase").bind(true))
		return
	_host.state.current_phase = "play"
	_host.state.phase_index = 3
	# 【杀】次数与阶段级用牌历史均按新的独立出牌阶段重新计算。
	player.slash_count = 0
	player.play_phase_card_use_history.clear()
	player.play_phase_card_use_limit_exempt_history.clear()
	# 独立额外出牌阶段同样是新的阶段实例；唯一的阶段重置入口负责清空轮回节额度并颁发实例号。
	_note_play_phase_entered(player_id)
	_host._record_runtime_event("phaseUse", "phase", {"player_id":player_id, "extra_phase":true, "independent_phase":true}, {}, int(_host._active_independent_play_phase.get("parent_event_id", -1)))
	_host._begin_phase_lifecycle("phaseUse", player_id, {"turn_number":_host.state.turn_number, "extra_phase":true, "independent_phase":true}, int(_host._active_independent_play_phase.get("parent_event_id", -1)), Callable(_host, "_resume_play_phase_body").bind(player_id), Callable(self, "_complete_active_independent_play_phase").bind(true))


## 完成或中断独立额外出牌阶段，恢复原回合展示并把控制权交回创建技能。
func _complete_active_independent_play_phase(interrupted: bool = false) -> void:
	if _host._active_independent_play_phase.is_empty():
		return
	# 已完成阶段快照；先清空活动字段，允许技能回调继续创建下一项独立阶段。
	var completed_phase: Dictionary = _host._active_independent_play_phase.duplicate(true)
	_host._active_independent_play_phase.clear()
	# 阶段角色ID；用于清理尚未完成的生命周期键和旧出牌请求。
	var player_id: int = int(completed_phase.get("player_id", -1))
	_host._cancel_active_play_choice("independent_extra_play_phase_complete")
	_host._started_phase_lifecycles.erase("%d:phaseUse" % player_id)
	_host._active_extra_play_phase_context.clear()
	_host._extra_play_phase_counts.erase(player_id)
	_host._extra_play_phase_return_points.erase(player_id)
	_host._extra_play_phase_returns_to_finish.erase(player_id)
	# 原回合角色与阶段；恢复发生在技能回调前，使后续额外弃牌或出牌阶段拥有正确父流程。
	var original_player_id: int = int(completed_phase.get("original_player_id", -1))
	_host.state.current_player_id = original_player_id
	_host.state.current_phase = str(completed_phase.get("original_phase", "finish"))
	_host.state.phase_index = int(completed_phase.get("original_phase_index", 5))
	_host._ai_actions_this_turn = int(completed_phase.get("original_ai_action_count", 0))
	_host._ai_drive_token += 1
	# 创建阶段的技能上下文；缺失或换将失效时只恢复原回合，不调用旧实例。
	var completion_context: Dictionary = completed_phase.get("completion_context", {}) as Dictionary
	# 回调技能持有者ID；与阶段角色相互独立。
	var skill_owner_id: int = int(completion_context.get("skill_owner_id", -1))
	# 回调技能稳定ID；空值表示纯系统阶段。
	var skill_id: String = str(completion_context.get("skill_id", ""))
	# 当前运行时技能实例；武将代次不一致时安全跳过。
	var skill: SkillDefinition = _host.get_skill_instance(skill_owner_id, skill_id)
	if skill != null and skill.matches_character_generation(int(completion_context.get("skill_character_generation", -1))) and skill.can_use_effect(bool(completion_context.get("locked_skill_segment", false))):
		# 阶段是否因角色死亡、离场或取消被中断；技能可按业务需要读取但不能改写核心阶段状态。
		var stable_completion_context: Dictionary = completion_context.duplicate(true)
		stable_completion_context["phase_interrupted"] = interrupted
		skill.continue_extra_phase(stable_completion_context)
	_host._emit_state()
	# 技能回调可能登记“然后”步骤或下一项阶段；统一管线和回合尾部守卫会按顺序继续。
	_host._resume_settlement_pipeline()
	# 原回合角色在独立阶段期间死亡或离场时，恢复后必须从其真实回合中断入口推进。
	var original_player: PlayerState = _host.state.get_player(original_player_id) if _host.state != null else null
	if original_player != null and _host.state.current_player_id == original_player_id and (not original_player.alive or original_player.out_of_game) and _host._active_independent_play_phase.is_empty():
		if original_player.out_of_game:
			_host._advance_after_current_player_out_of_game(original_player_id)
		else:
			_host._advance_after_current_player_death(original_player_id)


## 返回选择窗口背后的真实规则阶段；没有普通选择时直接返回当前阶段，避免业务代码依赖临时choice展示状态。
func _get_effective_rule_phase() -> String:
	if _host.state == null:
		return ""
	if _host.state.current_phase == "choice" and not _host._pending_card_choice.is_empty():
		return str(_host._pending_card_choice.get("resume_phase", ""))
	return _host.state.current_phase


## 判断当前是否为指定玩家自己的出牌阶段；读取选择窗口背后的真实规则阶段。
## 供轮回技额度登记等业务代码使用：嵌套选择期间公开阶段会临时写成choice，裸比较会整条漏记额度。
func is_play_phase_of(player_id: int) -> bool:
	return _host.state != null and _host.state.current_player_id == player_id and _get_effective_rule_phase() == "play"


## 返回当前出牌阶段实例号；仅供状态服务判断既有额度是否仍属于本阶段，不参与任何结算顺序。
func get_play_phase_scope_id() -> int:
	return _host._play_phase_scope_sequence


## 进入任意出牌阶段时唯一的重置入口；所有阶段入口只能调用本函数，不得直接调用轮回状态服务。
## 递增实例号后再交给服务：即使某个阶段入口漏调本函数，实例号错配也会让旧额度自动失效。
func _note_play_phase_entered(player_id: int) -> void:
	_host._play_phase_scope_sequence += 1
	if _host.reincarnation_skill_service != null:
		_host.reincarnation_skill_service.on_play_phase_started(player_id, _host._play_phase_scope_sequence)


## 根据额外阶段的插入位置确定结束后继；额外出牌阶段内继续插入时继承当前活动阶段的既定后继。
func _resolve_extra_play_phase_return_point(source_phase: String) -> String:
	if source_phase == "play" and not _host._active_extra_play_phase_context.is_empty():
		return str(_host._active_extra_play_phase_context.get("return_point", "discard"))
	if source_phase == "play" and not _host._active_converted_play_phase_context.is_empty():
		return str(_host._active_converted_play_phase_context.get("return_point", "discard"))
	if source_phase == "play" and not _host._active_independent_play_phase.is_empty():
		return "independent_complete"
	if source_phase == "discard":
		return "finish"
	if source_phase == "finish":
		return "turn_complete"
	return "discard"


## 消费指定角色队首的一个额外出牌阶段，并把其稳定后继写入当前活动上下文。
func _consume_extra_play_phase(player_id: int) -> bool:
	# 当前等待次数；次数与后继队列同时递减，任一缺失时使用标准弃牌后继完成防御性收口。
	var pending_count: int = int(_host._extra_play_phase_counts.get(player_id, 0))
	if pending_count <= 0:
		return false
	if pending_count == 1:
		_host._extra_play_phase_counts.erase(player_id)
	else:
		_host._extra_play_phase_counts[player_id] = pending_count - 1
	# 当前角色后继队列；队首对应本次即将开始的额外出牌阶段。
	var return_points: Array = (_host._extra_play_phase_return_points.get(player_id, []) as Array).duplicate()
	# 本次阶段结束后的稳定去向；异常旧状态默认进入弃牌阶段，保持原有行为。
	var return_point: String = str(return_points.pop_front()) if not return_points.is_empty() else "discard"
	if return_points.is_empty():
		_host._extra_play_phase_return_points.erase(player_id)
	else:
		_host._extra_play_phase_return_points[player_id] = return_points
	# 兼容标记只反映尚未消费的弃牌阶段插入项；真实调度始终读取当前活动上下文与后继队列。
	var has_finish_return: bool = return_point == "finish" or return_points.has("finish")
	if has_finish_return:
		_host._extra_play_phase_returns_to_finish[player_id] = true
	else:
		_host._extra_play_phase_returns_to_finish.erase(player_id)
	_host._active_extra_play_phase_context = {"player_id":player_id, "return_point":return_point}
	return true


## 执行一个由技能插入的额外弃牌阶段；阶段开始、弃牌选择和完成回调都经过统一时机与选择协议。
func request_extra_discard_phase(player_id: int, source_id: int, reason: String, completion_context: Dictionary) -> bool:
	if _host.state == null or _host.state.game_over or not _host._active_extra_discard_phase.is_empty():
		return false
	# 阶段角色；死亡或离场角色不能建立新的额外弃牌阶段。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 阶段完成上下文；技能归属使用独立字段，避免本阶段的系统弃牌选择被提前交给技能恢复入口。
	_host._active_extra_discard_phase = {
		"phase_id":_host._next_inserted_phase_id,
		"player_id":player_id,
		"source_id":source_id,
		"reason":reason,
		"parent_event_id":_host.state.current_event_id,
		"completion_context":completion_context.duplicate(true),
		"status":"begin_before",
	}
	_host._next_inserted_phase_id += 1
	# 额外阶段使用独立生命周期键，不覆盖相同角色尚在等待的普通弃牌阶段。
	_host._active_extra_discard_phase["lifecycle_scope"] = ":extra:%d" % int(_host._active_extra_discard_phase.phase_id)
	# 阶段前置参数；来源角色与原父事件完整保留。
	var phase_data: Dictionary = {"turn_number":_host.state.turn_number, "extra_phase":true, "reason":reason}
	# 专属服务只负责窗口，主体仍使用统一的手牌上限与弃牌选择接口。
	var phase_service: RefCounted = _host.PHASE_LIFECYCLE_SERVICE_SCRIPT.new(_host)
	return phase_service.begin("phaseDiscard", player_id, phase_data, int(_host._active_extra_discard_phase.get("parent_event_id", -1)), Callable(self, "_begin_active_extra_discard_body"), Callable(self, "_cancel_active_extra_discard_phase"), str(_host._active_extra_discard_phase.lifecycle_scope), source_id)


## 额外弃牌Before和Begin均完成后才计算主体；不靠公开阶段恢复入口猜测。
func _begin_active_extra_discard_body() -> void:
	if _host._active_extra_discard_phase.is_empty():
		return
	_host._active_extra_discard_phase["status"] = "body"
	_continue_active_extra_discard_phase_body()


## 取消未进入主体的额外阶段；不发放以完整阶段为条件的技能收益。
func _cancel_active_extra_discard_phase() -> void:
	_host._active_extra_discard_phase.clear()
	_host._resume_settlement_pipeline()


## 在额外弃牌阶段开始时机全部恢复后计算弃牌数量，并在需要时创建强制手牌选择。
func _continue_active_extra_discard_phase_body() -> void:
	if _host._active_extra_discard_phase.is_empty() or _host.has_pending_card_choice():
		return
	# 阶段角色；等待触发期间死亡或离场时不再移动牌，但仍安全结束已经进入Begin的阶段。
	var player_id: int = int(_host._active_extra_discard_phase.get("player_id", -1))
	# 阶段角色状态；用于复核存活、在场和当前实际手牌上限。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		_finish_active_extra_discard_phase()
		return
	# 额外弃牌必须读取独立作用域，主阶段可能还在等待自己的询问。
	var discard_count: int = _host.PHASE_LIFECYCLE_SERVICE_SCRIPT.discard_count_for(_host._started_phase_lifecycles, player, str(_host._active_extra_discard_phase.lifecycle_scope))
	if discard_count <= 0:
		_finish_active_extra_discard_phase()
		return
	# 自身普通手牌候选；装备、判定区与木牛“粮”都不属于弃牌阶段的手牌上限弃置。
	var candidates: Array[Dictionary] = _host._build_player_zone_candidates(player_id, player_id, true, false, false)
	# 系统恢复上下文；完成技能信息保存在活动阶段字典，不进入普通技能选择分流。
	var context: Dictionary = {"kind":"extra_discard_phase", "player_id":player_id, "discard_count":discard_count}
	_host._active_extra_discard_phase["status"] = "discard_choice"
	# 已同步取得的弃牌实体 UID；人类等待请求时为空，AI或零延迟恢复时可直接进入弃置流程。
	var selected_uids: Array[int] = _host.request_card_choice(player_id, "额外弃牌阶段", "请选择%d张手牌弃置" % discard_count, candidates, discard_count, discard_count, false, context)
	if _host.has_pending_card_choice():
		return
	_continue_extra_discard_phase_choice(context, selected_uids)


## 恢复额外弃牌阶段的强制选牌；只弃置仍在本人普通手牌区中的合法实体。
func _continue_extra_discard_phase_choice(context: Dictionary, selected_uids: Array[int]) -> void:
	if _host._active_extra_discard_phase.is_empty() or int(context.get("player_id", -1)) != int(_host._active_extra_discard_phase.get("player_id", -1)):
		return
	# 阶段角色 ID；每张牌继续通过公开手牌弃置端口复核等待期间区域变化。
	var player_id: int = int(context.get("player_id", -1))
	# 原额外阶段身份；子效果插入其他阶段后仍只收尾创建此请求的实例。
	var phase_id: int = int(_host._active_extra_discard_phase.get("phase_id", -1))
	_host.run_rule_sequence([
		func(sequence: RuleStepSequence) -> void: sequence.effect_result = _host.begin_discard_cards(player_id, selected_uids, ["hand"], player_id, "extra_discard_phase"),
		func(_sequence: RuleStepSequence) -> void:
			if int(_host._active_extra_discard_phase.get("phase_id", -2)) != phase_id:
				return
			_host.add_log("%s在额外弃牌阶段完成弃置。" % _host.format_player_log_name(player_id))
			_finish_active_extra_discard_phase(),
	])


## 依次完成额外弃牌阶段的End与After；任一时机创建选择时保存状态并等待统一恢复入口继续。
func _finish_active_extra_discard_phase() -> void:
	if _host._active_extra_discard_phase.is_empty():
		return
	_host._active_extra_discard_phase["status"] = "ending"
	# 阶段角色与独立实例范围；相同角色的普通阶段继续保留自己的生命周期。
	var player_id: int = int(_host._active_extra_discard_phase.get("player_id", -1))
	# 统一收尾服务；结束窗口顺序、重复调用与预算让步不再由阶段单独实现。
	var phase_service: RefCounted = _host.PHASE_LIFECYCLE_SERVICE_SCRIPT.new(_host)
	phase_service.complete("phaseDiscard", player_id, {"turn_number":_host.state.turn_number, "extra_phase":true, "reason":str(_host._active_extra_discard_phase.get("reason", ""))}, int(_host._active_extra_discard_phase.get("parent_event_id", -1)), Callable(self, "_complete_active_extra_discard_phase"), str(_host._active_extra_discard_phase.get("lifecycle_scope", "")))


## 完成额外弃牌阶段并把控制权交回创建它的技能实例；阶段字典先清空以允许回调继续创建新阶段。
func _complete_active_extra_discard_phase() -> void:
	if _host._active_extra_discard_phase.is_empty():
		return
	# 稳定完成上下文；先复制再清空，避免技能回调重入时覆盖仍在读取的字典。
	var completed_phase: Dictionary = _host._active_extra_discard_phase.duplicate(true)
	_host._active_extra_discard_phase.clear()
	# 创建阶段的技能上下文；缺失技能表示纯系统调用，只需结束阶段而不执行额外效果。
	var completion_context: Dictionary = completed_phase.get("completion_context", {}) as Dictionary
	# 完成回调的技能持有者 ID；用于从权威运行时技能表定位唯一实例。
	var skill_owner_id: int = int(completion_context.get("skill_owner_id", -1))
	# 完成回调的稳定技能 ID；空值表示创建者不需要接收阶段完成通知。
	var skill_id: String = str(completion_context.get("skill_id", ""))
	# 接收额外阶段完成回调的运行时技能实例；实例失效时安全跳过回调。
	var skill: SkillDefinition = _host.get_skill_instance(skill_owner_id, skill_id)
	if skill != null and skill.matches_character_generation(int(completion_context.get("skill_character_generation", -1))) and skill.can_use_effect(bool(completion_context.get("locked_skill_segment", false))):
		skill.continue_extra_phase(completion_context)
	# 回调可能登记下一项阶段或技能“然后”步骤；全部活动项排空后才允许结束阶段继续收尾。
	_host._resume_settlement_pipeline()


## 执行一个由技能插入的额外摸牌阶段；阶段开始、数量窗口、摸牌与完成回调都经过统一时机协议。
##
## 与额外出牌阶段同构：本阶段会把公开阶段与阶段角色切换为获得阶段者，完成后再完整恢复原回合展示，
## 因为 phaseDraw 的窗口、日志与动画都需要正确的阶段归属。
## 与额外弃牌阶段的差异：本阶段使用实例范围生命周期，避免与该角色仍在等待的普通摸牌阶段互相覆盖。
## 完成契约：**无论阶段正常结束还是被 Before 取消**，创建技能都会收到 continue_extra_phase 回调，
## 并在上下文里读到 phase_interrupted 标记；“摸牌→出牌→弃牌”这类多段阶段链因此不会因为一次取消而永久停摆。
func request_extra_draw_phase(player_id: int, source_id: int, reason: String, completion_context: Dictionary) -> bool:
	if _host.state == null or _host.state.game_over or not _host._active_extra_draw_phase.is_empty():
		return false
	# 阶段角色；死亡或离场角色不能获得新的额外摸牌阶段。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 原回合角色；独立阶段完成后必须恢复其回合展示，而不是按阶段角色座次推进正常下家。
	var original_player_id: int = _host.state.current_player_id
	# 原公开阶段；通常为回合开始的准备阶段，仍完整保存以支持其他可复用规则入口。
	var original_phase: String = _host.state.current_phase
	# 原阶段索引；恢复后界面与阶段守卫继续使用原回合位置。
	var original_phase_index: int = _host.state.phase_index
	_host._active_extra_draw_phase = {
		"phase_id":_host._next_inserted_phase_id,
		"player_id":player_id,
		"source_id":source_id,
		"reason":reason,
		"parent_event_id":_host.state.current_event_id,
		"completion_context":completion_context.duplicate(true),
		"original_player_id":original_player_id,
		"original_phase":original_phase,
		"original_phase_index":original_phase_index,
		"original_ai_action_count":_host._ai_actions_this_turn,
		"interrupted":false,
		"status":"begin_before",
	}
	_host._next_inserted_phase_id += 1
	# 额外阶段使用独立生命周期键，不覆盖相同角色尚在等待的普通摸牌阶段。
	_host._active_extra_draw_phase["lifecycle_scope"] = ":extra:%d" % int(_host._active_extra_draw_phase.phase_id)
	# 新阶段使用独立AI行动额度；递增驱动令牌会令旧角色尚未执行的异步动作安全失效（与额外出牌阶段一致）。
	_host._ai_drive_token += 1
	_host._ai_actions_this_turn = 0
	_host.state.current_player_id = player_id
	_start_active_extra_draw_phase()
	return true


## 建立额外摸牌阶段的完整 phaseDraw 生命周期并复用标准摸牌数量窗口。
func _start_active_extra_draw_phase(change_completed: bool = false) -> void:
	if _host._active_extra_draw_phase.is_empty() or _host.state == null or _host.state.game_over:
		return
	# 阶段角色ID；活动上下文是唯一来源，不能从原回合角色推断。
	var player_id: int = int(_host._active_extra_draw_phase.get("player_id", -1))
	# 阶段角色状态；等待开始期间失效时直接结束本阶段并恢复原回合。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		_finish_active_extra_draw_phase()
		return
	# 阶段来源角色；用于phaseChange事件与阶段日志追溯技能效果来源。
	var source_id: int = int(_host._active_extra_draw_phase.get("source_id", -1))
	# 前一公开阶段；通常是原回合角色的回合开始阶段。
	var previous_phase: String = _host.state.current_phase
	if not change_completed:
		_host._change_phase_then("phaseChange", player_id, source_id, player_id, {"from_phase":previous_phase, "to_phase":"draw", "extra_phase":true, "independent_phase":true}, int(_host._active_extra_draw_phase.get("parent_event_id", -1)), Callable(self, "_start_active_extra_draw_phase").bind(true))
		return
	_host.state.current_phase = "draw"
	_host.state.phase_index = 2
	# 本阶段基础摸牌数；与标准摸牌阶段共用同一函数，因此机缘摸牌加成与2v2首回合口径完全一致。
	var base_draw_count: int = _host._get_phase_draw_base_count(player_id)
	_host._record_runtime_event("phaseDraw", "phase", {"player_id":player_id, "base_draw_count":base_draw_count, "extra_phase":true, "independent_phase":true}, {}, int(_host._active_extra_draw_phase.get("parent_event_id", -1)))
	# 有意不读取 skipped_phases：本阶段是技能插入的独立阶段，与既有额外出牌/额外弃牌阶段的口径一致，
	# “跳过摸牌阶段”类效果只作用于该角色自己回合内的普通摸牌阶段。
	_host._active_extra_draw_phase["status"] = "body"
	var phase_service: RefCounted = _host.PHASE_LIFECYCLE_SERVICE_SCRIPT.new(_host)
	phase_service.begin("phaseDraw", player_id, {"draw_count":base_draw_count, "turn_number":_host.state.turn_number, "extra_phase":true}, int(_host._active_extra_draw_phase.get("parent_event_id", -1)), Callable(self, "_begin_active_extra_draw_body"), Callable(self, "_cancel_active_extra_draw_phase"), str(_host._active_extra_draw_phase.get("lifecycle_scope", "")), source_id)


## 额外摸牌阶段的 Before 与 Begin 全部完成（且未被取消）后执行唯一一次摸牌。
func _begin_active_extra_draw_body() -> void:
	if _host._active_extra_draw_phase.is_empty():
		return
	_continue_active_extra_draw_phase_body()


## 在阶段主体内执行摸牌：数量窗口与摸牌共用同一服务，结束后进入统一收尾入口。
func _continue_active_extra_draw_phase_body() -> void:
	if _host._active_extra_draw_phase.is_empty():
		return
	# 阶段角色；等待触发期间死亡或离场时不再摸牌，但仍安全结束已经进入Begin的阶段。
	var player_id: int = int(_host._active_extra_draw_phase.get("player_id", -1))
	# 阶段角色状态；用于复核存活与在场。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		_finish_active_extra_draw_phase()
		return
	# 摸牌阶段数量窗口与主体共享同一服务；最终数量回读后只摸一次，获得牌时机也在其中派发。
	var phase_service: RefCounted = _host.PHASE_LIFECYCLE_SERVICE_SCRIPT.new(_host)
	phase_service.draw_phase(player_id, Callable(self, "_finish_active_extra_draw_phase"), str(_host._active_extra_draw_phase.get("lifecycle_scope", "")))


## Before 窗口取消额外摸牌阶段：本阶段没有摸到任何牌，但仍回调创建者结束它的阶段链。
func _cancel_active_extra_draw_phase() -> void:
	if _host._active_extra_draw_phase.is_empty():
		return
	_host._active_extra_draw_phase["interrupted"] = true
	_complete_active_extra_draw_phase()


## 收尾额外摸牌阶段；摸牌尚未开始（阶段角色在Begin之后失效）时补齐End与After，已经摸过牌时直接进入完成回调。
func _finish_active_extra_draw_phase() -> void:
	if _host._active_extra_draw_phase.is_empty():
		return
	# 阶段角色与实例范围；两者共同定位本阶段的唯一生命周期记录。
	var player_id: int = int(_host._active_extra_draw_phase.get("player_id", -1))
	# 实例范围；空串表示普通摸牌阶段，额外阶段固定为":extra:<阶段号>"。
	var lifecycle_scope: String = str(_host._active_extra_draw_phase.get("lifecycle_scope", ""))
	# 阶段生命周期记录；不存在表示摸牌与结束时机已经完整派发过，不能重复收尾。
	var lifecycle_context: Dictionary = _host._started_phase_lifecycles.get("%d:phaseDraw%s" % [player_id, lifecycle_scope], {}) as Dictionary
	if not lifecycle_context.is_empty() and not bool(lifecycle_context.get("body_started", false)):
		_host._active_extra_draw_phase["status"] = "ending"
		_host._active_extra_draw_phase["interrupted"] = true
		var phase_service: RefCounted = _host.PHASE_LIFECYCLE_SERVICE_SCRIPT.new(_host)
		phase_service.complete("phaseDraw", player_id, {"turn_number":_host.state.turn_number, "extra_phase":true, "reason":str(_host._active_extra_draw_phase.get("reason", ""))}, int(_host._active_extra_draw_phase.get("parent_event_id", -1)), Callable(self, "_complete_active_extra_draw_phase"), lifecycle_scope)
		return
	_complete_active_extra_draw_phase()


## 完成额外摸牌阶段并把控制权交回创建它的技能实例；活动字典先清空以允许回调继续创建下一项阶段。
func _complete_active_extra_draw_phase() -> void:
	if _host._active_extra_draw_phase.is_empty():
		return
	# 已完成阶段快照；先清空活动字段，允许技能回调继续创建下一项独立阶段。
	var completed_phase: Dictionary = _host._active_extra_draw_phase.duplicate(true)
	_host._active_extra_draw_phase.clear()
	# 原回合角色与公开阶段；恢复发生在技能回调之前，使后续额外阶段拥有正确父流程。
	var original_player_id: int = int(completed_phase.get("original_player_id", -1))
	_host.state.current_player_id = original_player_id
	_host.state.current_phase = str(completed_phase.get("original_phase", "finish"))
	_host.state.phase_index = int(completed_phase.get("original_phase_index", 5))
	_host._ai_actions_this_turn = int(completed_phase.get("original_ai_action_count", 0))
	_host._ai_drive_token += 1
	# 创建阶段的技能上下文；缺失技能表示纯系统调用，只需结束阶段而不执行额外效果。
	var completion_context: Dictionary = completed_phase.get("completion_context", {}) as Dictionary
	# 完成回调的技能持有者 ID；用于从权威运行时技能表定位唯一实例。
	var skill_owner_id: int = int(completion_context.get("skill_owner_id", -1))
	# 完成回调的稳定技能 ID；空值表示创建者不需要接收阶段完成通知。
	var skill_id: String = str(completion_context.get("skill_id", ""))
	# 接收额外阶段完成回调的运行时技能实例；实例失效或武将代次变化时安全跳过回调。
	var skill: SkillDefinition = _host.get_skill_instance(skill_owner_id, skill_id)
	if skill != null and skill.matches_character_generation(int(completion_context.get("skill_character_generation", -1))) and skill.can_use_effect(bool(completion_context.get("locked_skill_segment", false))):
		# 稳定完成上下文；技能可按业务需要读取中断标记，但不能改写核心阶段状态。
		var stable_completion_context: Dictionary = completion_context.duplicate(true)
		stable_completion_context["phase_interrupted"] = bool(completed_phase.get("interrupted", false))
		skill.continue_extra_phase(stable_completion_context)
	_host._emit_state()
	# 技能回调可能登记“然后”步骤或下一项阶段；统一管线和回合尾部守卫会按顺序继续。
	_host._resume_settlement_pipeline()


## 结束当前出牌阶段；武将技能通过该公开端口实现“跳过出牌阶段”，不直接调用控制器私有流程。
func end_current_play_phase(player_id: int) -> bool:
	if _host.state == null or _host.state.game_over or _host.state.current_player_id != player_id or _host.state.current_phase != "play":
		return false
	_host._cancel_active_play_choice("skill_ended_play_phase")
	_host._end_play_phase(player_id)
	return true


## 跳过当前角色正在进行的主要阶段；阶段开始技确认后可调用，其他阶段与其他角色请求会被拒绝。
func skip_current_main_phase(player_id: int, phase_name: String, reason: String = "") -> bool:
	if _host.state == null or _host.state.game_over or _host.state.current_player_id != player_id or _host.state.current_phase != phase_name or not RuleTimingCatalog.is_main_phase(phase_name):
		return false
	# 当前阶段角色；死亡或离场后由各自回合中断入口处理，不再建立阶段跳过转场。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 当前阶段 Begin 时机；阶段开始技能完成选择后决定跳过时，必须终止其尚未询问的同层处理器，防止旧时机跨越阶段边界恢复。
	var phase_begin_timing_name: String = RuleTimingCatalog.get_main_phase_timing_name(phase_name, "Begin")
	# 预约跳过与永久跳过可同时存在，只有同一跳过通知确实在派发时才拒绝重复提交。
	var timing_name: String = RuleTimingCatalog.get_main_phase_timing_name(phase_name, "Skipped")
	if _host.trigger_manager != null and _host.trigger_manager.has_open_dispatch(timing_name, player_id):
		return false
	if _host.trigger_manager != null and not phase_begin_timing_name.is_empty():
		_host.trigger_manager.cancel_matching_dispatches(phase_begin_timing_name, player_id, "phase_skipped")
	player.skipped_phases[phase_name] = true
	_host.add_log("%s跳过%s。" % [_host.format_player_state_log_name(player), {"judgment":"判定阶段", "draw":"摸牌阶段", "play":"出牌阶段", "discard":"弃牌阶段"}.get(phase_name, phase_name)])
	match phase_name:
		"judgment":
			_host._judgment_flow_token += 1
			_host._judgment_flow_in_progress = false
			_host._clear_pending_judgment_request()
			_host._started_phase_lifecycles.erase("%d:phaseJudge" % player_id)
		"draw":
			_host._started_phase_lifecycles.erase("%d:phaseDraw" % player_id)
		"play":
			_host._cancel_active_play_choice("main_phase_skipped")
			_host._started_phase_lifecycles.erase("%d:phaseUse" % player_id)
		"discard":
			_host._started_phase_lifecycles.erase("%d:phaseDiscard" % player_id)
	# Skipped 本身允许打开选择，通知完成后按原对局、回合、玩家、阶段再次校验。
	_host._change_phase_then(timing_name, player_id, player_id, player_id, {"turn_number":_host.state.turn_number, "reason":reason}, _host._current_turn_event_id, _advance_after_skip.bind(player_id, phase_name))
	return true


## 不为被跳过的阶段补发 End 或 After。出牌结束还需清理操作请求和阶段范围数据。
func _advance_after_skip(player_id: int, phase_name: String) -> void:
	if phase_name == "play":
		_host._end_play_phase(player_id, false, true)
		return
	# 有序主阶段的后继只在切换时调度一次。
	var next_method: String = {"judgment":"_enter_draw_phase", "draw":"_enter_play_phase", "discard":"_enter_finish_phase"}[phase_name]
	_host.state.current_phase = phase_name + "_skipped"
	_host._schedule_phase_transition(player_id, _host.state.current_phase, Callable(_host, next_method).bind(player_id))
