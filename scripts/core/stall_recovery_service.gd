extends RefCounted

## 仅在满足停滞判定时检查并回收孤立令牌，不直接执行业务结算。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 返回对局停滞诊断快照；看门狗只依赖本端口判断“是否可监控、是否有人类待办、对局是否仍在推进”。
## 指纹覆盖事件历史、动作序号、待办请求、暂停令牌、阶段与机缘进度，任何真实推进都会改变指纹。
func get_stall_diagnostics() -> Dictionary:
	# 当前是否具备监控条件；无对局、终局或非权威端（局域网客户端）不做任何检测与修复。
	var monitorable: bool = _host.state != null and not _host.state.game_over
	if _host.network_gateway != null and _host.network_gateway.is_lan_client():
		monitorable = false
	# 用户主动打开日志或武将详情造成的对局暂停属于正常浏览；只有机缘选择暂停仍需继续监控。
	if monitorable and _host.gameplay_pause_service != null and _host.gameplay_pause_service.is_paused():
		for pause_reason: String in _host.gameplay_pause_service.get_active_reasons():
			if pause_reason != "opportunity_selection":
				monitorable = false
				break
	if not monitorable:
		return {"monitorable": false, "waiting_for_human": false, "fingerprint": ""}
	# 活动独立额外出牌阶段实例号；无独立阶段时为 -1，用于区分“屏障由哪个子阶段持有”。
	var diagnostics_active_play_phase_id: int = int(_host._active_independent_play_phase.get("phase_id", -1))
	# 续接栈顶规则序列记录的外层阶段身份；-1表示该序列不属于任何独立额外出牌阶段。
	# 只有“屏障成立 + 阶段归属延后条目数量大于0”同时出现才是本次修复针对的活锁前兆，因此三个值必须一起暴露。
	var diagnostics_top_sequence_phase_id: int = -1
	# 只读栈顶对应的活动内容，无序列或已经结束时为 null，不从快照恢复执行。
	var diagnostics_sequence: RuleStepSequence = _host._rule_sequences.get(_host._rule_continuations.top_sequence_id()) as RuleStepSequence
	if diagnostics_sequence != null:
		diagnostics_top_sequence_phase_id = diagnostics_sequence.enclosing_play_phase_id
	return {
		"monitorable": true,
		"sequence": diagnostics_sequence.describe_wait() if diagnostics_sequence != null else {},
		"waiting_for_human": is_waiting_for_human_input(),
		"fingerprint": _compose_stall_fingerprint(),
		# 屏障与阶段归属延后结算的只读诊断三元组；本函数只读，绝不写入故障计数或修改任何队列。
		"active_independent_play_phase_id": diagnostics_active_play_phase_id,
		"top_sequence_enclosing_play_phase_id": diagnostics_top_sequence_phase_id,
		"phase_scoped_deferred_settlement_count": _host._count_phase_scoped_deferred_settlements(diagnostics_active_play_phase_id),
	}


## 返回当前是否存在人类可以实际操作的待办；只要该函数为真，看门狗永远不会执行强制修复。
## 死亡角色的待办没有任何人能应答，因此不计入人类等待；离场但存活的角色仍可作答（机缘规则允许）。
func is_waiting_for_human_input() -> bool:
	if _host.state == null:
		return false
	# 机缘全体选择阶段；投票可能同时存在多名待提交者，只要其中任一为可应答人类就属于正常等待。
	if _host.opportunity_system != null and _host.opportunity_system.is_active() and str(_host.state.opportunity_state.get("stage", "")) == "choosing":
		# 当前待提交玩家集合；旧快照缺失集合时回退单一current_chooser_id，保持各自选择与存档兼容。
		var opportunity_pending_actor_ids: Array = _host.state.opportunity_state.get("pending_chooser_ids", []) as Array
		if opportunity_pending_actor_ids.is_empty():
			opportunity_pending_actor_ids = [int(_host.state.opportunity_state.get("current_chooser_id", -1))]
		for opportunity_pending_actor_id_variant: Variant in opportunity_pending_actor_ids:
			if _is_answerable_human_actor(int(opportunity_pending_actor_id_variant)):
				return true
		return false
	# 开局配置阶段（选将、车轮战抓将、手气卡、房主调整AI）；存在真人参与即视为人类等待，AI部分有独立驱动。
	if _host.state.current_phase in ["character_selection", "wheel_duel_selection", "starting_hand_mulligan", "ai_character_adjustment"]:
		if _host.local_human_player_id >= 0:
			return true
		return _host.network_gateway != null and _host.network_gateway.is_lan_host() and not _host.network_gateway.get_remote_player_assignments().is_empty()
	# 事件运行时待办请求；任意一条属于可应答人类即表示人类可以操作。
	if _host.event_scheduler != null:
		for request_data: Dictionary in _host.event_scheduler.get_pending_choice_requests():
			if _is_answerable_human_actor(int(request_data.get("actor_id", -1))):
				return true
	# 兼容层普通选择与同时无懈窗口；正常情况与运行时请求一一对应，此处作为一致性兜底再查一遍。
	if not _host._pending_card_choice.is_empty() and _is_answerable_human_actor(int(_host._pending_card_choice.get("chooser_id", -1))):
		return true
	for negation_choice_variant: Variant in _host._pending_negation_choices.values():
		if _is_answerable_human_actor(int((negation_choice_variant as Dictionary).get("chooser_id", -1))):
			return true
	return false


## 返回指定玩家是否是“可以实际作答的人类”；AI、托管、死亡、无效ID与无人认领的座位都返回false。
## 离场但存活的角色不排除：机缘选择与部分效果允许离场角色继续作答，其界面待办仍然有效。
func _is_answerable_human_actor(player_id: int) -> bool:
	if player_id < 0 or _host.state == null:
		return false
	if _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(player_id):
		return false
	# 当前玩家状态；未登记ID无法作答，死亡角色的待办永远不可能被回应。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive:
		return false
	if player.auto_managed:
		return false
	# 回合操控代理：被操控者的操作由操控者提供，因此该座位是否“可作答”取决于操控者座位。
	# 这里与正式动作提交、房主授权复核共用同一个代理解析入口，避免“能提交却被判无人认领而强制托管”。
	var submitter_id: int = _host._resolve_turn_input_submitter(player_id)
	if submitter_id != player_id:
		if _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(submitter_id):
			return false
		# 操控者座位；操控者自身死亡或离场时代理不成立，回落到被操控者本人的可作答判定。
		var submitter_player: PlayerState = _host.state.get_player(submitter_id)
		if submitter_player == null or not submitter_player.alive or submitter_player.out_of_game or submitter_player.auto_managed:
			return false
	# 该座位必须真的绑定一个人类界面：既非AI又不属于任何真人视角的“无人认领”座位没有任何人能作答，
	# 其待办必须交给停滞修复而不是当成人类思考无限等待。
	if _host.network_gateway != null and _host.network_gateway.is_lan_host():
		return submitter_id == _host._bound_local_player_id() or _host.network_gateway.get_peer_id_for_player(submitter_id) > NetworkGateway.SERVER_PEER_ID
	return submitter_id == _host._bound_local_player_id() or _host._control_all_characters_enabled


## 组合当前对局进度指纹；只读取稳定可序列化字段，任何事件推进、动作提交或窗口变化都会改变结果。
func _compose_stall_fingerprint() -> String:
	# 指纹片段列表；顺序固定保证相同状态生成相同指纹。
	var parts: Array[String] = []
	parts.append(_host.state.match_id)
	parts.append(str(_host.state.action_sequence))
	parts.append(_host.state.current_phase)
	parts.append(str(_host.state.current_player_id))
	if _host.event_scheduler != null:
		parts.append(str(_host.event_scheduler.get_event_history_count()))
		parts.append("drain:%s" % str(_host.event_scheduler.has_pending_drain_continuation()))
		# 待办请求指纹；修订号纳入其中，技能backup/restore等上下文切换同样视为推进。
		for request_data: Dictionary in _host.event_scheduler.get_pending_choice_requests():
			parts.append("req:%d:%d:%d" % [int(request_data.get("request_id", -1)), int(request_data.get("actor_id", -1)), int(request_data.get("revision", 0))])
		# 活动暂停令牌指纹；令牌解决或新增都代表流程仍在变化。
		for pause_token: Dictionary in _host.event_scheduler.pause_registry.get_active_tokens():
			parts.append("tok:%d" % int(pause_token.get("token_id", -1)))
	parts.append("cc:%d" % int(_host._pending_card_choice.get("request_id", -1)))
	parts.append("neg:%d" % _host._pending_negation_choices.size())
	# 统一结算队列指纹；队首稳定ID或类型变化都表示技能与父规则确实在推进。
	var first_skill_settlement_id: int = int(_host._deferred_skill_settlements.front().get("settlement_id", -1)) if not _host._deferred_skill_settlements.is_empty() else -1
	# 最内层通用续接类型；空栈使用空字符串，不为诊断制造伪记录。
	var top_rule_continuation_type: String = str(_host._rule_continuations.peek().get("continuation_type", "")) if _host._rule_continuations.has_pending() else ""
	parts.append("settle:%d:%d:%d:%s:%d:%s:%s" % [_host._deferred_skill_settlements.size(), first_skill_settlement_id, _host._rule_continuations.size(), top_rule_continuation_type, _host.trigger_manager.get_deferred_dispatch_count() if _host.trigger_manager != null else 0, str(_host._settlement_resume_scheduled), str(_host._settlement_pipeline_running)])
	parts.append("settlement_faults:%d" % _host._settlement_fault_count)
	# AI调度标记；软修复重排计时器同样属于对局被推动，使修复有效性判定与玩家提醒不漏掉重排类修复。
	parts.append("aisch:%d:%d" % [_host._scheduled_ai_drive_token, _host._scheduled_ai_choice_request_id])
	if _host.game_flow_pacer != null:
		parts.append("pace:%s:%s" % [str(_host.game_flow_pacer.has_any_pending()), str(_host.game_flow_pacer.has_pending_skill_interval())])
	if _host.game_flow_transition_coordinator != null:
		# 阶段转换语义键；同一个计时业务键下仍能区分当前承诺的是哪一局、哪一回合与哪一阶段。
		parts.append("transition:%s" % str(_host.game_flow_transition_coordinator.get_pending_snapshot()))
	# 机缘进度指纹；阶段、待提交集合、结算者与已选人数变化都会更新，机缘内部并行推进不会被误判为停滞。
	if not _host.state.opportunity_state.is_empty():
		parts.append("opp:%s:%s:%d:%d" % [str(_host.state.opportunity_state.get("stage", "")), str(_host.state.opportunity_state.get("pending_chooser_ids", [])), int(_host.state.opportunity_state.get("current_resolver_id", -1)), (_host.state.opportunity_state.get("chosen_player_ids", []) as Array).size()])
	parts.append("conq:%s" % str(_host._conquest_replacement_transition_active))
	parts.append("judg:%s:%s" % [str(_host._judgment_flow_in_progress), str(_host.has_pending_judgment_request())])
	return "|".join(parts)


## 执行指定级别的对局停滞自修复并返回可序列化报告；空字典表示当前不允许修复（非权威端或无对局）。
## human_reminder只重发界面提示绝不代替玩家选择；soft只重排既有异步任务；hard才清理孤儿令牌与不可应答请求。
func perform_stall_self_repair(repair_kind: String) -> Dictionary:
	if _host.state == null or _host.state.game_over:
		return {}
	if _host.network_gateway != null and _host.network_gateway.is_lan_client():
		return {}
	# 本次修复实际执行的动作代码列表；空列表表示本级修复没有找到可处理的停滞原因。
	var actions: Array[String] = []
	if repair_kind == "human_reminder":
		# 重发人类待办提示；兼容选择重新广播给本地与远端，同时无懈公共展示与完整快照一并刷新。
		_host._republish_manual_player_choice(_host.local_human_player_id)
		if not _host._pending_negation_choices.is_empty():
			_host._refresh_simultaneous_choice_snapshot()
		# 完整观察者快照同时重发并行机缘待办；每名局域网玩家会再次收到自己的私有候选，不依赖单一当前选择者。
		_host._emit_state()
		actions.append("republish_prompts")
		_host.add_log("【自动提醒】当前有待办选择等待操作，已重新发送选择提示。")
		# 提醒报告；提醒本身不改变规则状态，effective恒为true以便界面展示横幅。
		var reminder_report: Dictionary = {"kind": repair_kind, "actions": actions, "effective": true, "phase": _host.state.current_phase}
		_host.self_repair_performed.emit(reminder_report.duplicate(true))
		return reminder_report
	# 修复前进度指纹；修复后指纹变化才认定本次修复确实产生效果并提醒玩家。
	var fingerprint_before: String = _compose_stall_fingerprint()
	# 第一级软修复：重排开局配置阶段的AI驱动（选将、车轮战抓将、手气卡共用统一分派）。
	if _host._redrive_pre_game_ai_progress():
		actions.append("redrive_pre_game_ai")
	# 软修复：兼容普通选择属于AI时清除防重标记并强制重排延时决策任务。
	if not _host._pending_card_choice.is_empty():
		# 当前兼容请求与应答者；防重标记清零保证即使旧协程仍标记“已安排”也能重新创建计时器。
		var pending_choice_request_id: int = int(_host._pending_card_choice.get("request_id", -1))
		var pending_chooser_id: int = int(_host._pending_card_choice.get("chooser_id", -1))
		if _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(pending_chooser_id):
			_host._scheduled_ai_choice_request_id = -1
			_host._schedule_ai_card_choice_response(pending_choice_request_id, pending_chooser_id)
			actions.append("reschedule_ai_choice:%d" % pending_choice_request_id)
	# 软修复：同时无懈窗口中属于AI的请求逐个重排延时响应任务。
	var restarted_negation_tasks: int = _redrive_pending_negation_ai_tasks()
	if restarted_negation_tasks > 0:
		actions.append("reschedule_negation_ai:%d" % restarted_negation_tasks)
	# 软修复同步重驱已存在的触发、装备、规则或技能后续；唯一唤醒不会与原有回调并行。
	if not _host.has_pending_card_choice() and (not _host._queued_equipment_triggers.is_empty() or _host._rule_continuations.has_pending() or not _host._deferred_skill_settlements.is_empty() or (_host.trigger_manager != null and _host.trigger_manager.has_deferred_dispatches())):
		_host._schedule_settlement_pipeline_resume()
		actions.append("redrive_settlement_pipeline")
	# 软修复：机缘流程推进兜底；仅在完全没有待办请求时轻推，避免越过尚未回应的正常选择。
	if _host.opportunity_system != null and _host.opportunity_system.is_active() and _host.event_scheduler != null and _host.event_scheduler.get_pending_choice_requests().is_empty() and not _host.has_pending_card_choice():
		# 当前机缘阶段；结算阶段安全重连帧推进回调，选择阶段的强制代选只属于硬修复。
		var opportunity_stage: String = str(_host.state.opportunity_state.get("stage", ""))
		if opportunity_stage == "resolving":
			_host.opportunity_system.continue_after_barrier()
			actions.append("nudge_opportunity_resolution")
		elif opportunity_stage == "choosing" and repair_kind == "hard":
			# 当前机缘待提交集合；并行投票逐名检查，旧各自选择状态则回退单一current_chooser_id。
			var opportunity_pending_actor_ids: Array = _host.state.opportunity_state.get("pending_chooser_ids", []) as Array
			if opportunity_pending_actor_ids.is_empty():
				opportunity_pending_actor_ids = [int(_host.state.opportunity_state.get("current_chooser_id", -1))]
			# 待修复名单副本；代选会原地推进机缘状态，遍历副本可避免漏掉同批次其他无人应答玩家。
			var opportunity_repair_actor_ids: Array = opportunity_pending_actor_ids.duplicate()
			for opportunity_chooser_id_variant: Variant in opportunity_repair_actor_ids:
				# 当前待修复玩家稳定ID；可应答人类保持等待，只有AI、托管或无人认领座位进入代选。
				var opportunity_chooser_id: int = int(opportunity_chooser_id_variant)
				if opportunity_chooser_id >= 0 and not _is_answerable_human_actor(opportunity_chooser_id):
					if _host.opportunity_system.choose_for_managed_player(opportunity_chooser_id):
						actions.append("opportunity_forced_choice:%d" % opportunity_chooser_id)
	# 软修复：阿哈时刻推进兜底；只在已经完成某个欢愉技、仅等待嵌套结算屏障时轻推，避免越过仍在等待响应的技能。
	if _host.ahha_moment_system != null and _host.ahha_moment_system.is_waiting_for_barrier() and _host.event_scheduler != null and _host.event_scheduler.get_pending_choice_requests().is_empty() and not _host.has_pending_card_choice():
		_host.ahha_moment_system.continue_after_barrier()
		actions.append("nudge_ahha_moment_resolution")
	if repair_kind == "hard":
		# 第二级硬修复：释放不可能再被解决的孤儿暂停令牌。
		var released_tokens: Array[String] = _release_orphan_runtime_pause_tokens()
		if not released_tokens.is_empty():
			actions.append("released_orphan_tokens:%s" % ",".join(released_tokens))
		# 硬修复：无人认领的存活座位（既非AI又不属于任何真人视角）转入标准托管，由基础AI接管其全部待办。
		for orphan_actor_id: int in _collect_orphan_pending_actor_ids():
			_host._set_player_auto_management(orphan_actor_id, true, false)
			actions.append("auto_managed_orphan_seat:%d" % orphan_actor_id)
		# 硬修复：关闭死亡应答者遗留的待办请求，父流程在令牌释放后继续收尾。
		var closed_requests: Array[String] = _close_unanswerable_choice_requests()
		if not closed_requests.is_empty():
			actions.append("closed_dead_requests:%s" % ",".join(closed_requests))
		# 硬修复：同一AI兼容请求经历上一轮硬修复仍未解决时，中断该请求并恢复父流程（与AI重试耗尽同一保护出口）。
		if not _host._pending_card_choice.is_empty():
			var stuck_choice_request_id: int = int(_host._pending_card_choice.get("request_id", -1))
			var stuck_chooser_id: int = int(_host._pending_card_choice.get("chooser_id", -1))
			if not _is_answerable_human_actor(stuck_chooser_id):
				if _host._stall_repair_last_stuck_request_id == stuck_choice_request_id:
					_host._abort_unresolvable_ai_choice(stuck_choice_request_id, "stall_watchdog_forced_abort")
					actions.append("aborted_stuck_choice:%d" % stuck_choice_request_id)
					_host._stall_repair_last_stuck_request_id = -1
				else:
					_host._stall_repair_last_stuck_request_id = stuck_choice_request_id
		else:
			_host._stall_repair_last_stuck_request_id = -1
	# 统一收尾：重进结算管线并排空事件树，再补齐AI进度；全部入口自带安全防重与状态校验。
	_host.resume_settlement_pipeline()
	_host._ensure_ai_progress_after_resolution()
	_host._emit_state()
	# 修复后进度指纹；与修复前不同说明对局确实被推动，此时才向玩家发出自动修复提醒。
	var fingerprint_after: String = _compose_stall_fingerprint()
	var effective: bool = fingerprint_after != fingerprint_before
	# 本次修复报告；看门狗与测试读取动作列表和效果标记，界面据信号展示提醒。
	var repair_report: Dictionary = {"kind": repair_kind, "actions": actions, "effective": effective, "phase": _host.state.current_phase}
	if effective:
		_host.add_log("【自动修复】检测到对局停滞，已自动修复并恢复流程。")
		_host.self_repair_performed.emit(repair_report.duplicate(true))
	return repair_report


## 释放不可能再被任何代码解决的孤儿暂停令牌；返回“通道#令牌ID”列表供修复报告记录。
## 判定规则按通道独立：gameplay与conquest_replacement对照各自的权威状态标志，choice对照待办请求，其余对照所属事件是否已终结。
func _release_orphan_runtime_pause_tokens() -> Array[String]:
	# 已释放令牌描述列表；空列表表示当前所有令牌都仍有合法的解决路径。
	var released_tokens: Array[String] = []
	if _host.event_scheduler == null:
		return released_tokens
	# 当前待办请求ID集合；choice通道令牌与请求一一对应，请求消失后令牌永远无法被解决。
	var pending_request_ids: Dictionary = {}
	for request_data: Dictionary in _host.event_scheduler.get_pending_choice_requests():
		pending_request_ids[int(request_data.get("request_id", -1))] = true
	for pause_token: Dictionary in _host.event_scheduler.pause_registry.get_active_tokens():
		# 当前令牌稳定字段；快照为深拷贝，读取不会影响注册表。
		var token_id: int = int(pause_token.get("token_id", -1))
		var token_channel: String = str(pause_token.get("channel", ""))
		var owner_event_id: int = int(pause_token.get("owner_event_id", -1))
		# 当前令牌是否已确认为孤儿；默认保守不释放。
		var orphaned: bool = false
		if token_channel == "gameplay":
			# 对局级暂停服务已恢复但事件树令牌残留；同步清空成员字段防止后续误用旧令牌ID。
			orphaned = not _host.is_gameplay_paused()
			if orphaned and token_id == _host._gameplay_event_pause_token:
				_host._gameplay_event_pause_token = -1
		elif token_channel == "choice":
			# 选择令牌的原因固定为 choice_request:请求ID；对应请求已经消失时该令牌不可能再被解决。
			var token_reason: String = str(pause_token.get("reason", ""))
			if token_reason.begins_with("choice_request:"):
				orphaned = not pending_request_ids.has(int(token_reason.get_slice(":", 1)))
		elif owner_event_id >= 0:
			# 未来新增通道兜底：所属事件缺失或已终结时，没有任何流程还会解决该令牌。
			var owner_event_snapshot: Dictionary = _host.event_scheduler.get_event_snapshot(owner_event_id)
			orphaned = owner_event_snapshot.is_empty() or bool(owner_event_snapshot.get("finalized", false))
		if orphaned:
			_host.event_scheduler.resume(token_id, "stall_watchdog_orphan_release")
			released_tokens.append("%s#%d" % [token_channel, token_id])
	return released_tokens


## 关闭应答者已死亡、永远等不到回应的待办请求；返回“类型#请求ID”列表供修复报告记录。
## 同时无懈窗口通过标准放弃动作关闭以保持轮次簿记一致，其余请求使用统一中断保护出口。
func _close_unanswerable_choice_requests() -> Array[String]:
	# 已关闭请求描述列表；空列表表示所有待办请求的应答者都仍然存活。
	var closed_requests: Array[String] = []
	if _host.state == null or _host.event_scheduler == null:
		return closed_requests
	# 同时无懈窗口快照键列表；提交放弃动作会修改原字典，必须先复制键再逐个复核。
	var negation_request_ids: Array = _host._pending_negation_choices.keys().duplicate()
	for negation_request_id_variant: Variant in negation_request_ids:
		var negation_request_id: int = int(negation_request_id_variant)
		if not _host._pending_negation_choices.has(negation_request_id):
			continue
		# 当前无懈窗口数据与应答者；存活应答者的窗口保持等待，不做任何干预。
		var negation_choice_data: Dictionary = _host._pending_negation_choices.get(negation_request_id, {}) as Dictionary
		var negation_chooser_id: int = int(negation_choice_data.get("chooser_id", -1))
		var negation_chooser: PlayerState = _host.state.get_player(negation_chooser_id)
		if negation_chooser != null and negation_chooser.alive:
			continue
		# 死亡应答者的标准放弃动作；走正式提交入口保证公共展示、轮次收尾与事件令牌全部一致。
		var decline_action: PlayerAction = PlayerAction.new("choose_cards", negation_chooser_id)
		decline_action.payload = {"request_id": negation_request_id, "event_id": int(negation_choice_data.get("runtime_event_id", -1)), "selected_card_uids": []}
		if _host._submit_simultaneous_negation_choice(decline_action):
			closed_requests.append("negation#%d" % negation_request_id)
	# 兼容普通选择请求；应答者死亡时复用AI不可恢复请求的统一中断保护出口恢复父流程。
	if not _host._pending_card_choice.is_empty():
		var pending_chooser_id: int = int(_host._pending_card_choice.get("chooser_id", -1))
		var pending_chooser: PlayerState = _host.state.get_player(pending_chooser_id)
		if pending_chooser == null or not pending_chooser.alive:
			# 当前兼容请求ID；中断入口会释放选择令牌、恢复阶段并重新排空结算管线。
			var pending_request_id: int = int(_host._pending_card_choice.get("request_id", -1))
			_host._abort_unresolvable_ai_choice(pending_request_id, "stall_watchdog_dead_chooser")
			closed_requests.append("card_choice#%d" % pending_request_id)
	# 运行时原生请求；死亡应答者的剩余请求直接中断，父事件在选择令牌释放后继续收尾。
	for request_data: Dictionary in _host.event_scheduler.get_pending_choice_requests():
		# 当前请求应答者；无效ID或存活应答者都跳过，只处理确认无法作答的死亡角色。
		var request_actor_id: int = int(request_data.get("actor_id", -1))
		if request_actor_id < 0:
			continue
		var request_actor: PlayerState = _host.state.get_player(request_actor_id)
		if request_actor != null and request_actor.alive:
			continue
		var runtime_request_id: int = int(request_data.get("request_id", -1))
		if _host.event_scheduler.abort_choice(runtime_request_id, "stall_watchdog_dead_actor"):
			closed_requests.append("runtime#%d" % runtime_request_id)
	return closed_requests


## 收集当前全部待办请求中“存活但无人能作答且未由AI控制”的座位ID；供硬修复统一转入标准托管。
## 覆盖运行时原生请求、兼容普通选择、同时无懈窗口与当前回合的chooseToUse归属，去重后按稳定顺序返回。
func _collect_orphan_pending_actor_ids() -> Array[int]:
	# 孤儿座位结果；键去重，值固定true，最终导出为有序数组。
	var orphan_actor_ids: Dictionary = {}
	if _host.state == null or _host.event_scheduler == null:
		return []
	# 候选应答者集合；运行时原生请求已经覆盖兼容层请求，但两边独立收集并补充机缘并行待办可抵御一致性缺口。
	var candidate_actor_ids: Array[int] = []
	for request_data: Dictionary in _host.event_scheduler.get_pending_choice_requests():
		candidate_actor_ids.append(int(request_data.get("actor_id", -1)))
	if not _host._pending_card_choice.is_empty():
		candidate_actor_ids.append(int(_host._pending_card_choice.get("chooser_id", -1)))
	for negation_choice_variant: Variant in _host._pending_negation_choices.values():
		candidate_actor_ids.append(int((negation_choice_variant as Dictionary).get("chooser_id", -1)))
	if _host.opportunity_system != null and _host.opportunity_system.is_active() and str(_host.state.opportunity_state.get("stage", "")) == "choosing":
		for opportunity_actor_id_variant: Variant in _host.state.opportunity_state.get("pending_chooser_ids", []) as Array:
			candidate_actor_ids.append(int(opportunity_actor_id_variant))
	for candidate_actor_id: int in candidate_actor_ids:
		if candidate_actor_id < 0 or orphan_actor_ids.has(candidate_actor_id):
			continue
		if _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(candidate_actor_id):
			continue
		if _is_answerable_human_actor(candidate_actor_id):
			continue
		# 当前候选状态；死亡座位由死亡请求关闭路径处理，托管转入只针对存活的无人认领座位。
		var candidate_actor: PlayerState = _host.state.get_player(candidate_actor_id)
		if candidate_actor == null or not candidate_actor.alive or candidate_actor.auto_managed:
			continue
		orphan_actor_ids[candidate_actor_id] = true
	# 有序导出；排序保证同一停滞在不同运行中产生相同的修复动作顺序。
	var result: Array[int] = []
	for orphan_actor_id_variant: Variant in orphan_actor_ids.keys():
		result.append(int(orphan_actor_id_variant))
	result.sort()
	return result


## 为仍在等待的同时无懈窗口逐个重启AI延时响应任务；返回实际重启数量。
## 统一AI进度入口对无懈非空直接返回（各窗口设计上自带计时器），因此控全切换、托管恢复与停滞修复必须使用本入口补排。
func _redrive_pending_negation_ai_tasks() -> int:
	# 已重启任务数量；0表示当前没有属于AI的无懈窗口需要补排。
	var restarted_count: int = 0
	for negation_request_id_variant: Variant in _host._pending_negation_choices.keys():
		# 当前无懈请求数据；轮次ID从共享上下文读取，旧轮任务在新一轮开始后自动失效。
		var negation_request_id: int = int(negation_request_id_variant)
		var negation_choice_data: Dictionary = _host._pending_negation_choices.get(negation_request_id, {}) as Dictionary
		var negation_chooser_id: int = int(negation_choice_data.get("chooser_id", -1))
		if _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(negation_chooser_id):
			_host._run_simultaneous_negation_ai_after_delay(negation_request_id, negation_chooser_id, int((negation_choice_data.get("context", {}) as Dictionary).get("negation_round_id", -1)))
			restarted_count += 1
	return restarted_count
