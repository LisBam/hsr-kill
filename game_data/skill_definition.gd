class_name SkillDefinition
extends RefCounted

## 武将技能源码定义基类。技能文件同时承载元数据、事件订阅与主动发动逻辑，不依赖集中技能注册表。

## “出牌阶段限一次”技能标签正文；【奇袭】等按正文声明识别该类技能，引号内提及不计入。
const PLAY_PHASE_ONCE_TAG: String = "出牌阶段限一次"

## “轮回技”标签正文；只用于GameDatabase加载期校验正文类型声明与reincarnation标签是否一致，运行期判定一律读取标签。
const REINCARNATION_TAG: String = "轮回技"

## “欢愉技”标签正文；只用于GameDatabase加载期校验正文类型声明与joy_skill标签是否一致，运行期判定一律读取标签。
const JOY_SKILL_TAG: String = "欢愉技"

## AI无法从动作负载与权威快照判定轮回进度时的返回值；调用方据此按动作形状或初始状态保守回退。
## 该值必须是负数，才能与合法的零基轮回节索引0（①）区分开。
const AI_REINCARNATION_UNKNOWN: int = -1

## 正文句末标点；类型声明属于正文开头的类型段，必定写在第一句结束之前。
## 该上界用于把“类型段里声明自己”与“效果描述里引用他人技能”彻底分开。
const DESCRIPTION_SENTENCE_END_PUNCTUATION: String = "。"

## 技能正文中表达“提及而非声明”的成对引号字符；中英文单双引号与中文书名号式引号全部计入。
const DESCRIPTION_QUOTE_CHARS: String = "“”‘’「」『』\"'"

## “出牌阶段限一次”类技能使用的阶段额度字段名；按声明顺序依次尝试，命中即复原。
## 字段语义约定：布尔表示本阶段是否已发动，整数表示本阶段已发动次数。
## 两个命名均为项目历史约定（前者用于多数技能，后者用于【传冲】【全垒】【星落】），此处统一登记以免逐技能重复实现复原入口。
const PLAY_PHASE_USAGE_FIELDS: Array[String] = ["_used_this_play_phase", "_used_current_play_phase"]

## 当前技能的完整静态元数据；由具体技能脚本构造并在数据库建立索引时读取。
var _metadata: Dictionary = {}

## 公开发动时是否随技能语音播放全幅画。限定技与觉醒技默认开启；在 _init 中配置，不影响手动 cut_in()。
var Cut_in: bool:
	get:
		return bool(_metadata.get("Cut_in", false))
	set(value):
		_metadata["Cut_in"] = value

## 当前技能所属玩家 ID；未安装到对局时为 -1，安装后保持稳定 player_id。
var owner_player_id: int = -1

## 当前技能绑定的对局控制器端口；技能只能通过该端口请求规则操作，不直接修改界面节点。
var host: Object

## 当前技能实例绑定的武将入场代次；-1表示独立测试或未绑定权威角色，正式对局用于隔离换将前后的异步事件。
var _bound_character_generation: int = -1

## 本实例的实例键；空字符串表示尚未由控制器分配，此时 get_instance_key() 回落到技能 ID。
## 取值格式为首实例等于技能 ID、后续实例为“<技能ID>#<序号>”（序号从2起取最小可用值），由 MatchController 在安装时分配。
## 该键是额度记账、轮回登记、发动记录与阿哈时刻参演队列的唯一标识；
## 默认空字符串保证单实例场景（含既有测试手工构造的实例）与改动前逐字节一致。
var _instance_key: String = ""

## 当前技能是否为锁定技；true 表示效果满足条件时强制执行且不创建发动选择，默认 false 表示非锁定技。
var lock: bool = false

## 当前技能是否同时包含非锁定技前段与锁定技后段；默认根据正文中非开头位置的“锁定技”标签识别，也可由元数据显式配置。
var half_locked: bool = false

## 当前技能是否为领袖技；true 表示只有身份为 leader 的角色实际拥有并显示该技能，默认 false 表示不限制身份。
var leader_skill: bool = false

## 当前技能是否为离场技；true表示持有者存活但离场时仍可接收触发时机并参与纯查询效果，死亡后仍然失效。
var out_of_game_skill: bool = false

## 当前技能的卖血价值；非负浮点数，默认0.0表示受到伤害不会为本技能创造额外收益，1.0等价于AI估值中的一张牌。
var sell_blood_value: float = 0.0

## 当前技能是否为限定技；限定技默认只有一次固有发动额度，复原武将牌技能后恢复。
var limited: bool = false

## 当前技能是否为觉醒技；觉醒技同时具有锁定技与限定技语义，满足条件时不得由玩家取消。
var awakening: bool = false

## 当前限定技或觉醒技已经消耗的固有发动次数；默认0，首次实际发动并公开记录时变为1。
var _intrinsic_used_count: int = 0

## 当前技能是否为轮回技；轮回进度由ReincarnationSkillService保存，不存放在本运行时实例中。
var reincarnation: bool = false

## 当前技能是否为欢愉技；true表示该技能由阿哈时刻按参演编号依次执行，不生成主动发动按钮。
## 默认false，只有内容文件显式声明joy_skill标签才会成立，运行期不动态修改。
var joy_skill: bool = false

## 当前技能的参演编号；阿哈时刻按该值升序执行，编号相同时按当前回合位置起算的座次正序执行。
## 非欢愉技固定为0；取值范围为非负整数，由内容文件显式声明，运行期不动态修改。
var performance_number: int = 0

## 当前正在执行的触发时机回调；仅在统一订阅包装器调用期间有效，用于让“额外发动”重放同一技能入口。
var _current_timing_callback: Callable = Callable()

## 当前正在执行的触发时机快照；只保存RuleEvent可序列化字段，避免跨结算持有已经结束的可写事件对象。
var _current_timing_event_snapshot: Dictionary = {}

## 最近一次公开发动对应的重放描述；主动技能保存上下文，触发技能保存回调与事件快照，仅供本技能实例局内使用。
var _last_activation_repeat_descriptor: Dictionary = {}

## 最近一次公开发动的递增令牌；初始0表示尚未发动，用于避免延迟重放命中后续另一场发动。
var _last_activation_repeat_token: int = 0

## 当前是否正在执行额外发动；true时新记录会标记为重复发动，避免额外发动在同一因果链中反复触发自身。
var _repeat_activation_in_progress: bool = false

## 保存技能元数据；元数据只在脚本构造时写入，运行时状态应使用独立成员变量保存。
func _init(metadata: Dictionary = {}) -> void:
	_metadata = metadata.duplicate(true)
	# 技能正文；“锁定技”位于正文中段时，从该标签开始的后段属于锁定技，前段仍按非锁定技处理。
	var description: String = str(_metadata.get("description", ""))
	awakening = bool(_metadata.get("awakening", false)) or description.contains("觉醒技")
	limited = bool(_metadata.get("limited", false)) or description.contains("限定技") or awakening
	# 觉醒技强制具有锁定语义；普通技能仍只读取显式lock配置。
	lock = bool(_metadata.get("lock", false)) or awakening
	_metadata["lock"] = lock
	_metadata["limited"] = limited
	_metadata["awakening"] = awakening
	# 复用已包含觉醒技的限定判定，显式 false 优先，兼容小写配置。
	Cut_in = bool(metadata.get("Cut_in", metadata.get("cutin", limited)))
	# 锁定技标签位置；索引大于0表示正文具有非锁定前段，索引为0则是完整锁定技。
	var locked_label_index: int = description.find("锁定技")
	half_locked = bool(_metadata.get("half_locked", not lock and locked_label_index > 0))
	_metadata["half_locked"] = half_locked
	leader_skill = bool(_metadata.get("leader_skill", false))
	_metadata["leader_skill"] = leader_skill
	out_of_game_skill = bool(_metadata.get("out_of_game_skill", false))
	_metadata["out_of_game_skill"] = out_of_game_skill
	sell_blood_value = maxf(float(_metadata.get("sell_blood_value", 0.0)), 0.0)
	_metadata["sell_blood_value"] = sell_blood_value
	# 轮回技标签；只承认技能源码显式声明的元数据，不再从正文推导。
	# 理由：正文可能只是引用他人的轮回技（例如【回涛】“当一名角色的轮回技进入下一个轮回时……”），按正文判定会把它误当成轮回技；
	# 全部轮回技内容都必须写出该标签，标签与正文类型声明的一致性由GameDatabase加载校验保证。
	reincarnation = bool(_metadata.get("reincarnation", false))
	_metadata["reincarnation"] = reincarnation
	if reincarnation:
		# 轮回节总数；优先读取显式元数据，缺失时按正文中出现的最大带圈序号推导。
		var section_count: int = maxi(int(_metadata.get("reincarnation_section_count", _infer_reincarnation_section_count(description))), 1)
		_metadata["reincarnation_section_count"] = section_count
		_metadata["reincarnation_has_explicit_sections"] = bool(_metadata.get("reincarnation_has_explicit_sections", _description_has_reincarnation_sections(description)))
		_metadata["reincarnation_each_section_once_per_play_phase"] = bool(_metadata.get("reincarnation_each_section_once_per_play_phase", description.contains("出牌阶段每个轮回节限一次")))
	# 欢愉技标签；与轮回技同一口径，只承认技能源码显式声明的元数据，不按正文推导。
	# 理由：正文可能只是引用他人的欢愉技（例如“当一名角色的欢愉技执行时……”），按正文判定会把它误当成欢愉技；
	# 全部欢愉技内容都必须写出该标签，标签与正文类型声明的一致性由GameDatabase加载校验保证。
	joy_skill = bool(_metadata.get("joy_skill", false))
	_metadata["joy_skill"] = joy_skill
	# 参演编号；非欢愉技强制归零，负值收敛到0，避免内容笔误产生无法排序的负数排序键。
	performance_number = maxi(int(_metadata.get("performance_number", 0)), 0) if joy_skill else 0
	_metadata["performance_number"] = performance_number


## 返回技能元数据深拷贝，供武将引用校验、技能栏展示、网络与回放读取。
func get_metadata() -> Dictionary:
	return _metadata.duplicate(true)


## 返回技能稳定 ID；同一技能脚本可被多个武将直接引用，但 ID 必须全项目唯一。
func get_id() -> String:
	return str(_metadata.get("id", ""))


## 返回本实例的实例键；未由控制器分配时回落到技能 ID，因此单实例场景与技能 ID 完全等价。
## 额度记账、发动记录、轮回登记、阿哈时刻参演队列与快照裁剪都必须使用本键，使用 get_id() 会让同一技能的多份实例互相顶替。
## 仅用于「实例身份」；需要显示名称、语音或按技能归类时仍应使用 get_id()。
func get_instance_key() -> String:
	if _instance_key.is_empty():
		return get_id()
	return _instance_key


## 设置本实例的实例键；只允许 MatchController 在安装运行时实例时调用，内容脚本不得自行改写。
## 传入空字符串表示恢复「回落到技能 ID」的默认语义。
func set_instance_key(instance_key: String) -> void:
	_instance_key = instance_key


## 从实例键还原技能稳定 ID；纯函数，可在快照、界面、AI 与测试中安全共用。
## 实例键格式为首实例等于技能 ID、后续实例为“<技能ID>#<序号>”，因此取最后一个“#”之前的部分。
## 用 rfind 而不是 find：即使将来技能 ID 中出现“#”也只会切掉最后一段序号，不会截断技能 ID 本身。
## 不含“#”时原样返回，旧存档、旧回放与手工构造的纯技能 ID 键因此无需任何迁移。
static func base_skill_id_of(instance_key: String) -> String:
	# 最后一个分隔符位置；-1 表示这是纯技能 ID，直接原样返回。
	var separator_index: int = instance_key.rfind("#")
	if separator_index < 0:
		return instance_key
	return instance_key.substr(0, separator_index)


## 返回技能的非负卖血价值；基础AI按1点等价1张牌修正友方主动卖血与敌方攻击收益。
func get_sell_blood_value() -> float:
	return sell_blood_value


## 返回一次非致命伤害带来的资源收益；默认静态价值按一次伤害事件计算，1.0等价于1张牌。
## 通用层先排除零伤害和濒死，再按每份技能实例调用；逐点、限次或多人收益由内容文件覆盖。
## observer_id 是收益观察者，source_id 是真实伤害来源；两者不能混用，响应者需要从自身视角评估。
## damage_amount 为防具处理后的最终伤害，hp_lost 为护盾吸收后的实际掉血；两者必须分别对照技能触发规则。
func score_ai_damage_benefit(authoritative_snapshot: Dictionary, _source_id: int, target_id: int, _damage_amount: int, _hp_lost: int, observer_id: int, evaluator: Object) -> float:
	return get_sell_blood_value() * evaluator.score_resource_change(authoritative_snapshot, observer_id, target_id, 1, 0)


## 绑定技能所属玩家与对局端口；数据库定义对象不会调用本函数，只有每局独立运行时实例会绑定。
func bind(match_host: Object, player_id: int) -> void:
	host = match_host
	owner_player_id = player_id
	# 当前技能所属角色；正式对局在安装技能前已应用武将，因此可以稳定捕获本次入场代次。
	var owner: PlayerState = host.state.get_player(owner_player_id) if host != null and host.get("state") != null else null
	_bound_character_generation = owner.character_generation if owner != null else -1
	if reincarnation and host != null and host.has_method("register_reincarnation_skill"):
		# 轮回技按实例键登记：同一轮回技的多份实例各自保存轮回进度，互不覆盖。
		host.call("register_reincarnation_skill", owner_player_id, get_instance_key(), _metadata)


## 返回技能实例绑定的武将入场代次；规则续接只保存该整数，不保存技能对象引用。
func get_bound_character_generation() -> int:
	return _bound_character_generation


## 校验技能实例是否仍属于指定武将代次；负数期望值兼容不绑定权威状态的独立内容测试。
func matches_character_generation(expected_generation: int = -1) -> bool:
	# 当前技能持有者；正式对局必须同时满足实例绑定代次与角色最新代次一致。
	var owner: PlayerState = host.state.get_player(owner_player_id) if host != null and host.get("state") != null else null
	if owner == null:
		return expected_generation < 0 and _bound_character_generation < 0
	if _bound_character_generation >= 0 and owner.character_generation != _bound_character_generation:
		return false
	return expected_generation < 0 or _bound_character_generation < 0 or expected_generation == _bound_character_generation


## 返回指定玩家的技能角色操作对象；护盾、失去体力和造成伤害语法均通过该对象进入权威控制器。
## 记录键传实例键：日志原因与公开事件数据据此可区分同名技能的多份实例；
## 显示层走 format_log_reason / format_skill_log_name，两者都会先把实例键还原成技能ID，玩家看不到“#序号”。
func get_skill_player(player_id: int) -> SkillPlayer:
	return SkillPlayer.new(host, player_id, get_instance_key())


## 返回技能持有者的角色操作对象；适合把持有者作为护盾来源、体力流失来源或伤害来源。
func get_owner_skill_player() -> SkillPlayer:
	return get_skill_player(owner_player_id)


## 上报一次已经确认成功的公开技能目标行为；ai_profile 使用卡牌 AI 的 target_result/expose 语义且不改变任何规则状态。
func observe_identity_behavior(target_ids: Array[int], ai_profile: Dictionary) -> void:
	if host == null or not host.has_method("observe_skill_identity_behavior"):
		return
	# 稳定目标副本；技能运行时不得在上报后继续修改身份模型收到的目标集合。
	var stable_target_ids: Array[int] = target_ids.duplicate()
	# 身份行为配置副本；目标收益与显式暴露值由当前技能源码负责声明。
	var stable_ai_profile: Dictionary = ai_profile.duplicate(true)
	host.call("observe_skill_identity_behavior", owner_player_id, stable_target_ids, stable_ai_profile)


## 记录一次已经实际成立的技能发动；技能应在确认支付费用、执行锁定效果或完成主动目标选择后调用，避免取消询问写入日志。
func announce_activation(context: Dictionary = {}, presentation: Dictionary = {}) -> void:
	if host == null or not host.has_method("record_skill_activation"):
		return
	# 永久记录上下文副本；只允许基础可序列化值，不能把技能对象或界面节点交给日志、回放或表现层。
	var activation_context: Dictionary = context.duplicate(true)
	_prepare_repeat_descriptor(activation_context)
	if _repeat_activation_in_progress:
		activation_context["repeated_activation"] = true
	if not bool(host.call("record_skill_activation", owner_player_id, get_instance_key(), activation_context, presentation, owner_player_id)):
		return
	consume_intrinsic_use()
	# 局内获得技能次数；固有技能会由控制器直接返回true且不写入任何额外状态。
	# 按实例键消耗：同一技能的多份实例各自持有独立额度，用技能 ID 会让第二份实例顶掉第一份的剩余次数。
	if host.has_method("consume_acquired_skill_use"):
		host.call("consume_acquired_skill_use", owner_player_id, get_instance_key())


## 请求目标指示器指向指定角色；供技能在效果实际指向某组目标时独立调用。
## 与 announce_activation 完全解耦：本方法只画线，不写日志、不发语音、不消耗技能次数，也不创建任何规则事件。
## 典型用法是目标改写完成后重新指示——改写发生在“使用牌声明之后”，此时出牌时的原始指向线已经按旧目标播放过。
## source_player_id 为指示线起点角色，省略时取技能持有者本人；跨角色效果可显式指定真正的效果来源。
func indicate_targets(target_player_ids: Array[int], source_player_id: int = -1) -> void:
	if host == null or not host.has_method("show_skill_target_indicator"):
		return
	# 指示线起点；负数表示“未指定”，此时归属技能持有者。
	var indicator_source_id: int = owner_player_id if source_player_id < 0 else source_player_id
	host.call("show_skill_target_indicator", indicator_source_id, target_player_ids.duplicate())


## 记录一次由指定角色实际支付费用或执行效果的技能发动；领袖技可用此入口将提示与日志归属到本回合发动者。
func announce_activation_for_player(activator_player_id: int, context: Dictionary = {}, presentation: Dictionary = {}) -> void:
	if host == null or not host.has_method("record_skill_activation"):
		return
	# 永久记录上下文副本；指定发动者仍须由控制器复核为存活在场角色，避免技能实例直接写入无效日志。
	var activation_context: Dictionary = context.duplicate(true)
	_prepare_repeat_descriptor(activation_context)
	if _repeat_activation_in_progress:
		activation_context["repeated_activation"] = true
	if not bool(host.call("record_skill_activation", activator_player_id, get_instance_key(), activation_context, presentation, owner_player_id)):
		return
	consume_intrinsic_use()


## 转化用牌只预留本次发动的身份。用牌合法后由 useCard 声明统一处理语音与牌音回退。
func view_as_declaration(target_ids: Array[int]) -> Dictionary:
	return host.call("reserve_skill_card", owner_player_id, get_instance_key(), target_ids)


## 显式公开本技能的名称、日志和语音，可传目标数组或包含 target_id/target_ids 的上下文。
## 本调用不写入技能历史，不消耗次数。之后需要正式提交时将返回值作为 announce_activation 的第二个参数。
func log_skill(context: Variant = {}, activator_player_id: int = -1) -> Dictionary:
	if host == null or not host.has_method("log_skill"):
		return {}
	# 指定角色决定提示和目标线来源，声音始终使用本实例持有者。
	var actor_id: int = owner_player_id if activator_player_id < 0 else activator_player_id
	# 只接受公开表现参数，不把选择响应或内部技能对象传给客户端。
	var data: Dictionary = {"target_ids":context} if context is Array else context as Dictionary
	return host.call("log_skill", actor_id, get_instance_key(), data, owner_player_id)


## 手动控制时机的技能可在确认处同步公开并提交，保证发动历史、额度与表现各发生一次。
func log_skill_and_commit(context: Dictionary = {}, activator_player_id: int = -1) -> void:
	# 跨角色发动仍使用原先的额度与历史归属。提示跟随实际调用角色，语音跟随技能持有者。
	var presentation: Dictionary = log_skill(context, activator_player_id)
	if activator_player_id >= 0:
		announce_activation_for_player(activator_player_id, context, presentation)
	else:
		announce_activation(context, presentation)


## 对应 trySkillAudio，独立播放不触发其他规则。可复用指定技能的台词或指定配音武将所在座位。
func play_skill_audio(skill_id: String = "", player_id: int = -1) -> Dictionary:
	if host == null or not host.has_method("request_skill_voice"):
		return {}
	return host.call("request_skill_voice", owner_player_id if player_id < 0 else player_id, get_instance_key() if skill_id.is_empty() else skill_id)


## 单独公开本技能的立绘，不发声也不提交发动。默认使用持有者，代发动可指定实际发动者座位。
func cut_in(player_id: int = -1) -> void:
	if host != null and host.has_method("request_skill_cut_in"):
		host.call("request_skill_cut_in", owner_player_id if player_id < 0 else player_id, get_id(), str(_metadata.get("name", "")))


## 返回限定技或觉醒技是否仍有固有发动额度；普通技能始终返回true。
func has_available_intrinsic_use() -> bool:
	return not limited or _intrinsic_used_count <= 0


## 在技能首次实际发动时消耗限定额度；普通技能和已经消耗的限定技返回false。
func consume_intrinsic_use() -> bool:
	if not limited or _intrinsic_used_count > 0:
		return false
	_intrinsic_used_count = 1
	return true


## 复原限定技与觉醒技的固有发动额度；武将牌技能整体复原时由新实例自然回到同一状态。
func restore_intrinsic_use() -> void:
	_intrinsic_used_count = 0


## 复原当前限定技的一次固有发动额度；具体技能若保存了与限定额度同步的兼容状态，应覆盖本方法并在调用super后复原该状态。
## 本入口只复原限定技次数，不重置轮回、每回合、每轮、每阶段状态，也不清除已经生效的持续效果。
func restore_limited_use() -> void:
	restore_intrinsic_use()


## 收集玩家权威快照声明的全部技能ID并去重；全项目「某角色拥有哪些技能」的唯一快照口径。
##
## 枚举顺序固定为 固有 → 模式 → 临时 → 局内获得，与基础 AI 的技能链顺序一致，
## 使同一个技能不会因来源顺序差异产生不同的去重结果。
## 快照带 installed_skill_ids 字段时按其裁剪**固有与模式**技能：该字段是“此刻真实安装”的权威列表，
## 失去技能（如【留白】）会卸载实例并让列表收缩，不裁剪会把已经失去的技能算成仍然拥有；
## 字段不存在时不裁剪（旧回放与手动构造的测试快照保持完整技能列表）。
## 临时与局内获得技能不参与裁剪：它们的记录键存在即代表此刻拥有。
## 纯函数且不依赖任何运行时状态，因此技能规则段、AI 评分实例与内容测试可以共用同一套识别规则。
##
## `native_skill_ids` 为可选的固有技能来源覆盖：缺省（空数组）时按快照 `character_id` 查库，
## 与改动前逐字节一致；调用方持有「被查看角色」的武将定义副本时可显式传入它。
## 需要该参数的原因是**快照未必带 character_id**：选将候选、回放快照与手工构造的测试快照
## 只带武将定义对象，查库会返回空技能表并让整份固有技能静默消失。
## 该参数只替换「固有技能从哪来」，**不参与**裁剪判定——installed_skill_ids 规则仍只有本函数一处实现。
static func collect_snapshot_skill_ids(player_snapshot: Dictionary, native_skill_ids: Array = []) -> Array[String]:
	# 技能ID结果；由实例键集合还原并去重，因此同名技能的多份实例在这里合并为一项。
	# 单实例场景（键不含“#”）下 base_skill_id_of 是恒等映射，返回值与改动前逐元素相同。
	var skill_ids: Array[String] = []
	for skill_key: String in collect_snapshot_skill_keys(player_snapshot, native_skill_ids):
		# 当前实例键还原出的技能ID；空值与已出现过的技能ID不会重复进入结果。
		var skill_id: String = base_skill_id_of(skill_key)
		if not skill_id.is_empty() and not skill_ids.has(skill_id):
			skill_ids.append(skill_id)
	return skill_ids


## 收集玩家权威快照声明的全部技能实例键并去重；界面按此逐项展示同名技能的每一个实例。
##
## 与 collect_snapshot_skill_ids 共用同一套来源清单与 installed_skill_ids 裁剪规则，
## 两者的关系是「实例粒度」与「技能粒度」：本函数保留“zhuru”与“zhuru#2”两项，
## collect_snapshot_skill_ids 把两者合并为“zhuru”一项。
## 枚举顺序固定为 固有 → 模式 → 临时 → 局内获得，与基础 AI 的技能链顺序一致。
## 纯函数且不依赖任何运行时状态，因此技能规则段、AI 评分实例与内容测试可以共用同一套识别规则。
static func collect_snapshot_skill_keys(player_snapshot: Dictionary, native_skill_ids: Array = []) -> Array[String]:
	# 实例键结果；既无快照又无显式固有技能表时返回空数组，调用方按“无技能”处理。
	var skill_keys: Array[String] = []
	if player_snapshot.is_empty() and native_skill_ids.is_empty():
		return skill_keys
	# 是否按实际安装集合裁剪；只有权威快照会下发该字段。
	var filter_by_installed: bool = player_snapshot.has("installed_skill_ids")
	# 当前实际安装的实例键；不裁剪时该数组不会被读取。
	var installed_skill_keys: Array = player_snapshot.get("installed_skill_ids", []) as Array
	# 固有技能；调用方显式传入时以它为准，否则由 CharacterDefinition 自动生成的稳定技能ID数组提供。
	var native_skills: Array = native_skill_ids if not native_skill_ids.is_empty() else (GameDatabase.get_character(str(player_snapshot.get("character_id", ""))).get("skills", []) as Array)
	for skill_id_variant: Variant in native_skills:
		# 当前固有技能ID；空值、已被失去与重复项都不会进入结果。
		# 固有技能永远安装为首实例（键 == 技能ID），因此这里直接用技能ID充当实例键。
		var native_skill_id: String = str(skill_id_variant)
		if native_skill_id.is_empty() or skill_keys.has(native_skill_id):
			continue
		if filter_by_installed and not _snapshot_installed_has_skill(installed_skill_keys, native_skill_id):
			continue
		skill_keys.append(native_skill_id)
	# 模式技能；飞扬、跋扈等由身份与对局模式决定的技能同样参与“是否拥有”的判定。
	for skill_id_variant: Variant in player_snapshot.get("mode_skill_ids", []) as Array:
		# 当前模式技能ID；与固有技能同名时只保留首次出现的一项。
		var mode_skill_id: String = str(skill_id_variant)
		if mode_skill_id.is_empty() or skill_keys.has(mode_skill_id):
			continue
		if filter_by_installed and not _snapshot_installed_has_skill(installed_skill_keys, mode_skill_id):
			continue
		skill_keys.append(mode_skill_id)
	# 运行时技能映射列表；键为实例键，值（来源、剩余次数等）与本查询无关。
	for runtime_skill_map_variant: Variant in [player_snapshot.get("temporary_skills", {}), player_snapshot.get("acquired_skills", {})]:
		# 当前运行时技能映射；键存在即代表此刻拥有，不再按 installed_skill_ids 裁剪。
		var runtime_skill_map: Dictionary = runtime_skill_map_variant as Dictionary
		for skill_key_variant: Variant in runtime_skill_map.keys():
			# 当前运行时实例键；同名技能的多份实例各自成为一项，因此按实例键（而非技能ID）去重。
			var runtime_skill_key: String = str(skill_key_variant)
			if not runtime_skill_key.is_empty() and not skill_keys.has(runtime_skill_key):
				skill_keys.append(runtime_skill_key)
	# 固有与模式技能的**序号实例**补全：这两类技能在快照里只声明了技能ID（首实例），
	# 但同名技能可以经由局内效果获得第二份实例，而该实例键只出现在 installed_skill_ids 中。
	# 不补全会让「实例粒度」的查询漏掉第二份及以后的实例（技能粒度结果因去重不受影响，因此两者仍然一致）。
	if filter_by_installed:
		# 固有与模式技能ID集合；只有这两类技能需要从 installed_skill_ids 补全序号实例。
		var declared_skill_ids: Array[String] = []
		for declared_id_variant: Variant in native_skills:
			declared_skill_ids.append(str(declared_id_variant))
		for declared_id_variant: Variant in player_snapshot.get("mode_skill_ids", []) as Array:
			declared_skill_ids.append(str(declared_id_variant))
		for installed_key_variant: Variant in installed_skill_keys:
			# 当前已安装实例键；首实例（键 == 技能ID）已由上面的循环加入，这里只补序号实例。
			var installed_skill_key: String = str(installed_key_variant)
			if installed_skill_key.is_empty() or skill_keys.has(installed_skill_key):
				continue
			if declared_skill_ids.has(base_skill_id_of(installed_skill_key)):
				skill_keys.append(installed_skill_key)
	return skill_keys


## 判断一个实例键列表（如快照的 installed_skill_ids / used_limited_skill_ids）是否包含指定技能。
## 传技能ID时只要列表中任一实例键还原后等于该ID即命中（同名技能的多份实例同进同出）；
## 传实例键时要求精确命中那一份实例。界面、AI与技能脚本共用本入口，避免各处自行拼“技能ID#序号”。
static func instance_key_list_has_skill(instance_keys: Array, skill_id: String) -> bool:
	if skill_id.is_empty():
		return false
	# 精确命中优先：调用方明确传入实例键时必须只认那一份实例。
	if instance_keys.has(skill_id):
		return true
	# 技能ID语义回退：调用方传入的是纯技能ID（不含“#”），按还原结果匹配该技能的任一实例。
	if skill_id.contains("#"):
		return false
	for instance_key_variant: Variant in instance_keys:
		if base_skill_id_of(str(instance_key_variant)) == skill_id:
			return true
	return false


## 判断快照下发的实际安装键集合中是否存在指定技能；按技能ID语义比较，实例键先还原。
## 纯函数；单实例场景（键不含“#”）与直接字符串比较完全等价，因此不改变既有行为。
static func _snapshot_installed_has_skill(installed_skill_keys: Array, skill_id: String) -> bool:
	return instance_key_list_has_skill(installed_skill_keys, skill_id)


## 判断玩家权威快照是否拥有指定技能；语义等价于 collect_snapshot_skill_ids(...).has(skill_id)，
## 但直接做成员判定、不构造中间数组，供高频的“是否拥有技能”查询使用。
## 与 collect_snapshot_skill_ids 共用同一套来源清单与 installed_skill_ids 裁剪规则，两者永远不会给出不同答案。
## `native_skill_ids` 与 collect_snapshot_skill_ids 的同名参数语义完全一致：两者必须传入同一个覆盖值，
## 否则“列表”与“成员判定”会分别按武将定义与数据库武将定义求值而给出不同答案。
## 只读公开稳定ID，不读取隐藏信息，也不创建技能实例。
static func snapshot_has_skill(player_snapshot: Dictionary, skill_id: String, native_skill_ids: Array = []) -> bool:
	if skill_id.is_empty():
		return false
	if player_snapshot.is_empty() and native_skill_ids.is_empty():
		return false
	# 是否按实际安装集合裁剪；与 collect_snapshot_skill_keys 共用同一判定口径。
	var filter_by_installed: bool = player_snapshot.has("installed_skill_ids")
	# 当前实际安装的实例键；不裁剪时该数组不会被读取。
	var installed_skill_keys: Array = player_snapshot.get("installed_skill_ids", []) as Array
	# 固有技能；调用方显式传入时以它为准，否则查库取该武将的稳定技能ID数组。
	var native_skills: Array = native_skill_ids if not native_skill_ids.is_empty() else (GameDatabase.get_character(str(player_snapshot.get("character_id", ""))).get("skills", []) as Array)
	if native_skills.has(skill_id) and (not filter_by_installed or _snapshot_installed_has_skill(installed_skill_keys, skill_id)):
		return true
	# 模式技能；与固有技能同名时不会重复判定。
	if (player_snapshot.get("mode_skill_ids", []) as Array).has(skill_id) and (not filter_by_installed or _snapshot_installed_has_skill(installed_skill_keys, skill_id)):
		return true
	# 运行时技能；临时与局内获得技能的键为实例键，必须先还原成技能ID再比较，
	# 否则“是否拥有技能X”会对第二份及以后的实例误判为false。
	for runtime_skill_map_variant: Variant in [player_snapshot.get("temporary_skills", {}), player_snapshot.get("acquired_skills", {})]:
		# 当前运行时技能映射；任一实例键还原后等于目标技能ID即视为拥有。
		var runtime_skill_map: Dictionary = runtime_skill_map_variant as Dictionary
		for runtime_key_variant: Variant in runtime_skill_map.keys():
			if base_skill_id_of(str(runtime_key_variant)) == skill_id:
				return true
	return false


## 判断一段技能正文是否以“声明”形式包含指定标签；被引号包裹的提及（如【奇袭】正文里的“轮回技”）不计入。
## 纯函数且不依赖任何运行时状态，因此技能源码、AI评分实例与内容测试可以共用同一套识别规则。
static func description_declares_tag(description: String, tag: String) -> bool:
	if description.is_empty() or tag.is_empty():
		return false
	# 本段正文内的检索游标；逐次向后推进，保证同一标签的多次出现都被检查。
	var search_index: int = 0
	while search_index <= description.length() - tag.length():
		# 当前命中位置；-1表示剩余正文不再包含该标签。
		var found_index: int = description.find(tag, search_index)
		if found_index < 0:
			return false
		# 标签左邻字符；位于正文开头时为空字符串，视为没有任何引用语境。
		var left_char: String = description.substr(found_index - 1, 1) if found_index > 0 else ""
		# 标签右邻字符；位于正文末尾时为空字符串。
		var right_index: int = found_index + tag.length()
		var right_char: String = description.substr(right_index, 1) if right_index < description.length() else ""
		# 左右任一侧被引号包裹即判定为“提及”；空字符串必须显式排除，String.contains("") 恒为真。
		var quoted_by_left: bool = not left_char.is_empty() and DESCRIPTION_QUOTE_CHARS.contains(left_char)
		var quoted_by_right: bool = not right_char.is_empty() and DESCRIPTION_QUOTE_CHARS.contains(right_char)
		if not quoted_by_left and not quoted_by_right:
			return true
		search_index = right_index
	return false


## 返回本技能正文是否以声明形式包含指定标签；供技能自身条件判断与内容测试复用。
func declares_description_tag(tag: String) -> bool:
	return description_declares_tag(str(_metadata.get("description", "")), tag)


## 返回本技能正文是否**已经自带每回合额度声明**（例如组合技能正文末尾的「每回合限一次。」）。
## 为真时界面不再追加「每回合可发动N次」提示：同一句限制在悬停说明里出现两次只会让玩家困惑，
## 而正文原文具有最高优先级，不允许为了界面提示去改写它。
## 默认假：绝大多数获得型技能的正文只写效果，额度由界面补充说明。
func declares_own_per_turn_limit() -> bool:
	return bool(_metadata.get("declares_own_per_turn_limit", false))


## 判断技能正文是否在“类型段”把自己声明为轮回技，即正文第一句内出现的“轮回技”后面紧跟逗号。
## 本函数只服务GameDatabase加载期的一致性校验：运行期的轮回技判定一律读取reincarnation标签，不读正文。
## 之所以按“紧跟逗号且位于第一句内”而不是“全文包含”判定：引用他人轮回技的写法是“……轮回技进入下一个轮回时”
## “……该轮回技的轮回节数……”“……发动其欢愉技。”，这些位置出现在效果描述句中，后面跟的是实词或句号，
## 而类型声明固定写作“轮回技，……”“锁定技，……”，必定位于正文第一句内且紧跟逗号。
static func description_declares_reincarnation_type(description: String) -> bool:
	return _description_declares_type_tag(description, REINCARNATION_TAG)


## 判断技能正文是否在“类型段”把自己声明为欢愉技，即正文第一句内出现的“欢愉技”后面紧跟逗号。
## 本函数只服务GameDatabase加载期的一致性校验：运行期的欢愉技判定一律读取joy_skill标签，不读正文。
## 判定口径与description_declares_reincarnation_type完全一致，避免项目出现第二套正文类型解析规则。
static func description_declares_joy_type(description: String) -> bool:
	return _description_declares_type_tag(description, JOY_SKILL_TAG)


## 判断正文是否在第一句内以指定类型标签声明自身；两个类型标签共用同一实现，保证口径唯一。
static func _description_declares_type_tag(description: String, tag: String) -> bool:
	if description.is_empty():
		return false
	# 第一句结束位置；-1表示正文只有一句，此时整段正文都可能属于类型段。
	var sentence_end_index: int = description.find(DESCRIPTION_SENTENCE_END_PUNCTUATION)
	# 类型段上界；位于上界之后的标签一律属于效果描述中的引用，不构成类型声明。
	var type_segment_end_index: int = sentence_end_index if sentence_end_index >= 0 else description.length()
	# 标签位置；正文完全不含该标签时直接排除。
	var tag_index: int = description.find(tag)
	if tag_index < 0 or tag_index >= type_segment_end_index:
		return false
	# 标签右邻字符；正文以标签结尾时为空字符串，此时不构成类型声明。
	var right_index: int = tag_index + tag.length()
	var right_char: String = description.substr(right_index, 1) if right_index < description.length() else ""
	# 句读标点集合；只接受逗号，同时兼容中文与半角写法。
	# 句号不能作为类型声明证据：“……发动其欢愉技。”这类引用同样以句号收尾，接受句号会把引用误判为类型声明。
	return right_char == "，" or right_char == ","


## 复原本技能在本出牌阶段的发动额度，使其视为本回合未发动过；返回是否确实复原了约定额度字段。
## 与 restore_limited_use 的区别：本入口只复原“出牌阶段限一次”，不改写限定次数、轮回进度、每回合次数与持续效果。
## 【奇袭】等内容通过“重置该技能阶段额度”表达原文“视为本回合未发动过此技能”。
func reset_play_phase_usage() -> bool:
	# 本技能脚本声明的变量名集合；按统一命名约定定位阶段额度字段，避免对具体技能硬编码。
	var script_variable_names: Dictionary = {}
	for property: Dictionary in get_property_list():
		if (int(property.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) == 0:
			continue
		script_variable_names[str(property.get("name", ""))] = true
	for field_name: String in PLAY_PHASE_USAGE_FIELDS:
		if not script_variable_names.has(field_name):
			continue
		# 当前阶段额度；布尔字段按“是否已发动”复原，整数字段按“已发动次数”归零。
		var current_usage: Variant = get(field_name)
		if current_usage is bool:
			set(field_name, false)
			return true
		if current_usage is int:
			set(field_name, 0)
			return true
	return false


## 返回当前轮回技公开状态；普通技能或未绑定状态返回空字典。
## 按实例键读取：轮回进度属于这一份实例，同名轮回技的多份实例各自维护轮回数与轮回节。
func get_reincarnation_state() -> Dictionary:
	if not reincarnation or host == null or not host.has_method("get_reincarnation_skill_state"):
		return {}
	return host.call("get_reincarnation_skill_state", owner_player_id, get_instance_key()) as Dictionary


## 返回轮回技当前轮回数X；普通技能安全回退为初始值1。
func get_reincarnation_round_count() -> int:
	return maxi(int(get_reincarnation_state().get("round_count", 1)), 1)


## 返回轮回技当前轮回节零基索引；①对应0，普通技能回退0。
func get_reincarnation_section_index() -> int:
	return maxi(int(get_reincarnation_state().get("section_index", 0)), 0)


## 返回权威快照中指定角色的本技能轮回公开状态；缺少玩家条目或未登记为轮回技时返回空字典。
## 轮回节与轮回数都是公开信息（界面徽记与信息栏读取同一字段），因此只读评分实例可以安全读取。
## player_id 缺省为技能持有者，调用方也可显式查询其他角色（例如被评估的受击目标）。
func get_snapshot_reincarnation_state(authoritative_snapshot: Dictionary, player_id: int = -1) -> Dictionary:
	# 查询角色；负数表示技能持有者。
	var resolved_player_id: int = owner_player_id if player_id < 0 else player_id
	for player_variant: Variant in authoritative_snapshot.get("players", []) as Array:
		# 当前玩家快照；只匹配查询角色，其余条目直接跳过。
		var player: Dictionary = player_variant as Dictionary
		if int(player.get("player_id", -1)) != resolved_player_id:
			continue
		# 轮回状态映射；键为实例键，先按本实例精确命中，未命中时回落到技能ID对应的首实例。
		var reincarnation_map: Dictionary = player.get("reincarnation_skills", {}) as Dictionary
		if reincarnation_map.has(get_instance_key()):
			return reincarnation_map.get(get_instance_key(), {}) as Dictionary
		return reincarnation_map.get(get_id(), {}) as Dictionary
	return {}


## 返回AI评分时该动作归属的轮回节零基索引；无法判定时返回 AI_REINCARNATION_UNKNOWN。
##
## 【为什么需要本函数】AI评分实例由 `bind(null, player_id)` 建立（host == null），运行时
## get_reincarnation_section_index() 在这类实例上恒返回0（①节）、get_reincarnation_round_count() 恒返回1。
## 任何AI钩子直接使用这两个运行时读值，都会把②③④的动作按①定价、把轮回数X固定按1计算，
## 使AI对高阶轮回节给出系统性错误的评分。本函数按以下优先级取值，两处来源都是权威数据：
##   ① 动作负载 payload.reincarnation_section —— 由 append_play_phase_actions 在枚举当时写入，最精确；
##   ② 权威快照 reincarnation_skills[技能ID].section_index —— 轮回公开状态，作为负载缺失时的兜底，
##      同时覆盖手工构造的测试动作与历史快照。
## 两者都不可用时返回 AI_REINCARNATION_UNKNOWN，由调用方决定保守回退，而不是退回运行时读值的默认①。
func resolve_ai_reincarnation_section(authoritative_snapshot: Dictionary, action: Dictionary = {}, player_id: int = -1) -> int:
	# 动作负载中的节号；枚举入口写入，缺失或非法时为 AI_REINCARNATION_UNKNOWN。
	var payload_section: int = int((action.get("payload", {}) as Dictionary).get("reincarnation_section", AI_REINCARNATION_UNKNOWN))
	if payload_section >= 0:
		return payload_section
	# 快照中的节号；与负载同源但独立可查，缺失时保持 AI_REINCARNATION_UNKNOWN。
	var state: Dictionary = get_snapshot_reincarnation_state(authoritative_snapshot, player_id)
	if state.is_empty():
		return AI_REINCARNATION_UNKNOWN
	return maxi(int(state.get("section_index", AI_REINCARNATION_UNKNOWN)), AI_REINCARNATION_UNKNOWN)


## 返回AI评分时该技能当前的轮回数X；无法判定时返回 AI_REINCARNATION_UNKNOWN。
## 与 resolve_ai_reincarnation_section 同源、同理：运行时 get_reincarnation_round_count() 在只读评分实例上恒为1。
func resolve_ai_reincarnation_round_count(authoritative_snapshot: Dictionary, player_id: int = -1) -> int:
	# 快照中的轮回数；缺失时返回 AI_REINCARNATION_UNKNOWN，由调用方决定保守回退。
	var state: Dictionary = get_snapshot_reincarnation_state(authoritative_snapshot, player_id)
	if state.is_empty():
		return AI_REINCARNATION_UNKNOWN
	return maxi(int(state.get("round_count", AI_REINCARNATION_UNKNOWN)), AI_REINCARNATION_UNKNOWN)


## 检查并开始一次轮回技发动；通用永劫与每轮回节阶段限次均在服务中统一复核。
## 全部轮回端口统一传实例键：轮回额度与进度按实例记账，用技能ID会让同名第二份实例读到首实例的额度。
func begin_reincarnation_activation() -> bool:
	return reincarnation and matches_character_generation() and host != null and host.has_method("begin_reincarnation_skill_activation") and bool(host.call("begin_reincarnation_skill_activation", owner_player_id, get_instance_key()))


## 完成轮回技当前轮回节并推进状态；效果未实际成立时不得调用本入口。
func complete_reincarnation_activation() -> bool:
	return reincarnation and matches_character_generation() and host != null and host.has_method("complete_reincarnation_skill_activation") and bool(host.call("complete_reincarnation_skill_activation", owner_player_id, get_instance_key()))


## 复位一次“已 begin 但效果未成立”的轮回技发动；不登记额度、不推进轮回节。
## 与 complete_reincarnation_activation 配对使用：费用支付或目标校验失败的分支必须先复位，
## 否则 begin 时捕获的“本次发动归属轮回节”会残留，并被下一次无关的 complete 误登记为已用额度。
func cancel_reincarnation_activation() -> bool:
	return reincarnation and matches_character_generation() and host != null and host.has_method("cancel_reincarnation_skill_activation") and bool(host.call("cancel_reincarnation_skill_activation", owner_player_id, get_instance_key()))


## 返回当前轮回技是否未触及通用限次；技能自身条件仍应在具体can_activate或触发回调中判断。
func can_activate_reincarnation() -> bool:
	return reincarnation and matches_character_generation() and host != null and host.has_method("can_activate_reincarnation_skill") and bool(host.call("can_activate_reincarnation_skill", owner_player_id, get_instance_key()))


## 返回技能声明的主动发动入口；旧的 ui_enabled 主动技能未配置 enable 时默认只允许 phaseUse。
func get_active_entries() -> Array[String]:
	# 标准主动入口结果；只保留目录登记名称并去重，避免错误元数据进入选择协议。
	var result: Array[String] = []
	# 元数据中的 enable 字段；允许单个字符串或字符串数组，便于简单与复合主动技能共用。
	var configured_entries: Variant = _metadata.get("enable", [])
	if configured_entries is String:
		var configured_entry: String = str(configured_entries)
		if RuleTimingCatalog.has_active_entry(configured_entry):
			result.append(configured_entry)
	elif configured_entries is Array:
		for entry_variant: Variant in configured_entries as Array:
			# 当前主动入口；无效值直接忽略并由数据库或内容测试报告元数据问题。
			var entry_name: String = str(entry_variant)
			if RuleTimingCatalog.has_active_entry(entry_name) and not result.has(entry_name):
				result.append(entry_name)
	if result.is_empty() and bool(_metadata.get("ui_enabled", false)):
		result.append("phaseUse")
	return result


## 返回技能是否允许在指定主动入口发动；被动技能和 sample_only 技能默认不支持任何入口。
func supports_active_entry(entry_name: String) -> bool:
	return get_active_entries().has(entry_name)


## 返回当前效果片段在“非锁定技失效”状态下是否仍能生效；完整锁定技始终有效，半锁定技仅允许显式标记的锁定后段。
func can_use_effect(locked_segment: bool = false) -> bool:
	# 技能持有者状态；数据库静态对象和独立内容测试没有权威状态时默认允许读取与执行。
	var owner: PlayerState = host.state.get_player(owner_player_id) if host != null and host.get("state") != null else null
	if owner == null or not owner.non_locked_skills_disabled:
		return true
	return lock or (half_locked and locked_segment)


## 返回当前技能是否为欢愉技；阿哈时刻组件以此筛选参演技能，不读取正文。
func is_joy_skill() -> bool:
	return joy_skill


## 返回当前技能的参演编号；非欢愉技返回0，调用方无需先做类型判断。
func get_performance_number() -> int:
	return performance_number


## 无副作用判断当前欢愉技能否在本轮阿哈时刻执行。
## 默认口径：技能为欢愉技、效果片段在当前失效状态下仍可用、持有者存活且未离场。
func can_perform_joy_skill() -> bool:
	if not joy_skill or not can_use_effect():
		return false
	# 未绑定权威端口时不做额外限制，保证数据库静态对象与独立内容测试可以直接调用本接口。
	if host == null or host.get("state") == null:
		return true
	# 技能持有者权威状态；死亡或离场角色不参与阿哈时刻。
	var owner: PlayerState = host.state.get_player(owner_player_id)
	return owner != null and owner.alive and not owner.out_of_game


## 欢愉技在阿哈时刻的执行入口；默认空实现，具体内容文件覆盖本函数。
## 实现者必须在本技能全部效果（含嵌套结算）结束后调用finish_joy_skill_performance()，
## 否则阿哈时刻队列会停在当前项，后续欢愉技不会执行。
func perform_joy_skill(_context: Dictionary) -> void:
	pass


## 回报当前欢愉技已完整结束；内容文件在效果成立后调用，由阿哈时刻组件推进下一项参演技能。
func finish_joy_skill_performance() -> void:
	if host == null or not host.has_method("finish_joy_skill_performance"):
		return
	host.call("finish_joy_skill_performance", owner_player_id, get_instance_key())


## 以技能持有者身份注册标准时机；role 决定匹配 player、source、target 或 global，成功返回稳定注册 ID。
## locked_segment只用于半锁定技后段；maintenance只允许持续效果到期或清理回调使用，不得在失效期间产生新收益。
## silent 只影响排序询问，不能绕过失效判定。标记伤害事实等内部监听可静默处理。
func subscribe_timing(event_name: String, callback: Callable, role: String = "player", priority: int = 0, first_do: bool = false, last_do: bool = false, condition: Callable = Callable(), locked_segment: bool = false, maintenance: bool = false, silent: bool = false) -> int:
	if host == null or host.get("trigger_manager") == null or not RuleTimingCatalog.has_timing(event_name):
		return -1
	# 当前对局高级触发器；由技能基类统一传入 self 与 owner_player_id，具体技能无需复制解绑字段。
	var manager: TriggerManager = host.get("trigger_manager") as TriggerManager
	# 技能统一生效条件；注册时固化武将代次，暂停保存的旧处理器快照不会因实例之后重新绑定而变成新武将触发器。
	var guarded_condition: Callable = Callable(self, "_can_receive_timing_event").bind(condition, _bound_character_generation, locked_segment, maintenance)
	# 技能回调包装器；在不改变原回调签名的前提下记录可供“额外发动”复用的同一时机入口。
	var guarded_callback: Callable = Callable(self, "_dispatch_timing_callback").bind(callback)
	# 维护项、无名称与显式静默技能不进入同优先级询问，仍参与本座的优先级比较。
	var label: String = "" if maintenance or silent or bool(_metadata.get("silent", false)) else str(_metadata.get("name", ""))
	return manager.subscribe(event_name, self, guarded_callback, priority, owner_player_id, role, first_do, last_do, guarded_condition, get_instance_key(), label, _choose_trigger_order)


## 内部计数、清理及事实记录不参与玩家排序。仍然保留角色、失效、代次和原有优先级检查。
func subscribe_silent_timing(event_name: String, callback: Callable, role: String = "player", priority: int = 0) -> int:
	return subscribe_timing(event_name, callback, role, priority, false, false, Callable(), false, false, true)


## 同座同级的选择归属整个时机，不绑定首候选的技能代次。该候选在等待期卸载时由窗口重验其余技能。
func _choose_trigger_order(options: Array[Dictionary], decision: Dictionary) -> void:
	if host == null or not host.has_method("run_rule_sequence") or not host.has_method("request_control_choice"):
		return
	# 排序步骤使用正式请求与结果槽，选择上下文不保存技能对象、回调或待办队列。
	var steps: Array[Callable] = [_request_trigger_order.bind(options), _receive_trigger_order.bind(decision)]
	host.call("run_rule_sequence", steps, {"kind":"trigger_order", "choice_chooser_id":owner_player_id})


## 统一控制项由本地、AI 或联机持有人提交。只有已经通过时机条件的离场技才会来到这里。
func _request_trigger_order(sequence: RuleStepSequence, options: Array[Dictionary]) -> void:
	# 选项身份是对局内实例键，后续严格通过当前请求白名单校验。
	var context: Dictionary = sequence.context.duplicate(true)
	context["rule_sequence_id"] = sequence.sequence_id
	context["allow_out_of_game_chooser"] = true
	context["choice_event_name"] = "chooseControl"
	host.call("request_control_choice", owner_player_id, "技能顺序", "选择下一个触发的技能", options, false, context)


## 仅向原时机返回稳定键。被取消的窗口即使收到迟到应答也不会重新读取该结果。
func _receive_trigger_order(sequence: RuleStepSequence, decision: Dictionary) -> void:
	if sequence.choice_response != null and sequence.choice_response.confirmed:
		decision["selected"] = sequence.choice_response.control_id


## 判断技能持有者失效后是否仍可接收指定时机；普通技能默认 false，明确设计为死亡后触发的技能可覆盖本接口。
func can_trigger_while_owner_inactive(_event: RuleEvent) -> bool:
	return false


## 统一校验技能时机订阅是否仍有效；死亡或离场持有者不会继续发动普通全局技能。
func _can_receive_timing_event(event: RuleEvent, custom_condition: Callable, subscribed_character_generation: int = -1, locked_segment: bool = false, maintenance: bool = false) -> bool:
	# 技能持有者权威状态；未绑定、死亡或离场时仅允许显式覆盖的特殊技能继续接收时机。
	var owner: PlayerState = host.state.get_player(owner_player_id) if host != null and host.get("state") != null else null
	if not matches_character_generation(subscribed_character_generation):
		return false
	# 时机记录的角色代次；旧伤害尾部即使在新武将入场后恢复，也不能命中新安装的同名或同类技能。
	var expected_generation: int = -1
	if event.player_id == owner_player_id and event.data.has("player_character_generation"):
		expected_generation = int(event.data.get("player_character_generation", -1))
	if event.source_id == owner_player_id and event.data.has("source_character_generation"):
		expected_generation = int(event.data.get("source_character_generation", -1))
	if event.target_id == owner_player_id and event.data.has("target_character_generation"):
		expected_generation = int(event.data.get("target_character_generation", -1))
	if expected_generation >= 0 and not matches_character_generation(expected_generation):
		return false
	if (owner == null or not owner.alive) and not can_trigger_while_owner_inactive(event):
		return false
	if owner != null and owner.out_of_game and not out_of_game_skill and not can_trigger_while_owner_inactive(event):
		return false
	# 非锁定技失效时，完整非锁定技及半锁定技前段均不接收新时机；完整锁定技与半锁定技后段继续正常结算。
	if not maintenance and not can_use_effect(locked_segment):
		return false
	# 局内获得技能的每回合或总次数限制；额度耗尽后不再接收新的触发时机。
	# 固有技能不持有获得技能额度，必须跳过本检查：控制器对死亡角色的获得技能额度一律返回0，
	# 若对所有技能统一检查，已由 can_trigger_while_owner_inactive 放行的“死亡后清理持续效果”仍会永远收不到时机。
	# 本处必须使用实例键：额度记录按实例键存放，用技能 ID 会让同一技能的第二份实例读到第一份的已用次数而永久沉默。
	var instance_key: String = get_instance_key()
	var owner_has_acquired_skill: bool = owner != null and owner.acquired_skills.has(instance_key)
	if owner == null or owner_has_acquired_skill:
		if host != null and host.has_method("can_use_acquired_skill") and not bool(host.call("can_use_acquired_skill", owner_player_id, instance_key)):
			return false
	return not custom_condition.is_valid() or bool(custom_condition.call(event))


## 安装被动或触发技能；具体技能可在此订阅 host.event_bus 或 host.trigger_manager。
func install() -> void:
	pass


## 卸载技能持有的事件订阅；需要动态失去技能时应覆盖本函数并释放自身外部注册。
func uninstall() -> void:
	if host != null and host.get("event_bus") != null:
		host.event_bus.unsubscribe_owner(self)
	if host != null and host.get("trigger_manager") != null:
		host.trigger_manager.unsubscribe_owner(self)
	if host != null and host.get("modifier_pipeline") != null:
		host.modifier_pipeline.unregister_owner(self)


## 判断主动技能当前是否可发动；context 只允许包含可序列化动作参数与只读选择结果。
func can_activate(_context: Dictionary = {}) -> bool:
	return false


## 执行主动技能；空字符串表示成功，非空字符串会作为统一动作拒绝原因返回。
func activate(_context: Dictionary = {}) -> String:
	return "该技能当前不可主动发动。"


## 额外发动最近一次已经成立的技能；触发技重放同一时机入口，主动技复用原上下文并保持既有目标字段。
## 具体技能存在分段选择或特殊费用时可覆盖本函数，成功提交效果返回true。
func repeat_activation(context: Dictionary = {}, activation_token: int = -1) -> bool:
	if activation_token >= 0 and activation_token != _last_activation_repeat_token:
		return false
	# 最近一次重放描述；空值表示技能尚未通过announce_activation留下可重放入口。
	var descriptor: Dictionary = _last_activation_repeat_descriptor.duplicate(true)
	if descriptor.is_empty():
		return false
	_repeat_activation_in_progress = true
	# 触发技能回调；克隆事件避免重复发动修改原事件的结束状态或结果。
	if str(descriptor.get("kind", "")) == "timing":
		# 原技能实际发动时所在的订阅回调；只在当前运行时实例内保存。
		var callback: Callable = descriptor.get("callback", Callable()) as Callable
		# 从序列化快照重建的独立规则事件；不复用原事件ID、结果或终止状态。
		var replay_event: RuleEvent = _create_rule_event_from_snapshot(descriptor.get("event", {}) as Dictionary)
		if callback.is_valid() and replay_event != null:
			callback.call(replay_event)
			_repeat_activation_in_progress = false
			return true
	# 主动技能回放；调用方上下文优先保留首次目标，内部标记只用于防止额外发动递归。
	var replay_context: Dictionary = (descriptor.get("context", context) as Dictionary).duplicate(true)
	replay_context["repeated_activation"] = true
	# 主动技能重放的错误文本；空字符串表示原入口已成功提交效果或后续选择。
	var activation_error: String = activate(replay_context)
	_repeat_activation_in_progress = false
	return activation_error.is_empty()


## 返回最近一次公开发动令牌；控制器只把该整数写入实际发动时机，不暴露运行时回调。
func get_last_activation_repeat_token() -> int:
	return _last_activation_repeat_token


## 恢复由本技能创建的普通选牌请求；返回 true 表示选择已识别并完成或进入下一段等待。
func continue_choice(_context: Dictionary, _selected_uids: Array[int]) -> bool:
	return false


## 恢复由本技能创建的通用选择请求；默认兼容旧 continue_choice，需同时读取目标的技能可覆盖本函数。
func continue_selection(context: Dictionary, response: ChoiceResponse) -> bool:
	if response == null:
		return false
	return continue_choice(context, response.card_ids)


## 恢复由本技能创建的响应牌请求；response_card 为 null 表示响应者明确放弃。
func continue_response(_context: Dictionary, _response_card: CardInstance) -> bool:
	return false


## 判断一张当前由持有者拥有的实体牌能否通过本技能转化为指定响应模式；默认不提供转化能力。
func can_convert_response_card(_card: CardInstance, _response_patterns: Array[String]) -> bool:
	return false


## 返回响应转化后使用的虚拟卡牌定义 ID；空字符串表示等待期间条件失效，控制器不会消耗材料牌。
func get_converted_response_definition_id(_card: CardInstance, _response_patterns: Array[String]) -> String:
	return ""


## 通知技能其转化响应已经实际消费材料并成功打出；可在此记录每回合次数，不能再次移动材料牌。
func on_converted_response_consumed(_card: CardInstance, _response_pattern: String, _virtual_definition_id: String) -> void:
	pass


## 返回无需实体材料即可提供的响应牌定义 ID；空字符串表示技能不支持无材料响应。
func get_cardless_response_definition_id(_response_patterns: Array[String]) -> String:
	return ""


## 在原选择关闭后启动可等待的无材料响应费用；null表示没有额外异步费用，不得在activate中提前产生子询问。
func begin_cardless_response_cost(_response_patterns: Array[String], _context: Dictionary) -> RefCounted:
	return null


## 费用完整结束后的成功判据；需要精确数量的技能可覆盖，不把pending当作成功。
func is_cardless_response_cost_satisfied(cost: RefCounted) -> bool:
	return cost == null or (cost.completed and cost.success)


## 通知技能无材料响应已经通过权威校验并实际打出；费用应在 activate() 中完成，本回调只记录成功事实。
## 可插入的费用使用begin_cardless_response_cost，activate仅做响应声明；此通知不重复支付费用。
func on_cardless_response_consumed(_response_pattern: String, _virtual_definition_id: String) -> void:
	pass


## 无材料响应可追加已支付费用等事实，不能在消费回调内再次登记发动。
func cardless_response_facts() -> Dictionary:
	return {}


## 恢复由控制器完整执行的额外阶段；上下文只包含稳定玩家、技能与阶段来源数据，不持有运行时对象。
func continue_extra_phase(_context: Dictionary) -> bool:
	return false


## 恢复由本技能请求、且已经完整结束的独立欢愉技演出；上下文只含稳定ID与可序列化基础值。
## 只有以「令一名角色发动其欢愉技」或「触发一次额外阿哈时刻」方式驱动演出的技能需要覆盖本函数；
## 覆盖方必须自行完成演出的后续收益，不得依赖阿哈时刻的回合开始恢复链路。
func continue_joy_performance(_context: Dictionary) -> void:
	pass


## 恢复因嵌套触发选择而暂停的技能后续结算；上下文只允许基础可序列化值，返回true表示已识别该步骤。
func continue_settlement(_context: Dictionary) -> bool:
	return false


## 恢复由本技能发起、曾被判定前选择暂停的判定结果；judgment_card 为 null 表示判定被取消或牌堆耗尽。
## 返回 true 表示本技能识别并完成该判定后续，控制器只负责继续统一结算管线。
func continue_judgment(_context: Dictionary, _judgment_card: CardInstance) -> bool:
	return false


## 将本技能的一段后续效果登记到控制器结算队列；当前嵌套选择全部结束后会回调continue_settlement。
func defer_settlement(context: Dictionary) -> bool:
	if host == null or not host.has_method("defer_skill_settlement"):
		return false
	# 代次化结算上下文；换将后即使新武将再次拥有同名技能，旧“然后”步骤也只能安全失效。
	var settlement_context: Dictionary = context.duplicate(true)
	settlement_context["skill_character_generation"] = _bound_character_generation
	return bool(host.call("defer_skill_settlement", owner_player_id, get_id(), settlement_context))


## 按当前对局流程间隔安排一次纯表现延时回调；技能只提供稳定业务键与恢复回调，不直接读取或管理流程计时器。
## 回调应只在已经完成规则结算后创建下一段交互或表现，不能把伤害、摸牌等规则数值依赖于等待是否完成。
func schedule_after_flow_interval(task_name: String, callback: Callable) -> bool:
	if host == null or not callback.is_valid():
		return false
	# 当前对局节奏器；不存在时按同步模式执行，保持无场景测试与零速度模式的规则结果一致。
	var flow_pacer: GameFlowPacer = host.get("game_flow_pacer") as GameFlowPacer
	# 当前全局流程间隔；读取控制器公开配置而不由技能写入，范围由控制器和设置层统一限制。
	var delay_seconds: float = float(host.get("game_flow_interval_seconds"))
	if flow_pacer == null or delay_seconds <= 0.0:
		callback.call()
		return true
	# 同一技能持有者和业务键共享取消域；新回调会替换旧回调，重新开局时控制器统一取消全部任务。
	var task_key: String = "%s:%d:%s" % [get_id(), owner_player_id, task_name]
	flow_pacer.schedule(task_key, delay_seconds, callback)
	return true


## 向基础 AI 的出牌阶段合法动作列表追加技能动作；动作必须使用 action_type=use_skill 并携带稳定 skill_id。
func append_play_phase_actions(_result: Array[Dictionary]) -> void:
	pass


## 计算基础 AI 对本技能主动动作的额外评分；具体技能只能读取快照、动作与评估器公开查询。
func score_ai_action(_authoritative_snapshot: Dictionary, _action: Dictionary, _evaluator: Object) -> float:
	return 0.0


## 返回主动技能实际生成的虚拟用牌动作；基础AI会把该动作送入完整卡牌与被动技能评分链，再把新增收益合并回技能动作。
## 非转化技能保持空字典；覆盖时只能返回只读、可序列化的use_card动作，不得修改对局状态或技能运行时字段。
func build_ai_virtual_card_action(_authoritative_snapshot: Dictionary, _action: Dictionary, _evaluator: Object) -> Dictionary:
	return {}


## 计算基础 AI 对本技能创建的选择动作评分；确认、费用、选牌与选目标逻辑应写在对应技能文件中。
func score_ai_choice(_authoritative_snapshot: Dictionary, _choice_request: Dictionary, _action: Dictionary, _evaluator: Object) -> float:
	return 0.0


## 修正持有者使用卡牌动作的 AI 评分；锁定技与被动联动可在自身技能文件内表达牌效增减。
func modify_ai_card_action_score(_authoritative_snapshot: Dictionary, _action: Dictionary, current_score: float, _evaluator: Object) -> float:
	return current_score


## 修正其他角色对持有者造成的牌效 AI 估值；濒死自救等改变预期结局的技能可在自身文件内覆盖，默认保持通用估值。
func modify_ai_incoming_card_effect(_authoritative_snapshot: Dictionary, _actor_id: int, _target_id: int, _definition: Dictionary, _ai_profile: Dictionary, _target_result: float, _expected_damage_amount: int, current_score: float, _evaluator: Object) -> float:
	return current_score


## 复核并改写本技能持有者击杀其他角色时的击杀奖惩类型；返回空字符串表示保留身份规则的基础奖惩。
## victim_snapshot只包含可序列化公开字段（player_id、character_id、identity、alive），技能据此不得读取隐藏信息。
## 覆写方返回任意非空类型字符串即整体覆盖基础结论，同一击杀者的多个技能按武将声明顺序依次复核。
func modify_death_reward(_victim_snapshot: Dictionary, _base_reward: String) -> String:
	return ""


## 修正本技能持有者即将击杀目标时的身份局后果评分；默认保持通用奖惩估值。
## 技能通过该钩子表达“击杀奖惩被本技能改写”造成的决策变化，只改写评分，不执行死亡、摸牌或弃牌。
func modify_ai_lethal_damage_consequence(_authoritative_snapshot: Dictionary, _actor_id: int, _target_id: int, current_score: float, _evaluator: Object) -> float:
	return current_score


## 判断持有者是否因本技能解除指定卡牌的配置化使用次数限制；默认不修改任何卡牌次数。
func ignores_play_count_limit(_card_definition: Dictionary) -> bool:
	return false


## 判断持有者使用指定卡牌后是否不计入配置化次数限制；此规则不会帮助已经达到上限的牌通过使用前校验。
func does_not_count_toward_play_limit(_card_definition: Dictionary) -> bool:
	return false


## 判断持有者的这张手牌是否不计入其手牌上限；默认全部手牌都计入。
## 只影响弃牌阶段的溢出张数计算，不改变 PlayerState.get_hand_limit() 的返回值，
## 也不移动牌、不改变牌面，因此界面与AI读到的手牌上限数值保持既有语义。
func does_not_count_toward_hand_limit(_card: CardInstance, _card_definition: Dictionary) -> bool:
	return false


## 判断本技能是否令持有者成为其自身使用指定卡牌的合法目标；默认 false 保持既有规则。
## 返回 true 时，持有者使用该牌既可以指定自己为目标，也不会因“自己到自己的距离”被距离限制拒绝。
func allows_self_as_card_target(_card_definition: Dictionary) -> bool:
	return false


## 预览持有者使用指定卡牌时最终生效的目标数组；默认原样返回，表示本技能不改写目标。
## 只做纯查询：不得移动牌、消耗次数、创建选择或写入任何上下文。
## 用法：把该牌的整牌时机改写结果提前告知只读预览，使界面显示的真实目标与规则结算一致。
func preview_card_use_targets(_card_definition: Dictionary, target_ids: Array[int]) -> Array[int]:
	return target_ids


## 返回当前技能对指定牌 play_limit 的额外次数加成；默认0，正值在配置基础上增加可使用次数，不修改历史统计。
## 例如【跋扈】对 slash 牌族返回1，使出牌阶段使用【杀】的次数上限+1。
func get_play_count_limit_bonus(_card_definition: Dictionary) -> int:
	return 0


## 判断技能是否令指定卡牌忽略距离限制；默认保持卡牌自身的攻击范围、距离1或特殊距离规则。
func ignores_card_distance_limit(_card_definition: Dictionary) -> bool:
	return false


## 判断技能是否令指定卡牌对指定目标忽略距离限制；默认保持卡牌自身的攻击范围、距离1或特殊距离规则。
## 与 ignores_card_distance_limit 的分工：本钩子额外接收目标ID，只用于“同一张牌对不同目标结论不同”的技能
## （例如【遥击】只对距离最远的角色解除【杀】的距离限制）。不需要区分目标时继续使用无目标版本。
## 两者是并列的独立通道，任一返回true都表示该目标上的距离限制被解除，互不覆盖。
func ignores_card_distance_limit_to_target(_card_definition: Dictionary, _target_id: int) -> bool:
	return false


## 修正持有者到指定目标的最终距离；默认保持坐骑与座次计算结果，返回值必须收敛为0以上整数。
func modify_distance_to_target(_target_id: int, current_distance: int) -> int:
	return current_distance


## 修正持有者的最终攻击范围；默认保持武器卡静态 attack_range（无武器时为1）。
##
## 与 modify_distance_to_target 的分工：距离是「两点之间有多远」，攻击范围是「能打到多远」，
## 二者在【杀】的目标合法性判定里被同时使用（距离 <= 攻击范围），因此必须各自独立可修正。
## 返回值由核心统一收敛为1以上整数：攻击范围为0会让持有者无法对任何其他角色使用【杀】，
## 与本钩子的用途（把范围改大或改小）无关，属于非法返回值。
## 约束：纯查询——不得移动牌、写日志、创建选择或修改任何状态；「直到回合结束」由技能自管标记，
## 在 phaseAfter 复位，核心层不引入按回合的攻击范围状态。
func modify_attack_range(current_range: int) -> int:
	return current_range


## 声明本技能是否令持有者的武将牌**始终背面向上**；默认为false，不改变任何既有翻面行为。
##
## 使用方式：原文出现「你的武将牌始终背面向上」这类锁定描述时，在技能文件内覆写本函数并返回true，
## 由核心的统一规则查询（MatchController.is_face_down_locked）汇总后执行：
## 拒绝一切把该角色翻至**正面**的写入（含回合开始窗口的自动翻回、换将与复活时的状态复位），
## 而正面→背面的翻面方向不受影响。
##
## 约束：纯查询——不得移动牌、写日志、创建选择或修改任何状态；
## 该声明属于锁定技片段，因此核心不按「非锁定技失效」过滤它（与被失效压制的【巡礼】三阶段部分相互独立）。
func locks_face_down() -> bool:
	return false


## 判断其他角色能否弃置持有者的指定牌；默认允许，保护技能只拒绝规则明确覆盖的区域与牌型。
func can_other_player_discard_card(_source_player_id: int, _card: CardInstance, _zone: String, _slot: String) -> bool:
	return true


## 校验持有者使用牌时的技能附加目标限制；空字符串表示合法，非空文本会作为统一拒绝原因。
func validate_card_target_selection(_card_definition: Dictionary, _target_id: int, _all_target_ids: Array[int]) -> String:
	return ""


## 校验其他角色的牌能否指定本技能持有者；用于免疫类技能，必须保持纯查询且不得创建发动日志。
func validate_incoming_card_target_selection(_actor_id: int, _card_definition: Dictionary, _card_color: String) -> String:
	return ""


## 校验技能持有者当前能否**使用或打出**一张实体牌；空字符串表示允许，非空文本会作为统一拒绝原因。
##
## 与 `validate_card_target_selection()` 的分工：本入口回答「这张牌本身能不能用」，因此对整张牌生效、与目标无关；
## 后者回答「这张牌能不能打给某个目标」，只在目标筛选阶段生效。被本入口否决的牌不会进入任何目标枚举、
## 界面候选、AI 合法动作或响应窗口。
##
## 参数：`card` 为待判定的实体牌（已保证位于持有者手牌或木牛流马牌源）；`card_definition` 为其静态定义；
## `card_action` 取核心层稳定动作名 `CARD_ACTION_USE`（使用）或 `CARD_ACTION_PLAY`（打出）。
## 约束：纯查询——不得消费次数、移动牌、创建选择、写日志或修改任何状态；不得在此读取或写入运行时成员变量。
## 缺省不限制任何牌，因此既有技能与卡牌行为完全不变。
func validate_card_action_permission(_card: CardInstance, _card_definition: Dictionary, _card_action: String) -> String:
	return ""


## 返回主动技能的只读交互预览；不得在本函数中消耗资源、创建选择或修改对局状态。
func get_activation_preview(_context: Dictionary = {}) -> Dictionary:
	return {}


## 为技能持有者创建统一选牌请求；候选必须是可序列化牌面快照，恢复上下文会自动绑定技能 ID 与持有者。
func request_card_selection(title: String, prompt: String, candidates: Array[Dictionary], min_select: int, max_select: int, allow_cancel: bool, context: Dictionary = {}) -> Array[int]:
	return request_card_selection_for_player(owner_player_id, title, prompt, candidates, min_select, max_select, allow_cancel, context)


## 为指定角色创建统一选牌请求；适用于技能持有者令事件来源角色弃牌、重铸或支付其自身手牌费用。
func request_card_selection_for_player(chooser_id: int, title: String, prompt: String, candidates: Array[Dictionary], min_select: int, max_select: int, allow_cancel: bool, context: Dictionary = {}) -> Array[int]:
	if host == null or not host.has_method("request_card_choice"):
		return []
	# 技能恢复上下文；稳定技能 ID 与持有者 ID 由基类统一写入，具体技能只保存自身步骤参数。
	var skill_context: Dictionary = _build_selection_context(context)
	# 上一段文字选择会在运行时上下文中写入 control 的协议字段；后续实体选牌必须清除这些字段，避免继承为同一文字询问。
	skill_context.erase("choice_type_override")
	skill_context.erase("control_options")
	skill_context.erase("min_card_select")
	skill_context.erase("max_card_select")
	skill_context.erase("min_target_select")
	skill_context.erase("max_target_select")
	skill_context["choice_chooser_id"] = chooser_id
	return host.call("request_card_choice", chooser_id, title, prompt, candidates, min_select, max_select, allow_cancel, skill_context) as Array[int]


## 为技能持有者创建单项文字选项请求；每个选项使用稳定 id 与玩家可见 label，取消表示不发动本次可选效果。
func request_control_selection(title: String, prompt: String, options: Array[Dictionary], allow_cancel: bool, context: Dictionary = {}) -> String:
	return request_control_selection_for_player(owner_player_id, title, prompt, options, allow_cancel, context)


## 为指定角色创建单项文字选项请求；响应通过 ChoiceResponse.control_id 恢复，不借用取消或空选牌表达第二选项。
## card_name_view 为真时，这些选项在界面上以隐藏花色点数的牌面呈现，由玩家点击牌面后确认提交；
## 规则层收到的仍是一个普通的 control_id，因此 AI 选择、权威校验与网络提交全部沿用既有通道。
func request_control_selection_for_player(chooser_id: int, title: String, prompt: String, options: Array[Dictionary], allow_cancel: bool, context: Dictionary = {}, card_name_view: bool = false) -> String:
	if host == null or not host.has_method("request_control_choice"):
		return ""
	# 技能恢复上下文；跨角色选择仍绑定真实技能持有者，防止响应被选择者的同名技能实例误消费。
	var skill_context: Dictionary = _build_selection_context(context)
	# 牌面式呈现标记；只补充“以牌面显示哪些定义”，不改变选项 ID 集合本身，
	# 因此界面与 AI 对同一批选项的理解不会出现第二份来源，牌面渲染失败时文字选项仍然可用。
	if card_name_view:
		var card_name_candidates: Array[String] = []
		for option: Dictionary in options:
			card_name_candidates.append(str(option.get("id", "")))
		skill_context["card_name_candidates"] = card_name_candidates
	skill_context["choice_chooser_id"] = chooser_id
	return str(host.call("request_control_choice", chooser_id, title, prompt, options, allow_cancel, skill_context))


## 为技能持有者创建「自由控制项」请求；用于合法答案无法预先枚举的窗口（组合枚举、自由文本牌名）。
## options 只用于界面呈现提示，不参与权威校验；选择类型由 choice_type 显式声明，权威侧按该类型的结构规则复核。
func request_free_control_selection(title: String, prompt: String, choice_type: String, allow_cancel: bool, context: Dictionary = {}) -> String:
	if host == null or not host.has_method("request_free_control_choice"):
		return ""
	# 技能恢复上下文；跨角色选择仍绑定真实技能持有者，防止响应被选择者的同名技能实例误消费。
	var skill_context: Dictionary = _build_selection_context(context)
	skill_context["choice_chooser_id"] = owner_player_id
	return str(host.call("request_free_control_choice", owner_player_id, title, prompt, choice_type, allow_cancel, skill_context))


## 为技能持有者创建“目标与文字选项同时确认”的复合请求；适合先点选角色再按效果按钮的一步式交互。
func request_target_control_selection(title: String, prompt: String, target_ids: Array[int], options: Array[Dictionary], allow_cancel: bool, context: Dictionary = {}) -> Dictionary:
	if host == null or not host.has_method("request_target_control_choice"):
		return {}
	# 技能恢复上下文；目标和控制项均由同一ChoiceResponse提交，避免两个窗口之间出现状态变化歧义。
	var skill_context: Dictionary = _build_selection_context(context)
	return host.call("request_target_control_choice", owner_player_id, title, prompt, target_ids, options, allow_cancel, skill_context) as Dictionary


## 为技能持有者创建统一选目标请求；目标 ID 只来自权威规则查询，UI、AI 与网络提交同一种 ChoiceResponse。
func request_target_selection(prompt: String, target_ids: Array[int], min_select: int = 1, max_select: int = 1, allow_cancel: bool = true, context: Dictionary = {}) -> Array[int]:
	if host == null or not host.has_method("request_target_choice"):
		return []
	# 技能恢复上下文；选择种类仍由控制器写入请求，不要求技能脚本直接构造运行时对象。
	var skill_context: Dictionary = _build_selection_context(context)
	return host.call("request_target_choice", owner_player_id, prompt, target_ids, min_select, max_select, allow_cancel, skill_context) as Array[int]


## 为技能持有者创建同时选牌和选目标的请求；牌与目标数量分别配置，适合“弃一张牌并选择一名角色”等技能。
func request_card_target_selection(title: String, prompt: String, candidates: Array[Dictionary], target_ids: Array[int], min_cards: int, max_cards: int, min_targets: int, max_targets: int, allow_cancel: bool, context: Dictionary = {}) -> Dictionary:
	if host == null or not host.has_method("request_card_target_choice"):
		return {}
	# 技能恢复上下文；可在 context.target_ids_by_card_id 中提供实体牌到合法目标的组合映射。
	var skill_context: Dictionary = _build_selection_context(context)
	return host.call("request_card_target_choice", owner_player_id, title, prompt, candidates, target_ids, min_cards, max_cards, min_targets, max_targets, allow_cancel, skill_context) as Dictionary


## 虚拟手牌请求的候选占位 UID 基址；取值远高于任何实体牌 UID 增长空间。
##
## 占位 UID 必须满足两条约束：一是出现在本次请求的候选数组中，才能通过“选择结果必须属于本次候选”
## 的权威校验；二是永远不与真实实体牌 UID 重合，否则界面可能把虚拟牌当成真实牌处理。
## 技能按条目序号累加本基址即可得到稳定占位 UID，本地、AI 与网络三端构造结果完全一致。
const VIRTUAL_HAND_CANDIDATE_UID_BASE: int = 1000000000


## 为技能持有者创建“临时把手牌区换成可选虚拟牌”的选牌并选目标请求。
##
## 与 request_card_target_selection 的区别：候选不是本人真实拥有的牌，而是本方法按 `entries` 生成的
## **可视化**可选牌。界面收到本请求后会把真实手牌向左移出手牌区，再让这些可选牌以摸牌动画进入手牌区；
## 玩家可以像使用真实手牌一样选中其中一张并点击目标，最后按确定提交。请求结束后可选牌向右离场，
## 真实手牌以摸牌动画回归。这些牌只是选择介质，技能不会因此真正获得牌，规则效果仍由技能自行结算。
##
## 虚拟牌没有花色与点数（视为使用的牌本身也不带花色点数），因此界面固定不显示这两项。
##
## 参数：`entries` 每项为
## `{"definition_id": 稳定牌名ID, "label": 可选展示名, "target_combinations": 完整目标组合数组, "auto_target_ids": 规则自动目标}`，
## 数组顺序即手牌区显示顺序；`min_targets`/`max_targets` 为目标数量范围；`allow_cancel` 决定能否取消。
## 目标相关字段由本方法统一翻译成占位 UID 键：调用方不需要、也不应该自行推算占位 UID，
## 因此“技能侧候选顺序”与“界面显示顺序”永远一致。
## 恢复时用 `response.card_ids[0]` 作为占位 UID，从 `context.virtual_hand_definition_ids_by_uid` 反查牌名。
## 返回同步测试结果字典；正式对局中结果通过 `continue_selection(context, response)` 异步返回。
func request_virtual_hand_card_target_selection(title: String, prompt: String, entries: Array[Dictionary], min_targets: int, max_targets: int, allow_cancel: bool, context: Dictionary = {}) -> Dictionary:
	# 虚拟候选、占位UID到牌名映射与每张虚拟牌的目标规则；全部在本次调用内一次生成，避免调用方重复计算。
	var candidates: Array[Dictionary] = []
	var definition_ids_by_uid: Dictionary = {}
	var target_combinations_by_card_id: Dictionary = {}
	var auto_target_ids_by_card_id: Dictionary = {}
	# 请求级目标并集；材料尚未选中时供界面预览高亮，选中某张牌后由组合映射收紧。
	var target_ids: Array[int] = []
	for entry_index: int in range(entries.size()):
		# 当前虚拟牌条目；缺少稳定牌名ID的条目既无法渲染也无法使用，直接跳过而不是生成空牌面。
		var entry: Dictionary = entries[entry_index]
		var definition_id: String = str(entry.get("definition_id", ""))
		if definition_id.is_empty():
			continue
		# 当前占位UID；同一请求内唯一，且不与任何真实实体牌冲突。
		var candidate_uid: int = VIRTUAL_HAND_CANDIDATE_UID_BASE + entry_index
		# 当前牌面定义；取不到定义时仍保留条目，界面会退化为只显示占位文本而不是报错。
		var definition: Dictionary = GameDatabase.get_card(definition_id)
		candidates.append({
			"uid":candidate_uid,
			"owner_id":owner_player_id,
			"zone":"virtual_hand",
			"slot":"",
			"visible":true,
			"virtual_hand":true,
			"label":str(entry.get("label", GameSettings.resolve_card_name(definition))),
			# 虚拟牌面快照；花色固定 none、点数固定0，界面因此天然无法显示错误的实体牌信息。
			"card_data":{
				"uid":candidate_uid,
				"definition_id":definition_id,
				"suit":"none",
				"rank":0,
				"zone":"virtual_hand",
				"owner_id":owner_player_id,
			},
		})
		definition_ids_by_uid[str(candidate_uid)] = definition_id
		# 当前虚拟牌的完整目标组合；键为占位UID字符串，与真实选牌请求的组合映射语义完全一致。
		var target_combinations: Array = entry.get("target_combinations", []) as Array
		if not target_combinations.is_empty():
			target_combinations_by_card_id[str(candidate_uid)] = target_combinations.duplicate(true)
		# 当前虚拟牌的规则自动目标；例如【无中生有】预填使用者本人，玩家不必再点一次自己。
		var auto_target_ids: Array = entry.get("auto_target_ids", []) as Array
		if not auto_target_ids.is_empty():
			auto_target_ids_by_card_id[str(candidate_uid)] = auto_target_ids.duplicate()
		# 请求级目标并集；去重后保持首次出现顺序，选中某张牌后仍由各自的组合映射收紧。
		for combination_variant: Variant in target_combinations:
			for target_variant: Variant in combination_variant as Array:
				var combination_target_id: int = int(target_variant)
				if not target_ids.has(combination_target_id):
					target_ids.append(combination_target_id)
		for target_variant: Variant in auto_target_ids:
			var auto_target_id: int = int(target_variant)
			if not target_ids.has(auto_target_id):
				target_ids.append(auto_target_id)
	# 没有任何可点选目标时不建立请求：目标数下限无法被满足，UI只会显示一个无法确认的空界面。
	if candidates.is_empty() or target_ids.is_empty():
		return {}
	# 请求上下文；虚拟手牌标记供界面识别并接管手牌区，映射供技能恢复所选牌名而不依赖任何运行时成员。
	var request_context: Dictionary = context.duplicate(true)
	request_context["virtual_hand"] = true
	request_context["virtual_hand_definition_ids_by_uid"] = definition_ids_by_uid
	request_context["target_combinations_by_card_id"] = target_combinations_by_card_id
	request_context["auto_target_ids_by_card_id"] = auto_target_ids_by_card_id
	# 牌数固定为“恰好一张”：一张虚拟牌代表一次视为使用，选择多张没有规则含义。
	return request_card_target_selection(title, prompt, candidates, target_ids, 1, 1, min_targets, max_targets, allow_cancel, request_context)


## 为技能持有者创建牌堆顶/底双行排序请求；响应 card_ids 保存从左到右顺序，control_id 保存牌堆顶行数量。
func request_pile_arrangement(title: String, prompt: String, candidates: Array[Dictionary], context: Dictionary = {}) -> Array[int]:
	if host == null or not host.has_method("request_card_choice") or candidates.is_empty():
		return []
	# 排序上下文；全部候选必须恰好出现一次，界面可在两行之间拖动并保持每行从左到右的顺序语义。
	var skill_context: Dictionary = _build_selection_context(context)
	skill_context["choice_type_override"] = "arrange"
	# 顶行数量选项；稳定ID随候选总数生成，权威提交据此分割顶行和底行。
	var top_count_options: Array[Dictionary] = []
	for top_count: int in range(candidates.size() + 1):
		top_count_options.append({"id":"top_count_%d" % top_count, "label":str(top_count)})
	skill_context["control_options"] = top_count_options
	return host.call("request_card_choice", owner_player_id, title, prompt, candidates, candidates.size(), candidates.size(), false, skill_context) as Array[int]


## 为技能持有者创建「先选一张手牌、再选牌堆顶第一张或第二张」的组合请求；返回本轮的同步结果（延迟路径为空数组）。
## 选择类型为 "card_position"，界面因此按【咬它】那类组合询问的内联形态渲染：手牌候选在手牌区点亮，
## 「牌堆顶第一张 / 牌堆顶第二张 / 取消」三个选项渲染为操作行按钮，且未恰好选中一张手牌时前两项不可用。
## 响应通过 continue_selection() 恢复：response.card_ids 恰有一张手牌，response.control_id 为位次选项或取消。
## 与控制器自用端口 MatchController.request_hand_card_pile_position() 的分工：
## 该端口返回结算后的字典，只在"当次调用内就能拿到结果"的同步场景可用；
## 技能需要的是延迟恢复（界面或 AI 在后续帧提交），因此必须走 request_card_choice 并要求上下文携带技能归属，
## 而两条路径的协议字段（选择类型、三个选项、取消声明、数量范围）统一由 build_card_position_context() 提供，不存在第二份。
func request_hand_card_pile_position(title: String, prompt: String, allow_cancel: bool, context: Dictionary = {}) -> Array[int]:
	if host == null or not host.has_method("request_card_choice") or not host.has_method("build_card_position_context"):
		return []
	# 技能恢复上下文；稳定技能 ID 与持有者 ID 由基类统一写入，具体技能只保存自身步骤参数。
	var skill_context: Dictionary = _build_selection_context(context)
	# 协议字段；由控制器的唯一来源补齐，技能侧不得自行拼装选项 ID 或数量范围。
	skill_context = host.call("build_card_position_context", skill_context) as Dictionary
	skill_context["choice_chooser_id"] = owner_player_id
	# 候选；放置的是持有者**自己的手牌**，因此观看者与目标都是持有者本人。
	var candidates: Array[Dictionary] = host.call("get_hand_candidates", owner_player_id, owner_player_id) as Array[Dictionary]
	return host.call("request_card_choice", owner_player_id, title, prompt, candidates, 1, 1, allow_cancel, skill_context) as Array[int]



## 按稳定UID查找技能持有者当前拥有的转化材料；支持手牌、木牛“粮”与装备区，不移动实体牌。
func get_owned_conversion_material_card(card_uid: int) -> CardInstance:
	# 技能持有者权威状态；未绑定或角色无效时没有任何可用材料。
	var owner: PlayerState = get_owner_skill_player().get_state()
	if owner == null:
		return null
	# 手牌或木牛“粮”实体；PlayerState统一可使用牌源保证临时视为牌也能保留原实体颜色。
	var playable_card: CardInstance = owner.find_playable_card(card_uid)
	if playable_card != null:
		return playable_card
	for equipment_variant: Variant in owner.equipment.values():
		# 当前装备实体；稳定UID匹配时允许满足“一张牌”类转化材料描述。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		if equipment_card != null and equipment_card.uid == card_uid:
			return equipment_card
	return null


## 构建单材料虚拟牌的规则覆写；材料真实颜色会覆盖调用方同名字段，防止预览或动作伪造颜色。
func build_virtual_rule_overrides(material_card: CardInstance, base_overrides: Dictionary = {}) -> Dictionary:
	# 本次独立规则覆写；深复制避免向技能常量或后续候选查询写入材料状态。
	var rule_overrides: Dictionary = base_overrides.duplicate(true)
	# 单材料真实颜色；无材料时使用none，让多材料或无色虚拟牌继续接受最终事件复核。
	rule_overrides["card_color"] = material_card.get_color() if material_card != null else "none"
	return rule_overrides


## 使用材料真实颜色校验虚拟牌的完整目标组合；次数、距离、技能免疫和目标数量均走统一规则服务。
func validate_virtual_use_for_material(virtual_definition_id: String, material_card: CardInstance, target_ids: Array[int], base_overrides: Dictionary = {}) -> String:
	if host == null or host.get("card_rules") == null or material_card == null:
		return "转化材料或规则服务不存在。"
	return str(host.card_rules.validate_virtual_use(owner_player_id, virtual_definition_id, target_ids, build_virtual_rule_overrides(material_card, base_overrides)))


## 为每张候选材料计算其转化牌合法目标，并同时返回全部目标并集；UI与AI据此避免先选到材料不兼容的目标。
func build_virtual_target_selection_data(virtual_definition_id: String, candidates: Array[Dictionary], base_overrides: Dictionary = {}) -> Dictionary:
	# 实体UID到合法目标数组的映射；键使用字符串保证网络序列化后仍可稳定查询。
	var target_ids_by_card_id: Dictionary = {}
	# 全部材料合法目标的并集；用于材料尚未选中时展示至少存在一种材料可以命中的角色。
	var all_target_ids: Array[int] = []
	if host == null or host.get("card_rules") == null:
		return {"target_ids":all_target_ids, "target_ids_by_card_id":target_ids_by_card_id}
	for candidate: Dictionary in candidates:
		# 当前候选材料UID；无效候选仍写入空映射，禁止界面回退到全部目标。
		var material_card_uid: int = int(candidate.get("uid", -1))
		# 当前权威材料实体；等待期间已离区的候选自然得到空目标集合。
		var material_card: CardInstance = get_owned_conversion_material_card(material_card_uid)
		# 当前材料对应的合法目标；传入真实颜色后，【琥珀】等来牌限制会在预览与AI枚举阶段生效。
		var material_target_ids: Array[int] = []
		if material_card != null:
			material_target_ids.assign(host.card_rules.list_legal_virtual_targets(owner_player_id, virtual_definition_id, build_virtual_rule_overrides(material_card, base_overrides)))
		target_ids_by_card_id[str(material_card_uid)] = material_target_ids.duplicate()
		for target_id: int in material_target_ids:
			if not all_target_ids.has(target_id):
				all_target_ids.append(target_id)
	return {"target_ids":all_target_ids, "target_ids_by_card_id":target_ids_by_card_id}


## 构建技能选择恢复上下文；调用方同名字段不能覆盖稳定技能归属，避免响应被错误技能消费。
func _build_selection_context(context: Dictionary) -> Dictionary:
	# 可写上下文副本；仅保存可序列化值，不传递技能对象或 Callable。
	var result: Dictionary = context.duplicate(true)
	result["skill_id"] = get_id()
	# 实例键；同名技能的多份实例各自拥有不同的请求归属。
	# 与 skill_id 并存而不是替换：skill_id 是规则层与AI沿用至今的技能身份（查库、日志、评分都按它求值），
	# instance_key 只供界面把「正在发动的是哪一份实例」精确对应到对应的技能按钮，缺失时读取方自动回落到 skill_id。
	result["instance_key"] = get_instance_key()
	result["skill_owner_id"] = owner_player_id
	result["skill_character_generation"] = _bound_character_generation
	# 离场技选择许可；控制器只在请求归属技能明确声明离场技时允许存活离场持有者继续完成目标或选牌。
	if out_of_game_skill:
		result["allow_out_of_game_chooser"] = true
	return result


## 执行可暂停的顺序技能；每步接收RuleStepSequence，费用、子结算与后续只执行一次。
func run_steps(steps: Array[Callable], context: Dictionary = {}) -> int:
	if host == null or not can_use_effect(bool(context.get("locked_skill_segment", false))):
		return -1
	return int(host.call("run_rule_sequence", steps, _build_selection_context(context)))


## 在步骤中选择目标；结果写入sequence.choice_response，下一步读取，无需重写continue_selection。
func request_step_targets(sequence: RuleStepSequence, prompt: String, target_ids: Array[int], min_select: int = 1, max_select: int = 1, allow_cancel: bool = true, context: Dictionary = {}) -> void:
	# 当前请求语义；kind仍保留给技能AI评分，额外身份只负责把结果路由回原序列。
	var selection_context: Dictionary = context.duplicate(true)
	selection_context["rule_sequence_id"] = sequence.sequence_id
	sequence.choice_response = null
	request_target_selection(prompt, target_ids, min_select, max_select, allow_cancel, selection_context)


## 在步骤中选择牌；仍复用统一候选/数量/网络校验，取消结果由后续步骤自行决定是否finish。
func request_step_cards(sequence: RuleStepSequence, title: String, prompt: String, candidates: Array[Dictionary], min_select: int, max_select: int, allow_cancel: bool, context: Dictionary = {}) -> void:
	# 原技能AI上下文；保留kind及扩展字段，只追加结果归属。
	var selection_context: Dictionary = context.duplicate(true)
	selection_context["rule_sequence_id"] = sequence.sequence_id
	sequence.choice_response = null
	request_card_selection(title, prompt, candidates, min_select, max_select, allow_cancel, selection_context)


## 通过统一包装器执行技能时机回调，并在调用期间保存可序列化事件快照供announce_activation登记重放入口。
## 在内容步骤中询问响应并等待全部消费窗口；下一步直接读取sequence.response_card，无需continue_response分支。
func request_step_response(sequence: RuleStepSequence, player_id: int, response_patterns: Array[String], prompt: String, context: Dictionary = {}) -> void:
	# 保留技能归属与AI语义；响应使用单独结果身份，避免误走普通牌选择结果槽。
	var response_context: Dictionary = _build_selection_context(context)
	response_context["rule_response_sequence_id"] = sequence.sequence_id
	sequence.response_card = null
	sequence.response_card = host.call("request_response_card_patterns", player_id, response_patterns, prompt, response_context) as CardInstance


## 通过统一包装器执行技能时机回调，并在调用期间保存可序列化事件快照供announce_activation登记重放入口。
func _dispatch_timing_callback(event: RuleEvent, callback: Callable) -> void:
	if event == null or not callback.is_valid():
		return
	# 外层嵌套时机的回调；内层时机结束后恢复，避免丢失外层技能重放入口。
	var previous_timing_callback: Callable = _current_timing_callback
	# 外层嵌套时机的可序列化快照；深拷贝保证内层修改不影响恢复值。
	var previous_timing_event_snapshot: Dictionary = _current_timing_event_snapshot.duplicate(true)
	_current_timing_callback = callback
	_current_timing_event_snapshot = event.to_dict()
	callback.call(event)
	_current_timing_callback = previous_timing_callback
	_current_timing_event_snapshot = previous_timing_event_snapshot


## 为一次实际发动建立稳定重放描述；每次发动递增令牌，较早的延迟请求因此不会误重放后续发动。
func _prepare_repeat_descriptor(activation_context: Dictionary) -> void:
	_last_activation_repeat_token += 1
	if _current_timing_callback.is_valid() and not _current_timing_event_snapshot.is_empty():
		_last_activation_repeat_descriptor = {"kind":"timing", "callback":_current_timing_callback, "event":_current_timing_event_snapshot.duplicate(true)}
	else:
		_last_activation_repeat_descriptor = {"kind":"active", "context":activation_context.duplicate(true)}


## 从序列化快照创建独立RuleEvent；额外发动只复用原时机业务字段，不复用终态、结果或事件ID。
func _create_rule_event_from_snapshot(snapshot: Dictionary) -> RuleEvent:
	if snapshot.is_empty():
		return null
	# 重放规则事件；player参数显式恢复，避免构造器默认把source当作主要角色。
	var replay_event: RuleEvent = RuleEvent.new(str(snapshot.get("name", "")), int(snapshot.get("source_id", -1)), int(snapshot.get("target_id", -1)), snapshot.get("data", {}) as Dictionary, int(snapshot.get("player_id", -1)))
	replay_event.data["repeated_activation"] = true
	return replay_event


## 从技能正文中推导轮回节数量；支持①至⑩，未出现序号时按单轮回节处理。
func _infer_reincarnation_section_count(description: String) -> int:
	# 可识别的带圈序号；数组位置+1即对应轮回节数量。
	var section_symbols: Array[String] = ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩"]
	# 当前正文中出现的最大轮回节序号；默认1实现无显式序号的单轮回节语义。
	var inferred_count: int = 1
	for symbol_index: int in range(section_symbols.size()):
		if description.contains(section_symbols[symbol_index]):
			inferred_count = symbol_index + 1
	return inferred_count


## 判断技能正文是否显式包含至少一个带圈轮回节序号；无序号轮回技仍保留单节进度但界面不拆段。
func _description_has_reincarnation_sections(description: String) -> bool:
	return description.contains("①")
