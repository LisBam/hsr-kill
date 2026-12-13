extends RefCounted

## 选将后的座次、候选调整和起手牌流程。进入首回合后不再持有任何后继任务。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 提交1v1车轮战的一次公共候选抓取；权威服务按当前批次、行动玩家与稳定槽ID重新校验。
func pick_wheel_duel_candidate(player_id: int, slot_id: int) -> bool:
	if _host.state == null or _host.state.game_over or _host.state.current_phase != "wheel_duel_selection" or _host.wheel_duel_selection == null:
		return _host._reject("当前不在1v1车轮战选将阶段。")
	var selection_error: String = _host.wheel_duel_selection.pick_candidate(player_id, slot_id)
	if not selection_error.is_empty():
		_host._emit_state()
		return _host._reject(selection_error)
	_host.state.action_sequence += 1
	_host.state.random_history.append({"kind":"wheel_duel_pick", "player_id":player_id, "slot_id":slot_id})
	if _host.wheel_duel_selection.phase == WheelDuelSelectionService.PHASE_LINEUP:
		_host.add_log("双方已各取得5名武将，请各自选择3名并确认固定出场顺序。")
	_host._emit_state()
	_drive_ai_wheel_duel_selection()
	return true


## 提交1v1车轮战三名武将的固定出场顺序；顺序仅对本人和权威端可见，完成后不可再次修改。
func submit_wheel_duel_lineup(player_id: int, ordered_character_ids: Array[String]) -> bool:
	if _host.state == null or _host.state.game_over or _host.state.current_phase != "wheel_duel_selection" or _host.wheel_duel_selection == null:
		return _host._reject("当前不在1v1车轮战阵容确认阶段。")
	var selection_error: String = _host.wheel_duel_selection.submit_lineup(player_id, ordered_character_ids)
	if not selection_error.is_empty():
		_host._emit_state()
		return _host._reject(selection_error)
	_host.state.action_sequence += 1
	_host.state.random_history.append({"kind":"wheel_duel_lineup", "player_id":player_id, "character_ids":ordered_character_ids.duplicate()})
	if _host.wheel_duel_selection.phase == WheelDuelSelectionService.PHASE_COMPLETE:
		_finish_wheel_duel_selection()
	else:
		_host._emit_state()
		_drive_ai_wheel_duel_selection()
	return true


## 完成车轮战选将并只亮出双方首发武将；后续阵容继续保存在玩家私有状态中。
func _finish_wheel_duel_selection() -> void:
	if _host.state == null or _host.wheel_duel_selection == null:
		return
	for player: PlayerState in _host.state.players:
		# 本人最终阵容；服务已经校验固定为3名且互不重复。
		var lineup: Array[String] = _host.wheel_duel_selection.get_lineup(player.player_id)
		player.wheel_duel_lineup = lineup.duplicate()
		player.wheel_duel_lineup_index = 0
		player.wheel_duel_defeated_count = 0
		_host._apply_character(player, lineup[0], true)
	_host.add_log("双方亮出初始武将，未出场武将及其顺序继续对对手保密。")
	_continue_game_start_after_character_adjustment()


## 驱动车轮战内置AI完成当前抓将或阵容确认；AI仍通过标准PlayerAction入口接受完整权威校验。
func _drive_ai_wheel_duel_selection() -> void:
	if _host.is_gameplay_paused() or _host.state == null or _host.wheel_duel_selection == null or _host.wheel_duel_selection.phase == WheelDuelSelectionService.PHASE_COMPLETE:
		return
	while _host.wheel_duel_selection.phase == WheelDuelSelectionService.PHASE_DRAFT:
		var drafter_id: int = _host.wheel_duel_selection.get_current_drafter_id()
		if not _host.ai_coordinator.is_ai_controlled(drafter_id):
			break
		var selection_snapshot: Dictionary = _host.wheel_duel_selection.to_dict(drafter_id)
		var pool_slots: Array = selection_snapshot.get("pool_slots", []) as Array
		if pool_slots.is_empty():
			break
		# 当前首个未被选择的公共槽；已选槽保留原位并带有相对归属，AI不得重复提交。
		var available_slot_id: int = -1
		for slot_variant: Variant in pool_slots:
			var slot: Dictionary = slot_variant as Dictionary
			if str(slot.get("selection_owner", "")).is_empty():
				available_slot_id = int(slot.get("slot_id", -1))
				break
		if available_slot_id < 0:
			break
		var pick_action: PlayerAction = PlayerAction.new("wheel_duel_pick", drafter_id)
		pick_action.payload = {"slot_id":available_slot_id}
		_host._submit_ai_action(pick_action)
		if _host.state == null or _host.state.current_phase != "wheel_duel_selection":
			return
	if _host.wheel_duel_selection.phase != WheelDuelSelectionService.PHASE_LINEUP:
		return
	for player: PlayerState in _host.state.players:
		if not _host.ai_coordinator.is_ai_controlled(player.player_id) or _host.wheel_duel_selection.has_submitted_lineup(player.player_id):
			continue
		var drafted: Array[String] = _host.wheel_duel_selection.get_drafted_characters(player.player_id)
		var lineup_action: PlayerAction = PlayerAction.new("wheel_duel_submit_lineup", player.player_id)
		lineup_action.payload = {"character_ids":drafted.slice(0, WheelDuelSelectionService.LINEUP_CHARACTER_COUNT_PER_PLAYER)}
		_host._submit_ai_action(lineup_action)


## 完成其他玩家同时选将、统一亮将、发4张起始手牌并由领袖开始首回合。
func _finish_character_selection() -> void:
	# 完成时统一写入全部选将结果。身份局旧路径会跳过 leader_player_id（依赖领袖阶段已亮将），
	# 斗地主没有领袖优先亮将，且自选提交发生在 PHASE_OTHERS，跳过/不批量应用会导致地主或全员 character_id 为空并显示“未选武将”。
	if _host.character_selection.custom_assignment_enabled:
		# 自选：先把最终座次与身份落到玩家状态，再写武将，保证地主体力+1 等模式加值按最终身份计算。
		_apply_custom_assignment_preview()
	for player: PlayerState in _host.state.players:
		# 服务中已确认的稳定武将 ID；空值表示该玩家未能完成选将（不应在 PHASE_COMPLETE 出现）。
		var selected_character_id: String = _host.character_selection.get_selection(player.player_id)
		if selected_character_id.is_empty():
			push_error("选将完成时玩家%d缺少已确认武将（mode=%s identity=%s）。" % [player.player_id, str(_host.state.match_mode), player.identity])
			continue
		_host._apply_character(player, selected_character_id, true)
	_host.add_log("所有玩家完成选将并同时亮出武将。")
	if _begin_ai_character_adjustment():
		return
	_continue_game_start_after_character_adjustment()


## 将未确认的自选座次身份即时投射到开局前牌桌；每名玩家最终确认时也复用本函数投射座次身份，只应用本次确认的武将。
func _apply_custom_assignment_preview() -> void:
	if _host.state == null or _host.character_selection == null:
		return
	# 当前可分配座次；已确认或主动预览的玩家先占用，剩余玩家随后按首次随机分配稳定补位。
	var available_seats: Array[int] = []
	for seat_number: int in range(1, _host.state.players.size() + 1):
		available_seats.append(seat_number)
	# 当前可分配身份池；身份数量只从首次随机分配读取，连续预览不会把上一帧预览误作新的规则名额。
	var available_identities: Array[String] = []
	for player: PlayerState in _host.state.players:
		available_identities.append(_host.character_selection.get_initial_identity(player.player_id))
	# 玩家 ID 到预览结果的映射；每项只保存稳定座次和身份，不保存节点或角色对象。
	var assignments_by_player: Dictionary = {}
	for player: PlayerState in _host.state.players:
		# 当前是否已有最终确认；确认结果和主动预览都优先于首次随机分配。
		var has_final_assignment: bool = _host.character_selection.get_selected_seat_number(player.player_id) >= 1 and not _host.character_selection.get_selected_identity(player.player_id).is_empty()
		var has_preview_assignment: bool = _host.character_selection.has_custom_assignment_preview(player.player_id)
		if not has_final_assignment and not has_preview_assignment:
			continue
		# 当前固定座次与身份；服务已在提交或预览入口完成一号位与领袖联动及互斥校验。
		var fixed_seat_number: int = _host.character_selection.get_preview_seat_number(player.player_id)
		var fixed_identity: String = _host.character_selection.get_preview_identity(player.player_id)
		if not available_seats.has(fixed_seat_number) or not available_identities.has(fixed_identity):
			continue
		assignments_by_player[player.player_id] = {"seat_number":fixed_seat_number, "identity":fixed_identity}
		available_seats.erase(fixed_seat_number)
		available_identities.erase(fixed_identity)
	# 未固定首任一号位身份；保留首次公开角色优先级，若其已经被其他预览占用则按当前玩家数组选择首名可用角色。
	var first_seat_identity: String = _host.character_selection.get_first_seat_identity()
	if available_seats.has(1) and available_identities.has(first_seat_identity):
		var fallback_leader_player_id: int = -1
		for player: PlayerState in _host.state.players:
			if assignments_by_player.has(player.player_id):
				continue
			if _host.character_selection.get_initial_identity(player.player_id) == first_seat_identity:
				fallback_leader_player_id = player.player_id
				break
		if fallback_leader_player_id < 0:
			for player: PlayerState in _host.state.players:
				if not assignments_by_player.has(player.player_id):
					fallback_leader_player_id = player.player_id
					break
		if fallback_leader_player_id >= 0:
			assignments_by_player[fallback_leader_player_id] = {"seat_number":1, "identity":first_seat_identity}
			available_seats.erase(1)
			available_identities.erase(first_seat_identity)
	# 其余未确认玩家；尽量保留首次随机座次与身份，冲突时使用剩余池中的首个稳定值。
	# 斗地主额外约束：剩余地主名额只落到固定地主座（1/3），农民名额不占地主座。
	var landlord_seats: Array[int] = _host.character_selection.get_landlord_seat_numbers()
	for player: PlayerState in _host.state.players:
		if assignments_by_player.has(player.player_id) or available_seats.is_empty() or available_identities.is_empty():
			continue
		var preferred_seat_number: int = _host.character_selection.get_initial_seat_number(player.player_id)
		var preferred_identity: String = _host.character_selection.get_initial_identity(player.player_id)
		var remaining_seat_number: int = preferred_seat_number if available_seats.has(preferred_seat_number) else available_seats[0]
		var remaining_identity: String = preferred_identity if available_identities.has(preferred_identity) else str(available_identities[0])
		if _host.character_selection.is_doudizhu_mode() and not landlord_seats.is_empty():
			# 若剩余池仍有地主位且有地主名额，优先把偏好为地主的玩家（或任意剩余）填到地主位。
			var free_landlord_seats: Array[int] = []
			for seat_option: int in landlord_seats:
				if available_seats.has(seat_option):
					free_landlord_seats.append(seat_option)
			var free_peasant_seats: Array[int] = []
			for seat_option: int in available_seats:
				if not landlord_seats.has(seat_option):
					free_peasant_seats.append(seat_option)
			if preferred_identity == "landlord" and available_identities.has("landlord") and not free_landlord_seats.is_empty():
				remaining_seat_number = preferred_seat_number if free_landlord_seats.has(preferred_seat_number) else free_landlord_seats[0]
				remaining_identity = "landlord"
			elif preferred_identity == "peasant" and available_identities.has("peasant") and not free_peasant_seats.is_empty():
				remaining_seat_number = preferred_seat_number if free_peasant_seats.has(preferred_seat_number) else free_peasant_seats[0]
				remaining_identity = "peasant"
			elif available_identities.has("landlord") and not free_landlord_seats.is_empty():
				remaining_seat_number = free_landlord_seats[0]
				remaining_identity = "landlord"
			elif available_identities.has("peasant") and not free_peasant_seats.is_empty():
				remaining_seat_number = free_peasant_seats[0]
				remaining_identity = "peasant"
			else:
				# 兜底：座次决定身份，保证预览桌面不出现“2号位地主”等非法组合。
				remaining_seat_number = available_seats[0]
				remaining_identity = "landlord" if landlord_seats.has(remaining_seat_number) else "peasant"
				if not available_identities.has(remaining_identity):
					remaining_identity = str(available_identities[0])
		elif _host.character_selection.is_team2v2_mode():
			# 2v2：剩余补位必须遵守开局座次→蓝/红绑定表，禁止出现“3号蓝位却显示红方”等错位预览。
			var bound_for_preferred: String = _host.character_selection.get_team2v2_identity_for_seat(preferred_seat_number)
			if available_seats.has(preferred_seat_number) and available_identities.has(bound_for_preferred if not bound_for_preferred.is_empty() else preferred_identity):
				remaining_seat_number = preferred_seat_number
				remaining_identity = bound_for_preferred if not bound_for_preferred.is_empty() else preferred_identity
			else:
				var filled_preview: bool = false
				var preview_bound_identity: String = ""
				# 尽量保留偏好颜色的绑定座。
				var preferred_team_seats: Array[int] = _host.character_selection.get_team2v2_seats_for_identity(preferred_identity)
				for team_seat: int in preferred_team_seats:
					if available_seats.has(team_seat) and available_identities.has(preferred_identity):
						remaining_seat_number = team_seat
						remaining_identity = preferred_identity
						filled_preview = true
						break
				if not filled_preview:
					for seat_option: int in available_seats:
						preview_bound_identity = _host.character_selection.get_team2v2_identity_for_seat(seat_option)
						if not preview_bound_identity.is_empty() and available_identities.has(preview_bound_identity):
							remaining_seat_number = seat_option
							remaining_identity = preview_bound_identity
							filled_preview = true
							break
				if not filled_preview:
					remaining_seat_number = available_seats[0]
					remaining_identity = _host.character_selection.get_team2v2_identity_for_seat(remaining_seat_number)
					if remaining_identity.is_empty() or not available_identities.has(remaining_identity):
						remaining_identity = str(available_identities[0])
		assignments_by_player[player.player_id] = {"seat_number":remaining_seat_number, "identity":remaining_identity}
		available_seats.erase(remaining_seat_number)
		available_identities.erase(remaining_identity)
	# 按预览座次构建显示顺序；所有位置都在服务与补位规则下得到一个稳定玩家对象。
	var reordered_players: Array[PlayerState] = []
	reordered_players.resize(_host.state.players.size())
	for player: PlayerState in _host.state.players:
		# 当前玩家预览数据；缺失时保留首次随机分配，防御异常快照导致数组出现空位。
		var assignment: Dictionary = assignments_by_player.get(player.player_id, {"seat_number":_host.character_selection.get_initial_seat_number(player.player_id), "identity":_host.character_selection.get_initial_identity(player.player_id)}) as Dictionary
		player.identity = str(assignment.get("identity", _host.character_selection.get_initial_identity(player.player_id)))
		player.identity_revealed = _host.identity_rules.is_identity_public_at_start(player.identity, str(_host.state.match_mode))
		var applied_seat_number: int = int(assignment.get("seat_number", -1))
		if applied_seat_number >= 1 and applied_seat_number <= reordered_players.size():
			reordered_players[applied_seat_number - 1] = player
	for seat_index: int in range(reordered_players.size()):
		if reordered_players[seat_index] == null:
			return
	_host.state.players = reordered_players
	# 首任领袖在仍占一号位时保留首次公开武将；其余未确认角色必须恢复未亮将，不能在背景抢先展示所有AI武将。
	# 首任领袖公开武将已是最终选择，即使预览后暂不位于一号位也不能清空或重新随机。
	# 斗地主无领袖优先选将：自选预览只重排座次/身份，任何角色均不得提前亮将（含一号位 AI 地主）。
	var uses_leader_preview: bool = _host.character_selection.uses_leader_priority_selection()
	var preview_leader_before_clear: PlayerState = _host.state.players[0] if not _host.state.players.is_empty() else null
	for player: PlayerState in _host.state.players:
		# 保留条件；仅身份局下同一名首任领袖仍是当前预览领袖且尚未提交最终新武将时，才沿用其已经公开的牌面。
		var preserves_initial_leader_character: bool = (
			uses_leader_preview
			and player == preview_leader_before_clear
			and player.player_id == _host.character_selection.leader_player_id
			and player.identity == _host.character_selection.get_first_seat_identity()
			and not player.character_id.is_empty()
		)
		if _host.character_selection.get_selection(player.player_id).is_empty() and not preserves_initial_leader_character:
			_clear_pre_game_character_preview(player)
	# 当前预览领袖；仅身份局在领袖由 AI 控制且尚未最终确认时公开候选，斗地主全程保持未亮将。
	if uses_leader_preview:
		var preview_leader: PlayerState = _host.state.players[0] if not _host.state.players.is_empty() else null
		if preview_leader != null and _host.ai_coordinator.is_ai_controlled(preview_leader.player_id) and _host.character_selection.get_selection(preview_leader.player_id).is_empty() and preview_leader.character_id.is_empty():
			var preview_character_id: String = _get_preview_ai_character_id(preview_leader)
			if not preview_character_id.is_empty():
				_host._apply_character(preview_leader, preview_character_id, true)
	_refresh_player_display_names_for_current_seats()


## 清空开局预览产生的临时武将；最终确认前不保留武将、体力或公开状态，避免背景亮将泄露候选流程。
func _clear_pre_game_character_preview(player: PlayerState) -> void:
	if player == null:
		return
	player.character_id = ""
	player.character_revealed = false
	player.max_hp = 4
	player.hp = 4
	player.shield = 0


## 从当前AI私有候选中挑选一张领袖预览武将；只有当前预览领袖调用，其他AI保持未亮将。
func _get_preview_ai_character_id(player: PlayerState) -> String:
	if player == null or _host.character_selection == null:
		return ""
	# 当前AI私有随机候选；优先保持正式选将阶段已经生成的随机结果，不额外消耗换将卡或重洗候选。
	var candidates: Array[String] = _host.character_selection.get_candidates(player.player_id)
	for candidate_id: String in candidates:
		if candidate_id != player.character_id:
			return candidate_id
	if not candidates.is_empty():
		return candidates[0]
	# 全局回退候选；候选为空时仍保证AI领袖拥有一张可公开的武将。
	for character_id_variant: Variant in GameDatabase.get_selectable_character_ids():
		var character_id: String = str(character_id_variant)
		if character_id != player.character_id:
			return character_id
	return ""


## 在需要时进入房主调整 AI 武将阶段；返回true表示开局流程已经暂停等待房主操作。
func _begin_ai_character_adjustment() -> bool:
	if not _host._customize_ai_characters_enabled or _host.ai_character_adjustment == null:
		return false
	# 当前全部 AI 玩家；按当前玩家数组顺序保存，真人和掉线托管尚未进入对局，不属于内置 AI 调整对象。
	var ai_player_ids: Array[int] = []
	for player: PlayerState in _host.state.players:
		if _host.ai_coordinator.is_ai_controlled(player.player_id):
			ai_player_ids.append(player.player_id)
	# 全部武将 ID；调整服务使用副本重新随机候选。
	var available_character_ids: Array[String] = GameDatabase.get_selectable_character_ids()
	# 房主权威玩家；离线为本地真人，局域网房主同样使用已经绑定的本地玩家 ID。
	var authority_player_id: int = _host.local_human_player_id
	_host.ai_character_adjustment.begin(ai_player_ids, available_character_ids, _host._character_candidate_count, _host._custom_character_assignment_enabled, authority_player_id, _host._rng)
	if not _host.ai_character_adjustment.active:
		return false
	# 普通身份局原本在起始手牌后旋转领袖座次；调整阶段需要先显示最终一号位，因此提前执行同一幂等排序。
	_reorder_players_from_leader()
	_host.state.current_phase = "ai_character_adjustment"
	_host.state.pre_game_setup = {
		"kind":"ai_character_adjustment",
		"host_player_id":authority_player_id,
		"target_player_ids":_host.ai_character_adjustment.get_ai_player_ids(),
	}
	_host.add_log("初次选将完成，等待房主调整 AI 武将。")
	_host._emit_state()
	return true


## 完成武将调整后继续安装技能、派发开局时机并发放起始手牌。
func _continue_game_start_after_character_adjustment() -> void:
	_host.state.pre_game_setup.clear()
	# 选将完成后的过渡阶段；先离开character_selection并同步全部亮将结果，避免开局时机创建的技能询问被选将遮罩拦截。
	_host.state.current_phase = "game_start"
	_host._emit_state()
	_host._install_all_character_skills()
	for entered_player: PlayerState in _host.state.players:
		_host._emit_rule_timing("enterGame", entered_player.player_id, entered_player.player_id, entered_player.player_id, {"character_id":entered_player.character_id})
	var game_draw_data: Dictionary = {"cards_per_player":4, "player_count":_host.state.players.size()}
	# 最终起始手牌数；默认4，允许 gameDrawBefore 与 gameDrawBegin 在不直接访问牌堆的情况下修改。
	var starting_hand_count: int = 4
	# 是否执行起始手牌分发；取消 gameDrawBefore 或 gameDrawBegin 只跳过发牌，不能令选将完成后的对局永久停住。
	var should_deal_starting_cards: bool = true
	var game_draw_before_event: RuleEvent = _host._emit_rule_timing("gameDrawBefore", -1, -1, -1, game_draw_data)
	if game_draw_before_event != null and (game_draw_before_event.cancelled or game_draw_before_event.neutralized):
		should_deal_starting_cards = false
	if should_deal_starting_cards:
		var game_draw_begin_event: RuleEvent = _host._emit_rule_timing("gameDrawBegin", -1, -1, -1, game_draw_before_event.data if game_draw_before_event != null else game_draw_data)
		if game_draw_begin_event != null and (game_draw_begin_event.cancelled or game_draw_begin_event.neutralized):
			should_deal_starting_cards = false
		else:
			starting_hand_count = maxi(int(game_draw_begin_event.data.get("cards_per_player", starting_hand_count)) if game_draw_begin_event != null else starting_hand_count, 0)
	if should_deal_starting_cards:
		# 2v2：四号位初始手牌 +1；胜者为王：按开局座次追加座次补偿手牌；其他模式与各座次统一使用 starting_hand_count。
		var is_team2v2_start: bool = _host.identity_rules.normalize_mode(str(_host.state.match_mode)) == IdentityRules.MODE_TEAM2V2
		# 开局前分发窗口：起始手牌是开局前的准备行为，不能被“当你获得牌时”类技能（如【风口】）当成一次获得。
		# 若在这里触发询问，控制器会进入“等待选择”并把阶段改成 choice，手气卡阶段随即失效（提示“当前不在手气卡阶段”）。
		# 循环结束立刻恢复标记，因此随后 gameStart 时机的技能摸牌（例如【筹码】）照常构成获得批次。
		_host._before_match_start_deal_active = true
		for seat_index: int in range(_host.state.players.size()):
			# 当前座次玩家；seat_index 0 为一号位，3 为四号位。
			var seated_player: PlayerState = _host.state.players[seat_index]
			# 当前角色实际起始手牌数；座次补偿、难度灰色机缘与2v2四号位加值在统一基础数量上累加。
			var seat_hand_count: int = starting_hand_count + (1 if is_team2v2_start and seat_index == 3 else 0) + _host._get_seat_compensation_hand_bonus_for_seat(seat_index) + _host.get_acquired_opportunity_effect_total(seated_player.player_id, "initial_hand_bonus")
			_host.draw(seated_player.player_id, seat_hand_count, false)
		_host._before_match_start_deal_active = false
		var game_draw_result_data: Dictionary = {"cards_per_player":starting_hand_count, "player_count":_host.state.players.size(), "team2v2_seat4_bonus":1 if is_team2v2_start else 0}
		_host._record_runtime_event("gameDraw", "draw", game_draw_result_data)
		_host._emit_rule_timing("gameDrawAfter", -1, -1, -1, game_draw_result_data)
	_host._starting_hand_count = starting_hand_count
	_host._starting_cards_were_dealt = should_deal_starting_cards
	# 身份确认后重新旋转物理座次；领袖固定为一号位，后续数组顺序就是顺时针座次。
	_reorder_players_from_leader()
	if should_deal_starting_cards and _begin_starting_hand_mulligan():
		return
	_complete_pre_game_start()


## 创建所有玩家的手气卡确认阶段；返回true表示仍有真人需要决定是否刷新。
func _begin_starting_hand_mulligan() -> bool:
	if _host.starting_hand_mulligan == null or _host._mulligan_limit == 0:
		return false
	# 按最终座次保存参与玩家 ID；服务只管理次数，不持有玩家或卡牌引用。
	var player_ids: Array[int] = []
	for player: PlayerState in _host.state.players:
		player_ids.append(player.player_id)
	_host.starting_hand_mulligan.begin(player_ids, _host._mulligan_limit, _host._ai_uses_mulligan_enabled)
	if not _host.starting_hand_mulligan.active:
		return false
	_host.state.current_phase = "starting_hand_mulligan"
	_host.state.pre_game_setup = {"kind":"starting_hand_mulligan"}
	_drive_ai_starting_hand_mulligan()
	if not _host.starting_hand_mulligan.active:
		return false
	_host.add_log("起始手牌发放完成，等待所有玩家确认是否使用手气卡。")
	_host._emit_state()
	return true


## 完成全部开局前设置并由领袖开始首回合；普通开局和手气卡结束共用本唯一出口。
func _complete_pre_game_start() -> void:
	_host.state.pre_game_setup.clear()
	# 游戏开始时机的权威派发点：此时起始手牌已经发完、手气卡阶段已经全部结束，且第一轮尚未开始。
	# 该时机的内容（例如【言灵】往牌堆加入五张专属牌）因此不会参与任何一次手气卡重发，
	# 玩家也就无法用手气卡刷到「本该在开局之后才进入牌堆」的牌。
	# 派发期间阶段回到 game_start：本时机仍属于开局配置阶段，保持真人与内置AI控制，不参与动态接管。
	_host.state.current_phase = "game_start"
	_host._record_runtime_event("gameStart", "mode", {"player_count":_host.state.players.size()})
	_host._emit_rule_timing("gameStart", -1, -1, -1, {"player_count":_host.state.players.size()})
	# 开局时机可能产生选择、嵌套规则续接或技能的延后步骤；全部结束前不能开始首回合。
	if _host.has_pending_card_choice() or _host.has_pending_judgment_request() or not _host._queued_equipment_triggers.is_empty() or _host._rule_continuations.has_pending() or not _host._deferred_skill_settlements.is_empty() or (_host.trigger_manager != null and _host.trigger_manager.has_deferred_dispatches()) or (_host.game_flow_pacer != null and _host.game_flow_pacer.has_pending_skill_interval()):
		_host.defer_after_settlement("pre_game_start_complete", {})
		return
	_begin_first_turn_after_game_start()


## 开局时机及其嵌套结算全部完成后，从模式对应的先手进入首回合。
func _begin_first_turn_after_game_start() -> void:
	if _host.state == null or _host.state.game_over:
		return
	# 手气卡阶段已经由最后一名玩家完成；先切换到首轮roundStart窗口，避免该时机的技能选择继续沿用开局确认界面。
	_host.state.current_phase = "round_start"
	# 首回合稳定玩家ID；车轮战固定先手红方，其他模式继续读取普通选将服务的首任角色。
	var configured_first_player_id: int = _host.state.players[0].player_id if _host.identity_rules.starts_from_first_seat(str(_host.state.match_mode)) and not _host.state.players.is_empty() else _host.character_selection.leader_player_id
	_host._record_runtime_event("phaseLoop", "phase_loop", {"first_player_id":configured_first_player_id})
	# 首回合玩家状态；身份局/斗地主由首任身份决定，2v2 固定一号位。
	var first_turn_player: PlayerState = null
	if _host.identity_rules.starts_from_first_seat(str(_host.state.match_mode)):
		first_turn_player = _host.state.players[0] if not _host.state.players.is_empty() else null
	else:
		first_turn_player = _host._find_player_by_identity(_host.identity_rules.get_first_player_identity(str(_host.state.match_mode)))
	if first_turn_player == null:
		push_error("对局缺少首回合角色，无法开始首回合。")
		return
	if _host._starting_cards_were_dealt:
		_host.add_log("对局开始：%d名玩家，牌堆%d张，每名玩家起始手牌%d张。" % [_host.state.players.size(), _host.state.draw_pile.size(), _host._starting_hand_count])
	else:
		_host.add_log("对局开始：%d名玩家，起始手牌分发被规则取消。" % _host.state.players.size())
	# 座次补偿生效摘要；不扩展 gameDraw 运行时事件结构，避免影响既有回放兼容性。
	if _host._starting_cards_were_dealt and _host.is_seat_compensation_enabled():
		_host.add_log("座次补偿已生效：初始手牌按座次每三人递增1张，5至8号体力上限+1，9号及以后体力上限+2。")
	# 首回合可能在roundStart立即创建技能询问；开始回合前必须先同步最终座次与起始手牌，保证本地内联候选已经存在于牌桌快照中。
	_host._emit_state()
	if _host.conquest_mode != null and _host.opportunity_system != null:
		# 过关斩将开局由全体玩家按“投票选择/各自选择”设置完成一次机缘；完成后通过专用恢复类型开始固定先手的第一回合。
		if _host._begin_conquest_group_opportunity("conquest_initial_opportunity", {"first_player_id":first_turn_player.player_id}):
			return
	_host._start_turn(first_turn_player.player_id)


## 处理房主点击 AI 武将牌；目标合法后生成一组新的随机候选并通过私有选将快照打开选将框。
func _select_ai_adjustment_target(action: PlayerAction) -> bool:
	if _host.state == null or _host.state.current_phase != "ai_character_adjustment" or _host.ai_character_adjustment == null:
		return _host._reject("当前不在 AI 武将调整阶段。")
	# 当前目标玩家 ID；只允许来自公共可调整 AI 集合。
	var target_player_id: int = int(action.payload.get("target_player_id", -1))
	# 调整服务校验结果；只有房主和内置 AI 目标可以通过。
	var selection_error: String = _host.ai_character_adjustment.select_ai_target(action.actor_id, target_player_id)
	if not selection_error.is_empty():
		return _host._reject(selection_error)
	_host.state.action_sequence += 1
	_host._emit_state()
	return true


## 应用房主为当前 AI 选择的武将；技能尚未安装，因此只需重新初始化该玩家武将与基础体力。
func _set_ai_character(action: PlayerAction) -> bool:
	if _host.state == null or _host.state.current_phase != "ai_character_adjustment" or _host.ai_character_adjustment == null:
		return _host._reject("当前不在 AI 武将调整阶段。")
	# 当前 AI 玩家与武将 ID；均由选将框提交稳定值。
	var target_player_id: int = int(action.payload.get("target_player_id", -1))
	var character_id: String = str(action.payload.get("character_id", ""))
	# 服务校验结果；空字符串表示房主、目标与候选均有效。
	var selection_error: String = _host.ai_character_adjustment.select_character(action.actor_id, target_player_id, character_id)
	if not selection_error.is_empty():
		return _host._reject(selection_error)
	# 当前 AI 玩家状态；服务已经确认目标属于本局 AI，仍防御性检查状态存在。
	var target_player: PlayerState = _host.state.get_player(target_player_id)
	if target_player == null:
		return _host._reject("需要调整的 AI 玩家不存在。")
	_host._apply_character(target_player, character_id, true)
	_host.state.action_sequence += 1
	_host.state.random_history.append({"kind":"ai_character_adjustment", "player_id":target_player_id, "character_id":character_id})
	_host.add_log("房主将%s的武将调整为【%s】。" % [target_player.display_name, GameDatabase.resolve_character_name(character_id)])
	_host._emit_state()
	return true


## 处理房主结束 AI 武将调整的动作；完成后立即进入统一开局与起始手牌流程。
func _finish_ai_character_adjustment_action(action: PlayerAction) -> bool:
	if _host.state == null or _host.state.current_phase != "ai_character_adjustment" or _host.ai_character_adjustment == null:
		return _host._reject("当前不在 AI 武将调整阶段。")
	# 服务结束结果；非房主提交会被明确拒绝。
	var finish_error: String = _host.ai_character_adjustment.finish(action.actor_id)
	if not finish_error.is_empty():
		return _host._reject(finish_error)
	_host.state.action_sequence += 1
	_host.add_log("房主完成 AI 武将调整。")
	_continue_game_start_after_character_adjustment()
	return true


## 处理玩家使用一次手气卡；成功后旧手牌洗回牌堆并重新发放相同数量的起始手牌。
func _submit_mulligan_refresh(action: PlayerAction) -> bool:
	if _host.state == null or _host.state.current_phase != "starting_hand_mulligan" or _host.starting_hand_mulligan == null:
		return _host._reject("当前不在手气卡阶段。")
	if not _host.starting_hand_mulligan.can_refresh(action.actor_id):
		return _host._reject("当前玩家没有剩余手气卡张数。")
	if not _refresh_starting_hand(action.actor_id, false):
		return _host._reject("起始手牌刷新失败。")
	_host.state.action_sequence += 1
	_host.add_log("%s使用手气卡刷新了起始手牌。" % _host.format_player_log_name(action.actor_id))
	_host._emit_state()
	return true


## 处理玩家确认保留当前起始手牌；全部玩家完成后才进入领袖首回合。
func _submit_mulligan_finish(action: PlayerAction) -> bool:
	if _host.state == null or _host.state.current_phase != "starting_hand_mulligan" or _host.starting_hand_mulligan == null:
		return _host._reject("当前不在手气卡阶段。")
	if not _host.starting_hand_mulligan.finish_player(action.actor_id):
		return _host._reject("当前玩家已经完成手气卡确认。")
	_host.state.action_sequence += 1
	if _host.starting_hand_mulligan.active:
		_host._emit_state()
	else:
		_complete_pre_game_start()
	return true


## 让全部内置 AI 按最终座次评估起始手牌；关闭 AI 手气卡时直接确认保留。
func _drive_ai_starting_hand_mulligan() -> void:
	if _host.starting_hand_mulligan == null or not _host.starting_hand_mulligan.active:
		return
	for seat_index: int in range(_host.state.players.size()):
		# 当前最终座次玩家；只有内置 AI 自动处理，真人与局域网玩家等待各自提交。
		var player: PlayerState = _host.state.players[seat_index]
		if not _host.ai_coordinator.is_ai_controlled(player.player_id):
			continue
		while _host.starting_hand_mulligan.can_choose(player.player_id):
			# 当前 AI 是否需要刷新；后置位防御需求通过服务按座次连续提高。
			var should_refresh: bool = _host.starting_hand_mulligan.should_ai_refresh(player, seat_index + 1, _host.state.players.size())
			if should_refresh and _refresh_starting_hand(player.player_id, true):
				continue
			_host.starting_hand_mulligan.finish_player(player.player_id)
			break


## 把一名玩家当前全部起始手牌洗回牌堆、重洗并重新发放；不进入弃牌堆、不触发普通摸牌时机且不改变手牌数量。
func _refresh_starting_hand(player_id: int, is_ai: bool) -> bool:
	# 当前刷新玩家；无效、死亡或手气卡服务拒绝时不移动任何牌。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or _host.starting_hand_mulligan == null or not _host.starting_hand_mulligan.can_refresh(player_id):
		return false
	_host._ensure_card_movement()
	if _host.card_movement == null:
		return false
	# 当前旧手牌副本；逐张通过唯一移动服务返回牌堆，避免直接清空数组留下区域字段不一致。
	var returned_cards: Array[CardInstance] = player.hand.duplicate()
	# 本次需要重新发放的牌数；使用实际起始手牌数量，兼容开局规则调整后的非4张初始手牌。
	var redeal_count: int = returned_cards.size()
	for card: CardInstance in returned_cards:
		if _host.card_movement.move_card(card, "draw_pile", -1, "mulligan_return", _host.state.current_event_id) == null:
			return false
		card.known_to.clear()
		card.shown = false
		card.private_owner_id = -1
	# 牌堆重新洗牌；固定种子下每次手气卡结果可由 random_history 复现。
	_host._shuffle_array(_host.state.draw_pile)
	var shuffled_card_uids: Array[int] = []
	for shuffled_card: CardInstance in _host.state.draw_pile:
		shuffled_card_uids.append(shuffled_card.uid)
	_host.state.random_history.append({"kind":"mulligan_shuffle", "player_id":player_id, "card_uids":shuffled_card_uids})
	if not _host.starting_hand_mulligan.consume_refresh(player_id, is_ai):
		return false
	# 手气卡重发只属于开局配置替换，不是回合内摸牌；直接移动实体牌可避免触发摸牌技能或被摸牌修正改变数量。
	for _card_index: int in range(redeal_count):
		if _host.state.draw_pile.is_empty():
			return false
		# 当前牌堆顶实体；数组末尾与普通摸牌入口保持相同牌堆方向。
		var redealt_card: CardInstance = _host.state.draw_pile.back()
		if _host.card_movement.move_card(redealt_card, "hand", player_id, "mulligan_deal", _host.state.current_event_id, "", [player_id]) == null:
			return false
	return player.hand.size() == redeal_count


## 按斗地主模式固定座次身份表重排玩家数组，使地主固定一号位（五人局另固定三号位）。
## 本局随机源只决定“哪些玩家成为地主”，座次由身份表决定；本函数不改变任何玩家的身份，只改变其占用座次。
## 幂等：数组已经按身份表排列时结果不变，因此创建玩家与选将完成后重复调用都安全。
func _reorder_doudizhu_players_by_seat_identity() -> void:
	if _host.state == null or _host.state.players.size() < 2:
		return
	# 当前玩家身份序列；索引为数组下标，值取自玩家状态而非静态表，因此本函数只做重排不重写身份。
	var seat_identity_pool: Array[String] = []
	for seated_player: PlayerState in _host.state.players:
		seat_identity_pool.append(seated_player.identity)
	# 目标座次顺序；身份数量与模式身份表不一致时返回空数组，此时整体放弃重排以免写出半成品座次。
	var seat_order: Array[int] = _resolve_doudizhu_seat_order(seat_identity_pool)
	if seat_order.is_empty():
		return
	# 重排结果；按目标座次顺序回收原玩家对象，player_id 与身份字段原样保留。
	var ordered_players: Array[PlayerState] = []
	for player_index: int in seat_order:
		ordered_players.append(_host.state.players[player_index])
	_host.state.players = ordered_players


## 计算斗地主“地主固定一号位（五人局另占三号位）”重排后的座次顺序，返回“座次索引 → 玩家数组下标”。
## 与 _reorder_doudizhu_players_by_seat_identity 共用同一套贪心规则，供重排发生前的跨局去重预判复用。
func _resolve_doudizhu_seat_order(seat_identity_pool: Array[String]) -> Array[int]:
	if seat_identity_pool.is_empty():
		return []
	# 座次身份模板；索引即座次索引，值为该座次应当持有的身份。
	var seat_template: Array[String] = _host.identity_rules.get_distribution(seat_identity_pool.size(), IdentityRules.MODE_DOUDIZHU)
	if seat_template.size() != seat_identity_pool.size():
		return []
	# 尚未排座的玩家数组下标；逐座次取走第一名身份匹配者，使地主一定落在模板为地主的座次上。
	var remaining_indices: Array[int] = []
	for index: int in range(seat_identity_pool.size()):
		remaining_indices.append(index)
	# 座次顺序结果；模板中任一身份无人匹配时返回空数组，表示身份池与模板不兼容。
	var ordered_indices: Array[int] = []
	for seat_identity: String in seat_template:
		# 当前座次匹配到的候选下标；-1表示剩余玩家中已没有该身份。
		var matched_position: int = -1
		for position: int in range(remaining_indices.size()):
			if seat_identity_pool[remaining_indices[position]] == seat_identity:
				matched_position = position
				break
		if matched_position < 0:
			return []
		ordered_indices.append(remaining_indices[matched_position])
		remaining_indices.remove_at(matched_position)
	return ordered_indices


## 以领袖为数组首位旋转普通身份局玩家，保留稳定 player_id 供网络、回放和实体牌所有权使用。
func _reorder_players_from_leader() -> void:
	# 斗地主：身份池洗牌只决定“哪些玩家成为地主”，座次必须按模式固定身份表排列，即地主固定一号位（五人局另占三号位）。
	# 本入口与创建玩家时的重排共用同一函数，重复调用保持幂等，不会把地主再次移出一号位。
	if _host.identity_rules.normalize_mode(str(_host.state.match_mode)) == IdentityRules.MODE_DOUDIZHU:
		_reorder_doudizhu_players_by_seat_identity()
		_refresh_player_display_names_for_current_seats()
		return
	# 首任公开身份；普通身份局为领袖，非斗地主模式继续沿用领袖一号位的既有规则。
	var first_identity: String = _host.identity_rules.get_first_player_identity(str(_host.state.match_mode))
	# 首任身份在当前数组中的索引；身份分配完成前不调用此函数。
	var leader_index: int = -1
	for index: int in range(_host.state.players.size()):
		if _host.state.players[index].identity == first_identity:
			leader_index = index
			break
	if leader_index > 0:
		# 旋转后的座次数组；首任身份角色为一号位，其原下家按顺时针依次成为后续座次。
		var reordered_players: Array[PlayerState] = []
		for offset: int in range(_host.state.players.size()):
			reordered_players.append(_host.state.players[(leader_index + offset) % _host.state.players.size()])
		_host.state.players = reordered_players
	# 玩家显示编号属于当前对局座次，不属于稳定 player_id；旋转完成后统一刷新，日志与牌面名称保持一致。
	for seat_index: int in range(_host.state.players.size()):
		# 当前座次玩家；AI 控制权决定显示名前缀，网络或本地真实玩家不添加 AI 标记。
		var seated_player: PlayerState = _host.state.players[seat_index]
		seated_player.display_name = _resolve_seat_display_name(seated_player, seat_index)


## 按当前玩家数组顺序刷新座次显示名；自选座次已经完成排序时不再旋转数组。
func _refresh_player_display_names_for_current_seats() -> void:
	for seat_index: int in range(_host.state.players.size()):
		# 当前座次玩家；局域网真人沿用大厅名称，离线真人与 AI 使用最终座次编号。
		var seated_player: PlayerState = _host.state.players[seat_index]
		seated_player.display_name = _resolve_seat_display_name(seated_player, seat_index)


## 解析单名角色在当前座次下的统一显示名；局域网真人沿用大厅昵称，其余按模式与AI控制权生成座次名称。
## 过关斩将使用“玩家K/[AI]敌人K”的交替命名，其他模式保持“玩家N/[AI]玩家N”的既有规则。
func _resolve_seat_display_name(seated_player: PlayerState, seat_index: int) -> String:
	if seated_player == null:
		return "玩家%d" % (seat_index + 1)
	# 局域网真人昵称优先；房主与远端真人在任何模式下都沿用大厅显示名。
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.get_lan_human_player_ids().has(seated_player.player_id):
		return _host.network_gateway.get_lan_player_display_name(seated_player.player_id)
	# 当前角色是否由内置 AI 控制；决定显示名的 AI 前缀。
	var is_ai_seat: bool = _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(seated_player.player_id)
	if _host.identity_rules.normalize_mode(str(_host.state.match_mode)) == IdentityRules.MODE_CONQUEST:
		return _make_conquest_seat_display_name(seat_index, not is_ai_seat)
	return ("[AI]玩家%d" if is_ai_seat else "玩家%d") % (seat_index + 1)


## 生成过关斩将的交替座位默认名：偶数座位为红方“玩家K”，奇数座位为蓝方“[AI]敌人K”。
## K 为同阵营内的序号（从1开始）；未被真人占用的玩家座位显示“[AI]玩家K”。
func _make_conquest_seat_display_name(seat_index: int, is_human_player: bool) -> String:
	# 同阵营序号；玩家1对应座位0，敌人1对应座位1，玩家2对应座位2，以此类推。显式向下取整避免整数除法告警。
	var side_ordinal: int = int(floorf(float(seat_index) / 2.0)) + 1
	if seat_index % 2 == 0:
		return ("玩家%d" if is_human_player else "[AI]玩家%d") % side_ordinal
	return "[AI]敌人%d" % side_ordinal


## 判断此刻内置 AI 是否必须让真人先完成选将；判定只由**阶段性质**与**实时控制权**共同决定。
## 放在控制器是因为它是唯一同时持有选将服务与AI协调器的地方；把AI概念放进规则服务会破坏分层。
## 判定条件全项目只有这一处实现，避免「进入前」与「循环内」两份条件漂移。
func _should_defer_ai_character_selection() -> bool:
	if _host.character_selection == null or _host.ai_coordinator == null:
		# 协调器缺失时无法判定控制权，此时宁可少等也不可卡死；注意这与「协调器存在但策略表为空」不同，
		# 后者表示该座位确实不由内置AI控制（生产环境即真人或网络玩家），必须继续等待。
		return false
	# 只有「多名玩家同时选将」阶段与最终自选阶段需要等待；领袖阶段与已完成阶段直接放行。
	if not _host.character_selection.is_simultaneous_selection_phase() and _host.character_selection.phase != CharacterSelectionService.PHASE_CUSTOM:
		return false
	# 待确认集合中存在不由内置AI控制的座位时，该座位需要真人输入，AI必须等待。
	# 由于创建玩家时只为非真人座位注册AI，这里的「非AI待确认者」必然恰好是需要真人输入的座位，不会死锁。
	for pending_player_id: int in _host.character_selection.get_pending_player_ids():
		if not _host.ai_coordinator.is_ai_controlled(pending_player_id):
			return true
	return false


## 让内置 AI 在当前选将阶段从自己的候选中确认首张；所有 AI 仍通过同一 select_character 校验入口。
func _drive_ai_character_selection() -> void:
	if _host.is_gameplay_paused() or _host._is_driving_character_selection or _host.character_selection == null or _host.character_selection.phase == CharacterSelectionService.PHASE_COMPLETE:
		return
	# 自选模式优先等待全部真人确认，避免 AI 抢占真人希望选择的座次与身份名额。
	# 斗地主全员同时选将也使用同一等待策略（阶段为 PHASE_OTHERS，而非身份局 PHASE_CUSTOM）。
	# 补充：等待判据不再由自选座次身份开关决定，而只由阶段性质与实时控制权决定——
	# 该开关关闭时身份局同样处于「多名玩家同时选将」阶段，AI 提前确认会把武将变成「已被其他玩家选择」。
	if _should_defer_ai_character_selection():
		return
	_host._is_driving_character_selection = true
	while _host.character_selection.phase != CharacterSelectionService.PHASE_COMPLETE:
		# 自选阶段每轮都重新检查真人完成状态；首任领袖由 AI 确认后可能在同一循环内刚进入该阶段。
		# 斗地主同时选将同样需等待真人，防止 AI 先占座次/身份导致五人局卡死。
		# 补充：每轮复用同一门禁函数，避免「进入前」与「循环内」两份条件各自演化而漂移。
		if _should_defer_ai_character_selection():
			break
		# 当前轮是否提交了至少一项 AI 选择；没有进展表示正在等待人类或网络玩家。
		var made_progress: bool = false
		# 当前待确认玩家副本；每轮结束后重新获取，安全覆盖领袖到其他玩家的阶段切换。
		var pending_player_ids: Array[int] = _host.character_selection.get_pending_player_ids()
		# 首任AI领袖已经锁定公开武将，但仍等待最终座次身份。真人全部确认后，它必须先取得仍空缺的一号位与领袖，
		# 否则按稳定玩家ID排序的其他AI会先抢占领袖，使已公开武将被错误降为其他身份。
		var retained_initial_leader_player_id: int = _host.character_selection.leader_player_id
		if _host.character_selection.is_retaining_initial_leader_character(retained_initial_leader_player_id):
			pending_player_ids.erase(retained_initial_leader_player_id)
			pending_player_ids.push_front(retained_initial_leader_player_id)
		for player_id: int in pending_player_ids:
			if not _host.ai_coordinator.is_ai_controlled(player_id):
				continue
			# AI 候选武将；优先从尚未被其他玩家确认的私有候选中选择，避免所有 AI 继承同一张武将牌。
			var character_id: String = _get_ai_character_selection_candidate(player_id)
			if character_id.is_empty():
				# 当前候选若全部已被其他玩家确认，重建不占用换将卡的未占用候选后重试一次。
				_host.character_selection.reroll_unclaimed_candidates(player_id)
				character_id = _get_ai_character_selection_candidate(player_id)
			if character_id.is_empty():
				continue
			# AI 选将动作；与人类和网络玩家共用标准 PlayerAction 入口及服务校验。
			var action: PlayerAction = PlayerAction.new("select_character", player_id)
			action.payload = {"character_id":character_id}
			# 当前 AI 是否必须同时提交座次身份；身份局最终自选与斗地主同时选将均需完整分配。
			var requires_custom_assignment: bool = _host.character_selection.custom_assignment_enabled and (
				_host.character_selection.phase == CharacterSelectionService.PHASE_CUSTOM
				or (_host.character_selection.uses_simultaneous_selection() and _host.character_selection.phase == CharacterSelectionService.PHASE_OTHERS)
			)
			if requires_custom_assignment:
				# 当前剩余座次与身份；斗地优先占满固定地主座（1/3），2v2 按开局成队表绑定蓝/红，身份局优先一号位与领袖。
				var available_seats: Array[int] = _host.character_selection.get_available_seat_numbers(player_id)
				var available_identities: Array[String] = _host.character_selection.get_available_identities(player_id)
				var selected_seat_number: int = -1
				var selected_identity: String = ""
				var first_seat_identity: String = _host.character_selection.get_first_seat_identity()
				var landlord_seats: Array[int] = _host.character_selection.get_landlord_seat_numbers()
				if _host.character_selection.is_doudizhu_mode() and not landlord_seats.is_empty():
					# 优先给空闲地主位填地主，再给空闲农民位填农民。
					var filled: bool = false
					if available_identities.has("landlord"):
						for landlord_seat: int in landlord_seats:
							if available_seats.has(landlord_seat):
								selected_seat_number = landlord_seat
								selected_identity = "landlord"
								filled = true
								break
					if not filled and available_identities.has("peasant"):
						for seat_option: int in available_seats:
							if not landlord_seats.has(seat_option):
								selected_seat_number = seat_option
								selected_identity = "peasant"
								filled = true
								break
					if not filled and not available_seats.is_empty() and not available_identities.is_empty():
						selected_seat_number = available_seats[0]
						selected_identity = available_identities[0]
				elif _host.character_selection.is_team2v2_mode():
					# 2v2：座次与蓝/红按开局成队表绑定；优先沿用首次随机座次（其身份由绑定表决定）。
					var preferred_seat_number: int = _host.character_selection.get_initial_seat_number(player_id)
					var preferred_identity: String = _host.character_selection.get_initial_identity(player_id)
					var filled: bool = false
					var seat_bound_identity: String = ""
					if available_seats.has(preferred_seat_number):
						seat_bound_identity = _host.character_selection.get_team2v2_identity_for_seat(preferred_seat_number)
						if seat_bound_identity.is_empty():
							seat_bound_identity = preferred_identity
						if available_identities.has(seat_bound_identity):
							selected_seat_number = preferred_seat_number
							selected_identity = seat_bound_identity
							filled = true
					if not filled:
						# 偏好座已被占用：先找仍可用的同色座，再任意合法绑定对。
						var team_seats: Array[int] = _host.character_selection.get_team2v2_seats_for_identity(preferred_identity)
						for team_seat: int in team_seats:
							if available_seats.has(team_seat) and available_identities.has(preferred_identity):
								selected_seat_number = team_seat
								selected_identity = preferred_identity
								filled = true
								break
					if not filled:
						for seat_option: int in available_seats:
							seat_bound_identity = _host.character_selection.get_team2v2_identity_for_seat(seat_option)
							if not seat_bound_identity.is_empty() and available_identities.has(seat_bound_identity):
								selected_seat_number = seat_option
								selected_identity = seat_bound_identity
								filled = true
								break
					if not filled and not available_seats.is_empty() and not available_identities.is_empty():
						selected_seat_number = available_seats[0]
						selected_identity = _host.character_selection.get_team2v2_identity_for_seat(selected_seat_number)
						if selected_identity.is_empty() or not available_identities.has(selected_identity):
							selected_identity = available_identities[0]
				elif not first_seat_identity.is_empty() and available_seats.has(1) and available_identities.has(first_seat_identity):
					# 身份局/需绑定一号位的模式：优先同时占住一号位与首任身份。
					selected_seat_number = 1
					selected_identity = first_seat_identity
				else:
					# 仅当仍有“唯一首任身份”尚未落定，才预留一号位给后续玩家。
					# 2v2 已在上方专用分支处理，绝不能 erase(1) 导致最后一名 AI 提交 seat=-1。
					if (
						not first_seat_identity.is_empty()
						and _host.character_selection.has_unique_first_seat_identity()
						and available_identities.has(first_seat_identity)
					):
						available_seats.erase(1)
						available_identities.erase(first_seat_identity)
					if not available_seats.is_empty() and not available_identities.is_empty():
						var preferred_seat_number: int = _host.character_selection.get_initial_seat_number(player_id)
						var preferred_identity: String = _host.character_selection.get_initial_identity(player_id)
						selected_seat_number = preferred_seat_number if available_seats.has(preferred_seat_number) else available_seats[0]
						selected_identity = preferred_identity if available_identities.has(preferred_identity) else available_identities[0]
						if (
							selected_seat_number == 1
							and not first_seat_identity.is_empty()
							and available_identities.has(first_seat_identity)
						):
							selected_identity = first_seat_identity
				action.payload["seat_number"] = selected_seat_number
				action.payload["identity"] = selected_identity
			made_progress = _host._submit_ai_action(action) or made_progress
		if not made_progress:
			break
	_host._is_driving_character_selection = false


## 返回 AI 当前可安全确认的一张候选武将；当前已公开的预览领袖优先确认同一武将，避免进入对局时重新随机。
func _get_ai_character_selection_candidate(player_id: int) -> String:
	if _host.character_selection == null:
		return ""
	# 首任领袖的公开武将已经写入最终选择；自选阶段只差座次身份确认时，AI必须提交同一ID，不能因候选列表已清空而停住或重新抽取。
	var retained_initial_leader_character_id: String = _host.character_selection.get_selection(player_id)
	if _host.character_selection.is_retaining_initial_leader_character(player_id):
		return retained_initial_leader_character_id
	# 当前公开预览领袖；最终自选中该AI已经有向玩家展示的武将时，确认必须复用该结果而不是改取另一张随机候选。
	var preview_leader: PlayerState = _host.state.players[0] if _host.state != null and not _host.state.players.is_empty() else null
	if _host.character_selection.phase == CharacterSelectionService.PHASE_CUSTOM and preview_leader != null and preview_leader.player_id == player_id and preview_leader.identity == _host.character_selection.get_first_seat_identity() and not preview_leader.character_id.is_empty():
		# 公开领袖武将是否已经被其他玩家确认；若发生冲突则继续走普通候选筛选，避免AI提交无效重复武将。
		var preview_character_already_selected: bool = false
		for player: PlayerState in _host.state.players:
			if player.player_id != player_id and _host.character_selection.get_selection(player.player_id) == preview_leader.character_id:
				preview_character_already_selected = true
				break
		if not preview_character_already_selected:
			return preview_leader.character_id
	# 当前 AI 私有候选；候选仍由选将服务生成，控制器只过滤已经落定的稳定武将 ID。
	var candidates: Array[String] = _host.character_selection.get_candidates(player_id)
	# 当前尚未被其他玩家确认的合法候选；普通AI继续使用首张随机候选，首任AI领袖会在完整集合中随机选择。
	var available_candidates: Array[String] = []
	for candidate_id: String in candidates:
		var already_selected: bool = false
		for player: PlayerState in _host.state.players:
			if player.player_id != player_id and _host.character_selection.get_selection(player.player_id) == candidate_id:
				already_selected = true
				break
		if not already_selected:
			available_candidates.append(candidate_id)
	# 首任AI领袖的领袖技候选虽然固定排在列表前端，但不应形成取将优先级。
	# 它从本次全部合法候选中使用对局随机源取一张，使普通候选与领袖技候选拥有相同的被选择机会。
	if _host.character_selection.phase == CharacterSelectionService.PHASE_LEADER and player_id == _host.character_selection.leader_player_id and not available_candidates.is_empty():
		return available_candidates[_host._rng.randi_range(0, available_candidates.size() - 1)]
	if not available_candidates.is_empty():
		return available_candidates[0]
	return ""


## 根据牌堆配置创建实体牌、设置区域并洗牌。
func _create_and_shuffle_deck() -> void:
	for entry_variant: Variant in GameDatabase.get_deck_cards(_host.state.deck_id):
		# 紧凑牌堆条目；格式为花色、点数、卡牌定义 ID。
		var entry: Array = entry_variant as Array
		# 新建实体牌；唯一 UID 由 CardInstance 自动分配。
		var card: CardInstance = CardInstance.new(str(entry[2]), str(entry[0]), int(entry[1]))
		card.zone = "draw_pile"
		card.owner_id = -1
		_host.state.draw_pile.append(card)
	_host._shuffle_array(_host.state.draw_pile)
	var shuffled_card_uids: Array[int] = []
	for shuffled_card: CardInstance in _host.state.draw_pile:
		shuffled_card_uids.append(shuffled_card.uid)
	_host.state.random_history.append({"kind":"deck_shuffle", "deck_id":_host.state.deck_id, "card_uids":shuffled_card_uids})
