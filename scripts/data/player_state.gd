class_name PlayerState
extends RefCounted

## 单名玩家的权威对局状态。该结构不依赖 UI、AI 或网络节点，可独立序列化与测试。

## 标准装备栏稳定顺序；武器、防具、进攻坐骑、防御坐骑与宝物各有一个基础栏位。
const EQUIPMENT_SLOT_ORDER: Array[String] = ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]

## 玩家在本局中的稳定座次 ID；范围从0开始，死亡后也不复用。
var player_id: int = -1

## 玩家显示名称；可由本地设置或联机房间资料提供。
var display_name: String = "玩家"

## 当前武将配置 ID；通过数据仓库查询名称、性别、势力与技能。
var character_id: String = ""

## 当前武将入场代次；每次正式应用或交换武将牌时递增，0表示尚未选择武将，用于阻止异步事件跨武将生效。
var character_generation: int = 0

## 当前武将是否已经向所有玩家亮出；选将阶段领袖先公开，其他玩家完成后同时公开。
var character_revealed: bool = false

## 当前武将形态跨转换保存的私有规则数据；键和值必须可序列化，默认空字典，普通武将无需在运行时修改。
var character_form_state: Dictionary = {}

## 当前身份；身份局取leader/loyalist/rebel/renegade，斗地主取landlord/peasant，2v2与车轮战取blue/red。
var identity: String = "rebel"

## 身份是否对公共信息可见；领袖开局明置，其他身份通常在死亡时公开。
var identity_revealed: bool = false

## 当前体力值；可降至0以下以完整表达濒死所需回复量。
var hp: int = 4

## 当前体力上限；默认4，样例武将配置可覆盖为3或其他正整数。
var max_hp: int = 4

## 当前护盾值；默认0且没有上限，受到伤害时优先扣减，失去体力与回复不会修改该值。
var shield: int = 0

## 当前是否存活；死亡结算完成后设为 false，之后不再参与行动顺序。
var alive: bool = true

## 当前是否处于濒死流程；体力不大于0时先设为 true，救援成功或死亡确认后恢复 false。
var dying: bool = false

## 当前是否已经完成死亡确认；与 alive 分开保存，允许濒死和死亡触发在确认前插入。
var death_confirmed: bool = false

## 当前是否离开游戏但未死亡；离场角色保留稳定座次和历史，但默认不参与距离与选择。
var out_of_game: bool = false

## 机缘等规则要求角色仅离场至指定轮结束时保存的轮数；-1表示普通离场，不由轮次流程自动返回。
var out_of_game_until_round: int = -1

## 当前是否处于连环状态；属性伤害结算后会触发横置角色间的伤害传导。
var chained: bool = false

## 当前是否处于翻面状态；为后续武将技能与完整回合规则预留。
var face_down: bool = false

## 当前是否处于“非锁定技失效”状态；true时完整非锁定技和半锁定技前段均不能发动或触发。
var non_locked_skills_disabled: bool = false

## 令非锁定技失效的来源表；键为稳定来源ID，值保存来源角色与原因，允许多个效果叠加并分别解除。
var non_locked_skill_disable_sources: Dictionary = {}

## 武将牌左上角通用公开文本；空字符串隐藏组件，技能或模式只能写入面向所有观察者一致的展示内容。
var character_corner_text: String = ""

## 武将牌左上角公开文本条目；键为稳定来源ID，值保存文本与排序值，由控制器合成为character_corner_text以允许多个技能同时显示。
var character_corner_text_entries: Dictionary = {}

## 技能动态显示描述覆盖；键为技能稳定ID，值为该技能当前应显示的完整说明正文，可含删除线标记。
## 与 character_form_state 的关键区别是本字段属于**公开事实**：它随观察者快照下发，悬停武将资料、右键武将详情与技能按钮据此显示技能正文。
## 只保存“当前进度与静态原文不同”的技能；未包含的技能由界面回退静态元数据描述，因此普通技能不需要写入任何内容。
var dynamic_skill_descriptions: Dictionary = {}

## 当前角色持有的公开标记；键为稳定标记ID，值包含单字图标、名称、说明、数量与来源角色，全部观察者均可见。
var public_marks: Dictionary = {}

## 本角色本回合的操作由谁提供；-1 表示由本人操作，大于等于0 时为操控者的稳定 player_id。
## 取值只允许 -1 或合法玩家 ID，默认 -1 表示无操控登记。该字段是「本回合由xx操控」的**唯一权威事实**：
## 只允许经 MatchController.begin_turn_input_delegation() / end_turn_input_delegation() 写入，内容层与界面只读。
## 它属于公开信息（所有观察者都需要显示谁正在被谁操控），因此写入 to_dict 的公开部分并进入权威存档；
## 修改它会让被操控者的输入锁定、第一视角归属与代理提交授权三处判定同时改变。
var turn_input_delegate_id: int = -1

## 本角色最近一次「其他角色不可知」的置牌事实；空字典表示当前没有这类事实。
## 键固定为 card_uid（被放置的实体牌 UID）、position（牌堆位次，1 或 2）、turn_player_id（放置时的回合角色）、
## turn_number（放置时的回合号）；后两项供技能在本回合结束时做「回合角色 + 回合号」双重匹配。
## 默认空字典表示没有待结算的置牌。它属于**私有事实**：只有使用者本人与权威端可见，
## 其他观察者、AI 快照与回放都读不到；只允许经 MatchController.set/clear_private_pile_placement() 写入。
## 修改它会让「游丝」类技能的二段效果判定与读档恢复结果同时改变。
var private_pile_placement: Dictionary = {}

## 当前是否由基础 AI 代替真人执行操作；默认 false，仅在真人主动托管或联机掉线后由权威控制器写入，并会同步到所有观察者。
var auto_managed: bool = false

## 当前托管是否由联机掉线触发；默认 false，true 时界面显示“已离线，托管中”且不允许远端玩家自行关闭。
var auto_managed_offline: bool = false

## 当前手牌数组；仅本人和权威对局核心可读取完整实体牌信息。
var hand: Array[CardInstance] = []

## 当前装备区；键为 weapon、armor、offensive_mount、defensive_mount、treasure。
var equipment: Dictionary = {}

## 当前装备区是否已被废除；true时既有装备会被清空且任何新装备不得进入，恢复区域后改回false。
var equipment_area_abolished: bool = false

## 已废除的单个装备栏；键为五种稳定栏位ID且值固定为true，允许只废除部分栏位而不影响其他装备。
var abolished_equipment_slots: Dictionary = {}

## 当前判定区中的延时锦囊；数组顺序恒为**置入顺序**（新置入者追加到末尾），界面据此从左到右显示。
## 注意判定阶段并不按本数组顺序结算：官方规则要求**最后置入**的那张先判定（后来居上），
## 因此结算侧取数组末项，与本数组顺序互为逆序，读取本字段做“下一张被判定”的判断时必须取末项。
var judgment_area: Array[CardInstance] = []

## 当前判定区是否已被废除；true时既有延时锦囊会被清空且任何新延时锦囊不得进入，恢复区域后改回false。
var judgment_area_abolished: bool = false

## 当前回合已使用【杀】次数；进入新回合时重置为0。
var slash_count: int = 0

## 当前回合是否已使用【酒】；进入新回合时重置为 false。
var wine_used: bool = false

## 【酒】提供的下一张【杀】伤害加值；声明使用下一张【杀】时消耗。
var wine_bonus: int = 0

## 本回合需要跳过的阶段集合；延时锦囊判定后写入 draw 或 play。
var skipped_phases: Dictionary = {}

## 木牛流马下扣置的“粮”；装备离开且未转移给他人时应置入弃牌堆。
var wooden_ox_storage: Array[CardInstance] = []

## 当前出牌阶段是否已发动木牛流马存粮；每个回合开始时重置为 false。
var wooden_ox_used: bool = false

## 当前临时技能与失效时机；键为技能实例键，值为 turn_end、phase_end 等稳定持续标识。
## 键格式见 SkillDefinition.base_skill_id_of：首实例等于技能 ID，后续实例为“<技能ID>#<序号>”。
var temporary_skills: Dictionary = {}

## 当前通过机缘等局内永久来源获得的技能；键为技能实例键，值保存来源、每回合次数、总次数与已用次数，死亡前持续有效。
## 每份实例各自持有一条记录，因此同名技能的多份实例的额度互不影响；记录内的 "skill_id" 字段保存还原后的技能 ID。
var acquired_skills: Dictionary = {}

## 实例键 → 该实例的运行时配置；由内容层通过 MatchController.get/set_runtime_skill_data 读写。
## 组合类技能用它保存实例级参数（例如所选时机与所选效果），因此必须进入公开快照与权威存档：
## 读档后技能实例需要靠它复原出与存档前一致的行为，而技能脚本本身是静态共享的，无法承载实例数据。
## 默认空字典表示该角色没有任何需要实例配置的技能。
var runtime_skill_data: Dictionary = {}

## 当前所有轮回技的公开权威状态；键为技能实例键，值保存轮回数、轮回节、永劫与通用限次，默认空字典由技能安装时建立。
var reincarnation_skills: Dictionary = {}

## 角色通过【解构】记录的牌名稳定ID列表；按记录先后排列、自动去重、跨回合保留。
## 记录属于公开信息（【灵感】选择、【看破】条件判定与对手AI都要读取），因此保存稳定ID并写入
## to_dict 的公开部分，而不是放进仅本人可见的 character_form_state；展示名由名称模式在读取时解析。
var recorded_card_names: Array[String] = []

## 各技能按自身语义记录的“已以此法使用过的牌名”公开容器；键为技能实例键，值为牌名稳定ID数组。
## 与 recorded_card_names 分开保存：【解构】【灵感】【看破】共用后者，语义不可混用。
## 该事实属于公开信息（技能展示文本、对手AI与局域网观察者都要读取），因此保存在公开字段并写入
## to_dict 的公开部分，而不是放进仅本人可见的 character_form_state。
var skill_used_card_names: Dictionary = {}

## 本局已经获得过的机缘卡稳定ID历史；按获得顺序保存并允许重复，用于机缘模式武将详情长期展示。
var acquired_opportunity_ids: Array[String] = []

## 最近一次公开快照使用的只读机缘历史数组；源历史未变化时由不同观察者共享，避免每次状态广播重复复制长数组。
var _acquired_opportunity_ids_snapshot_cache: Array[String] = []

## 快照缓存对应的源历史长度；默认-1强制首次序列化构建，正式追加会通过长度变化自动失效。
var _acquired_opportunity_snapshot_source_size: int = -1

## 快照缓存对应的源历史首项；默认空字符串，与长度和尾项共同识别常见的直接清空或整体替换。
var _acquired_opportunity_snapshot_source_first_id: String = ""

## 快照缓存对应的源历史尾项；默认空字符串，正式只追加路径可用常量时间判断缓存是否仍然有效。
var _acquired_opportunity_snapshot_source_last_id: String = ""

## 本对象生命周期内机缘公开快照的实际重建次数；默认0，只供性能诊断与回归测试，不进入公开状态。
var _acquired_opportunity_snapshot_rebuild_count: int = 0

## 已按效果类型汇总的机缘数值缓存；键为机缘effect稳定ID，值为截至已处理历史位置的count累计值，只供权威规则查询且不进入公开快照。
var opportunity_effect_totals_cache: Dictionary = {}

## 已写入机缘数值缓存的历史条目数量；默认0表示尚未处理任何记录，历史只追加时可增量汇总，检测到历史替换时由查询端自动重建。
var opportunity_effect_cache_processed_count: int = 0

## 最近一次汇总时已处理前缀的首个机缘ID；默认空字符串，与尾部哨兵共同识别测试或回放工具直接替换历史的情况。
var opportunity_effect_cache_first_processed_id: String = ""

## 最近一次汇总时已处理前缀的末个机缘ID；默认空字符串，正式只追加路径仅在消费新增尾项后更新且不进入公开快照。
var opportunity_effect_cache_last_processed_id: String = ""

## 当前额外手牌上限；默认0，机缘等永久效果可累加修改，最终手牌上限仍不会低于0。
var hand_limit_bonus: int = 0

## 当前模式授予的额外手牌上限；默认0，过关斩将等模式独立写入，避免与机缘和技能的永久加成相互覆盖。
var mode_hand_limit_bonus: int = 0

## 当前**回合域**额外手牌上限；默认0，只在「直到回合结束」类技能效果里写入，回合结束时由控制器清零。
##
## 【为什么不复用 hand_limit_bonus】后者的语义是**永久**累加（机缘等效果），控制器从不在回合末清零。
## 若「手牌上限-1直到回合结束」也写进它，则技能被压制、被移除或角色换将之后，
## 那笔 -1 会永久留在角色身上——这是一条真实存在的规则漏洞（负向残留比正向残留更致命，因为玩家无法自行恢复）。
## 因此本字段单独分层：与模式加成并列，各自独立可清零，互不覆盖。
## 取值范围：可为负（缺陷池的 -1），最终手牌上限由 get_hand_limit() 统一收敛到不低于0。
var turn_hand_limit_bonus: int = 0

## 回合域「不可响应」登记；空字典表示当前没有该状态。
##
## 【为什么不能复用 direct_hit_target_ids】后者是**单张牌结算内**的共享上下文，
## 牌一结算完就随卡牌使用上下文一起销毁，因此只能表达「这张牌不能响应」，
## 无法表达「直到回合结束都不能响应其他角色使用的牌」这条持续性规则。
##
## 键固定为 `turn_player_id`、`turn_number`、`source_id`：到期判定用「回合角色 + 回合号」双重匹配，
## 因此无关角色的回合结束不会误清除别的登记（与回合操控登记同一口径）。
## 只允许经 MatchController.set_response_blocked_until_turn_end() 写入，内容层与界面只读。
var response_blocked_until_turn: Dictionary = {}

## 玩家回合历史；每个回合保存阶段跳过、使用牌、响应、伤害和发动技能摘要。
var turn_history: Array[Dictionary] = []

## 当前回合使用牌统计；键为逻辑牌名，值为已经确认使用的次数。
var card_use_history: Dictionary = {}

## 当前出牌阶段使用牌统计；键为逻辑牌名，值为本阶段已经确认使用的次数，进入每个普通或额外出牌阶段时清空。
var play_phase_card_use_history: Dictionary = {}

## 当前回合不计入使用次数限制的牌统计；牌仍保留在完整使用历史中，仅合法性查询从限制计数中扣除本表。
var card_use_limit_exempt_history: Dictionary = {}

## 当前出牌阶段不计入使用次数限制的牌统计；进入每个普通或额外出牌阶段时与阶段使用历史同步清空。
var play_phase_card_use_limit_exempt_history: Dictionary = {}

## 当前回合响应记录；每项保存响应事件 ID、逻辑牌和实体材料 UID。
var response_history: Array[Dictionary] = []

## 当前回合受到或造成的伤害记录；每项保存来源、目标、数值、属性和事件 ID。
var damage_history: Array[Dictionary] = []

## 本局累计造成的有效伤害值；按伤害最终数值累计，护盾吸收的伤害同样属于已经造成的伤害。
var total_damage_dealt: int = 0

## 本局累计受到的有效伤害值；按伤害最终数值累计，护盾吸收的伤害同样属于已经受到的伤害。
var total_damage_received: int = 0

## 本局累计使角色实际回复的体力值；包含对自身和其他角色的回复，但不计入超出体力上限的溢出量。
var total_healing_done: int = 0

## 本局累计实际摸到的牌数；牌堆不足导致未实际获得的牌不会计入。
var total_cards_drawn: int = 0

## 本局累计击杀数；仅统计由其他有效角色造成的真实死亡或模式中的武将击败，不把自杀记为击杀。
var total_kill_count: int = 0

## 本局累计受到有效伤害的次数；正数伤害即使被护盾完全吸收也会增加，用于客户端播放不依赖体力变化的受伤反馈。
var damage_taken_count: int = 0

## 当前回合发动技能记录；每项保存技能 ID、时机、目标和事件 ID。
var skill_history: Array[Dictionary] = []

## 当前回合内未能对指定目标产生预期效果的牌；键为卡牌定义ID，值为目标ID数组，供AI避免重复无效尝试。
var ai_failed_card_target_ids: Dictionary = {}

## 1v1车轮战中已经锁定的三名出场武将；仅本人、权威端与回放可读取完整顺序，对手始终只能看到当前已亮出的武将。
var wheel_duel_lineup: Array[String] = []

## 1v1车轮战当前出场武将在阵容中的索引；范围0至2，普通模式保持0且不参与规则。
var wheel_duel_lineup_index: int = 0

## 1v1车轮战本局已经阵亡的武将数量；范围0至3，达到3时该玩家真正出局并触发胜负结算。
var wheel_duel_defeated_count: int = 0


## 返回指定稳定ID是否属于本项目的五个基础装备栏。
func is_valid_equipment_slot(slot: String) -> bool:
	return EQUIPMENT_SLOT_ORDER.has(slot)


## 返回指定装备栏当前是否已废除；旧存档只含整区布尔值时仍按全部栏位废除兼容。
func is_equipment_slot_abolished(slot: String) -> bool:
	if not is_valid_equipment_slot(slot):
		return false
	return bool(abolished_equipment_slots.get(slot, false)) or (equipment_area_abolished and abolished_equipment_slots.is_empty())


## 设置一个装备栏的废除状态；返回true表示权威状态实际发生变化。
func set_equipment_slot_abolished(slot: String, abolished: bool) -> bool:
	if not is_valid_equipment_slot(slot):
		return false
	if equipment_area_abolished and abolished_equipment_slots.is_empty():
		for legacy_slot: String in EQUIPMENT_SLOT_ORDER:
			abolished_equipment_slots[legacy_slot] = true
	# 指定栏位修改前的状态；相同值幂等返回，不产生重复事件或网络快照。
	var previous_abolished: bool = bool(abolished_equipment_slots.get(slot, false))
	if previous_abolished == abolished:
		return false
	if abolished:
		abolished_equipment_slots[slot] = true
	else:
		abolished_equipment_slots.erase(slot)
	_sync_equipment_area_abolished()
	return true


## 返回按标准栏位顺序排列的已废除ID数组；返回副本不暴露内部可写字典。
func get_abolished_equipment_slot_ids() -> Array[String]:
	# 已废除栏位结果；固定顺序供日志、网络和界面使用。
	var result: Array[String] = []
	for slot: String in EQUIPMENT_SLOT_ORDER:
		if is_equipment_slot_abolished(slot):
			result.append(slot)
	return result


## 将整区兼容布尔值同步为“五个基础装备栏均已废除”的派生事实。
func _sync_equipment_area_abolished() -> void:
	equipment_area_abolished = true
	for slot: String in EQUIPMENT_SLOT_ORDER:
		if not bool(abolished_equipment_slots.get(slot, false)):
			equipment_area_abolished = false
			return


## 使用稳定 ID 与显示名创建玩家状态，其他字段由开局流程填充。
func _init(id: int = -1, name: String = "玩家") -> void:
	player_id = id
	display_name = name


## 从权威存档字典完整恢复一名玩家状态；仅供过关斩将等离线存档恢复使用。
## 输入必须来自 to_dict(player_id, true) 加上存档流程补充的 slash_count、skipped_phases、
## wooden_ox_used、turn_history、response_history、damage_history 字段；网络裁剪快照不含足够信息。
## dying 与 auto_managed_offline 属于运行期瞬态，恢复后固定为 false，由后续对局流程重新建立。
static func from_authoritative_dict(data: Dictionary) -> PlayerState:
	# 恢复后的玩家状态；稳定 ID 与显示名先落定，其余字段逐项从存档回填。
	var player: PlayerState = PlayerState.new(int(data.get("player_id", -1)), str(data.get("display_name", "玩家")))
	player.character_id = str(data.get("character_id", ""))
	player.character_generation = int(data.get("character_generation", 0))
	player.character_revealed = bool(data.get("character_revealed", false))
	player.character_form_state = (data.get("character_form_state", {}) as Dictionary).duplicate(true)
	player.identity = str(data.get("identity", "rebel"))
	player.identity_revealed = bool(data.get("identity_revealed", false))
	player.hp = int(data.get("hp", 4))
	player.max_hp = int(data.get("max_hp", 4))
	player.shield = maxi(int(data.get("shield", 0)), 0)
	player.alive = bool(data.get("alive", true))
	player.dying = false
	player.death_confirmed = bool(data.get("death_confirmed", false))
	player.out_of_game = bool(data.get("out_of_game", false))
	player.out_of_game_until_round = int(data.get("out_of_game_until_round", -1))
	player.chained = bool(data.get("chained", false))
	player.face_down = bool(data.get("face_down", false))
	player.non_locked_skills_disabled = bool(data.get("non_locked_skills_disabled", false))
	player.non_locked_skill_disable_sources = (data.get("non_locked_skill_disable_sources", {}) as Dictionary).duplicate(true)
	player.character_corner_text = str(data.get("character_corner_text", ""))
	player.character_corner_text_entries = (data.get("character_corner_text_entries", {}) as Dictionary).duplicate(true)
	player.dynamic_skill_descriptions = (data.get("dynamic_skill_descriptions", {}) as Dictionary).duplicate(true)
	player.public_marks = (data.get("public_marks", {}) as Dictionary).duplicate(true)
	# 操控登记按权威口径恢复；旧存档缺少该键时按 -1（无登记）处理，语义安全。
	player.turn_input_delegate_id = int(data.get("turn_input_delegate_id", -1))
	# 「其他角色不可知」的置牌事实按权威口径恢复；旧存档缺少该键时按空字典（无待结算事实）处理。
	player.private_pile_placement = (data.get("private_pile_placement", {}) as Dictionary).duplicate(true)
	player.auto_managed = bool(data.get("auto_managed", false))
	player.auto_managed_offline = false
	player.wine_used = bool(data.get("wine_used", false))
	player.wine_bonus = int(data.get("wine_bonus", 0))
	player.slash_count = int(data.get("slash_count", 0))
	player.skipped_phases = (data.get("skipped_phases", {}) as Dictionary).duplicate(true)
	player.wooden_ox_used = bool(data.get("wooden_ox_used", false))
	# 旧格式整区废除标志；新格式缺少栏位字典时将其迁移为全部五栏废除。
	var legacy_equipment_area_abolished: bool = bool(data.get("equipment_area_abolished", false))
	# 存档中的单栏废除字典；只接受已知栏位与true，忽略异常扩展键。
	var saved_abolished_equipment_slots: Dictionary = data.get("abolished_equipment_slots", {}) as Dictionary
	for slot: String in PlayerState.EQUIPMENT_SLOT_ORDER:
		if bool(saved_abolished_equipment_slots.get(slot, false)) or (legacy_equipment_area_abolished and saved_abolished_equipment_slots.is_empty()):
			player.abolished_equipment_slots[slot] = true
	player._sync_equipment_area_abolished()
	player.judgment_area_abolished = bool(data.get("judgment_area_abolished", false))
	for card_data_variant: Variant in data.get("hand", []) as Array:
		player.hand.append(CardInstance.from_dict(card_data_variant as Dictionary))
	# 存档中的装备区；槽位名保持 weapon/armor/offensive_mount/defensive_mount/treasure 稳定协议。
	var equipment_data: Dictionary = data.get("equipment", {}) as Dictionary
	for slot_variant: Variant in equipment_data.keys():
		player.equipment[str(slot_variant)] = CardInstance.from_dict(equipment_data[slot_variant] as Dictionary)
	for card_data_variant: Variant in data.get("judgment_area", []) as Array:
		player.judgment_area.append(CardInstance.from_dict(card_data_variant as Dictionary))
	for card_data_variant: Variant in data.get("wooden_ox_storage", []) as Array:
		player.wooden_ox_storage.append(CardInstance.from_dict(card_data_variant as Dictionary))
	player.temporary_skills = (data.get("temporary_skills", {}) as Dictionary).duplicate(true)
	player.acquired_skills = (data.get("acquired_skills", {}) as Dictionary).duplicate(true)
	# 实例级技能运行时配置；旧存档缺少该键时按空字典处理，语义安全（视同该实例没有任何额外配置）。
	player.runtime_skill_data = (data.get("runtime_skill_data", {}) as Dictionary).duplicate(true)
	# 记录的牌名稳定ID列表；保持存档顺序，读档后【灵感】与【看破】的候选集合必须与存档前一致。
	for recorded_card_name_variant: Variant in data.get("recorded_card_names", []) as Array:
		player.recorded_card_names.append(str(recorded_card_name_variant))
	# 各技能“已以此法使用过的牌名”；旧存档缺少该键时按空字典处理，语义安全（视同尚未以此法使用过任何牌）。
	player.skill_used_card_names = (data.get("skill_used_card_names", {}) as Dictionary).duplicate(true)
	player.reincarnation_skills = (data.get("reincarnation_skills", {}) as Dictionary).duplicate(true)
	for opportunity_id_variant: Variant in data.get("acquired_opportunity_ids", []) as Array:
		player.acquired_opportunity_ids.append(str(opportunity_id_variant))
	player.hand_limit_bonus = int(data.get("hand_limit_bonus", 0))
	player.mode_hand_limit_bonus = int(data.get("mode_hand_limit_bonus", 0))
	# 回合域手牌上限加成；旧存档缺少该键时按0处理，语义安全（视同本回合没有该加成）。
	player.turn_hand_limit_bonus = int(data.get("turn_hand_limit_bonus", 0))
	# 回合域不可响应登记；旧存档缺少该键时按空字典处理，语义安全（视同本回合可以正常响应）。
	player.response_blocked_until_turn = (data.get("response_blocked_until_turn", {}) as Dictionary).duplicate(true)
	player.card_use_history = (data.get("card_use_history", {}) as Dictionary).duplicate(true)
	player.play_phase_card_use_history = (data.get("play_phase_card_use_history", {}) as Dictionary).duplicate(true)
	player.card_use_limit_exempt_history = (data.get("card_use_limit_exempt_history", {}) as Dictionary).duplicate(true)
	player.play_phase_card_use_limit_exempt_history = (data.get("play_phase_card_use_limit_exempt_history", {}) as Dictionary).duplicate(true)
	for entry_variant: Variant in data.get("turn_history", []) as Array:
		player.turn_history.append((entry_variant as Dictionary).duplicate(true))
	for entry_variant: Variant in data.get("response_history", []) as Array:
		player.response_history.append((entry_variant as Dictionary).duplicate(true))
	for entry_variant: Variant in data.get("damage_history", []) as Array:
		player.damage_history.append((entry_variant as Dictionary).duplicate(true))
	player.total_damage_dealt = int(data.get("total_damage_dealt", 0))
	player.total_damage_received = int(data.get("total_damage_received", 0))
	player.total_healing_done = int(data.get("total_healing_done", 0))
	player.total_cards_drawn = int(data.get("total_cards_drawn", 0))
	player.total_kill_count = int(data.get("total_kill_count", 0))
	player.damage_taken_count = int(data.get("damage_taken_count", 0))
	player.ai_failed_card_target_ids = (data.get("ai_failed_card_target_ids", {}) as Dictionary).duplicate(true)
	for entry_variant: Variant in data.get("skill_history", []) as Array:
		player.skill_history.append((entry_variant as Dictionary).duplicate(true))
	return player


## 返回当前武器实体牌；未装备武器时返回 null。
func get_weapon() -> CardInstance:
	return equipment.get("weapon") as CardInstance


## 返回当前防具实体牌；未装备防具时返回 null。
func get_armor() -> CardInstance:
	return equipment.get("armor") as CardInstance


## 返回手牌上限。基础规则等于当前体力值，再叠加局内永久加成与回合域加成，最终最低为0。
func get_hand_limit() -> int:
	return maxi(hp + hand_limit_bonus + mode_hand_limit_bonus + turn_hand_limit_bonus, 0)


## 按实体牌 UID 查找手牌；未找到时返回 null。
func find_hand_card(card_uid: int) -> CardInstance:
	for card: CardInstance in hand:
		if card.uid == card_uid:
			return card
	return null


## 按实体牌 UID 查找可使用或打出的牌，包括手牌与当前木牛流马下的“粮”。
func find_playable_card(card_uid: int) -> CardInstance:
	# 手牌查询结果；优先返回普通手牌。
	var hand_card: CardInstance = find_hand_card(card_uid)
	if hand_card != null:
		return hand_card
	for stored_card: CardInstance in wooden_ox_storage:
		if stored_card.uid == card_uid:
			return stored_card
	return null


## 移除并返回指定 UID 的手牌；该函数不决定卡牌后续目标区域。
func take_hand_card(card_uid: int) -> CardInstance:
	for index: int in range(hand.size()):
		if hand[index].uid == card_uid:
			return hand.pop_at(index)
	return null


## 移除并返回可使用或打出的牌；先查手牌，再查木牛流马下的“粮”。
func take_playable_card(card_uid: int) -> CardInstance:
	# 从手牌移出的结果；不为空时无需继续查询“粮”。
	var hand_card: CardInstance = take_hand_card(card_uid)
	if hand_card != null:
		return hand_card
	for index: int in range(wooden_ox_storage.size()):
		if wooden_ox_storage[index].uid == card_uid:
			return wooden_ox_storage.pop_at(index)
	return null


## 返回手牌与“粮”组成的可使用牌数组副本；调用方不得据此直接修改玩家区域。
func get_playable_cards() -> Array[CardInstance]:
	# 合并后的可用牌数组；手牌保持在前，“粮”追加在后。
	var result: Array[CardInstance] = hand.duplicate()
	result.append_array(wooden_ox_storage)
	return result


## 返回公开快照使用的只读机缘历史；正式追加会自动重建，整体替换必须调用失效接口以覆盖首尾相同的中段变化。
func get_acquired_opportunity_ids_snapshot() -> Array[String]:
	# 当前源历史长度；与首尾哨兵共同提供常量时间失效检查，不在每次广播重新遍历完整历史。
	var current_source_size: int = acquired_opportunity_ids.size()
	# 当前源历史首项；空历史使用空字符串，正常机缘ID均为非空稳定标识。
	var current_source_first_id: String = "" if acquired_opportunity_ids.is_empty() else acquired_opportunity_ids[0]
	# 当前源历史尾项；只追加后该值变化，重复追加相同ID时仍由长度变化触发重建。
	var current_source_last_id: String = "" if acquired_opportunity_ids.is_empty() else acquired_opportunity_ids.back()
	if current_source_size != _acquired_opportunity_snapshot_source_size \
			or current_source_first_id != _acquired_opportunity_snapshot_source_first_id \
			or current_source_last_id != _acquired_opportunity_snapshot_source_last_id:
		# 新的不可变快照数组；替换引用而不原地修改旧缓存，保证已经发出的状态快照保持发送瞬间的数据。
		var refreshed_snapshot: Array[String] = acquired_opportunity_ids.duplicate()
		refreshed_snapshot.make_read_only()
		_acquired_opportunity_ids_snapshot_cache = refreshed_snapshot
		_acquired_opportunity_snapshot_source_size = current_source_size
		_acquired_opportunity_snapshot_source_first_id = current_source_first_id
		_acquired_opportunity_snapshot_source_last_id = current_source_last_id
		_acquired_opportunity_snapshot_rebuild_count += 1
	return _acquired_opportunity_ids_snapshot_cache


## 使机缘公开快照在下一次序列化时重建；整体替换、回放校准或编辑器工具修改中段条目前必须调用。
func invalidate_acquired_opportunity_snapshot_cache() -> void:
	_acquired_opportunity_snapshot_source_size = -1
	_acquired_opportunity_snapshot_source_first_id = ""
	_acquired_opportunity_snapshot_source_last_id = ""


## 返回机缘公开快照累计重建次数；用于验证重复状态广播没有反复复制长历史，玩法逻辑不得依赖该计数。
func get_acquired_opportunity_snapshot_rebuild_count() -> int:
	return _acquired_opportunity_snapshot_rebuild_count


## 技能发动属于公开事实，但技能自带的完整上下文可能关联手牌或秘密置牌。
## 存档和权威推演保留原上下文；广播与回放只公开现有次数判定使用的标量，新增字段默认私有。
func _serialize_skill_history(reveal_private: bool) -> Array[Dictionary]:
	if reveal_private:
		return skill_history.duplicate(true)
	# 逐项投影而非递归删键，避免嵌套材料、视为牌与后续新增字段穿透。
	var history: Array[Dictionary] = []
	for record: Dictionary in skill_history:
		# 发动身份、回合与事件元信息沿用权威记录，不共享可变上下文。
		var entry: Dictionary = record.duplicate()
		# 目标和标记是公开次数检查所需的两个维度。
		var context: Dictionary = record.get("context", {})
		entry["context"] = {}
		if context.get("target_id") is int or context.get("target_id") is float:
			entry.context["target_id"] = int(context.target_id)
		if context.get("mark_id") is String:
			entry.context["mark_id"] = context.mark_id
		history.append(entry)
	return history


## 返回适合指定观察者的状态快照；他人只能看到手牌数量，不能看到牌面。
func to_dict(viewer_id: int = -1, reveal_private: bool = false) -> Dictionary:
	# 序列化后的装备区；装备属于公共信息，始终包含完整实体牌数据。
	var equipment_data: Dictionary = {}
	for slot_variant: Variant in equipment.keys():
		# 当前装备槽名称；用于保持网络结构与规则层一致。
		var slot: String = str(slot_variant)
		# 当前装备实体牌；空槽不会出现在字典中。
		var card: CardInstance = equipment[slot] as CardInstance
		equipment_data[slot] = card.to_dict()

	# 序列化后的手牌；只有本人、回放或服务器调试快照包含牌面。
	var hand_data: Array = []
	if reveal_private or viewer_id == player_id:
		for card: CardInstance in hand:
			hand_data.append(card.to_dict())

	# 序列化后的判定区；延时锦囊属于公共信息。
	var judgment_data: Array = []
	for card: CardInstance in judgment_area:
		judgment_data.append(card.to_dict())

	# 序列化后的“粮”；仅所有者或权威调试快照可看到牌面，其他玩家只看到数量。
	var wooden_ox_data: Array = []
	if reveal_private or viewer_id == player_id:
		for card: CardInstance in wooden_ox_storage:
			wooden_ox_data.append(card.to_dict())

	# 规范化后的单栏废除快照；运行期仍存在旧式“整区布尔值但字典为空”时也向客户端补齐五栏。
	var abolished_equipment_slots_data: Dictionary = {}
	for slot: String in EQUIPMENT_SLOT_ORDER:
		if is_equipment_slot_abolished(slot):
			abolished_equipment_slots_data[slot] = true
	# 规范化后的整区废除结论；只在五个基础栏位全部废除时公开为true。
	var serialized_equipment_area_abolished: bool = abolished_equipment_slots_data.size() == EQUIPMENT_SLOT_ORDER.size()

	# 序列化结果；先装配全部公开与私有字段，最后再按可见性补入私有置牌事实。
	var result: Dictionary = {
		"player_id": player_id,
		"display_name": display_name,
		"character_id": character_id if character_revealed or viewer_id == player_id or reveal_private else "",
		"character_generation": character_generation,
		"character_revealed": character_revealed,
		"character_form_state": character_form_state.duplicate(true) if reveal_private else {},
		"identity": identity if identity_revealed or viewer_id == player_id or reveal_private else "hidden",
		"identity_revealed": identity_revealed,
		"hp": hp,
		"max_hp": max_hp,
		"shield": shield,
		"alive": alive,
		"dying": dying,
		"death_confirmed": death_confirmed,
		"out_of_game": out_of_game,
		"out_of_game_until_round": out_of_game_until_round,
		"chained": chained,
		"face_down": face_down,
		"non_locked_skills_disabled": non_locked_skills_disabled,
		"non_locked_skill_disable_sources": non_locked_skill_disable_sources.duplicate(true),
		"character_corner_text": character_corner_text,
		"character_corner_text_entries": character_corner_text_entries.duplicate(true),
		"dynamic_skill_descriptions": dynamic_skill_descriptions.duplicate(true),
		"public_marks": public_marks.duplicate(true),
		"turn_input_delegate_id": turn_input_delegate_id,
		"auto_managed": auto_managed,
		"auto_managed_offline": auto_managed_offline,
		"wine_used": wine_used,
		"wine_bonus": wine_bonus,
		"hand_count": hand.size(),
		"hand": hand_data,
		"equipment": equipment_data,
		"equipment_area_abolished": serialized_equipment_area_abolished,
		"abolished_equipment_slots": abolished_equipment_slots_data,
		"judgment_area": judgment_data,
		"judgment_area_abolished": judgment_area_abolished,
		"wooden_ox_storage_count": wooden_ox_storage.size(),
		"wooden_ox_storage": wooden_ox_data,
		"temporary_skills": temporary_skills.duplicate(true),
		"acquired_skills": acquired_skills.duplicate(true),
		# 实例级技能运行时配置；组合类技能靠它复原实例参数，因此与技能归属同属公开信息一起下发。
		"runtime_skill_data": runtime_skill_data.duplicate(true),
		"reincarnation_skills": reincarnation_skills.duplicate(true),
		# 记录牌名是公开信息；界面、对手AI与局域网观察者读取同一份稳定ID列表，展示名另由名称模式解析。
		"recorded_card_names": recorded_card_names.duplicate(),
		# 各技能“已以此法使用过的牌名”同样是公开信息；键为技能实例键，值为稳定牌名ID数组。
		"skill_used_card_names": skill_used_card_names.duplicate(true),
		"acquired_opportunity_ids": get_acquired_opportunity_ids_snapshot(),
		"hand_limit_bonus": hand_limit_bonus,
		"mode_hand_limit_bonus": mode_hand_limit_bonus,
		# 回合域手牌上限加成是公开信息；对手AI与局域网观察者据此算出手牌上限，展示口径与权威侧一致。
		"turn_hand_limit_bonus": turn_hand_limit_bonus,
		# 回合域不可响应登记同样是公开信息；界面据此禁用响应候选，对手AI与局域网观察者读同一份事实。
		"response_blocked_until_turn": response_blocked_until_turn.duplicate(true),
		"turn_history_count": turn_history.size(),
		"card_use_history": card_use_history.duplicate(true),
		"play_phase_card_use_history": play_phase_card_use_history.duplicate(true),
		"card_use_limit_exempt_history": card_use_limit_exempt_history.duplicate(true),
		"play_phase_card_use_limit_exempt_history": play_phase_card_use_limit_exempt_history.duplicate(true),
		"response_history_count": response_history.size(),
		"damage_history_count": damage_history.size(),
		"total_damage_dealt": total_damage_dealt,
		"total_damage_received": total_damage_received,
		"total_healing_done": total_healing_done,
		"total_cards_drawn": total_cards_drawn,
		"total_kill_count": total_kill_count,
		"damage_taken_count": damage_taken_count,
		"ai_failed_card_target_ids": ai_failed_card_target_ids.duplicate(true),
		"wheel_duel_lineup": wheel_duel_lineup.duplicate() if reveal_private or viewer_id == player_id else [],
		"wheel_duel_lineup_index": wheel_duel_lineup_index if reveal_private or viewer_id == player_id else -1,
		"wheel_duel_defeated_count": wheel_duel_defeated_count,
		# 技能发动历史是公开事实；AI用稳定回合号与目标上下文判断“每回合每名角色限一次”。
		"skill_history": _serialize_skill_history(reveal_private),
		"skill_history_count": skill_history.size(),
	}
	# 「其他角色不可知」的置牌事实：只有使用者本人能读到，因此判定条件同时要求「观察者就是本人」与「权威全量序列化」。
	# 刻意不采用单独的 reveal_private：AI 快照统一是 to_dict(该AI的player_id, true)，只用 reveal_private 判定会让
	# 每一个 AI 都读到其他角色的置牌事实，直接违背来源需求原文的「其他角色不可知」。
	# 刻意不采用单独的 viewer_id == player_id：本地广播快照是 to_dict(本机真人, false)，而该快照会被整体录制进回放，
	# 只用观察者判定会把置牌事实写进回放文件，违背原文的「不出现在对局记录中」。
	# 因此两个条件缺一不可：存档流程 to_dict(本人的player_id, true) 与技能侧权威读取都能拿到，
	# 而本地广播、局域网定向快照（均为 reveal_private=false）与权威公开观察快照（viewer_id = -1）都拿不到。
	# 技能结算不依赖本方法：权威端统一走 MatchController.get_private_pile_placement() 直接读取实体字段。
	# 仅在非空时写入该键：这样在没有任何置牌事实时，其他观察者拿到的快照形状与新增本字段之前逐字节相同。
	if reveal_private and viewer_id == player_id:
		if not private_pile_placement.is_empty():
			result["private_pile_placement"] = private_pile_placement.duplicate(true)
	return result
