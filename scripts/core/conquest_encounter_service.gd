extends RefCounted

## 征战敌人替换、复活、入场及奖励。所有选择和牌移动走对局的规则序列。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 返回过关斩将当前仍存活的全部玩家方稳定ID；按座次顺序排列，供机缘参与名单与全体奖励复用。
func _get_alive_conquest_player_ids() -> Array[int]:
	# 存活玩家方结果；死亡且复活耗尽的玩家不再参与机缘选择或投票。
	var result: Array[int] = []
	if _host.conquest_mode == null or _host.state == null:
		return result
	for conquest_player_id: int in _host.conquest_mode.get_player_ids():
		# 当前玩家方角色状态；离场但存活角色继续参与机缘流程。
		var conquest_player: PlayerState = _host.state.get_player(conquest_player_id)
		if conquest_player != null and conquest_player.alive:
			result.append(conquest_player_id)
	return result


## 返回过关斩将当前仍存活的全部敌方稳定ID；按座次顺序排列，供关卡奖励同步写入每名敌人。
func _get_alive_conquest_enemy_ids() -> Array[int]:
	# 存活敌方结果；换将过渡中的阵亡敌人由调用方按上下文单独处理。
	var result: Array[int] = []
	if _host.conquest_mode == null or _host.state == null:
		return result
	for conquest_enemy_id: int in _host.conquest_mode.get_enemy_ids():
		# 当前敌方角色状态；只统计仍然存活的敌人。
		var conquest_enemy: PlayerState = _host.state.get_player(conquest_enemy_id)
		if conquest_enemy != null and conquest_enemy.alive:
			result.append(conquest_enemy_id)
	return result


## 以本局锁定的“机缘选择”设置为过关斩将全体存活玩家发起一次机缘；返回是否成功进入机缘流程。
## 投票选择：全体玩家共享候选并投票，当选机缘人人获得；各自选择：每名玩家独立三选一。
## 单人局或仅剩一名存活玩家时两种设置行为一致，保持既有单人流程与存档回放不变。
func _begin_conquest_group_opportunity(resume_kind: String, resume_context: Dictionary) -> bool:
	if _host.conquest_mode == null or _host.opportunity_system == null or _host.state == null or _host.state.game_over:
		return false
	# 本次机缘参与者；全部存活玩家按座次顺序参与，全部阵亡时跳过机缘直接恢复流程。
	var participant_ids: Array[int] = _get_alive_conquest_player_ids()
	if participant_ids.is_empty():
		return false
	# 本局锁定的机缘选择方式；vote为投票选择，individual为各自选择，开局时从设置复制后不再变化。
	var choice_mode: String = str(_host.state.match_options.get("conquest_opportunity_choice_mode", GameSettings.CONQUEST_OPPORTUNITY_CHOICE_MODE_VOTE))
	# 是否走投票流程；只有多名存活玩家且设置为投票时才建立共享候选。
	var uses_vote: bool = choice_mode == GameSettings.CONQUEST_OPPORTUNITY_CHOICE_MODE_VOTE and participant_ids.size() > 1
	# 机缘流程启动结果；组件持有活动流程或终局时返回false，调用方继续原有恢复路径。
	var opportunity_started: bool = false
	if uses_vote:
		opportunity_started = _host.opportunity_system.force_trigger_vote_for_players(participant_ids[0], participant_ids, resume_kind, resume_context)
	else:
		opportunity_started = _host.opportunity_system.force_trigger_for_players(participant_ids[0], participant_ids, resume_kind, resume_context)
	if opportunity_started:
		if participant_ids.size() > 1:
			_host.add_log("第%d关%s，全体玩家%s一次机缘。" % [_host.conquest_mode.get_level(), "开始" if resume_kind == "conquest_initial_opportunity" else "敌方整组入场", "投票选择" if uses_vote else "各自选择"])
		elif resume_kind == "conquest_initial_opportunity":
			# 单人开局保持既有日志文案；换将后的单人机缘继续沿用机缘组件自身的通用日志。
			_host.add_log("第%d关开始，玩家选择一次机缘。" % _host.conquest_mode.get_level())
	return opportunity_started


## 在单名敌人的死亡与父级目标尾部全部完成后恢复原流程；若死者正处于自己的回合，则按普通死亡中断转交下名存活角色。
func _finish_conquest_enemy_defeat(context: Dictionary) -> void:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null:
		return
	# 本次已经完成退场的敌方稳定ID；只用于判断是否需要中断其自身回合，不承担层完成判定。
	var defeated_enemy_id: int = int(context.get("defeated_enemy_id", -1))
	if _host.state.current_player_id == defeated_enemy_id:
		_host._advance_after_current_player_death(defeated_enemy_id, int(context.get("defeated_character_generation", -1)))
		return
	# 非当前角色阵亡不改变原阶段与父牌游标；统一结算管线会在本续接返回后继续排空外层事件。
	_host._emit_state()


## 在旧角色死亡、弃牌移动和伤害来源尾部全部结束后冻结旧回合，并等待表现层完成弃牌动画。
func _begin_conquest_enemy_replacement(context: Dictionary) -> void:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null or _host._conquest_replacement_transition_active:
		return
	# 旧回合阶段；机缘完成后仍要依据击杀者所在回合决定继续出牌或直接换回玩家。
	var resume_phase: String = _host.state.current_phase
	# 旧阶段游标；额外阶段或阶段中击杀恢复时必须保留，不能把玩家强制跳到新的回合起点。
	var resume_phase_index: int = _host.state.phase_index
	var replacement_context: Dictionary = context.duplicate(true)
	replacement_context["resume_phase"] = resume_phase
	replacement_context["resume_phase_index"] = resume_phase_index
	# 直接规则或开发者效果可能在空闲出牌输入中清层；该输入不属于父内容，转场开始时正常关闭。
	_host._cancel_active_play_choice("conquest_replacement")
	_host._conquest_replacement_transition_active = true
	_host.state.current_phase = "conquest_replacing"
	_host._emit_state()
	# 本等待不申请 GameplayPauseService；弃牌飞向弃牌堆的 Tween 与伤害反馈必须持续播放。
	if _host.conquest_enemy_replacement_opportunity_delay_seconds <= 0.0 or _host.game_flow_pacer == null:
		_complete_conquest_enemy_replacement(replacement_context)
		return
	_host.game_flow_pacer.schedule(_host.CONQUEST_REPLACEMENT_OPPORTUNITY_TASK_KEY, _host.conquest_enemy_replacement_opportunity_delay_seconds, Callable(self, "_complete_conquest_enemy_replacement").bind(replacement_context), false)


## 在弃牌表现等待结束后为整组敌方创建下一层武将；此时旧伤害事件已经排空，新技能不会接收上一层角色的受伤时机。
func _complete_conquest_enemy_replacement(context: Dictionary) -> void:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null or not _host._conquest_replacement_transition_active:
		_cancel_conquest_replacement_opportunity_preview()
		return
	# 本层全部敌方稳定ID；层结算始终整组处理，单人局自然退化为只含一名敌人的数组。
	var enemy_ids: Array[int] = _host.conquest_mode.get_enemy_ids()
	if enemy_ids.is_empty() or not _host.conquest_mode.is_current_level_cleared():
		_cancel_conquest_replacement_opportunity_preview()
		return
	# 可选武将全集；整组预选阶段只保存稳定ID，全部敌人均能取得新武将后才真正修改关卡与角色状态。
	var character_ids: Array[String] = GameDatabase.get_selectable_character_ids()
	# 玩家方当前武将占用集合；阵亡玩家会在本层切换后以原武将复活，因此同样必须排除。
	var occupied_character_ids: Array[String] = []
	for occupied_player: PlayerState in _host.state.players:
		if occupied_player != null and not enemy_ids.has(occupied_player.player_id) and not occupied_player.character_id.is_empty() and not occupied_character_ids.has(occupied_player.character_id):
			occupied_character_ids.append(occupied_player.character_id)
	# 每名敌人下一层武将预选映射；键为稳定ID字符串，保证网络与测试序列化形式一致。
	var next_character_ids_by_enemy: Dictionary = {}
	for enemy_id: int in enemy_ids:
		# 当前已阵亡敌方实体；缺失实体会破坏整层原子性，因此在任何关卡写入发生前统一取消。
		var defeated_enemy: PlayerState = _host.state.get_player(enemy_id)
		if defeated_enemy == null:
			_cancel_conquest_replacement_opportunity_preview()
			return
		# 当前敌人的下一层武将；排除其自身旧武将、所有玩家武将与本轮已经为其他敌人选中的武将。
		var next_character_id: String = _host.conquest_mode.choose_replacement_character(defeated_enemy.character_id, character_ids, occupied_character_ids)
		if next_character_id.is_empty():
			_host._check_game_over()
			_cancel_conquest_replacement_opportunity_preview()
			return
		next_character_ids_by_enemy[str(enemy_id)] = next_character_id
		occupied_character_ids.append(next_character_id)
	# 关卡只在整组武将预选成功后提升一次；固定机缘同样只追加一次并写入全体敌方共享历史。
	var new_level: int = _host.conquest_mode.advance_level()
	# 本层新增的固定机缘；先写入全体敌方历史，使每名下一层武将应用基础属性时读取同一完整累计结果。
	var newly_awarded_fixed_opportunity_ids: Array[String] = _host.conquest_mode.award_fixed_opportunities_through_current_level()
	_record_conquest_enemy_opportunities(newly_awarded_fixed_opportunity_ids)
	# 换层规则根；所有敌人入场、装备、补摸和玩家复活均为其顺序子内容。
	var steps: Array[Callable] = []
	for enemy_id: int in enemy_ids:
		steps.append(_initialize_conquest_enemy_entry.bind(enemy_id, str(next_character_ids_by_enemy.get(str(enemy_id), ""))))
		steps.append(_equip_conquest_enemy_step.bind(enemy_id))
		steps.append(_draw_conquest_enemy_entry.bind(enemy_id, new_level))
	steps.append(func(_sequence: RuleStepSequence) -> void: _revive_dead_conquest_players_for_new_level(new_level))
	steps.append(func(_sequence: RuleStepSequence) -> void: _begin_conquest_replacement_opportunity(context))
	_host.run_rule_sequence(steps, {"sequence_kind":"conquest_entry", "entry_generations":{}})


## 原敌方完成换将与基础属性复位后锁定本次入场代次，不同时启动装备与补摸。
func _initialize_conquest_enemy_entry(sequence: RuleStepSequence, enemy_id: int, next_character_id: String) -> void:
	# 当前敌方；预选阶段已经确认实体存在，终局或移除时本项安全跳过。
	var enemy: PlayerState = _host.state.get_player(enemy_id)
	if enemy == null:
		return
	_host._apply_character(enemy, next_character_id, true)
	enemy.hp = enemy.max_hp
	enemy.shield = 0
	enemy.alive = true
	enemy.dying = false
	enemy.death_confirmed = false
	enemy.chained = false
	enemy.face_down = false
	enemy.skipped_phases.clear()
	enemy.slash_count = 0
	enemy.wine_used = false
	enemy.wine_bonus = 0
	enemy.wooden_ox_used = false
	# 新武将先完成存活与基础状态初始化，再安装固有和关卡技能；获得技能入口会拒绝死亡角色，顺序不能颠倒。
	_host._reinstall_character_skills_for_player(enemy)
	# 技能关卡奖励只会在本层首次调用时新增，目录历史会同步到全体敌人；每名入场者随后都按完整历史安装技能。
	_restore_conquest_enemy_skills(enemy)
	sequence.context.entry_generations[str(enemy_id)] = enemy.character_generation


## 当前敌方原入场武将保持有效时才开始装备授予；规则根等待整个装备内容结束。
func _equip_conquest_enemy_step(sequence: RuleStepSequence, enemy_id: int) -> void:
	# 入场原角色；装备子时机换将后不处理替换武将。
	var enemy: PlayerState = _host.state.get_player(enemy_id)
	if enemy != null and enemy.character_generation == int(sequence.context.entry_generations.get(str(enemy_id), -1)):
		_equip_conquest_enemy_from_piles(enemy_id)


## 装备全部结束后才补摸原入场手牌；基础4张与关卡加成保持既有定义。
func _draw_conquest_enemy_entry(sequence: RuleStepSequence, enemy_id: int, new_level: int) -> void:
	# 原入场角色；死亡或换将后不向新角色补发旧收益。
	var enemy: PlayerState = _host.state.get_player(enemy_id)
	if enemy == null or not enemy.alive or enemy.out_of_game or enemy.character_generation != int(sequence.context.entry_generations.get(str(enemy_id), -1)):
		return
	# 原有入场摸牌量；数值仍由模式常量与历史机缘计算。
	var entry_draw_count: int = ConquestModeService.REPLACEMENT_DRAW_COUNT + _host.conquest_mode.get_initial_hand_bonus()
	_host.draw(enemy_id, entry_draw_count)
	_host.add_log("%s以【%s】进入第%d关，体力补至%d并摸%d张牌。" % [enemy.display_name, GameDatabase.resolve_character_name(enemy.character_id), new_level, enemy.max_hp, entry_draw_count])


## 进入新一关时复活全部已阵亡的玩家方角色并使其回到游戏初始状态；仅在仍有存活玩家令对局延续到新一关时存在此类角色。
## “游戏初始状态”指：保留开局武将并重装全新固有技能实例（限定技等内部状态归零）、机缘历史重置为本难度开局机缘、
## 局内获得与临时技能全部移除、体力回满至初始上限、复活次数恢复难度初始值、重新摸取开局数量的起始手牌。
## 复活发生在敌方新武将入场之后、本关全体机缘选择之前，因此复活者照常参与该次投票或各自选择。
## 单人局玩家阵亡即终局，本函数在单人局中自然不产生任何效果；击杀统计等终局结算数据不属于玩法状态，保持累计。
func _revive_dead_conquest_players_for_new_level(new_level: int) -> void:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null:
		return
	# 本次实际阵亡身份快照；每名角色的清理、复位与补摸按顺序等待。
	var steps: Array[Callable] = []
	for conquest_player_id: int in _host.conquest_mode.get_player_ids():
		# 原阵亡角色；活着的同伴不进入复位流程。
		var fallen_player: PlayerState = _host.state.get_player(conquest_player_id)
		if fallen_player == null or fallen_player.alive:
			continue
		steps.append(_clear_conquest_revival_cards.bind(conquest_player_id, fallen_player.character_generation))
		steps.append(_reset_conquest_revived_player.bind(conquest_player_id, fallen_player.character_generation, new_level))
	_host.run_rule_sequence(steps, {"sequence_kind":"conquest_revival"})


## 清理本次复活的原区域快照；取消保留源事实，不提前pop实体或清空数组。
func _clear_conquest_revival_cards(_sequence: RuleStepSequence, conquest_player_id: int, generation: int) -> void:
	# 原角色当前状态；已经复活或换将就不再消费旧请求。
	var fallen_player: PlayerState = _host.state.get_player(conquest_player_id)
	if fallen_player != null and not fallen_player.alive and fallen_player.character_generation == generation:
		_discard_all_conquest_player_cards(fallen_player)


## 区域清理完整结束后复位原阵亡角色，起始摸牌仍作为本步骤的子内容等待。
func _reset_conquest_revived_player(_sequence: RuleStepSequence, conquest_player_id: int, generation: int, new_level: int) -> void:
	# 待复位原角色；子窗口换将后不能重置新武将。
	var fallen_player: PlayerState = _host.state.get_player(conquest_player_id)
	if fallen_player == null or fallen_player.alive or fallen_player.character_generation != generation:
		return
	# 机缘历史重置为本难度开局机缘；通用效果缓存与公开快照缓存均通过首尾哨兵自动识别整体替换。
	fallen_player.acquired_opportunity_ids = _host.conquest_mode.get_player_starting_opportunity_ids()
	# 局内获得与临时技能记录清空；随后的固有技能重装会先卸载全部旧运行时实例，包括机缘获得技能。
	fallen_player.acquired_skills.clear()
	fallen_player.temporary_skills.clear()
	fallen_player.hand_limit_bonus = 0
	# 重装武将固有技能；创建全新实例使限定技已用标记等跨回合内部状态回到开局值。
	_host._reinstall_character_skills_for_player(fallen_player)
	# 存活与回合规则状态复位；身份在过关斩将中开局即明置，保持公开不变。
	fallen_player.alive = true
	fallen_player.dying = false
	fallen_player.death_confirmed = false
	fallen_player.out_of_game = false
	fallen_player.out_of_game_until_round = -1
	fallen_player.chained = false
	# 复活复位沿用既有正面状态；声明「武将牌始终背面向上」的武将保持背面。
	# 本流程在复位之前已经重装武将技能（见上方 _reinstall_character_skills_for_player），因此这里能读到正确的锁定结论。
	if not _host.is_face_down_locked(fallen_player.player_id):
		fallen_player.face_down = false
	fallen_player.non_locked_skills_disabled = false
	fallen_player.non_locked_skill_disable_sources.clear()
	fallen_player.character_corner_text = ""
	fallen_player.character_corner_text_entries.clear()
	fallen_player.skipped_phases.clear()
	fallen_player.slash_count = 0
	fallen_player.wine_used = false
	fallen_player.wine_bonus = 0
	fallen_player.wooden_ox_used = false
	# 初始体力与上限；机缘历史已重置，因此这里恢复的就是“武将基础+难度机缘”的开局数值，护盾同步归零。
	_host._refresh_pre_game_character_stats(fallen_player)
	# 复活次数恢复本难度初始值；已用计数同步归零。
	_host.conquest_mode.reset_player_revives_to_initial(conquest_player_id)
	# 开局数量的起始手牌；使用本局锁定的初始手牌数并叠加该玩家难度“初始手牌数”机缘，与正式开局完全一致。
	var revival_hand_count: int = _host._starting_hand_count + _host.get_acquired_opportunity_effect_total(conquest_player_id, "initial_hand_bonus")
	_host.draw(conquest_player_id, revival_hand_count)
	_host.add_log("第%d关开始，%s复活并回到初始状态：体力%d/%d，摸%d张起始手牌。" % [new_level, _host.format_player_state_log_name(fallen_player), fallen_player.hp, fallen_player.max_hp, revival_hand_count])


## 整层敌方完成重新入场后发起玩家方机缘选择；层结算过渡仍保持阻塞，防止旧回合在机缘前重建操作。
func _queue_conquest_replacement_opportunity(context: Dictionary) -> void:
	_begin_conquest_replacement_opportunity(context)


## 展示等待结束后发起玩家方机缘；机缘自身会接管暂停令牌，失败时才立即恢复原回合后继。
## 联机多人局中全体存活玩家按本局“投票选择/各自选择”设置共同参与，单人局保持原有仅玩家三选一。
func _begin_conquest_replacement_opportunity(context: Dictionary) -> void:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null:
		_cancel_conquest_replacement_opportunity_preview()
		return
	if _begin_conquest_group_opportunity("conquest_enemy_replacement", context):
		return
	_finish_conquest_replacement_turn(context)


## 取消敌方换将表现等待并清除过渡状态；重开、异常终局和无候选武将均通过本入口清理。
func _cancel_conquest_replacement_opportunity_preview() -> void:
	if _host.game_flow_pacer != null:
		_host.game_flow_pacer.cancel(_host.CONQUEST_REPLACEMENT_OPPORTUNITY_TASK_KEY)
	_host._conquest_replacement_transition_active = false


## 弃置过关斩将敌方当前区域内的全部牌；手牌、装备、判定区与木牛“粮”均属于“区域内所有牌”。
## 补充：玩家复活现与敌方换将共同复用该入口，因此参数允许传入过关斩将中的任一角色。
func _discard_all_conquest_player_cards(player: PlayerState) -> void:
	if player == null:
		return
	# 原区域全部实体身份；一次快照保证取消或新增牌不会令循环自旋。
	var selected_uids: Array[int] = []
	for card: CardInstance in player.hand + player.equipment.values() + player.judgment_area + player.wooden_ox_storage:
		selected_uids.append(card.uid)
	_host.begin_discard_cards(player.player_id, selected_uids, ["hand", "equipment", "judgment", "wooden_ox"], -1, "conquest_revival", Callable(), false)


## 重新安装过关斩将获得技能机缘；武将切换会卸载旧运行时实例，因此所有历史技能机缘需按服务快照恢复。
## 返回本层新增的技能机缘ID，供调用方把同一奖励同步给其他在场敌人。
func _restore_conquest_enemy_skills(enemy: PlayerState) -> Array[String]:
	# 本层新增技能机缘；服务确保技能机缘与已获技能、当前新武将固有技能均不重复。
	var newly_awarded_skill_opportunity_ids: Array[String] = []
	if enemy == null or _host.conquest_mode == null:
		return newly_awarded_skill_opportunity_ids
	newly_awarded_skill_opportunity_ids = _host.conquest_mode.ensure_skill_opportunity_rewards(enemy)
	_record_conquest_enemy_opportunities(newly_awarded_skill_opportunity_ids)
	for opportunity_id: String in _host.conquest_mode.get_enemy_skill_opportunity_ids():
		# 当前历史机缘定义；只有获得技能效果需要在每次新武将入场时重新安装运行时实例。
		var opportunity_card: Dictionary = OpportunityCatalog.get_card(opportunity_id)
		if str(opportunity_card.get("effect", "")) != "grant_skill":
			continue
		_host.grant_acquired_skill(enemy.player_id, str(opportunity_card.get("skill_id", "")), int(opportunity_card.get("per_turn_limit", 0)), int(opportunity_card.get("total_limit", 0)), "conquest", false, int(opportunity_card.get("per_round_limit", 0)))
	return newly_awarded_skill_opportunity_ids


## 把本层新获得的过关斩将机缘写入全体敌方永久历史；右键武将详情据此按实际获取顺序显示对应品质与原文。
## 关卡机缘是“每个敌人都会获得”的全局奖励：本层全部敌人阵亡并进入下一层时，历史同步追加到每名敌人身上，
## 因此摸牌阶段、【杀】次数与伤害加成等运行时汇总在多人局对全部敌人一致生效；每层每项机缘只记录一次。
func _record_conquest_enemy_opportunities(opportunity_ids: Array[String]) -> void:
	if _host.conquest_mode == null or _host.state == null or opportunity_ids.is_empty():
		return
	# 全体敌方稳定ID；单人局退化为唯一敌人，行为与既有版本完全一致。
	var enemy_ids: Array[int] = _host.conquest_mode.get_enemy_ids()
	for opportunity_id: String in opportunity_ids:
		# 当前机缘定义；目录异常时不写入无效历史，避免详情出现无法解析的占位条目。
		var opportunity_card: Dictionary = OpportunityCatalog.get_card(opportunity_id)
		if opportunity_card.is_empty():
			continue
		for enemy_id: int in enemy_ids:
			# 当前敌方角色；换将过渡中的阵亡敌人同样写入历史，新武将入场时立即按完整历史汇总数值。
			var enemy: PlayerState = _host.state.get_player(enemy_id)
			if enemy != null:
				enemy.acquired_opportunity_ids.append(opportunity_id)
		_host.add_log("第%d关敌方获得%s机缘：%s" % [_host.conquest_mode.get_level() if _host.conquest_mode != null else 0, OpportunityCatalog.get_quality_name(str(opportunity_card.get("quality", ""))), str(opportunity_card.get("description", ""))])


## 兼容旧存档或外部工具直接补发关卡奖励时，把新增机缘的增量效果同步给其他在场敌人；正式整层换将流程会让全体敌人按完整历史重算，不调用本入口。
## 体力上限按新增数值直接累加（当前体力不变），手牌上限重读服务汇总，技能机缘立即安装运行时实例。
## 摸牌阶段、【杀】次数与伤害加成从各敌人自身机缘历史动态汇总，历史写入后自然生效，无需在此处理。
func _apply_conquest_awards_to_standing_enemies(entering_enemy_id: int, newly_awarded_opportunity_ids: Array[String]) -> void:
	if _host.conquest_mode == null or _host.state == null or newly_awarded_opportunity_ids.is_empty():
		return
	# 本层新增的体力上限总量；只统计目录中的max_hp效果，其他效果不改变即时体力属性。
	var max_hp_delta: int = 0
	for opportunity_id: String in newly_awarded_opportunity_ids:
		if OpportunityCatalog.get_effect_id(opportunity_id) == "max_hp":
			max_hp_delta += OpportunityCatalog.get_effect_count(opportunity_id)
	for enemy_id: int in _host.conquest_mode.get_enemy_ids():
		if enemy_id == entering_enemy_id:
			continue
		# 当前在场敌人；死亡或缺失的敌人由其后续换将流程按完整历史重算，不在此处理。
		var standing_enemy: PlayerState = _host.state.get_player(enemy_id)
		if standing_enemy == null or not standing_enemy.alive:
			continue
		if max_hp_delta > 0:
			standing_enemy.max_hp += max_hp_delta
		# 手牌上限重读服务汇总；与入场敌人的基础属性刷新使用同一唯一数值来源。
		standing_enemy.mode_hand_limit_bonus = _host.conquest_mode.get_hand_limit_bonus()
		for opportunity_id: String in newly_awarded_opportunity_ids:
			# 当前新增机缘定义；技能机缘立即安装，已拥有同名技能的敌人由授予入口自动去重。
			var opportunity_card: Dictionary = OpportunityCatalog.get_card(opportunity_id)
			if str(opportunity_card.get("effect", "")) != "grant_skill":
				continue
			_host.grant_acquired_skill(standing_enemy.player_id, str(opportunity_card.get("skill_id", "")), int(opportunity_card.get("per_turn_limit", 0)), int(opportunity_card.get("total_limit", 0)), "conquest", false, int(opportunity_card.get("per_round_limit", 0)))


## 从牌堆或弃牌堆随机取出至多四张不同装备子类别的牌并直接装备给刚入场敌方；空类别不会以其他类别替代。
func _equip_conquest_enemy_from_piles(enemy_player_id: int) -> void:
	if _host.conquest_mode == null or not _host.conquest_mode.should_equip_distinct_subtypes():
		return
	var cards_by_subtype: Dictionary = {}
	for subtype: String in EquipmentSubtype.ALL:
		cards_by_subtype[subtype] = []
	for pile_variant: Variant in [_host.state.draw_pile, _host.state.discard_pile]:
		for card_variant: Variant in pile_variant as Array:
			var card: CardInstance = card_variant as CardInstance
			if card == null:
				continue
			var definition: Dictionary = GameDatabase.get_card(card.definition_id)
			var subtype: String = str(definition.get("subtype", ""))
			if str(definition.get("type", "")) == "equipment" and EquipmentSubtype.is_valid(subtype):
				(cards_by_subtype[subtype] as Array).append(card)
	var available_subtypes: Array[String] = []
	for subtype: String in EquipmentSubtype.ALL:
		if not (cards_by_subtype.get(subtype, []) as Array).is_empty():
			available_subtypes.append(subtype)
	_host._shuffle_array(available_subtypes)
	# 原入场代次；授予中插入换将时终止剩余旧请求。
	var generation: int = _host.state.get_player(enemy_player_id).character_generation
	# 有限子类别步骤；成功计数只在装备完整结束后累加。
	var steps: Array[Callable] = []
	for subtype: String in available_subtypes:
		# 原候选身份；等待后只使用原牌，不从新牌堆补选替代实体。
		var candidate_uids: Array[int] = []
		for candidate: CardInstance in cards_by_subtype[subtype]:
			candidate_uids.append(candidate.uid)
		steps.append(_select_conquest_equipment_step.bind(candidate_uids))
		steps.append(_install_conquest_equipment_step)
		steps.append(_record_conquest_equipment_step)
	steps.append(_finish_conquest_equipment_step)
	_host.run_rule_sequence(steps, {"sequence_kind":"conquest_equipment", "player_id":enemy_player_id, "generation":generation, "equipped_count":0, "selected_uid":-1})


## 每类只抽取一张原候选并等待移入处理区；上限按实际完整装备数计算。
func _select_conquest_equipment_step(sequence: RuleStepSequence, candidate_uids: Array[int]) -> void:
	sequence.effect_result = null
	sequence.context["selected_uid"] = -1
	# 原入场角色；无效角色不继续消耗随机数或移动公共牌。
	var player: PlayerState = _host.state.get_player(int(sequence.context.player_id))
	if player == null or not player.alive or player.out_of_game or player.character_generation != int(sequence.context.generation) or int(sequence.context.equipped_count) >= ConquestModeService.LEVEL_FOURTEEN_EQUIPMENT_SUBTYPE_COUNT or candidate_uids.is_empty():
		return
	# 本次随机材料；随机来源仍属于权威控制器。
	var card_uid: int = candidate_uids[_host._rng.randi_range(0, candidate_uids.size() - 1)]
	sequence.context["selected_uid"] = card_uid
	sequence.effect_result = _host.begin_card_move(card_uid, "processing", -1, "conquest_equipment", {"allowed_source_zones":["draw_pile", "discard_pile"], "source_player_id":-1})


## 公共材料移动完成后才安装；装备Before取消后仍使用普通回收流程处理原材料。
func _install_conquest_equipment_step(sequence: RuleStepSequence) -> void:
	if sequence.effect_result == null or sequence.effect_result.count != 1:
		sequence.effect_result = null
		return
	# 原入场角色；等待处理区移动期间换将或死亡时不再装备。
	var player: PlayerState = _host.state.get_player(int(sequence.context.player_id))
	# 已移入的原材料；子效果取得后不再补造。
	var card: CardInstance = _host._find_processing_card(int(sequence.context.selected_uid))
	sequence.effect_result = null
	if card == null:
		return
	if player == null or not player.alive or player.out_of_game or player.character_generation != int(sequence.context.generation):
		_host._move_to_discard(card, -2, false)
		return
	sequence.effect_result = _host.equip_from_processing(player.player_id, card)


## 只统计已实际安装的装备；失败且仍在处理区的原牌逐张正常回收。
func _record_conquest_equipment_step(sequence: RuleStepSequence) -> void:
	if sequence.effect_result != null and sequence.effect_result.success:
		sequence.context["equipped_count"] = int(sequence.context.equipped_count) + 1
	# 当前原材料；不回收已在其他玩家区域的牌。
	var card: CardInstance = _host._find_processing_card(int(sequence.context.selected_uid))
	if card != null:
		_host._move_to_discard(card, -2, false)


## 全部子类别尝试结束后按实际装备数记录一次授予日志。
func _finish_conquest_equipment_step(sequence: RuleStepSequence) -> void:
	if int(sequence.context.equipped_count) > 0:
		_host.add_log("第%d关敌方随机装备了%d张不同子类别的装备牌。" % [_host.conquest_mode.get_level(), int(sequence.context.equipped_count)])


## 在敌方换将后的玩家机缘全部结算后恢复对局；玩家回合维持原阶段，敌方回合立即以死亡中断语义交给玩家。
func _finish_conquest_replacement_turn(context: Dictionary) -> void:
	if _host.state == null or _host.state.game_over or _host.conquest_mode == null:
		return
	var enemy_id: int = int(context.get("defeated_enemy_id", _host.conquest_mode.get_enemy_id()))
	if _host.state.current_player_id == enemy_id:
		_host.state.current_phase = "conquest_enemy_replacing"
		_host.state.phase_index = -1
		_host._advance_after_current_player_death(enemy_id, int(context.get("defeated_character_generation", -1)))
		_host._conquest_replacement_transition_active = false
		return
	_host.state.current_phase = str(context.get("resume_phase", _host.state.current_phase))
	_host.state.phase_index = int(context.get("resume_phase_index", _host.state.phase_index))
	_host._conquest_replacement_transition_active = false
	# 玩家击杀敌方后必须恢复被死亡与机缘依次暂停的原卡牌结算；排空后才创建下一次出牌选择，避免机缘结束留在无交互的出牌阶段。
	_host._resume_settlement_pipeline()
	if _host.event_scheduler != null:
		_host.event_scheduler.drain()
	if _host.state.current_phase == "play" and not _host.has_pending_play_interaction() and _host._active_card_resolutions.is_empty() and not _host._has_active_play_choice():
		_host._begin_play_choice(_host.state.current_player_id)
	_host._emit_state()
	_host._ensure_ai_progress_after_resolution()
