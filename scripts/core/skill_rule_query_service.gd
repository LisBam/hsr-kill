extends RefCounted

## 技能对手牌、距离、次数和目标限制的聚合查询。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 汇总指定玩家全部已安装技能的次数解除钩子；技能只读取卡牌定义，不修改使用历史。
func skill_ignores_play_count_limit(player_id: int, card_definition: Dictionary) -> bool:
	# 当前玩家技能实例表；临时技能与武将固有技能共用同一容器，因此会自然参与查询。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；任一技能明确解除限制即可通过，不要求其他技能重复确认。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and skill.ignores_play_count_limit(card_definition):
			return true
	return false


## 汇总指定玩家全部已安装技能的“不计入使用次数限制”钩子；该语义不解除使用前已经达到的上限。
func skill_card_use_does_not_count_toward_play_limit(player_id: int, card_definition: Dictionary) -> bool:
	# 当前玩家技能实例表；固有、临时与局内获得技能使用同一纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；查询不得移动牌、创建选择或直接修改次数历史。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and skill.does_not_count_toward_play_limit(card_definition):
			return true
	return false


## 汇总指定玩家全部已安装技能对某张牌 play_limit 的额外次数加成；返回非负整数，由卡牌规则服务叠加到配置上限。
func skill_play_count_limit_bonus(player_id: int, card_definition: Dictionary) -> int:
	# 加成总和；多个技能可同时对同一牌族生效并累加。
	var total_bonus: int = 0
	# 当前玩家技能实例表；模式技能与武将技能共用同一容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；无效对象跳过。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect():
			total_bonus += maxi(skill.get_play_count_limit_bonus(card_definition), 0)
	# 【杀】次数机缘按共同次数组作用于普通、火与雷【杀】，普通机缘模式与过关斩将使用同一历史查询。
	if str(card_definition.get("play_limit_group", card_definition.get("id", ""))) == "slash":
		total_bonus += _host.get_acquired_opportunity_effect_total(player_id, "slash_play_limit_bonus")
	return total_bonus


## 汇总指定玩家全部已安装技能的卡牌距离解除钩子；任一技能生效即可忽略该牌的距离限制。
func skill_ignores_card_distance_limit(player_id: int, card_definition: Dictionary) -> bool:
	# 当前玩家技能实例表；临时技能与固有技能通过相同纯查询入口参与距离规则。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；距离钩子不得移动牌、消耗次数或创建选择。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and skill.ignores_card_distance_limit(card_definition):
			return true
	# 当前逻辑牌族；公开标记可以声明“每个全局回合首次使用该牌族时忽略距离”，使用历史仍由控制器统一判断。
	var card_group: String = str(card_definition.get("play_limit_group", card_definition.get("id", "")))
	if _host.player_mark_service != null and _host.player_mark_service.allows_first_group_use_to_ignore_distance(player_id, card_definition) and not _host.has_used_card_group_this_turn(player_id, card_group):
		return true
	return false


## 汇总指定玩家全部已安装技能对“某张牌指向某名目标”的距离解除钩子；任一技能生效即可忽略该目标上的距离限制。
## 与 skill_ignores_card_distance_limit 的分工：本入口携带目标ID；只看最远目标的技能必须走这里，
## 走无目标版本会让同一张牌对所有角色一并解限。两个入口并列取“或”，互不覆盖。
func skill_ignores_card_distance_limit_to_target(player_id: int, card_definition: Dictionary, target_id: int) -> bool:
	# 当前玩家技能实例表；与无目标版本共用同一纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；距离钩子不得移动牌、消耗次数或创建选择。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and skill.ignores_card_distance_limit_to_target(card_definition, target_id):
			return true
	return false


## 汇总指定玩家全部已安装技能提供的“自己是自己使用某张牌的合法目标”规则；任一技能生效即可指定自己。
## 该入口与两个距离解除入口并列但语义不同：距离解除放宽的是“能打多远”，本入口放宽的是
## “使用者本人是否可以进入目标集合”，因此全体目标牌自动展开时也由本入口决定是否保留使用者自己。
func skill_allows_self_as_card_target(player_id: int, card_definition: Dictionary) -> bool:
	# 当前玩家技能实例表；固有、模式与临时技能共用同一纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；本钩子不得移动牌、消耗次数或创建选择。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and skill.allows_self_as_card_target(card_definition):
			return true
	return false


## 统计指定角色手牌中“不计入手牌上限”的实体牌数量；只在两个弃牌阶段计算溢出张数时使用。
## 判定来源是持有者全部已安装技能的纯查询钩子，因此同一套规则在普通弃牌阶段与额外弃牌阶段完全一致。
## 本函数不移动牌、不改变牌面，也不修改 PlayerState.get_hand_limit()，
## 因此界面与AI读取的手牌上限数值保持既有语义，只有“实际需要弃置的张数”被相应减少。
func count_hand_limit_exempt_cards(player_id: int) -> int:
	# 目标角色；无效角色没有手牌可统计。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return 0
	# 当前角色的已安装技能表；为空时全部手牌都计入上限，函数退化为零成本查询。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	if player_skills.is_empty():
		return 0
	# 不计入上限的手牌张数；逐张独立判定，同一角色的多个技能可以各自豁免不同的牌。
	var exempt_count: int = 0
	for card: CardInstance in player.hand:
		# 当前手牌的静态定义；未知定义不享受任何豁免，避免异常数据意外放宽上限。
		var definition: Dictionary = GameDatabase.get_card(card.definition_id)
		# 豁免范围按持有者全部技能逐层检查；不叠加重复计数，任一技能命中即计入一次。
		for skill_variant: Variant in player_skills.values():
			var skill: SkillDefinition = skill_variant as SkillDefinition
			if skill == null or not skill.can_use_effect():
				continue
			if skill.does_not_count_toward_hand_limit(card, definition):
				exempt_count += 1
				break
	return exempt_count


## 汇总指定玩家全部已安装技能对某张牌的目标改写预览；按技能安装顺序串联，前一项结果作为后一项输入。
## 该入口为只读查询：只让界面在提交前看到与规则结算一致的最终目标，不写入任何用牌上下文。
## 真实的目标改写发生在整牌 useCard 时机并经 replace_card_use_targets 端口提交，两者必须使用同一份判定条件。
func preview_skill_card_use_targets(player_id: int, card_definition: Dictionary, target_ids: Array[int]) -> Array[int]:
	# 串联改写结果；初始为规范化目标，逐技能应用预览改写。
	var preview_target_ids: Array[int] = target_ids.duplicate()
	# 当前玩家技能实例表；固有、模式与临时技能共用同一纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；预览钩子不得移动牌、消耗次数或创建选择。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect():
			preview_target_ids = skill.preview_card_use_targets(card_definition, preview_target_ids)
	return preview_target_ids


## 汇总指定来源角色全部技能对某名目标的最终距离修正；技能按安装顺序串联，返回值最低为1。
func modify_skill_distance_to_target(player_id: int, target_id: int, current_distance: int) -> int:
	# 串联后的距离；每项技能读取上一项结果，允许通用加减与“固定为1”效果自然组合。
	var modified_distance: int = maxi(current_distance, 1)
	# 当前玩家技能实例表；固有、模式与临时技能共用纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；距离修正不得移动牌、记录发动或创建选择。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect():
			modified_distance = maxi(skill.modify_distance_to_target(target_id, modified_distance), 1)
	return modified_distance


## 汇总指定角色全部技能对最终攻击范围的修正；技能按安装顺序串联，返回值最低为1。
## 与 modify_skill_distance_to_target 完全同构：只遍历该角色**此刻实际安装**的技能实例，
## 因此换将、失去技能与再获得技能都会立即反映到攻击范围判定结果，无需额外清理。
## 传入的是武器结算后的基础范围（无武器为1），技能在此基础上加减。
func modify_skill_attack_range(player_id: int, current_range: int) -> int:
	# 串联后的攻击范围；每项技能读取上一项结果，允许通用加减与「固定为N」效果自然组合。
	var modified_range: int = maxi(current_range, 1)
	# 当前玩家技能实例表；固有、模式与临时技能共用同一纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；攻击范围修正不得移动牌、记录发动或创建选择。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect():
			modified_range = maxi(skill.modify_attack_range(modified_range), 1)
	return modified_range


## 汇总指定角色是否被任一已安装技能声明为「武将牌始终背面向上」；无此声明的角色恒返回false。
## 与距离改写等纯查询同构：只遍历该角色**此刻实际安装**的技能实例，不缓存、不记名单，
## 因此换将、失去技能与再获得技能都会立即反映到判定结果。
## 锁定后段不按「非锁定技失效」过滤：半锁定技被压制时，其锁定描述仍然成立。
func is_face_down_locked(player_id: int) -> bool:
	# 目标角色状态；不存在的角色没有可判定的技能容器。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return false
	# 当前玩家技能实例表；固有、模式、临时与局内获得技能共用纯查询容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；翻面锁定查询不得修改任何状态。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.locks_face_down():
			return true
	return false
