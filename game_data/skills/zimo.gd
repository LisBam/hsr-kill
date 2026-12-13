extends SkillDefinition

## 【自摸】技能源码。出牌阶段主动技，按当前手牌花色数分成两条互斥分支：
## 分支A（手牌花色数少于4）：从牌堆中随机获得一张与手牌花色均不同的牌，然后视为使用一张【杀】或任意本局尚未以此法使用过的普通锦囊牌。
## 分支B（手牌花色数不少于4）：弃置一种花色的所有手牌，并把本技能改为“出牌阶段限两次”直到回合结束。
##
## 两条分支共用同一个发动计数：原文**没有**“出牌阶段限一次”表述，因此基础状态下不限次；
## 分支A在发动瞬间计数、分支B在弃置完成后计数，并在本回合内把上限改写为原文声明的两次。
## 因此“先发动分支B、再发动分支A”恰好用满两次，而且分支B之前的任何发动都计入这“两次”之内。

## 未改写前的出牌阶段发动上限；-1表示原文基础状态的“不限次”，比较时只有非负上限才参与拦截。
const UNLIMITED_PLAY_PHASE_LIMIT: int = -1

## 改写后的出牌阶段发动上限；数值2来自原文“改为出牌阶段限两次”。
const EXTENDED_PLAY_PHASE_LIMIT: int = 2

## 花色数阈值；手牌花色数少于该值时走分支A，否则走分支B。
const SUIT_COUNT_THRESHOLD: int = 4

## 参与花色统计与分支B选项的实体花色；无花色（none）手牌不计入花色数，也不会成为分支B的选项。
const CARD_SUITS: Array[String] = ["spade", "heart", "club", "diamond"]

## 花色符号；仅用于分支B的内联选项文本。
const SUIT_SYMBOLS: Dictionary = {"spade":"♠", "heart":"♥", "club":"♣", "diamond":"♦"}

## 花色中文名；仅用于分支B的内联选项文本。
const SUIT_NAMES: Dictionary = {"spade":"黑桃", "heart":"红桃", "club":"梅花", "diamond":"方块"}

## 分支A的固定获得牌数；数值1来自原文“获得一张”。
const DRAW_COUNT: int = 1

## 分支A随机获得牌的随机历史类型；写入 state.random_history，保证固定种子回放与测试复现同一抽取结果。
const DRAW_GAIN_RANDOM_HISTORY_KIND: String = "zimo_suit_random_gain"

## 视为使用的基本牌牌名；原文为“一张【杀】”，固定使用普通【杀】定义。
const SLASH_DEFINITION_ID: String = "sha"

## 视为使用的牌大类：锦囊牌。
const TRICK_TYPE: String = "trick"

## 视为使用的锦囊子类：普通锦囊牌。延时锦囊与响应类锦囊（【无懈可击】）都不在原文范围内。
const NORMAL_TRICK_SUBTYPE: String = "normal"

## 由核心层自动展开目标的模式；这些牌的目标集合由规则唯一确定，界面只需预填、玩家直接确认。
const AUTO_TARGET_MODES: Array[String] = ["all_others", "all_players", "self", "self_wounded"]

## 视为使用不修改任何牌面规则；统一使用空覆写让核心层走标准虚拟牌校验。
const EMPTY_OVERRIDES: Dictionary = {}

## 选择类别：分支A的“选牌并选目标”虚拟手牌请求。
const CHOICE_PICK_EFFECT: String = "zimo_pick_effect"

## 选择类别：分支B的花色内联选项。
const CHOICE_PICK_SUIT: String = "zimo_pick_suit"

## 技能选择请求的标题；界面交互面板与提示文本共用同一来源。
const SELECTION_TITLE: String = "自摸"

## 分支A的请求提示；说明候选来源与目标规则，避免玩家误以为真的获得了这些牌。
const SELECTION_PROMPT: String = "请选择视为使用的牌"

## 分支B的请求提示；明确弃置范围是该花色的全部手牌。
const SUIT_PROMPT: String = "请选择要弃置全部手牌的花色"

## AI主动发动评分；取值足够大，使AI在自己出牌阶段满足条件时稳定选择发动。
const AI_ACTION_BASE: float = 20.0

## AI确认提交选择的固定收益；必须严格大于取消得到的0分，保证AI不会因为保守而放弃效果。
const AI_COMMIT_REWARD: float = 100.0

## AI对分支B弃置花色的惩罚系数；每张被弃置的手牌按该系数降低偏好，使AI优先弃置张数最少的花色。
const AI_SUIT_DISCARD_PENALTY: float = 0.6

## AI对【杀】的额外偏好；【杀】能直接造成伤害，其他条件相同时优先选择。
const AI_SLASH_BONUS: float = 0.5

## 分支A选择请求的通用层转义标志键；置位后通用选择评分不再按“自己选中的牌即自己支付的费用”扣分。
##
## 必须置位的原因：虚拟候选的 min_card_select 为1，通用层会因此在目标评分分支之前直接返回
## “所选牌保留价值的负值”，把只是选择介质的虚拟牌当成真实付出的成本，且永远不评估目标。
## 置位后本请求的收益完全由 score_ai_choice 表达。
const AI_CHOICE_SKILL_SCORED_KEY: String = "ai_choice_skill_scored"

## 代理用牌动作的动作类型；虚拟牌按“使用牌”交给统一评估端口，与手牌走同一套牌效口径。
const VIRTUAL_USE_ACTION_TYPE: String = "use_card"

## 代理用牌动作的颜色；虚拟牌没有花色点数，因此固定none，不伪造成某一颜色去骗取防具豁免。
const VIRTUAL_CARD_COLOR: String = "none"

## 请求上下文里的取消按钮隐藏声明键；置位后界面直接暗置取消按钮，而不是留下一个“可见可按但点了没反应”的入口。
##
## 分支A一旦发动就已经获得过牌，取消只会被 _continue_effect_selection 重新打开同一询问，
## 因此这个窗口在语义上不存在“放弃”出口：规则层用 allow_cancel=false 表达“取消不是合法提交”，
## 本声明进一步要求界面不要绘制这个无效入口。
const HIDE_CANCEL_BUTTON_KEY: String = "hide_cancel_button"

## 当前出牌阶段已经发动的次数；进入每个出牌阶段时归零，基础状态不作为拦截条件，只有本回合完成过分支B后才与改写后的上限比较。
var _used_this_play_phase: int = 0

## 已经把上限改写为“出牌阶段限两次”的回合号；-1表示本局尚未改写，与当前回合号比较实现“直到回合结束”的到期。
var _extended_limit_turn_number: int = -1


## 写入主动技静态信息；技能正文逐字保持设计原文。
func _init() -> void:
	super({
		"id":"zimo",
		"audio":true,
		"name":"自摸",
		"trigger":"active/phaseUse",
		"enable":"phaseUse",
		"ui_enabled":true,
		"description":"出牌阶段，若你手牌中的牌花色数少于4，你可以从牌堆中随机获得一张与手牌花色均不同的牌，然后你视为使用一张【杀】或任意未以此法使用过的普通锦囊牌。若你手牌中的牌花色数不少于4，你可以弃置其中一种花色的所有手牌，并令此技能改为“出牌阶段限两次”直到回合结束。",
	})


## 订阅出牌阶段开始以复原阶段额度；技能描述里的已使用记录在安装时同步一次，避免旧对局文本残留。
func install() -> void:
	subscribe_silent_timing("phaseUseBegin", _on_phase_use_begin, "player")
	_refresh_display_description()


## 每个出牌阶段把发动计数归零；基础状态不限次因此归零只服务“改写为限两次”后的计数，
## 改写状态本身由回合号控制到期，不在此处复原。
func _on_phase_use_begin(_event: RuleEvent) -> void:
	_used_this_play_phase = 0


## 检查出牌阶段归属、改写后的额度与当前分支是否至少存在一个可执行的完整效果。
func can_activate(_context: Dictionary = {}) -> bool:
	# 技能持有者；死亡、离场或非自身出牌阶段均不能发动。
	var owner: PlayerState = get_owner_skill_player().get_state()
	if owner == null or not owner.alive or owner.out_of_game:
		return false
	if host == null or host.state.current_player_id != owner_player_id or host.state.current_phase != "play":
		return false
	# 阶段额度；基础状态为-1（不限次），只有本回合完成过分支B后才按改写后的上限拦截。
	var play_phase_limit: int = _get_play_phase_limit()
	if play_phase_limit >= 0 and _used_this_play_phase >= play_phase_limit:
		return false
	if get_hand_suit_count(owner) < SUIT_COUNT_THRESHOLD:
		# 分支A：必须先存在“花色与当前手牌均不同”的摸牌堆实体，否则无法完成原文的“获得一张”。
		if _collect_draw_gain_candidate_uids(owner).is_empty():
			return false
		# 分支A：同时至少要有一种“视为使用”的完整合法选择，否则发动后只能白得一张牌。
		return not _build_effect_selection_data().is_empty()
	# 分支B：至少要有一张实体花色的手牌可以弃置。
	return not _collect_suit_groups(owner).is_empty()


## 发动技能；按当前手牌花色数进入分支A或分支B。
func activate(_context: Dictionary = {}) -> String:
	if not can_activate():
		return "【自摸】当前不满足发动条件。"
	# 技能持有者；can_activate 已确认存在且存活。
	var owner: PlayerState = get_owner_skill_player().get_state()
	if get_hand_suit_count(owner) < SUIT_COUNT_THRESHOLD:
		_activate_draw_branch(owner)
		return ""
	_activate_suit_branch(owner)
	return ""


## 本技能当前的出牌阶段发动上限；-1表示原文基础状态的“不限次”，只有本回合完成过分支B时才改写为2。
func _get_play_phase_limit() -> int:
	if _extended_limit_turn_number >= 0 and host != null and _extended_limit_turn_number == host.state.turn_number:
		return EXTENDED_PLAY_PHASE_LIMIT
	return UNLIMITED_PLAY_PHASE_LIMIT


## 统计一份玩家状态手牌中的实体花色数；无花色手牌不计入，结果范围0到4。
func get_hand_suit_count(owner: PlayerState) -> int:
	# 已出现花色集合；用字典去重，避免同花色多张手牌被重复计数。
	var suits: Dictionary = {}
	if owner == null:
		return 0
	for card: CardInstance in owner.hand:
		if CARD_SUITS.has(card.suit):
			suits[card.suit] = true
	return suits.size()


## 分支A：先从摸牌堆随机获得一张与当前手牌花色均不同的牌，再进入“选牌并选目标”的虚拟手牌交互。
##
## 计次时机：发动瞬间即计入本阶段已发动次数。基础状态不限次，但计数始终保留，
## 因此本回合稍后完成分支B改写上限时，这次发动同样占掉“限两次”中的一次；
## 之后的取消或目标失效只会重新选牌，既不重新获得牌也不再次计次。
## 获得动作本身被前置时机取消或失败时，不打开“视为使用”窗口，本次发动仍按已尝试消耗计数。
func _activate_draw_branch(owner: PlayerState) -> void:
	_used_this_play_phase += 1
	# 候选牌 UID；只包含花色与当前手牌所有实体花色均不同的摸牌堆实体。
	var candidate_uids: Array[int] = _collect_draw_gain_candidate_uids(owner)
	if candidate_uids.is_empty():
		return
	# 权威随机下标；随机历史记录本次抽取的候选规模与稳定上下文，供回放和测试复现。
	var picked_index: int = int(host.call("pick_random_candidate_index", candidate_uids.size(), DRAW_GAIN_RANDOM_HISTORY_KIND, {"skill_id":get_id(), "owner_player_id":owner_player_id, "candidate_count":candidate_uids.size(), "gain_count":DRAW_COUNT}))
	if picked_index < 0 or picked_index >= candidate_uids.size():
		return
	# 被抽中的摸牌堆实体 UID；后续获得端口会再次校验其仍在摸牌堆。
	var picked_card_uid: int = candidate_uids[picked_index]
	# 步骤数组：先等待获得动作完整结束，确认牌真的进入手牌后才重新打开虚拟选牌。
	var steps: Array[Callable] = []
	steps.append(func(sequence: RuleStepSequence) -> void:
		sequence.effect_result = host.call("gain_card_to_hand_by_uid", owner_player_id, picked_card_uid, get_id())
	)
	steps.append(_continue_after_draw_gain)
	run_steps(steps)


## 分支A获得牌后的续接：只有获得动作实际成功才打开“视为使用”选择。
func _continue_after_draw_gain(sequence: RuleStepSequence) -> void:
	if sequence == null or sequence.effect_result == null:
		return
	# 获得结果句柄；必须是已完成的 CardMoveResolutionService，且实际进入手牌。
	var movement: CardMoveResolutionService = sequence.effect_result as CardMoveResolutionService
	if movement == null or not movement.completed:
		return
	if int(movement.count) <= 0 or not bool(movement.result.get("success", false)):
		return
	_reopen_effect_selection()


## 返回摸牌堆中“花色与当前手牌所有实体花色均不同”的候选 UID；无花色牌不参与。
func _collect_draw_gain_candidate_uids(owner: PlayerState) -> Array[int]:
	# 候选结果；顺序沿用摸牌堆数组顺序，随机下标因此可复现。
	var result: Array[int] = []
	if owner == null or host == null or host.state == null:
		return result
	# 当前手牌已有的实体花色集合；无花色手牌不计入。
	var hand_suits: Dictionary = {}
	for card: CardInstance in owner.hand:
		if CARD_SUITS.has(card.suit):
			hand_suits[card.suit] = true
	for card: CardInstance in host.state.draw_pile:
		if CARD_SUITS.has(card.suit) and not hand_suits.has(card.suit):
			result.append(card.uid)
	return result


## 分支B：弹出包含每种花色的内联选项，玩家选择一种后弃置该花色全部手牌并把上限改写为2。
func _activate_suit_branch(owner: PlayerState) -> void:
	var suit_groups: Dictionary = _collect_suit_groups(owner)
	# 内联选项；只在确实有该花色手牌时出现，避免生成点了没有任何效果的空选项。
	var options: Array[Dictionary] = []
	for suit: String in CARD_SUITS:
		var suit_uids: Array = suit_groups.get(suit, []) as Array
		if suit_uids.is_empty():
			continue
		options.append({"id":suit, "label":"%s %s（%d张）" % [str(SUIT_SYMBOLS.get(suit, "")), str(SUIT_NAMES.get(suit, suit)), suit_uids.size()]})
	if options.is_empty():
		return
	# 花色到张数的映射；只用于AI评估弃置代价，不会泄露给其他玩家（选择请求只对持有者可见）。
	var suit_card_counts: Dictionary = {}
	for suit_variant: Variant in suit_groups.keys():
		suit_card_counts[str(suit_variant)] = (suit_groups[suit_variant] as Array).size()
	request_control_selection(SELECTION_TITLE, SUIT_PROMPT, options, true, {"kind":CHOICE_PICK_SUIT, "suit_card_counts":suit_card_counts})


## 建立或重新建立分支A的虚拟手牌选择请求；取消与目标失效都会回到这里且不重新获得牌。
func _reopen_effect_selection() -> void:
	# 当前可用效果数据；每次重新枚举都会重新过滤“本局已用过”的牌名与失效目标。
	var selection_data: Dictionary = _build_effect_selection_data()
	var entries: Array[Dictionary] = selection_data.get("entries", []) as Array[Dictionary]
	if entries.is_empty():
		# 已经没有可视为使用的牌：视为使用规则整体跳过，本次发动只结算获得牌。
		_refresh_display_description()
		return
	# 目标数量范围：单目标牌为1，【借刀杀人】等需要至少两名目标的牌由各自组合映射精确约束。
	# allow_cancel 保持 true：取消在本技能里是一个**有定义**的响应——它表示“重新选牌”，规则层照此重开同一询问，
	# 既不重新获得牌也不额外计次，因此规则层必须继续接受它（网络端提交空响应也不会让流程失控）。
	# 但界面上这个按钮对玩家毫无意义（点它只会看到同一个窗口再次出现），
	# 因此额外声明 HIDE_CANCEL_BUTTON_KEY 让界面直接暗置它，而不是留下“可见可按但点了没反应”的无效入口。
	# 上下文声明 ai_choice_skill_scored：本请求的收益完全由 score_ai_choice 表达，
	# 通用层不得再按虚拟牌的“保留价值”扣一次费用，否则同一张牌会被两层以相反符号重复计价。
	request_virtual_hand_card_target_selection(SELECTION_TITLE, SELECTION_PROMPT, entries, selection_data.get("min_targets", 1), selection_data.get("max_targets", 1), true, {"kind":CHOICE_PICK_EFFECT, AI_CHOICE_SKILL_SCORED_KEY:true, HIDE_CANCEL_BUTTON_KEY:true})


## 建立分支A的候选数据；返回条目数组与请求级目标数量范围，候选与目标都由权威规则枚举产生。
func _build_effect_selection_data() -> Dictionary:
	# 虚拟候选条目；顺序即手牌区显示顺序，【杀】固定排在首位。
	var entries: Array[Dictionary] = []
	# 全部候选的目标数量下限与上限；请求级范围必须覆盖所有候选，具体约束由每张牌的组合映射收紧。
	var min_targets: int = 1
	var max_targets: int = 1
	for definition_id: String in _get_effect_definition_ids():
		# 当前牌面定义；定义缺失或不在数据库登记时跳过，不生成无法校验的候选。
		var definition: Dictionary = GameDatabase.get_card(definition_id)
		if definition.is_empty():
			continue
		# 当前候选的完整合法目标组合；没有任何合法组合的牌不进入候选，避免玩家选中后无目标可选。
		var target_combinations: Array = _collect_target_combinations(definition_id, definition)
		if target_combinations.is_empty():
			continue
		# 当前候选条目；目标组合与自动目标都由请求端口翻译成占位UID键，技能侧不接触占位UID。
		var entry: Dictionary = {
			"definition_id":definition_id,
			"label":GameSettings.resolve_card_name(definition),
			"target_combinations":target_combinations,
		}
		if AUTO_TARGET_MODES.has(str(definition.get("target_mode", ""))):
			# 自动目标模式：整张牌的目标由规则唯一确定，界面预填后玩家直接确认。
			entry["auto_target_ids"] = (target_combinations[0] as Array).duplicate()
		entries.append(entry)
		min_targets = mini(min_targets, maxi(int(definition.get("min_targets", 1)), 1))
		max_targets = maxi(max_targets, maxi(int(definition.get("max_targets", 1)), 1))
	if entries.is_empty():
		return {}
	return {"entries":entries, "min_targets":min_targets, "max_targets":max_targets}


## 返回本局当前仍可“视为使用”的牌名 ID 列表；【杀】固定第一，其余普通锦囊按牌名稳定排序。
func _get_effect_definition_ids() -> Array[String]:
	# 结果列表；【杀】永远可用（只要有合法目标），普通锦囊受“未以此法使用过”约束。
	var result: Array[String] = []
	result.append(SLASH_DEFINITION_ID)
	# 本局已以此法使用过的普通锦囊牌名；【杀】不写入该名单，因此可以重复使用。
	var used_names: Array = host.call("get_skill_used_card_names", owner_player_id, get_id()) as Array
	# 当前模式牌堆包含的牌名集合；以本局 state.deck_id 为准，不能拿 GameDatabase.cards 全集代替。
	var mode_definition_ids: Dictionary = _get_current_mode_definition_ids()
	# 全部已登记牌名；排序后遍历保证候选顺序在本地、AI与网络三端完全一致。
	var all_card_ids: Array = GameDatabase.cards.keys()
	all_card_ids.sort()
	for card_id_variant: Variant in all_card_ids:
		# 当前牌名；【杀】已固定排在首位，此处跳过避免重复。
		var card_id: String = str(card_id_variant)
		if card_id == SLASH_DEFINITION_ID:
			continue
		# 当前牌面定义；只有普通锦囊才满足原文，延时锦囊与响应类锦囊都被排除。
		var definition: Dictionary = GameDatabase.get_card(card_id)
		if str(definition.get("type", "")) != TRICK_TYPE or str(definition.get("subtype", "")) != NORMAL_TRICK_SUBTYPE:
			continue
		# 模式过滤：只允许当前对局牌堆实际包含的普通锦囊。
		# 例：身份模式默认牌堆 standard_162 不含【水淹七军】，它不得进入本技能候选。
		if not mode_definition_ids.has(card_id):
			continue
		if bool(definition.get("delayed", false)) or used_names.has(card_id):
			continue
		result.append(card_id)
	return result


## 返回当前模式牌堆包含的全部卡牌定义 ID 集合；未知或缺省牌堆返回空集合。
func _get_current_mode_definition_ids() -> Dictionary:
	# 结果集合；只做成员判断，因此用字典而不是数组。
	var result: Dictionary = {}
	if host == null or host.state == null:
		return result
	# 本局牌堆配置标识；开局时由 MatchController 写入，存档恢复沿用同一值。
	var deck_id: String = str(host.state.deck_id)
	for definition_id: String in GameDatabase.get_deck_definition_ids(deck_id):
		result[definition_id] = true
	return result


## 枚举一张虚拟牌当前的完整合法目标组合；单目标牌为单元素组合，双目标牌为有序双元素组合。
func _collect_target_combinations(definition_id: String, definition: Dictionary) -> Array:
	# 合法目标 ID 列表；顺序沿用核心层座次顺序，组合生成因此稳定可复现。
	var legal_target_ids: Array[int] = host.card_rules.list_legal_virtual_targets(owner_player_id, definition_id)
	if legal_target_ids.is_empty():
		return []
	if AUTO_TARGET_MODES.has(str(definition.get("target_mode", ""))):
		# 自动目标模式：执行时核心层会忽略提交的目标数组并按行动顺序统一展开，
		# 因此这里只需给出展开后的完整集合；界面据此预填并让玩家直接确认。
		var auto_target_ids: Array[int] = []
		auto_target_ids.assign(legal_target_ids)
		return [auto_target_ids]
	# 目标上限；单目标牌只需要单元素组合，多目标牌必须改用全体角色候选池（理由见 _enumerate_target_combinations）。
	var maximum_target_count: int = maxi(int(definition.get("max_targets", 1)), 1)
	if maximum_target_count < 2:
		return _enumerate_target_combinations(definition_id, legal_target_ids, maximum_target_count)
	return _enumerate_target_combinations(definition_id, _get_seat_order_player_ids(), maximum_target_count)


## 按目标上限枚举完整有序组合，并逐条用权威虚拟牌校验筛选；借刀杀人等双目标牌因此只会生成双元素组合。
##
## 候选池不可复用单目标候选列表：list_legal_virtual_targets 是用**单元素数组**逐角色试算出来的，
## 对【借刀杀人】这类“有序双目标”牌，它只保留“自己以外的持武器角色”，把这同一个池子同时当作
## 第一个位置和第二个位置的候选，会同时漏掉两类合法组合——第二个位置的无武器角色（本应可以被杀），
## 以及没有任何合法第二目标的持武器角色（本应可以成为借刀对象）。
## 因此这里改用全体在场角色作为池子，由每个位置上的 validate_virtual_use 权威校验逐条回答“这条组合是否真的合法”。
func _enumerate_target_combinations(definition_id: String, candidate_target_ids: Array[int], maximum_target_count: int) -> Array:
	# 完整目标组合结果；每条组合都必须能通过 validate_virtual_use 的完整校验。
	var result: Array = []
	for target_id: int in candidate_target_ids:
		var single_combination: Array[int] = [target_id]
		if host.card_rules.validate_virtual_use(owner_player_id, definition_id, single_combination).is_empty():
			result.append(single_combination)
	if maximum_target_count < 2:
		return result
	for first_target_id: int in candidate_target_ids:
		for second_target_id: int in candidate_target_ids:
			if first_target_id == second_target_id:
				continue
			var pair_combination: Array[int] = [first_target_id, second_target_id]
			if host.card_rules.validate_virtual_use(owner_player_id, definition_id, pair_combination).is_empty():
				result.append(pair_combination)
	return result


## 返回全体仍在对局中的角色 ID；顺序沿用核心层座次顺序，使枚举结果在本地、AI与网络三端完全一致。
func _get_seat_order_player_ids() -> Array[int]:
	# 角色 ID 结果；脱离对局的纯规则测试没有权威状态时返回空数组，调用方自然得到空组合。
	var result: Array[int] = []
	if host == null or host.state == null:
		return result
	for player: PlayerState in host.state.players:
		if player != null and player.alive and not player.out_of_game:
			result.append(player.player_id)
	return result


## 按花色收集持有者手牌 UID；无花色手牌不进入任何分组，也不会成为分支B的选项。
func _collect_suit_groups(owner: PlayerState) -> Dictionary:
	# 花色到手牌 UID 数组的映射；数组在字典中按引用共享，后续追加即可。
	var groups: Dictionary = {}
	if owner == null:
		return groups
	for card: CardInstance in owner.hand:
		if not CARD_SUITS.has(card.suit):
			continue
		if not groups.has(card.suit):
			groups[card.suit] = []
		(groups[card.suit] as Array).append(card.uid)
	return groups


## 恢复本技能创建的选择请求；返回 true 表示本次响应已由本技能处理。
func continue_selection(context: Dictionary, response: ChoiceResponse) -> bool:
	if response == null:
		return false
	var choice_kind: String = str(context.get("kind", ""))
	if choice_kind == CHOICE_PICK_EFFECT:
		_continue_effect_selection(context, response)
		return true
	if choice_kind == CHOICE_PICK_SUIT:
		_continue_suit_selection(response)
		return true
	return false


## 恢复分支A的选牌与目标；取消或组合失效时重新选牌，不重新获得牌、不额外计次。
func _continue_effect_selection(context: Dictionary, response: ChoiceResponse) -> void:
	if not response.confirmed or response.card_ids.size() != 1:
		_reopen_effect_selection()
		return
	# 所选虚拟牌对应的真实牌名；占位UID由请求端口写入映射，技能侧不保存任何运行时状态。
	var definition_id: String = _resolve_virtual_definition_id(context, response.card_ids[0])
	if definition_id.is_empty():
		_reopen_effect_selection()
		return
	# 提交的目标数组；自动目标模式由核心层在执行时统一展开，这里只做完整合法性复核。
	var target_ids: Array[int] = []
	target_ids.assign(response.target_ids)
	if not host.card_rules.validate_virtual_use(owner_player_id, definition_id, target_ids).is_empty():
		_reopen_effect_selection()
		return
	# 只预留技能身份，取消或未通过用牌校验不会发声。正式声明时由牌事件选用语音。
	var declaration: Dictionary = view_as_declaration(target_ids)
	if not bool(host.call("execute_cardless_virtual_card_use", owner_player_id, definition_id, target_ids, "", EMPTY_OVERRIDES, {"source_skill_id":get_id()}, declaration)):
		_reopen_effect_selection()
		return
	# 使用记录：只有普通锦囊计入“未以此法使用过”的名单，【杀】可以重复使用。
	if definition_id != SLASH_DEFINITION_ID:
		host.call("add_skill_used_card_name", owner_player_id, get_id(), definition_id)
	announce_activation({"effect_definition_id":definition_id, "target_ids":target_ids.duplicate()}, declaration)
	_refresh_display_description()


## 恢复分支B的花色选择；确认后弃置该花色全部手牌并把本阶段上限扩展为2。
func _continue_suit_selection(response: ChoiceResponse) -> void:
	if not response.confirmed:
		return
	# 所选花色；为空或不是实体花色时视为取消，不消耗任何手牌与次数。
	var suit: String = str(response.control_id)
	if not CARD_SUITS.has(suit):
		return
	# 技能持有者；异步选择期间可能已经死亡或离场。
	var owner: PlayerState = get_owner_skill_player().get_state()
	if owner == null or not owner.alive or owner.out_of_game:
		return
	# 再枚举一次花色分组：选择期间手牌可能已经被其他效果改变，只弃置当前仍在手牌区的该花色牌。
	var suit_groups: Dictionary = _collect_suit_groups(owner)
	var suit_uids: Array[int] = []
	suit_uids.assign(suit_groups.get(suit, []) as Array)
	if suit_uids.is_empty():
		return
	# 本次公开发动先于效果，异步完成后只结算实际结果。
	var presentation: Dictionary = log_skill()
	# 本次发动计次与上限改写时机：弃置真正落地后才消耗次数并扩展上限，避免弃置被中断时白吃一次额度。
	host.call("discard_selected_hand_cards", owner_player_id, suit_uids, func(discarded_count: int) -> void:
		if discarded_count <= 0:
			return
		_used_this_play_phase += 1
		_extended_limit_turn_number = host.state.turn_number
		announce_activation({"discarded_suit":suit, "discarded_count":discarded_count, "play_phase_limit":EXTENDED_PLAY_PHASE_LIMIT}, presentation)
	)


## 把占位UID翻译成真实牌名；普通实体UID不属于本技能的虚拟候选，返回空字符串由调用方按失效处理。
func _resolve_virtual_definition_id(context: Dictionary, candidate_uid: int) -> String:
	if candidate_uid < VIRTUAL_HAND_CANDIDATE_UID_BASE:
		return ""
	return str((context.get("virtual_hand_definition_ids_by_uid", {}) as Dictionary).get(str(candidate_uid), ""))


## 刷新技能描述中的已使用牌名展示；没有记录时还原为基础描述，避免残留上一局的旧文本。
## 现已不再向技能描述追加任何“已以此法使用”后缀：技能正文始终为静态原文，本函数只负责清除历史版本可能残留在存档里的覆盖文本。
func _refresh_display_description() -> void:
	if host == null or not host.has_method("set_skill_display_description"):
		return
	# 清空覆盖文本；界面随即回退 GameDatabase 的静态描述，正文后不再拼接任何动态内容。
	host.call("set_skill_display_description", owner_player_id, get_id(), "")


## 为AI枚举本技能在当前出牌阶段的候选动作；只要 can_activate 成立就提供一个无参数技能动作。
##
## 基础状态不限次，因此AI在自己回合内会持续提供该动作，直到条件不再成立为止：
## 可用普通锦囊被逐个用尽、摸牌堆已没有与手牌花色不同的牌、花色数达到4而转入分支B（分支B之后上限被改写为2）、
## 或不再存在带合法目标的候选项。全局的每回合AI动作上限是兜底保护，本技能不再自设上限。
func append_play_phase_actions(result: Array[Dictionary]) -> void:
	if not can_activate():
		return
	result.append({"action_type":"use_skill", "actor_id":owner_player_id, "skill_id":get_id(), "payload":{"skill_id":get_id()}})


## 本技能主动动作的AI评分；固定正收益，使AI在回合内满足条件时直接发动，不额外权衡花色分布。
func score_ai_action(_authoritative_snapshot: Dictionary, _action: Dictionary, _evaluator: Object) -> float:
	return AI_ACTION_BASE


## 本技能选择的AI评分；花色选项优先弃置张数最少的花色，虚拟牌则按“使用牌”的完整牌效与目标收益评估。
##
## 关键口径：分支A不能给所有候选一个固定常量——那样每张牌、每条目标组合都同分，
## AI 只能取权威枚举顺序的第一项（座次最靠前的角色），表现为总是对最友好的角色使用【杀】。
## 因此这里把所选虚拟牌翻译成一次代理用牌动作，交给统一评估端口比较牌面收益与目标收益。
func score_ai_choice(authoritative_snapshot: Dictionary, choice_request: Dictionary, action: Dictionary, evaluator: Object) -> float:
	# 当前选择请求上下文；非本技能创建的请求不参与评分。
	var context: Dictionary = choice_request.get("context", {}) as Dictionary
	var choice_kind: String = str(context.get("kind", ""))
	if choice_kind != CHOICE_PICK_EFFECT and choice_kind != CHOICE_PICK_SUIT:
		return 0.0
	# 当前动作负载；取消提交得到0分，因此确认提交一定能胜出。
	var payload: Dictionary = action.get("payload", {}) as Dictionary
	if not bool(payload.get("confirmed", false)):
		return 0.0
	if choice_kind == CHOICE_PICK_SUIT:
		# 花色选项：弃置张数越少越好；张数相同时保持选项声明顺序给出的稳定偏好。
		# 控制类动作的选项字段是 selected_control_id，与 ChoiceResponse.control_id 是两个不同层级的稳定字段。
		var suit: String = str(payload.get("selected_control_id", ""))
		# 花色到张数的映射由请求上下文提供，AI只读取公开选择信息，不访问对局状态。
		var suit_card_counts: Dictionary = context.get("suit_card_counts", {}) as Dictionary
		return AI_COMMIT_REWARD - float(int(suit_card_counts.get(suit, 0))) * AI_SUIT_DISCARD_PENALTY
	# 选牌并选目标：把所选虚拟牌当成一次真实的“使用牌”评分。
	var selected_card_uids: Array = payload.get("selected_card_uids", []) as Array
	if selected_card_uids.size() != 1:
		return 0.0
	# 所选虚拟牌对应的真实牌名；映射由请求端口写入，AI与玩家读取同一份可序列化数据。
	var definition_id: String = str((context.get("virtual_hand_definition_ids_by_uid", {}) as Dictionary).get(str(int(selected_card_uids[0])), ""))
	if definition_id.is_empty():
		return 0.0
	# 本次选择的目标数组；自动目标牌由核心层在执行时统一展开，此处沿用请求给出的组合。
	var selected_target_ids: Array = payload.get("selected_target_ids", []) as Array
	# 代理用牌动作；只提供牌名、颜色与目标三项评估所需字段，颜色固定none因为虚拟牌没有花色点数。
	var proxy_action: Dictionary = {"action_type":VIRTUAL_USE_ACTION_TYPE, "actor_id":owner_player_id, "card_definition_id":definition_id, "card_color":VIRTUAL_CARD_COLOR, "target_ids":selected_target_ids.duplicate()}
	# 代理评分；包含牌面AI配置（order/player_result/target_result）、目标身份态度与状态倍率、防具与连环等完整牌效。
	var proxy_score: float = evaluator.score_action(authoritative_snapshot, proxy_action, owner_player_id)
	# 幻影费用加回：score_action 会按“消耗这张牌的保留价值”扣一次牌值，
	# 但【自摸】的虚拟牌只是选择介质、持有者并不会真的失去那张牌，因此把这份费用原额加回，
	# 否则该扣费会反向偏爱价值最低的【杀】。
	proxy_score += evaluator.get_card_value_by_id(definition_id, authoritative_snapshot, owner_player_id) * NonameAIEvaluator.CARD_COST_WEIGHT
	# 【杀】的固定偏好退化为并列打破项：只有在牌效与目标收益完全相同时才让【杀】胜出。
	if definition_id == SLASH_DEFINITION_ID:
		proxy_score += AI_SLASH_BONUS
	# 确认基线：取消会被 _continue_effect_selection 解释为“重开同一询问”，
	# 因此确认分必须严格高于取消的0分，否则AI会在同一处反复取消，表现为出牌阶段停滞。
	return AI_COMMIT_REWARD + proxy_score
