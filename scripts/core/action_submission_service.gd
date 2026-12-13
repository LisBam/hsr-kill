extends RefCounted

## 本地、AI 和联机动作的授权、分派与托管切换，结算仅调用规则入口。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 接受来自人类、AI 或网络的统一行为指令；返回是否通过规则校验并执行。
## submitter_player_id 表示本次提交的动作提供者稳定ID；小于0时按本机协议身份解析（全部界面与AI路径都走该默认值）。
## 显式传入只用于两种场景：①网络入口已由 peer 反查出真实提供者；②自动化测试需要模拟“被操控者本人提交”。
## 它**不改变**动作的 actor 归属：actor_id 仍然是动作执行者，本参数只参与输入锁定与授权判定。
func submit_action(action: PlayerAction, submitter_player_id: int = -1) -> bool:
	if action == null:
		return _host._reject("提交的玩家操作为空。")
	# 局域网客户端不持有权威状态；所有本地 UI 操作只上行给房主，并由房主使用同一函数再次完整校验。
	if _host.network_gateway != null and _host.network_gateway.is_lan_client():
		if not _host.network_gateway.is_lan_match_active():
			return _host._reject("局域网对局尚未开始。")
		# 客户端默认只能提交所绑定玩家的操作；仅当本机是某个被操控者的操控者时，
		# 才允许以该被操控者的 actor 代其上行。授权列表由房主随定向快照下发，客户端不得自行推断；
		# 自身身份必须用协议绑定值而不是 local_human_player_id——后者在代理期间已被改写为被操控者。
		var bound_player_id: int = _host._bound_local_player_id()
		if action.actor_id != bound_player_id and not _host._lan_proxy_actor_ids.has(action.actor_id):
			return _host._reject("客户端只能提交当前连接所绑定玩家的操作。")
		_host.network_gateway.send_command(action)
		return true
	# 房主侧代理提交的第二道防线：即便网关放行了封包，规则层仍要求提交 peer 确实是该 actor 的合法操控者。
	# 离线、房主本机提交与**控制器内部AI提交**恒为通过，因此本分支不改变任何既有行为；
	# 内部AI没有 peer，若对它也做 peer 复核，会把它自己的选将与出牌全部误判为越权而整体停滞。
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() \
		and not _is_internal_ai_submission(action.actor_id) \
		and not _host._is_lan_proxy_submission_authorized(action):
		return _host._reject("网络操作玩家与当前连接绑定不一致。")
	if _host.state == null or _host.state.game_over:
		return _host._reject("当前没有可操作的进行中对局。")
	# 过关斩将换将过渡只允许随后创建的机缘选择提交；旧回合遗留的出牌按钮或 AI 动作不能越过死亡结算继续执行。
	if _host._conquest_replacement_transition_active and not _host._is_conquest_replacement_opportunity_action_allowed(action):
		return _host._reject("敌方正在重新入场，请等待机缘选择。")
	# 离场技选择许可；只接受当前权威请求中明确写入的同一选择者和请求ID，旧请求或伪造普通动作无法复用该例外。
	var out_of_game_choice_allowed: bool = false
	# 机缘选择属于模式级三选一；离场角色仍可提交，但候选ID与待提交资格继续由机缘组件权威复核（全部参与者同时开放，不含先后顺序）。
	if action.action_type == "choose_opportunity":
		out_of_game_choice_allowed = true
	if action.action_type in ["choose_cards", "choice_response"] and not _host._pending_card_choice.is_empty():
		# 当前提交请求ID；choice_response与choose_cards都使用payload中的同名稳定字段。
		var submitted_request_id: int = int(action.payload.get("request_id", -1))
		# 当前请求上下文；allow_out_of_game_chooser由离场技等明确允许离场选择的规则写入，普通请求不得复用。
		var pending_choice_context: Dictionary = _host._pending_card_choice.get("context", {}) as Dictionary
		out_of_game_choice_allowed = action.actor_id == int(_host._pending_card_choice.get("chooser_id", -1)) \
			and submitted_request_id == int(_host._pending_card_choice.get("request_id", -2)) \
			and bool(pending_choice_context.get("allow_out_of_game_chooser", false))
	# 对局内行动者状态；普通离场角色不能借旧请求、旧按钮或网络封包继续执行任何玩家操作。
	var submitted_actor: PlayerState = _host.state.get_player(action.actor_id)
	if submitted_actor != null and submitted_actor.out_of_game and not out_of_game_choice_allowed:
		return _host._reject("当前角色已移出游戏，不能执行操作。")
	if action.action_type == "set_auto_managed":
		return _submit_auto_management_change(action)
	# 回合操控输入锁定：被操控者本人不得提交任何操作，其操作只能由操控者以同一 actor 提供。
	# 判定用独立字段 turn_input_delegate_id 而不是 auto_managed——后者语义是“AI 代打”并会注册 AI 策略，两者不可混用。
	# 该 actor 由内置AI控制时整体跳过本判定：此时输入来源是基础AI，与“谁在操控本回合”无关，
	# 而AI的提交权限由既有的托管/内部来源规则单独负责，不能被本机制额外收紧。
	# 非AI情形下的合法性一律由唯一的代理解析入口给出，因此同时覆盖离线（本机真人代打）、
	# 局域网房主（远端操控者的 peer 已在入口复核）与内部 AI 三种来源，不写第二份判断。
	if _host.ai_coordinator != null and not _host.ai_coordinator.is_ai_controlled(action.actor_id) \
		and not _host._is_authorized_turn_input_caller(action.actor_id, submitter_player_id) \
		and not _is_internal_ai_submission(action.actor_id):
		return _host._reject("当前回合正由其他角色操控，你不能进行操作。")
	# 托管玩家仍由 AI 通过同一动作入口执行；真人、本地脚本或远端封包不能在托管期间抢占操作。
	if _is_player_auto_managed(action.actor_id) and not _is_internal_ai_submission(action.actor_id):
		return _host._reject("当前玩家正在托管中，暂时不能进行操作。")
	if _host.is_gameplay_paused() and _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(action.actor_id):
		return false
	if action.action_type == "choose_opportunity":
		if _host.opportunity_system == null or not _host.opportunity_system.submit_choice(action.actor_id, str(action.payload.get("card_id", ""))):
			return _host._reject("当前机缘选择已失效或所选机缘卡不在候选中。")
		_host.state.action_sequence += 1
		return true
	if action.action_type == "select_character":
		return _host.select_character(action.actor_id, str(action.payload.get("character_id", "")), int(action.payload.get("seat_number", -1)), str(action.payload.get("identity", "")))
	if action.action_type == "wheel_duel_pick":
		return _host.pick_wheel_duel_candidate(action.actor_id, int(action.payload.get("slot_id", -1)))
	if action.action_type == "wheel_duel_submit_lineup":
		var lineup_ids: Array[String] = []
		for character_id_variant: Variant in action.payload.get("character_ids", []) as Array:
			lineup_ids.append(str(character_id_variant))
		return _host.submit_wheel_duel_lineup(action.actor_id, lineup_ids)
	if action.action_type == "replace_character_candidate":
		return _host.replace_character_candidate(action.actor_id, str(action.payload.get("character_id", "")))
	if action.action_type == "preview_custom_assignment":
		return _host.preview_custom_assignment(action.actor_id, int(action.payload.get("seat_number", -1)), str(action.payload.get("identity", "")))
	if action.action_type == "select_ai_adjustment_target":
		return _host._select_ai_adjustment_target(action)
	if action.action_type == "set_ai_character":
		return _host._set_ai_character(action)
	if action.action_type == "finish_ai_character_adjustment":
		return _host._finish_ai_character_adjustment_action(action)
	if action.action_type == "mulligan_refresh":
		return _host._submit_mulligan_refresh(action)
	if action.action_type == "mulligan_finish":
		return _host._submit_mulligan_finish(action)
	if action.action_type == "use_skill":
		# 出牌阶段主动技能必须先完成当前 chooseToUse，技能内部后续选牌或选目标才会成为其子选择上下文。
		if action.actor_id == _host.state.current_player_id and _host.state.current_phase == "play":
			# 本次提交的稳定技能 ID；必须属于行动玩家当前安装的技能实例。
			var skill_id: String = str(action.payload.get("skill_id", ""))
			if not _host.can_activate_skill(action.actor_id, skill_id, action.payload):
				return _host._reject("该技能当前不满足发动条件。")
			if not _host._submit_play_choice_response(action):
				return false
			# 技能发动结果；失败时仍会恢复新的出牌请求供玩家继续操作。
			var activated: bool = _host.activate_skill(action.actor_id, skill_id, action.payload)
			# 技能被规则取消或执行入口返回错误时也必须恢复出牌请求，避免已关闭的 chooseToUse 令玩家失去后续操作。
			# 多步技能在流程间隔等待下一段选牌时仍算交互未完成，不能在空窗期抢先打开出牌窗口。
			if not _host.state.game_over and _host.state.current_phase == "play" and not _host.has_pending_play_interaction():
				_host._begin_play_choice(_host.state.current_player_id)
				# 同步一次完成的主动技能（如【天裁】①这类不创建任何子选择的轮回节）只在此处重建出牌窗口，
				# 而 activate_skill 内部的状态广播发生在本次重建之前；若不再补发一次，界面快照会停留在“无请求”状态，
				# 使手牌、确定/取消与结束回合按钮全部失效（只能靠再次点击技能按钮被动恢复）。
				# 只有确实新建了出牌请求才广播，阶段被规则取消或被流程间隔接管时沿用各自既有广播路径。
				if _host._has_active_play_choice():
					_host._emit_state()
			# 主动技能分支会在通用动作尾部之前返回；统一续接入口负责调度同步技能后的下一次AI行动或技能子选择。
			_host._ensure_ai_progress_after_resolution()
			return activated
		return _host.activate_skill(action.actor_id, str(action.payload.get("skill_id", "")), action.payload)
	if action.action_type == "choice_response":
		var choice_response: ChoiceResponse = ChoiceResponse.from_dict(action.payload)
		var choice_action: PlayerAction = PlayerAction.new("choose_cards", choice_response.actor_id)
		choice_action.client_sequence = choice_response.client_sequence
		choice_action.payload = {
			"request_id":choice_response.request_id,
			"event_id":choice_response.event_id,
			"selected_card_uids":choice_response.card_ids.duplicate(),
			"selected_target_ids":choice_response.target_ids.duplicate(),
			"selected_button_ids":choice_response.button_ids.duplicate(),
			"selected_control_id":choice_response.control_id,
			"confirmed":choice_response.confirmed,
		}
		if _host._pending_negation_choices.has(choice_response.request_id):
			return _host._submit_simultaneous_negation_choice(choice_action)
		return _host._submit_card_choice(choice_action)
	if action.action_type == "choose_cards":
		if _host._pending_negation_choices.has(int(action.payload.get("request_id", -1))):
			return _host._submit_simultaneous_negation_choice(action)
		return _host._submit_card_choice(action)
	if action.actor_id != _host.state.current_player_id:
		return _host._reject("行动者不是当前回合玩家。")
	# 自定义装备动作定义；动作类型由当前装备文件声明，不在控制器维护白名单。
	var active_equipment_definition: CardDefinition = _host._get_play_phase_equipment_action_definition(action.actor_id, action.action_type)
	if action.action_type in ["use_card", "recast_card", "end_play"] or active_equipment_definition != null:
		var play_validation_error: String = _host._prevalidate_play_action(action)
		if not play_validation_error.is_empty():
			return _host._reject(play_validation_error)
		if not _host._submit_play_choice_response(action):
			return false

	if action.action_type == "use_card":
		# 行动者状态；前置检查已保证其存在且为当前玩家。
		var actor: PlayerState = _host.state.get_player(action.actor_id)
		# 指令引用的手牌；不存在时由合法性服务返回明确原因。
		var card: CardInstance = actor.find_playable_card(action.card_uid)
		if card == null:
			return _host._reject("指定手牌不存在。")
		# 自动展开后的最终目标数组；全体目标牌由规则服务按座次生成。
		var target_ids: Array[int] = _host.card_rules.normalize_targets(action.actor_id, card, action.target_ids)
		# 卡牌使用失败原因；空字符串表示合法。
		var validation_error: String = _host.card_rules.validate_use(action.actor_id, card, target_ids)
		if not validation_error.is_empty():
			return _host._reject(validation_error)
		# 当前卡牌源码；角色语义辅助目标可在此从实际目标时机中剥离，但完整声明顺序仍保留在使用牌上下文。
		var card_source_definition: CardDefinition = GameDatabase.get_card_definition(card.definition_id)
		# 实际结算目标；【借刀杀人】等牌会将第二声明目标保存为效果参数，目标时机与本牌实际目标只保留首名持刀者。
		var resolution_target_ids: Array[int] = card_source_definition.get_resolution_target_ids(target_ids) if card_source_definition != null else target_ids.duplicate()
		# 身份观察快照；公开行为按权威实际目标与当前目标状态计算，不持有或修改 GameState。
		var identity_observation_snapshot: Dictionary = _host.state.to_dict(-1, true)
		# 本次身份观察配置；定义缺失时回退到卡牌元数据中的静态 AI 配置。
		var identity_ai_profile: Dictionary = card_source_definition.get_identity_observation_ai_profile(identity_observation_snapshot, action.actor_id, resolution_target_ids) if card_source_definition != null else (GameDatabase.get_card(card.definition_id).get("ai", {}) as Dictionary)
		_host.ai_coordinator.observe_public_behavior(identity_observation_snapshot, action.actor_id, identity_ai_profile, resolution_target_ids, _host.local_human_player_id)
		# 同一公开行为同步给远端客户端；客户端在本地重放推断，因此非房主也能得到“自动标记身份”结果。
		_host._broadcast_identity_behavior(action.actor_id, identity_ai_profile, resolution_target_ids)
		# 手牌视为牌通过统一虚拟牌协议结算：实体离开手牌后恢复原名，已经声明的逻辑牌继续完成完整牌效与次数统计。
		if card.has_hand_view_as() and card.zone == "hand":
			# 单材料数组；稳定UID同时用于失去牌、回放和最终弃牌区恢复原始实体。
			var view_as_material_uids: Array[int] = [card.uid]
			# 手牌视为牌的实体标记规则；【永劫】等锁定视为效果只把明确登记的距离覆写传给逻辑代理。
			var view_as_rule_overrides: Dictionary = {}
			if card.has_hand_mark_rule("ignore_distance_limit"):
				view_as_rule_overrides["ignore_distance_limit"] = true
			if not _host.execute_virtual_card_use(action.actor_id, card.definition_id, view_as_material_uids, resolution_target_ids, "", view_as_rule_overrides):
				return _host._reject("手牌视为效果当前无法完成使用。")
		else:
			_host._execute_card_use(action.actor_id, card, resolution_target_ids, [], false, target_ids)
	elif action.action_type == "recast_card":
		if not _host._execute_recast(action.actor_id, action.card_uid):
			return false
	elif action.action_type == "end_play":
		_host._end_play_phase(action.actor_id)
	elif active_equipment_definition != null:
		# 同步拒绝仍反馈给动作入口；已受理的异步第一段由下一步骤等待后再询问第二段。
		var accepted: Array[bool] = [true]
		_host.run_rule_sequence([
			func(sequence: RuleStepSequence) -> void:
				accepted[0] = active_equipment_definition.execute_play_phase_action(_host, action)
				sequence.context["accepted"] = accepted[0],
			func(sequence: RuleStepSequence) -> void:
				if bool(sequence.context.get("accepted", false)):
					_open_equipment_follow_up_choice(active_equipment_definition, action),
		])
		if not accepted[0]:
			return false
	else:
		return _host._reject("未知行为类型：%s" % action.action_type)

	_host.state.action_sequence += 1
	if action.action_type == "end_play":
		# 结束出牌已安排下一阶段；此处补发递增后的动作序号，真正阶段入口仍由唯一节奏任务到期后执行。
		_host._emit_state()
		return true
	if not _host.state.game_over:
		# 当前回合角色；若其在本次行为的插入结算中死亡，应在当前事件完整结算后交给下名存活角色。
		var current_turn_player: PlayerState = _host.state.get_player(_host.state.current_player_id)
		if current_turn_player != null and (not current_turn_player.alive or current_turn_player.out_of_game):
			if current_turn_player.out_of_game:
				_host._advance_after_current_player_out_of_game(current_turn_player.player_id)
			else:
				_host._advance_after_current_player_death(current_turn_player.player_id)
			return true
	if not _host.state.game_over and _host.state.current_phase == "play" and not _host.has_pending_play_interaction():
		_host._begin_play_choice(_host.state.current_player_id)
	_host._emit_state()
	_host._ensure_ai_progress_after_resolution()
	return true


## 创建装备主动动作声明的第二段独立选择；装备未声明后续段时安全返回。
##
## 第二段是第一段**执行成功之后**才创建的独立请求，因此两段之间不存在同一次提交同时携带材料与目标的情况。
## 只有“再选一名角色”这种必须携带目标的后续段才走本入口，其他装备的响应与选牌恢复仍使用各自既有钩子。
func _open_equipment_follow_up_choice(equipment_definition: CardDefinition, action: PlayerAction) -> void:
	# 装备声明的后续请求描述；空字典表示该装备只有一段交互。
	var follow_up: Dictionary = equipment_definition.get_play_phase_follow_up_request(_host, action)
	if follow_up.is_empty():
		return
	# 已有待处理选择或当前处于嵌套结算屏障内时不叠加请求；第一段存入结果仍然有效，只跳过第二段询问。
	if _host.has_pending_card_choice() or _host._has_nested_settlement_barrier():
		return
	# 合法候选目标；没有任何候选时不创建无法完成的空请求。
	var target_ids: Array[int] = _host._int_array(follow_up.get("target_ids", []) as Array)
	if target_ids.is_empty():
		return
	# 第二段选择上下文；装备定义 ID 供统一选牌评分定位内容脚本，选择者 ID 供恢复入口复核归属。
	var follow_up_context: Dictionary = (follow_up.get("context", {}) as Dictionary).duplicate(true)
	follow_up_context["equipment_definition_id"] = equipment_definition.get_id()
	follow_up_context["choice_chooser_id"] = action.actor_id
	# 第二段目标请求；确认必须选中合法目标，取消表示放弃本段并结束本次发动。
	_host.request_target_choice(
		action.actor_id,
		str(follow_up.get("prompt", "请选择目标")),
		target_ids,
		int(follow_up.get("min_targets", 1)),
		int(follow_up.get("max_targets", 1)),
		bool(follow_up.get("allow_cancel", true)),
		follow_up_context,
	)


## 返回指定玩家是否已进入托管；该查询只读取权威状态，供动作权限与测试使用。
func is_player_auto_managed(player_id: int) -> bool:
	return _is_player_auto_managed(player_id)


## 处理真人发起的托管开关；操作人只能修改自己的真人角色，掉线托管只能由网络断线流程写入。
func _submit_auto_management_change(action: PlayerAction) -> bool:
	# 当前请求的玩家状态；不存在的稳定 ID 不能创建虚假的托管记录。
	var player: PlayerState = _host.state.get_player(action.actor_id)
	if player == null:
		return _host._reject("托管目标不存在。")
	if not _is_auto_management_change_authorized(action.actor_id):
		return _host._reject("只能调整自己的托管状态。")
	# 当前目标状态；缺失 enabled 字段时回退为切换，保证按钮与未来通用操作入口都可复用。
	var enabled: bool = bool(action.payload.get("enabled", not player.auto_managed))
	if not enabled and player.auto_managed_offline:
		return _host._reject("该玩家已离线，无法取消托管。")
	if player.auto_managed == enabled and not player.auto_managed_offline:
		return true
	_set_player_auto_management(action.actor_id, enabled, false)
	return true


## 应用玩家托管状态并接入已有基础 AI；该函数只由已验证的手动开关或 LAN 掉线回调调用。
func _set_player_auto_management(player_id: int, enabled: bool, offline: bool) -> void:
	# 当前托管目标；断线回调和手动开关都必须先确认该稳定玩家仍属于本局。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return
	if enabled:
		player.auto_managed = true
		player.auto_managed_offline = offline
		_host.ai_coordinator.register_basic_ai(player_id)
	else:
		player.auto_managed = false
		player.auto_managed_offline = false
		_host.ai_coordinator.unregister_ai(player_id)
	# 托管状态是可回放的有效玩家操作；断线接管同样递增序号，使远端快照可稳定覆盖旧界面。
	_host.state.action_sequence += 1
	_host._emit_state()
	if enabled:
		_continue_auto_managed_player(player_id)
	else:
		_republish_manual_player_choice(player_id)


## 让刚进入托管的玩家从当前选将、选择或出牌入口继续；不重建角色状态，也不直接修改事件栈。
func _continue_auto_managed_player(player_id: int) -> void:
	if _host.state == null or _host.state.game_over:
		return
	if _host._redrive_pre_game_ai_progress():
		return
	# 机缘全体选择期间接管；该玩家仍在待提交集合中时由机缘组件按AI估值代选，解除全局暂停等待。
	# 该分支缺失曾导致断线接管后选择队列永远停在已离线玩家、整个场景树保持暂停的确认卡死。
	if _host.opportunity_system != null and _host.opportunity_system.choose_for_managed_player(player_id):
		return
	if not _host._pending_card_choice.is_empty() and int(_host._pending_card_choice.get("chooser_id", -1)) == player_id:
		_host._schedule_ai_card_choice_response(int(_host._pending_card_choice.get("request_id", -1)), player_id)
		return
	# 同时无懈响应可能为多名玩家并行存在；只恢复当前托管玩家自己的请求。
	for request_id_variant: Variant in _host._pending_negation_choices.keys():
		# 当前待处理的无懈请求 ID；用于精确恢复该玩家的异步响应任务。
		var request_id: int = int(request_id_variant)
		# 当前无懈请求数据；缺失时为空字典，不会错误匹配有效玩家。
		var choice_data: Dictionary = _host._pending_negation_choices.get(request_id, {}) as Dictionary
		if int(choice_data.get("chooser_id", -1)) == player_id:
			# 当前无懈回合上下文；轮次 ID 会使旧协程在新一轮开始后自动失效。
			var response_context: Dictionary = choice_data.get("context", {}) as Dictionary
			_host._run_simultaneous_negation_ai_after_delay(request_id, player_id, int(response_context.get("negation_round_id", -1)))
	_host._ensure_ai_progress_after_resolution()


## 把仍在等待该玩家的选择重新交给真人界面；取消手动托管后不需要重新创建规则请求。
func _republish_manual_player_choice(player_id: int) -> void:
	if _host.state == null or _host.state.game_over:
		return
	if _host.state.current_phase == "character_selection" and _host.character_selection != null:
		_host.character_selection_changed.emit(_host.character_selection.to_dict(_host.local_human_player_id))
	elif _host.state.current_phase == "wheel_duel_selection" and _host.wheel_duel_selection != null:
		_host.character_selection_changed.emit(_host.wheel_duel_selection.to_dict(_host.local_human_player_id))
	if not _host._pending_card_choice.is_empty() and int(_host._pending_card_choice.get("chooser_id", -1)) == player_id:
		# 当前兼容选择副本；本地 UI 与远端私有请求都只接收可序列化数据。
		var choice_data: Dictionary = _host._pending_card_choice.duplicate(true)
		_host.card_choice_requested.emit(choice_data)
		_host._replicate_choice_request_to_remote_player(choice_data)
	# 仍在等待该玩家的同时无懈窗口；取消托管时其AI计时器已被身份检查静默作废，必须重发私有候选让真人接手。
	# 统一走发布入口以保持控全模式“只显示首个待办”的既有语义，并同步复制给对应远端观察者。
	for negation_request_id_variant: Variant in _host._pending_negation_choices.keys():
		# 当前无懈窗口数据；只重发属于该玩家的请求，其他响应者的窗口保持原有等待。
		var negation_choice_data: Dictionary = _host._pending_negation_choices.get(int(negation_request_id_variant), {}) as Dictionary
		if int(negation_choice_data.get("chooser_id", -1)) == player_id:
			_host._publish_card_choice_request(negation_choice_data, false)


## 返回操作人是否被允许修改其托管状态；LAN 房主用真实发送 peer 复核，离线模式只允许本地座次。
func _is_auto_management_change_authorized(player_id: int) -> bool:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host():
		# 当前远端发送 peer；0 表示房主本机直接提交，正数远端 peer 已由网关校验 actor 映射。
		var incoming_peer_id: int = _host.network_gateway.get_current_incoming_peer_id()
		if incoming_peer_id > NetworkGateway.SERVER_PEER_ID:
			return _host.network_gateway.get_peer_id_for_player(player_id) == incoming_peer_id
		return player_id == _host.local_human_player_id
	return player_id == _host.local_human_player_id


## 返回玩家当前是否为托管状态；内部入口统一处理空状态与不存在玩家，避免调用点直接持有 PlayerState。
func _is_player_auto_managed(player_id: int) -> bool:
	if _host.state == null:
		return false
	# 当前玩家状态；缺失稳定 ID 时按非托管处理，后续规则入口会给出自己的错误。
	var player: PlayerState = _host.state.get_player(player_id)
	return player != null and player.auto_managed


## 返回当前动作是否由控制器内部 AI 调度提交；该标记存于控制器内存而不写入网络 payload。
func _is_internal_ai_submission(player_id: int) -> bool:
	return int(_host._ai_submission_depth_by_player.get(player_id, 0)) > 0


## 让 AI 通过标准动作入口提交，并在调用栈内短暂登记来源；托管权限不会暴露给 UI 或网络封包。
func _submit_ai_action(action: PlayerAction) -> bool:
	if action == null:
		return false
	# 当前玩家已有的 AI 提交嵌套深度；同一动作结算中再次触发 AI 时仍保持正确来源。
	var previous_depth: int = int(_host._ai_submission_depth_by_player.get(action.actor_id, 0))
	_host._ai_submission_depth_by_player[action.actor_id] = previous_depth + 1
	# 当前标准动作结果；所有阶段、实体与选择校验仍由 submit_action 完成。
	var accepted: bool = submit_action(action)
	if previous_depth <= 0:
		_host._ai_submission_depth_by_player.erase(action.actor_id)
	else:
		_host._ai_submission_depth_by_player[action.actor_id] = previous_depth
	return accepted
