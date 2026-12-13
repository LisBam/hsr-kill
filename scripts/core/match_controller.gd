class_name MatchController
extends Node

## 枚举器只接收请求、预算与无材料技能查询，无权修改当前对局。
const CHOICE_ACTION_BUILDER = preload("res://scripts/core/choice_action_builder.gd")

## 统一材料键与有序目标协议；只传递数据，不依赖当前对局、场景或角色。
const CHOICE_COMBINATIONS = preload("res://scripts/data/choice_combinations.gd")

## 队列组件只决定额外回合插入与返回座位，不驱动表现层或推进时机。
const TURN_ORDER = preload("res://scripts/core/turn_order.gd")

## 步骤运行时复用控制器的唯一规则续接栈，负责直接子内容和等待条件。
const SEQUENCE_RUNTIME = preload("res://scripts/core/rule_sequence_runtime.gd")

## 濒死开始与获救收尾组件；共用规则步骤调度，不单独维护恢复栈。
const DYING_RESOLUTION_SERVICE_SCRIPT = preload("res://scripts/core/dying_resolution_service.gd")

## 标准身份局权威控制器。它编排阶段与动作，并把具体合法性、卡牌效果、AI 和网络交给独立组件。

signal state_changed(snapshot: Dictionary)
signal log_added(message: String)
signal action_rejected(message: String)
signal match_finished(winner: String)

## 统一结算局部故障信号；异常技能续列或时机递归只终止当前链路，详情供日志、测试与停滞诊断读取。
signal settlement_faulted(fault_data: Dictionary)

## 统一牌面表现信号；使用牌、展示牌和判定牌都发送可序列化 CardPresentationEvent 快照。
signal card_presentation_requested(presentation_data: Dictionary)

## 区域移动表现信号；所有摸牌、获得、响应和弃牌都使用同一实体牌动画入口。
signal card_transfer_requested(card_data: Dictionary, source_player_id: int, source_zone: String, target_player_id: int, target_zone: String)

## 摸牌表现批次开始信号；同一次 draw() 的实体移动归入一个批次，界面据此把多张牌整体居中并同时起飞。
signal draw_presentation_batch_started(batch_id: int, player_id: int)

## 摸牌表现批次完成信号；界面收到后将本批全部已移动实体交给动画队列，下一次 draw() 的批次必须等待本批动画收尾。
signal draw_presentation_batch_finished(batch_id: int, player_id: int)

## 牌面弃牌幂等状态释放信号；实体进入任意非弃牌区域时发送，不代表需要播放一条可见转移动画。
signal card_animation_ownership_reset_requested(card_uid: int)

## 技能实际发动表现信号；桌面根据玩家、技能名和已确认的可序列化上下文显示提示与目标线，不读取或修改技能运行时。
signal skill_activated(player_id: int, skill_name: String, context: Dictionary)

## 技能目标指示器表现信号；技能在任意时机声明“本次效果指向这些角色”时发送。
## 桌面据此从来源角色位置向每名目标绘制一次性指示线，不读取或修改任何规则状态，也不要求技能曾经发动过。
signal skill_target_indicated(source_player_id: int, target_player_ids: Array[int])

## 防具实际生效表现信号；桌面复用武将牌中央提示显示防具名，不读取或修改装备实体与规则状态。
signal equipment_activated(player_id: int, equipment_name: String, context: Dictionary)

## 技能发动与卡牌使用、打出的统一音频表现信号；负载只含已公开数据（发动者、技能或牌定义、武将ID、两套牌名、动作模式）。
## 音频表现层据此选择并播放语音；该负载可序列化并随联机表现事件广播，表现层不需要回读任何控制器状态。
signal voice_presentation_requested(presentation_data: Dictionary)

## 阿哈时刻开始演出信号；表现层据此播放过场动画等本地演出。
## 与其它表现信号同为纯通知：控制器不等待订阅者，也不把任何表现结果写回规则流程。
signal ahha_moment_started(performance_count: int, source: String)

## 开发者效果执行结果信号；离线调试表面专用，负载只含效果键、目标座次与可读结果文本。
## 它让界面无需轮询或回读规则状态即可显示「已生效 / 未生效 / 已作废」，且不参与任何规则流程。
signal developer_effect_resolved(result_data: Dictionary)

## 表现事件名：阿哈时刻演出开始。它是线上事件名字符串，同时是客户端表现事件白名单的匹配键。
## 契约：负载只含已公开的参演数量与来源常量，不含任何隐藏知识；一旦发布即属协议，
## 改名必须同步客户端白名单并走 PROTOCOL_VERSION 变更，不得只改一侧。
const PRESENTATION_EVENT_AHHA_MOMENT_STARTED: String = "ahha_moment_started"

## 音频请求类别：技能发动语音；音频服务据此按“角色专属 → 通用”顺序解析候选文件。
const VOICE_KIND_SKILL: String = "skill"

## 音频请求类别：卡牌使用或打出语音；音频服务据此按“当前名称体系 → 另一名称体系”解析候选文件。
const VOICE_KIND_CARD: String = "card"

## 音频请求类别：全局效果音；音频服务据此按固定效果标识解析通用素材。
## 效果音覆盖体力增减、属性伤害、护甲承伤、连环与装备等与具体技能无关的规则事件。
## 负载与技能、卡牌语音共用同一信号，因此表现层与联机广播链路不需要为效果音增加任何分支。
const VOICE_KIND_EFFECT: String = "effect"

## 音频请求类别：武将阵亡语音；音频服务据此按阵亡武将ID解析角色专属素材。
## 阵亡是武将级事件而不是技能级事件，因此单独成类；负载与技能、卡牌、效果音共用同一信号，
## 表现层与联机广播链路不需要为它增加任何分支。
const VOICE_KIND_DIE: String = "die"

## 效果音标识：回复体力；实际回复量大于0时发声。
const EFFECT_RECOVER: String = "recover"

## 效果音标识：失去体力；绕过护盾直接扣减体力时发声。
const EFFECT_LOSE_HP: String = "loseHp"

## 效果音标识：被横置（连环）；角色由未横置变为横置时发声。
const EFFECT_LINK: String = "link"

## 效果音标识：解除连环；角色由横置变为未横置时发声。
const EFFECT_LINK_CLEAR: String = "link_clear"

## 伤害效果音基础标识；未发生护甲承伤时使用，2点及以上伤害追加后缀2。
const EFFECT_DAMAGE_BASE: String = "damage"

## 伤害效果音基础标识（护甲承伤）；护盾实际吸收伤害时使用，与普通伤害音效区分。
const EFFECT_HUJIA_DAMAGE_BASE: String = "hujia_damage"

## 装备效果音标识表；键为本项目稳定的装备槽位ID，值为无名杀装备音效标识。
## 武器、防具、进攻马、防御马与宝物各自使用独立音色，未登记槽位不发声。
const EQUIPMENT_EFFECT_IDS: Dictionary = {
	"weapon":"equip1",
	"armor":"equip2",
	"offensive_mount":"equip3",
	"defensive_mount":"equip4",
	"treasure":"equip5",
}

## 防具类装备的稳定槽位ID列表；武器声明“无视防具”时，这些槽位提供的响应入口必须在同一次结算中整体停用。
## 列表集中声明槽位名而不是具体防具ID，新增防具（八卦阵等提供响应的防具）无需修改响应候选逻辑。
const ARMOR_EQUIPMENT_SLOTS: Array[String] = ["armor"]

## 卡牌音频动作模式：使用；与打出共用同一份音效，该字段仅用于诊断与日志。
const VOICE_PLAY_MODE_USE: String = "use"

## 卡牌音频动作模式：打出（响应消耗）；牌源文件不会在打出流程中被回调，因此必须由核心统一出口触发。
const VOICE_PLAY_MODE_RESPOND: String = "respond"

## 卡牌动作类别：使用。牌进入处理区并产生牌面效果，例如成为【杀】的目标时使用【闪】抵消该【杀】、濒死时使用【桃】救援、使用【无懈可击】抵消锦囊。
## “使用”既不是“打出”也不是“弃置”：牌离开手牌区时先进入处理区再进入弃牌堆，不构成一次“弃置牌”动作，因此不派发 cardsDiscardedBatchAfter。
const CARD_ACTION_USE: String = "use"

## 卡牌动作类别：打出。牌进入处理区但不产生牌面效果，例如响应【决斗】【南蛮入侵】打出的【杀】、响应【万箭齐发】打出的【闪】。
## “打出”同样不是“弃置”：牌经过处理区进入弃牌堆，不构成一次“弃置牌”动作，不派发 cardsDiscardedBatchAfter。
const CARD_ACTION_PLAY: String = "play"

## 全部合法卡牌动作类别；内容层声明 response_action 时只允许使用这两个稳定取值。
const CARD_ACTIONS: Array[String] = [CARD_ACTION_USE, CARD_ACTION_PLAY]

## 响应请求缺省动作类别；调用方未在响应上下文中声明 response_action 时按“打出”处理，保持未迁移内容的既有语义。
const DEFAULT_RESPONSE_ACTION: String = CARD_ACTION_PLAY

## 响应模式唯一确定的动作类别；【无懈可击】【桃】【酒】只有“使用”一种合法动作。
## 【杀】与【闪】既可能被使用也可能被打出，因此不在本表登记，必须由发起响应的内容显式声明。
const RESPONSE_PATTERN_ACTION_DEFAULTS: Dictionary = {
	"wuxie":CARD_ACTION_USE,
	"tao":CARD_ACTION_USE,
	"jiu":CARD_ACTION_USE,
}

## 技能显式播放抑制窗口（秒）；内容层在发动过程中调用 play_voice() 后，统一出口在该窗口内不再重复请求。
## 默认3秒足以覆盖“点技能按钮 → 选择材料与目标 → 确认发动”的完整交互，又能在发动被取消后自然过期。
const EXPLICIT_VOICE_SUPPRESS_WINDOW_SECONDS: float = 3.0

## 音频请求去重表容量上限；达到上限后清空重建，避免长局中条目无限增长。
const VOICE_REQUEST_TOKEN_CAPACITY: int = 512

## 技能元数据手动接管取值；技能声明 voice_trigger 为该值时核心层不再自动触发语音，由技能源码自行决定时机。
const VOICE_TRIGGER_MANUAL: String = "manual"

## 牌区转移数据中标识摸牌表现批次的私有键；只存在于瞬时信号副本，绝不写入 CardInstance、存档或回放状态。
const DRAW_PRESENTATION_BATCH_ID_KEY: String = "_draw_presentation_batch_id"

## 统一选择请求信号；选牌、选目标与组合选择都先发送可序列化询问，再提交兼容 choose_cards 动作。
signal card_choice_requested(choice_data: Dictionary)

## 过关斩将整层敌方重新入场后的流程任务键；同一时刻最多允许一条等待机缘的预览任务。
const CONQUEST_REPLACEMENT_OPPORTUNITY_TASK_KEY: String = "conquest_enemy_replacement_opportunity"

## 统一结算管线允许的通用规则续接类型；字符串不在此表时于登记阶段局部拒绝，避免无处理分支的记录静默丢失。
const RULE_CONTINUATION_TYPES: Array[String] = [
	"rule_sequence",
	"slash_flow",
	"current_player_death",
	"round_end_restore",
	"round_end_after_restore",
	"conquest_enemy_defeat",
	"conquest_enemy_replacement",
	"opportunity_resolution",
	"ahha_moment_resolution",
	"pre_game_start_complete",
]

## 回合操控登记的空值哨兵；与 PlayerState.turn_input_delegate_id 的默认值同源，禁止在别处重复写字面量 -1。
const TURN_INPUT_DELEGATE_NONE = -1

## 局域网下操控登记无法建立授权通道时的显式降级原因字符串；写入故障诊断与日志便于回溯，不允许静默失效。
const TURN_INPUT_DELEGATE_LAN_REASON = "lan_turn_control_degraded"

## 观察者快照顶层承载「该观察者被授权代提交的 actor 列表」的字段名；只在被授权观察者的专属快照中出现。
const SNAPSHOT_CONTROLLED_ACTOR_IDS_KEY = "turn_input_controlled_actor_ids"

## 定向代操控快照顶层标记字段名；值为被观察者 actor 的 player_id，客户端据此区分普通快照与代理权重快照。
const SNAPSHOT_DELEGATED_VIEWER_ID_KEY = "turn_input_delegated_viewer_id"

## 摸牌堆位次：牌堆顶第一张，摸牌时**最先**被摸到。
## 牌堆数组约定「末尾为顶」（见 GameState.draw_pile 注释），因此位次 1 等价于追加到数组末尾。
const DRAW_PILE_POSITION_TOP: int = 1

## 摸牌堆位次：牌堆顶第二张，摸牌时第二个被摸到。
## 实现上等价于插入到「距数组末尾 1 个元素」的位置；位次与数组下标的换算只允许在本文件与移动服务内进行。
const DRAW_PILE_POSITION_SECOND: int = 2

## 摸牌堆位次：洗入牌堆的任意位次。
## 语义是「由权威随机源在整副牌堆中均匀选一个位次」，供「随机加入N张」类效果使用；
## 它与 1/2 这类**明确位次**不同：明确位次由内容指定，本值由规则层现场抽取。
## 之所以必须是规则层抽取而不是内容层自行随机：只有本文件持有本局唯一随机源 `_rng`，
## 而存档恢复与回放重演都依赖 `state.random_history` 复现同一结果（内容层禁止使用非权威随机源）。
const DRAW_PILE_POSITION_RANDOM: int = 0

## 卡牌元数据中声明自身花色的键名；只有**不进入任何牌堆配置**的专属牌需要它。
## 普通牌的牌面来自 data/decks.json 的紧凑条目，专属牌没有牌堆条目，因此花色点数必须由卡牌文件自带。
const CARD_METADATA_KEY_SUIT: String = "suit"

## 卡牌元数据中声明自身点数的键名；与 CARD_METADATA_KEY_SUIT 成对使用，含义与取值域完全一致。
const CARD_METADATA_KEY_RANK: String = "rank"

## 「按定义造牌入堆」端口在调用方未给出合法花色时使用的权威随机花色池；顺序固定，保证同一种子得到同一张牌。
## 只影响“随机加入”类效果的牌面取值，不参与规则判定；改动它会让同一随机种子生成的历史回放牌面发生变化。
const DRAW_PILE_INSERT_SUIT_POOL: Array[String] = ["spade", "heart", "club", "diamond"]

## 「按定义造牌入堆」端口在调用方未给出合法点数时使用的权威随机点数下界；实体牌点数从 1（A）开始。
const DRAW_PILE_INSERT_RANK_MIN: int = 1

## 「按定义造牌入堆」端口在调用方未给出合法点数时使用的权威随机点数上界；13 对应 K，与实体牌点数取值域一致。
const DRAW_PILE_INSERT_RANK_MAX: int = 13

## 位次询问的稳定文字选项 ID：置于牌堆顶第一张。
const PILE_SLOT_OPTION_TOP: String = "pile_slot_1"

## 位次询问的稳定文字选项 ID：置于牌堆顶第二张。
const PILE_SLOT_OPTION_SECOND: String = "pile_slot_2"

## 位次询问的稳定文字选项 ID：取消本次放置。
const PILE_SLOT_OPTION_CANCEL: String = "cancel"

## 位次询问使用的选择类型标识；该类型是唯一允许「一张牌 + 一个文字选项」同框提交的额外类型。
const CARD_POSITION_CHOICE_TYPE: String = "card_position"

## 组合选择上下文键：声明哪一个文字选项在界面语义上等同于「取消」。
## 界面组件因此不需要认识任何具体选项 ID；取值缺失时该请求不提供独立的取消选项按钮。
const CONTEXT_KEY_CONTROL_CANCEL_OPTION_ID: String = "control_cancel_option_id"

## 位次放置动作写入移牌历史的稳定原因字符串；它不进公共日志，仅用于权威历史与回放核对。
const SECRET_PILE_PLACEMENT_REASON: String = "secret_pile_placement"

## 「按定义造牌入堆」动作写入移牌历史与随机历史的稳定原因字符串。
const EXCLUSIVE_CARD_INSERT_REASON: String = "exclusive_card_insert"

## 私有置牌事实的键名；键集合固定，禁止在别处另起键名。
const PRIVATE_PLACEMENT_KEY_CARD_UID: String = "card_uid"

## 私有置牌事实的键名：牌堆位次（1 或 2）。
const PRIVATE_PLACEMENT_KEY_POSITION: String = "position"

## 私有置牌事实的键名：放置时的回合角色稳定 ID；供技能做「回合角色 + 回合号」双重匹配。
const PRIVATE_PLACEMENT_KEY_TURN_PLAYER_ID: String = "turn_player_id"

## 私有置牌事实的键名：放置时的回合号；与回合角色共同构成跨回合安全匹配条件。
const PRIVATE_PLACEMENT_KEY_TURN_NUMBER: String = "turn_number"

## 运行时造牌的移牌与随机历史原因字符串；它同时用于日志之外的历史核对与回放检索。
const MINT_CARD_REASON: String = "runtime_card_mint"

## 运行时造牌的随机历史种类标识；洗回摸牌堆的位次也用它记账，保证回放能复原同一牌序。
const MINT_CARD_SHUFFLE_HISTORY_KIND: String = "shuffle_discard_card"

## 运行时造牌的牌名长度上限（按去首尾空白后的字符数计）；0 与超长都会被造牌端口拒绝。
## 取 6 的原因：默认牌名「自定义名称1」正好是 6 个字，上限与默认名等长才能保证「什么都不填」一定合法；
## 同时 6 个字也足以让玩家区分同名冲突，牌面横条与按钮文字不会因过长而溢出。
const MINT_CARD_NAME_MAX_LENGTH: int = 6

## 运行时造牌的牌名禁止字符列表；这些字符会破坏日志分隔、信息框解析与存档文本字段的稳定性。
## `|` 是信息框副标题与多条文本字段的分隔符，换行会破坏日志的一行一条约定，因此两者都必须拒绝。
const MINT_CARD_NAME_FORBIDDEN_CHARACTERS: Array[String] = ["|", "\n", "\r", "\t"]

## 回合域不可响应登记的键名常量；与回合操控登记共用同一套「回合角色 + 回合号」双重匹配口径。
const RESPONSE_BLOCK_TURN_PLAYER_ID: String = "turn_player_id"
const RESPONSE_BLOCK_TURN_NUMBER: String = "turn_number"
const RESPONSE_BLOCK_SOURCE_ID: String = "source_id"

## 银狼注入窗口的选择类型；选项是 23 × 24 种组合，无法预先枚举，因此必须声明自由控制项。
const YINLANG_COMPOSE_CHOICE_TYPE: String = "yinlang_compose"

## 银狼以太窗口的选择类型；牌名是自由文本，同样无法预先枚举，因此必须声明自由控制项。
const YINLANG_MINT_CHOICE_TYPE: String = "yinlang_mint"

## 银狼窗口请求的上下文键名；界面据此把请求分流到 yinlang_windows，而不是通用选择面板。
const YINLANG_WINDOW_CONTEXT_KEY: String = "yinlang_window"

## 注入窗口的上下文标记值；与 YINLANG_WINDOW_CONTEXT_KEY 配对使用。
const YINLANG_WINDOW_INJECT: String = "inject"

## 以太窗口的上下文标记值；与 YINLANG_WINDOW_CONTEXT_KEY 配对使用。
const YINLANG_WINDOW_AETHER: String = "aether"

## 注入窗口控制项前缀；完整控制项形如 yinlang|compose|<时机键>|<效果键>。
const YINLANG_COMPOSE_CONTROL_PREFIX: String = "yinlang|compose|"

## 以太窗口控制项前缀；完整控制项形如 yinlang|mint|<牌名>|<花色>|<点数>|<被复制牌定义ID>。
const YINLANG_MINT_CONTROL_PREFIX: String = "yinlang|mint|"

## 以太窗口控制项的分隔符；与造牌牌名的禁止字符列表共用同一字符，因此牌名不会破坏分段解析。
const YINLANG_CONTROL_SEPARATOR: String = "|"

## 以太窗口控制项的分段数量：前缀两段（yinlang、mint）+ 牌名 + 花色 + 点数 + 被复制牌定义ID。
const YINLANG_MINT_CONTROL_FIELD_COUNT: int = 6

## AI 自由控制项候选短名单的长度上限；超过部分截断，避免单次请求向 AI 暴露过多动作。
const YINLANG_AI_CANDIDATE_LIMIT: int = 8

## 阶段转换协调组件脚本；显式预加载保证新工程首次无头启动时不依赖编辑器的全局类缓存扫描顺序。
## 阶段生命周期服务；前置与结束窗口由规则步骤持有唯一恢复点。
const PHASE_LIFECYCLE_SERVICE_SCRIPT: Script = preload("res://scripts/core/phase_lifecycle_service.gd")

## 回合开始内容组件；轮开始、翻面与准备阶段共享标准步骤协议。
const TURN_START_SERVICE_SCRIPT: Script = preload("res://scripts/core/turn_start_service.gd")

const GAME_FLOW_TRANSITION_COORDINATOR_SCRIPT: Script = preload("res://scripts/core/game_flow_transition_coordinator.gd")

## 公共选牌展示变化信号；五谷丰登等公开流程通过该信号让所有观察者持续看到固定牌位与领取归属。
signal public_card_choice_display_changed(display_data: Dictionary)

## 选将快照变化信号；只包含观察者可见候选、公开领袖武将和全员确认状态。
signal character_selection_changed(snapshot: Dictionary)

## 停滞自修复完成信号；看门狗触发修复且对局状态确实发生变化后发送，界面据此显示自动修复提醒横幅。
## 报告只包含可序列化诊断字段（修复级别、动作列表、阶段），不携带事件对象或内部队列引用。
signal self_repair_performed(repair_report: Dictionary)

## 过关斩将临时退出存档就绪信号；玩家预约临时退出后，控制器在下一个干净回合边界构建完整存档并发出。
## 存档字典只包含可序列化数据；文件写入与返回主菜单由界面层负责，规则核心不接触文件系统。
signal conquest_exit_save_ready(save_data: Dictionary)

## 默认牌堆 ID；可在检查器中替换为后续扩展牌堆，运行时通常无需动态修改。
@export var default_deck_id: String = "standard_162"

## 默认玩家人数；支持2至10，直接运行演示场景时创建8人局，运行时可在新开局前修改。
## 当前正式主场景会先显示主菜单，默认8人只在玩家确认开始或局内重新开局时用于创建身份局。
@export_range(2, 10, 1) var default_player_count: int = 8

## 人类本地玩家当前座次；默认0作为随机分配前的有效占位值，设为 -1 可运行纯 AI 自动对局。
@export_range(-1, 9, 1) var local_human_player_id: int = 0

## 是否在每局创建时为本地人类玩家重新随机分配座次；默认开启以保证本地玩家不固定在一号位，纯 AI 模式不受影响。
@export var randomize_local_human_seat: bool = true

## 自动触发全体机缘组件的模式稳定ID列表；默认只包含机缘大乱斗，其他模式可在检查器中直接追加复用。
@export var opportunity_enabled_mode_ids: Array[String] = ["opportunity_brawl"]

## 允许按明确模式时机触发机缘的模式稳定ID列表；默认过关斩将在开局与整层敌方全部阵亡后触发全体投票或各自选择。
@export var opportunity_manual_mode_ids: Array[String] = ["conquest"]

## AI 每次行动或选择响应前的等待秒数；默认0.30秒，局内菜单可在0.05至1.00秒范围内动态同步，测试可直接覆盖。
@export_range(0.05, 1.0, 0.05) var ai_action_delay_seconds: float = 0.30

## 相邻阶段与自动响应之间的最小等待秒数；正式菜单限制为0.1至1.0秒，规则测试可设为0关闭表现节奏。
@export_range(0.0, 1.0, 0.1) var game_flow_interval_seconds: float = 0.30

## 过关斩将敌方死亡后等待区域弃牌表现完成、再让新武将入场并弹出机缘的等待秒数；默认1.20秒，测试可设为0关闭表现节奏。
@export_range(0.0, 5.0, 0.05) var conquest_enemy_replacement_opportunity_delay_seconds: float = 1.20

## 延时锦囊进入中央展示后等待再开始无懈与判定的秒数；默认1.00秒保证玩家能辨认当前结算牌，运行时通常无需动态修改。
@export_range(0.0, 3.0, 0.05) var delayed_judgment_preview_seconds: float = 1.00

## 一张延时锦囊完成判定后等待再处理下一张的秒数；默认1.00秒让判定结果与下一张牌保持清晰间隔，运行时通常无需动态修改。
@export_range(0.0, 3.0, 0.05) var delayed_judgment_result_pause_seconds: float = 1.00

## 单个 AI 出牌阶段最多执行的动作数；默认64用于防止扩展牌循环导致界面停滞。
@export_range(1, 256, 1) var max_ai_actions_per_turn: int = 64

## 单次多选请求最多枚举的 AI 牌组组合数；默认256兼顾弃牌质量与大手牌组合爆炸风险，运行时通常无需修改。
@export_range(16, 1024, 16) var max_ai_choice_combinations: int = 256

## AI选择的策略动作与规则回退动作都提交失败后允许重新决策的次数；默认2次，耗尽后中断单个失效请求以保护整局流程。
@export_range(0, 5, 1) var max_ai_choice_submit_retries: int = 2

## 单帧统一结算管线最多恢复的后续步骤数；默认256防止异常扩展形成同步死循环，达到上限后会延后一帧继续且不会越过未完成事件。
@export_range(16, 4096, 16) var max_settlement_steps_per_pass: int = 256

## 子阶段屏障早退前，单次管线最多消费的“归属当前独立额外出牌阶段”的延后结算条目数；默认8。
## 用途：防止某个技能在然后步骤里重新登记同阶段条目形成自旋；达到上限后由既有唯一延后唤醒在下一帧继续，不丢条目。
## 是否需要运行时动态修改：通常不需要，仅在排查异常扩展内容时才临时调大。
@export_range(1, 64, 1) var max_phase_scoped_settlement_drains_per_pass: int = 8

## 每个同步分片最多检查的同一时机技能数；默认64保持常规时机同步完成，大型扩展则分片续接以避免主线程长时间占用。
@export_range(8, 512, 8) var max_trigger_handlers_per_slice: int = 64

## 同一调用栈允许的规则时机嵌套深度；默认32足以容纳伤害、濒死与响应链，超限时只熔断新的最内层事件。
@export_range(8, 128, 8) var max_rule_timing_dispatch_depth: int = 32

## 同一技能续结算链允许重复进入完全相同上下文的次数；默认16兼容有限重复效果，超限后丢弃异常新步骤。
@export_range(2, 128, 1) var max_repeated_skill_settlement_steps: int = 16

## 一条技能续结算因果链允许的最大步数；默认512高于标准牌堆规模，用于熔断不断改写上下文以规避重复检测的异常链。
@export_range(64, 4096, 64) var max_skill_settlement_chain_steps: int = 512

## 同一通用规则续接因果链允许重复执行完全相同类型与上下文的次数；默认16防止父流程自我入栈。
@export_range(2, 128, 1) var max_repeated_rule_continuation_steps: int = 16

## 一条通用规则续接因果链允许的最大步数；默认512允许有限批量响应与移牌，并阻止持续改写上下文的无限续接链。
@export_range(64, 4096, 64) var max_rule_continuation_chain_steps: int = 512

## 每名玩家随机展示的可选武将数量；默认5，运行时无需动态修改，后续扩展武将库后可在检查器调整。
@export_range(1, 20, 1) var character_candidate_count: int = 5

## 特殊模式预留的首回合座次号；标准身份局不读取该值而始终由随机座次的领袖开始，运行时无需修改。
@export_range(1, 10, 1) var first_turn_seat_number: int = 1

## 座次中文数字映射；仅用于对局日志中的“X号位”展示，不参与规则计算。
const SEAT_NUMBER_CN: Array[String] = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]

## 标准阶段英文 ID 到中文名；对局日志统一写“xx阶段开始/结束”。
const PHASE_LOG_NAMES: Dictionary = {
	"start": "准备阶段",
	"judgment": "判定阶段",
	"draw": "摸牌阶段",
	"play": "出牌阶段",
	"discard": "弃牌阶段",
	"finish": "结束阶段",
	"phaseZhunbei": "准备阶段",
	"phaseJudge": "判定阶段",
	"phaseDraw": "摸牌阶段",
	"phaseUse": "出牌阶段",
	"phaseDiscard": "弃牌阶段",
	"phaseJieshu": "结束阶段",
}

## 永久跳过阶段机缘效果到主要阶段ID的映射；阶段入口只通过此表查询历史，新增同类效果无需复制判断分支。
const OPPORTUNITY_PERMANENT_SKIP_EFFECT_BY_PHASE: Dictionary = {"judgment":"skip_judgment_phase", "discard":"skip_discard_phase"}


## 本地、AI 和联机动作的授权、分派与托管切换，结算仅调用规则入口。
var _action_submission_service = preload("res://scripts/core/action_submission_service.gd").new(self)

## 构造和发布选择请求，选择身份由事件调度器分配，界面和 AI 共享候选协议。
var _choice_request_service = preload("res://scripts/core/choice_request_service.gd").new(self)

## 选择应答的合法性、事件身份校验与消耗，等待结束窗口后向原结算交付一次结果。
var _choice_submission_service = preload("res://scripts/core/choice_submission_service.gd").new(self)

## 处理远端命令和只读快照，转发战斗表现与远程候选预览。
var _replication_service = preload("res://scripts/core/replication_service.gd").new(self)

## 对局输入委托、授权与视角切换。对局状态仍以权威端为准。
var _input_delegation_service = preload("res://scripts/core/input_delegation_service.gd").new(self)

## 仅在满足停滞判定时检查并回收孤立令牌，不直接执行业务结算。
var _stall_recovery_service = preload("res://scripts/core/stall_recovery_service.gd").new(self)

## 技能对手牌、距离、次数和目标限制的聚合查询。
var _skill_rule_query_service = preload("res://scripts/core/skill_rule_query_service.gd").new(self)

## 战斗语音请求、去重和角色身份解析，不持有音频节点。
var _voice_event_service = preload("res://scripts/core/voice_event_service.gd").new(self)

## 无懈响应轮次。统一维护本轮候选的发布、应答归属、失效回收与下一轮交接。
var _negation_round_service = preload("res://scripts/core/negation_round_service.gd").new(self)

## 响应材料与装备响应。统一选择候选、响应身份及消耗后续接。
var _card_response_service = preload("res://scripts/core/card_response_service.gd").new(self)

## 征战敌人替换、复活、入场及奖励。所有选择和牌移动走对局的规则序列。
var _conquest_encounter_service = preload("res://scripts/core/conquest_encounter_service.gd").new(self)

## 征战安全退出与存档恢复。只在规则静止时捕获快照，恢复后交还对局入口。
var _conquest_checkpoint_service = preload("res://scripts/core/conquest_checkpoint_service.gd").new(self)

## 选将后的座次、候选调整和起手牌流程。进入首回合后不再持有任何后继任务。
var _pregame_service = preload("res://scripts/core/pregame_service.gd").new(self)

## 单次用牌的声明、动态目标、内容与材料收尾。所有子任务只经权威调度器推进。
var _card_use_resolution_service = preload("res://scripts/core/card_use_resolution_service.gd").new(self)

## 额外出牌、摸牌与弃牌阶段的请求、插入及回到原阶段的规则。复用标准阶段生命周期。
var _extra_phase_service = preload("res://scripts/core/extra_phase_service.gd").new(self)

## 牌堆搜索、插入、暗置与获得操作。实体归属由移动服务提交。
var _pile_operation_service = preload("res://scripts/core/pile_operation_service.gd").new(self)

## 角色技能实例的安装、移除、限次和临时技能生命周期。身份键由对局统一维护。
var _skill_roster_service = preload("res://scripts/core/skill_roster_service.gd").new(self)

## 当前权威对局状态；开局前为 null，外部模块应优先读取快照。
var state: GameState

## 身份规则服务；负责分配表、胜负与死亡奖惩类型。
var identity_rules: IdentityRules

## 卡牌合法性服务；每次开局绑定新状态实例。
var card_rules: CardRuleService

## 角色公开标记服务；每次开局绑定新状态实例，技能只通过控制器转发端口增删与查询标记。
var player_mark_service: PlayerMarkService

## 卡牌效果执行器；每次开局绑定当前控制器操作端口与新状态。
var effect_resolver: CardEffectResolver

## 规则触发总线组件；由场景子节点提供，技能可按优先级订阅。
var event_bus: RuleEventBus

## AI 调度组件；只负责策略映射与选择，不推进阶段。
var ai_coordinator: AICoordinator

## 通信网关组件；离线模式回环，LAN/REMOTE 模式交给外部传输适配器。
var network_gateway: NetworkGateway

## 当前选将规则服务；负责候选、阶段与隐藏选择，不接触卡牌规则或界面节点。
var character_selection: CharacterSelectionService

## 当前1v1车轮战专属选将服务；只在wheel_duel模式创建并与普通选将服务互斥。
var wheel_duel_selection: WheelDuelSelectionService

## 过关斩将规则服务；集中保存关卡层数、敌方累计增益与随机机缘技能，不参与普通身份局流程。
var conquest_mode: ConquestModeService

## 当前房主调整 AI 武将服务；只在对应开局选项启用且存在 AI 时创建活动阶段。
var ai_character_adjustment: AICharacterAdjustmentService

## 当前起始手牌手气卡服务；数量关闭或全部玩家确认后为非活动状态。
var starting_hand_mulligan: StartingHandMulliganService

## 本局经过 gameDraw 时机确认的实际起始手牌数；手气卡刷新始终重新发放相同数量。
var _starting_hand_count: int = 4

## 本局 gameDraw 前后时机是否允许实际发放起始手牌；手气卡与最终日志都复用该结果。
var _starting_cards_were_dealt: bool = true

## 开局前起始手牌分发窗口；为真时进入手牌的移动**不构成“获得牌”动作**，因此不登记也不派发 `cardsGainedBatchAfter`。
## 起始手牌是开局前的准备行为而不是对局内的获得，技能不应被它触发；手气卡刷新本来就绕过统一移牌管线，无需本标记。
## 只影响获得批次，不影响 `gain` / `gainAfter` 等既有时机，因此既有“获得牌时”类技能的逐牌口径保持不变。
var _before_match_start_deal_active: bool = false

## 本局是否启用全武将、座次与身份自选；开局时从房主设置复制，之后不随菜单变化。
var _custom_character_assignment_enabled: bool = false

## 本局是否开放全部武将候选；普通模式随座次身份自选开启，过关斩将只开放武将而保持固定座次与阵营。
var _all_character_selection_enabled: bool = false

## 本局是否启用房主调整全部 AI 武将；开局时锁定。
var _customize_ai_characters_enabled: bool = false

## 本局每名玩家的手气卡张数；0关闭、1至5与10有限张数、-1无限张。
var _mulligan_limit: int = 0

## 本局 AI 是否自动评估并使用手气卡；手气卡数量为0时该值不会产生流程。
var _ai_uses_mulligan_enabled: bool = false

## 离线对局是否由本机动态控制全部角色；设置可在对局中实时切换，任何局域网模式都强制为false。
var _control_all_characters_enabled: bool = false

## 离线对局最初由玩家控制的稳定角色ID；关闭全角色控制时恢复该第一视角。
var _primary_offline_human_player_id: int = -1

## 回合操控登记的过程性回合索引；键为被操控者稳定 player_id，值为 {turn_player_id, turn_number}。
## 权威事实始终是 PlayerState.turn_input_delegate_id，本字典只是因为字段本身无法表达“登记发生在哪个回合”
## 而存在的匹配数据，只用于跨回合安全到期：无关角色的回合结束不得清除别人的登记。
## 它不进观察者快照、不进权威存档、不进回放；存档恢复后为空时以“当前回合结束无条件清除”为安全回退，
## 只可能提前一轮到期，不会产生永久残留。修改它的匹配条件会直接影响到期时点，必须与登记写入点成对维护。
var _turn_input_delegation_turns: Dictionary = {}

## 局域网客户端最近一次收到的“本机被授权代提交的 actor 列表”只读缓存；来源是快照顶层授权字段。
## 它只用于客户端判断一次上行是否属于本机的代理提交，不写任何规则状态、不参与权威判定；
## 离线或未获授权时恒为空数组，此时客户端行为与改动前完全一致（只能操作绑定玩家自己）。
var _lan_proxy_actor_ids: Array[int] = []

## 最近一次操控登记在局域网下无法建立代理授权通道时的诊断原因；空字符串表示未发生降级。
## 只用于故障诊断与自动化测试断言，不参与任何规则判定；重新登记成功时清除。
var _turn_input_delegator_diagnostic_reason: String = ""

## 局域网客户端在协议层绑定的稳定玩家 ID；由 match_start 绑定写入，全程不随界面视角变化。
## 它与 local_human_player_id 的分工是：本字段回答“我在网络协议里是谁”（peer 授权、快照路由、上行 actor 归属），
## local_human_player_id 回答“本机界面当前在操作谁”（离线由“控制所有角色”改写，局域网由代理快照改写）。
## 网关与房主的授权复核必须使用本字段，否则操控者在代替被操控者期间会被误判为越权。
var _lan_bound_player_id: int = -1

## 全角色控制当前临时接管的非主视角角色ID；负数表示没有额外角色被人工接管。
var _offline_manually_controlled_player_id: int = -1

## 离线第一视角是否正由回合操控登记接管；true 表示 local_human_player_id 当前是被操控者而不是本机真人。
## 离线接管会改写 local_human_player_id，因此必须用本标志区分“已接管”与“仍是本人”，
## 否则登记清除后无法把界面交还给操控者本人，且重复接管会把操控者自己误判成被操控者。
var _offline_delegated_view_active: bool = false

## 接管前的本机真人稳定 player_id；仅在 _offline_delegated_view_active 为 true 期间有意义。
## 归还第一视角时以它为唯一依据，因此它必须与 _offline_delegated_view_active 成对写入与清除。
var _offline_delegated_viewer_id: int = -1

## 离线对局中“本机真人是谁”的权威影子值；与 local_human_player_id 的区别是本字段**从不被回合操控接管改写**。
## 必要性：离线接管与“控制所有角色”都会改写 local_human_player_id，若直接用它判断操控者身份，
## 接管发生的第一帧之后就会把被操控者误判成操控者，导致代理提交被误拒、清理后无法归位。
## 写入规则：主真人与“控制所有角色”的切换路径同步更新它（两者都改变“谁在操作本机”），接管路径不更新。
var _offline_human_identity_id: int = -1

## 本局1v1车轮战明置候选数量；开局时从房主设置锁定，默认6且范围3至20。
var _wheel_duel_face_up_candidate_count: int = 6

## 本局1v1车轮战暗置候选数量；开局时从房主设置锁定，默认4且范围3至20。
var _wheel_duel_face_down_candidate_count: int = 4

## 本局每名玩家拥有的换将卡数量；开局时从房主设置锁定，0表示关闭。
var _character_replacement_count: int = 0

## 本局每名玩家获得的普通随机选将牌数；范围1至20，首任领袖的领袖技固定候选不计入该数量。
var _character_candidate_count: int = 5

## 当前对局按玩家 ID 分组的独立技能实例；每个技能文件自行安装事件订阅与主动发动函数，重新开局时整体卸载。
var skill_instances_by_player: Dictionary = {}

## 当前对局按实体牌 UID 索引的持续卡牌实例；装备离开区域或重新开局时会精确卸载对应事件订阅。
var card_runtime_instances: Dictionary = {}

## 当前对局按“承载角色ID → 效果ID → PlayerEffect”索引的角色持续效果实例。
## 与 card_runtime_instances 同构：实例由控制器托管并持有强引用，生命周期只看承载角色，
## 因此施加效果的技能实例阵亡、换将或被非锁定技失效压制都不会让效果停止结算。
var player_effect_service: PlayerEffectService

## 事件树运行时；统一管理根事件、子事件、after 队列、选择暂停和回放历史。
var event_scheduler: EventScheduler

## 对局级令牌暂停服务；界面和调试入口只通过公开申请/释放接口控制暂停，不直接改写场景树。
var gameplay_pause_service: GameplayPauseService

## 对局流程节奏组件；只负责可取消计时，不读取规则状态或决定下一阶段。
var game_flow_pacer: GameFlowPacer

## 阶段转换协调组件；集中保证同一时刻只有一条有效阶段推进，迟到或重复恢复不能覆盖已登记任务。
var game_flow_transition_coordinator: Node

## 过关斩将整层结算过渡是否正在等待弃牌表现、敌方重新入场或机缘选择；true 时阻止旧回合重新建立操作，表现层仍保持正常播放。
var _conquest_replacement_transition_active: bool = false

## 过关斩将临时退出预约标志；true 表示玩家已请求在当前结算完成后的下一个干净回合边界存档退出。
## 只在离线过关斩将中由界面入口写入，回合边界成功存档、取消预约或重新开局都会恢复 false。
var _conquest_temporary_exit_requested: bool = false

## 触发器排序组件；保留与同步 RuleEventBus 的兼容边界，逐步承载技能时机排序。
var trigger_manager: TriggerManager

## 统一规则时机派发服务；负责普通订阅、四角色过滤、优先级与座次排序，不执行具体玩法效果。
var timing_service: RuleTimingService

## 轮回技权威状态服务；集中维护轮回数、轮回节、永劫与通用限次，不执行具体技能效果。
var reincarnation_skill_service: ReincarnationSkillService

## 主演权威状态服务；集中维护“场上至多一名主演”的不变量与主演角标，不执行具体技能效果。
var starring_role_service: StarringRoleService

## 玩家区域废除服务；集中编排单装备栏、整个装备区与判定区的时机、弃牌和状态变更。
var player_zone_abolition_service: PlayerZoneAbolitionService

## 纯查询修正管线；技能与装备只通过该管线修改合法性查询，不直接改写控制器状态。
var modifier_pipeline: RuleModifierPipeline

## 当前对局纯查询门面；UI、AI 和规则组件共享同一合法性查询入口。
var rule_query: RuleQuery

## 实体牌唯一移动服务；新移牌记录写入 GameState.card_move_history。
var card_movement: CardMovementService

## 使用牌事件树构建组件；只声明 useCard 子事件拓扑，不读取状态或执行具体卡牌效果。
var card_use_event_service: CardUseEventService

## 可插拔机缘系统组件；负责全体三选一、私有候选、逆时针效果顺序与轮末保底触发。
var opportunity_system: OpportunitySystem

## 阿哈时刻系统组件；负责回合开始前的欢愉技触发判定、参演编号排序与串行演出推进。
var ahha_moment_system: AhhaMomentSystem

## 对局停滞自修复看门狗组件；只通过控制器公开诊断与修复端口工作，检测阈值可在检查器中调整。
var stall_watchdog: StallWatchdogService

## 上一轮硬修复时仍未解决的兼容选择请求ID；同一请求连续两轮硬修复仍卡住才会被强制中断，-1表示无记录。
var _stall_repair_last_stuck_request_id: int = -1

## 自动开局种子序号步长；使用大质数拉开相邻重开种子，避免与单调毫秒时间形成短周期重复。
const AUTOMATIC_MATCH_SEED_SERIAL_STEP: int = 104729

## 自动开局种子的系统时间换算倍率；把Unix秒转换为微秒，保证完整退出后重新启动也能取得新的跨进程时间分量。
const AUTOMATIC_MATCH_SEED_MICROSECONDS_PER_SECOND: int = 1000000

## 自动开局种子的进程号混合步长；使用质数让极短时间内重启产生的不同进程号不会直接落入相邻种子。
const AUTOMATIC_MATCH_SEED_PROCESS_STEP: int = 8191

## 对局随机数生成器；牌堆、身份与武将选择统一使用，便于未来记录种子回放。
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

## 弃置批次栈；每次面向规则的弃置动作占一层，用于把“一次弃置多张”的牌聚合成一个批次事件。
## 每层键为 batch_id（稳定批次号）、player_id（本次弃置的主体角色）、reason（弃置原因）、card_uids（本批已进入弃牌堆的牌）。

## 下一个弃置批次号；从1起单调递增，只用于事件载荷的稳定标识，规则逻辑不得依赖其具体数值。
var _next_discard_batch_id: int = 1

## 下一个获得批次号；从1起单调递增，与弃置批次号彼此独立，只用于事件载荷的稳定标识。
var _next_gain_batch_id: int = 1

## 自动开局种子自增序号；同一毫秒内连续重开时仍保证每局获得不同随机序列，避免斗地主座位与身份固定。
var _automatic_match_seed_serial: int = 0

## 上一局自动斗地主中本地玩家的座次索引；范围为0至4，-1表示当前控制器尚未完成自动斗地主开局。
var _last_automatic_doudizhu_local_seat_index: int = -1

## 上一局自动斗地主中本地玩家的身份ID；取landlord或peasant，空字符串表示尚无可比较的上一局结果。
var _last_automatic_doudizhu_local_identity: String = ""

## 当前 AI 出牌阶段已执行动作数；开始新回合时清零。
var _ai_actions_this_turn: int = 0

## AI 延迟任务令牌；任何阶段切换都会递增，使旧的异步回调自动失效。
var _ai_drive_token: int = 0

## 已安排但尚未执行的 AI 任务令牌；与当前令牌相同时禁止重复创建计时器，默认-1表示没有待执行任务。
var _scheduled_ai_drive_token: int = -1

## 已安排但尚未提交的 AI 选牌请求 ID；默认-1表示没有等待中的 AI 响应，避免同一请求创建多个计时器。
var _scheduled_ai_choice_request_id: int = -1

## 每个AI选择请求已经连续提交失败的次数；请求成功、被中断或对局重置时立即清除，键为全局请求ID。
var _ai_choice_submit_failures: Dictionary = {}

## 当前是否正在批量驱动 AI 选将；防止阶段推进时递归处理旧待选列表并产生重复提交。
var _is_driving_character_selection: bool = false

## 当前等待提交的统一选择请求；空字典表示没有响应、弃牌、区域选牌、技能目标或组合选择窗口。
var _pending_card_choice: Dictionary = {}

## 当前同时等待的无懈可击请求；键为请求 ID，值为该玩家的私有候选与可序列化恢复上下文。
var _pending_negation_choices: Dictionary = {}

## 当前规则时机派发开始前已有的普通选择请求 ID；-1表示无请求，用于只暂停本时机中新建的技能询问。
var _rule_timing_initial_choice_request_id: int = -1

## 当前规则时机派发是否正在执行；true 时选择创建可通知 TriggerManager 暂停并按座次续问。
var _is_dispatching_rule_timing: bool = false

## 同步规则回调的窗口栈；新原生内容登记到直接创建它的窗口，不进入玩法状态。
var _active_rule_timing_events: Array[RuleEvent] = []

## 摸牌表现批次递增序号；每次 draw() 调用获得唯一值，使多张同步摸牌与连续多次摸牌都能独立居中播放。
var _draw_presentation_batch_sequence: int = 0

## 当前正在发出移牌信号的摸牌表现批次；空字典表示普通移牌，不向界面附加批次信息。
var _active_draw_presentation_batch: Dictionary = {}

## 当前无懈可击同时响应轮次序号；每创建一轮递增，用于让迟到 AI 任务安全失效。
var _negation_round_sequence: int = 0

## 最近一次同步完成请求所选择的实体牌 UID；只供无交互测试与兼容回退在当前调用栈读取，正式 AI 请求始终异步恢复。
var _resolved_card_choice_uids: Array[int] = []

## 最近一次同步完成请求所选择的目标玩家 ID；只供技能测试与无交互回退读取，正式交互通过 continue_selection 恢复。
var _resolved_target_choice_ids: Array[int] = []

## 最近一次同步完成请求所选择的文字控制项 ID；空字符串表示取消、尚未选择或正式异步流程仍在等待。
var _resolved_control_choice_id: String = ""

## 最近一次同步选择随装备技能提交的实体材料 UID；丈八蛇矛响应会读取恰好两张手牌，其他选择保持空数组。
var _resolved_equipment_material_uids: Array[int] = []

## 最近一次同步响应明确选择的转化技能ID；空字符串表示使用实体响应牌或没有完成响应。
var _resolved_response_skill_id: String = ""

## 全局选择请求序号；每次创建窗口递增，防止旧界面或网络消息误提交到新请求。
## 当前实现只镜像 EventScheduler 最近一次分配的全局编号，不再维护第二套独立请求序列。
var _card_choice_sequence: int = 0

## 无懈可击延迟提交后的单次恢复结果；键包含原牌 UID 与目标，读取一次后立即删除。
var _negation_resume_results: Dictionary = {}

## 当前仍在逐目标结算的卡牌上下文；键为原实体牌 UID，值保存目标游标、共享伤害参数与当前目标状态。
var _active_card_resolutions: Dictionary = {}

## 当前尚未完成 contentAfter 的 CardUseEvent 上下文；键为实体 UID，值保存事件 ID、使用者和最终区域。
var _card_use_contexts: Dictionary = {}

## 需要在持有者下个回合结束时清理的手牌视为效果；键为实体UID，值保存持有者、来源技能与被标记的到期回合。
## 到期回合只在该持有者真正进入六阶段的回合结束时消费；翻面被跳过的回合没有回合结束，效果顺延到下一个真实回合。
var _hand_view_as_turn_expiries: Dictionary = {}


## 活动的可暂停步骤内容；键为单调序列ID，只有内存持有Callable，续接队列只保存ID与游标。
var _rule_sequences: Dictionary = {}

## 同步执行路径只由步骤组件维护，深度取自栈长，不另计可漂移的计数器。
var _sequence_runtime: SEQUENCE_RUNTIME = SEQUENCE_RUNTIME.new(self)

## 已成功进入 Begin 的阶段生命周期集合；键为“玩家ID:阶段名”，防止跳过或取消阶段伪造 End 与 After。
var _started_phase_lifecycles: Dictionary = {}

## 技能插入阶段的单调身份；跨重置不复用，父序列按身份等待新子阶段，避免等待自己的外层阶段。
var _next_inserted_phase_id: int = 1

## 等待当前响应子事件完成后询问的银月枪触发队列；每项保存持有者和黑色实体牌 UID，不持有界面或事件对象引用。
var _queued_equipment_triggers: Array[Dictionary] = []

## 当前对局根事件 ID；所有阶段、卡牌、伤害和选择记录默认挂在该根事件下。
var _runtime_root_event_id: int = -1

## 当前回合 phase 事件 ID；阶段内选择恢复后继续使用同一父事件，默认-1表示尚未开始回合。
var _current_turn_event_id: int = -1

## 当前出牌阶段 chooseToUse 请求 ID；每次使用牌后创建新请求，明确结束阶段后清空。
var _play_choice_request_id: int = -1

## 当前出牌阶段 chooseToUse 事件 ID；标准动作会转换为该事件的 ChoiceResponse。
var _play_choice_event_id: int = -1

## 当前 chooseToUse 请求所属玩家 ID；用于拒绝旧回合或替换状态后的残留请求。
var _play_choice_actor_id: int = -1

## 当前 chooseToUse 请求所属对局 ID；规则测试替换 GameState 时不会误消费上一局请求。
var _play_choice_match_id: String = ""

## 当前对局牌面表现递增序号；每次使用、展示或判定递增，重新开局时归零。
var _card_presentation_sequence: int = 0

## 音频请求去重表；键为“类别|玩家|定义|事件令牌|动作模式”，命中即跳过重复请求，防止同一动作重复发声。
var _voice_request_tokens: Dictionary = {}

## 音频表现序号；每次音频请求自增一次，仅供表现层诊断与日志排序使用，不参与任何规则判定。
var _voice_presentation_sequence: int = 0

## 当前判定区顺序流程代次；重新开局、换回合或重新启动判定链时递增，使旧计时器无法继续修改新状态。
var _judgment_flow_token: int = 0

## 当前是否已有一条判定区顺序流程正在等待或结算；默认false，防止选择恢复重复创建并行计时器。
var _judgment_flow_in_progress: bool = false

## 活动判定请求注册表；以单调请求ID索引纯数据描述，内层完成只移除自己的记录，空字典表示没有判定。
var _pending_judgment_request: Dictionary = {}

## 判定请求递增序号；每次建立新请求加一，用于日志诊断与防止旧恢复上下文接管后续判定。
var _judgment_request_sequence: int = 0

## 对局级暂停在事件运行时持有的全局 token；-1表示当前没有同步阻塞事件栈。
var _gameplay_event_pause_token: int = -1

## 回合链状态按对局隔离；新局为空，普通与机缘前奏共享同一个返回点管理器。
var _turn_order: TURN_ORDER = TURN_ORDER.new()

## 每名角色等待执行的额外出牌阶段数量；键为玩家 ID，值为尚未消费的正整数次数。
var _extra_play_phase_counts: Dictionary = {}

## 从弃牌阶段获得且完成后应直接进入结束阶段的额外出牌阶段标记；键为玩家 ID，值为是否存在该返回语义。
var _extra_play_phase_returns_to_finish: Dictionary = {}

## 每名角色等待执行的额外出牌阶段后继队列；每项保存阶段结束后应进入 discard、finish 或 turn_complete，避免选择窗口覆盖原阶段后丢失插入语义。
var _extra_play_phase_return_points: Dictionary = {}

## 当前正在执行的额外出牌阶段上下文；空字典表示当前出牌阶段属于标准回合流程。
var _active_extra_play_phase_context: Dictionary = {}

## 当前回合已被转换为出牌阶段的主要阶段集合；键为玩家ID，值为原主要阶段名数组，不使用跳过或额外阶段队列表达。
var _main_phase_play_conversions: Dictionary = {}

## 当前正在执行的转换后出牌阶段上下文；保存原阶段与结束后继，确保日志和阶段次数均按普通出牌阶段处理。
var _active_converted_play_phase_context: Dictionary = {}

## 当前由技能插入的独立额外弃牌阶段上下文；空字典表示没有等待阶段触发、弃牌选择或完成回调。
var _active_extra_discard_phase: Dictionary = {}

## 当前由技能插入的独立额外摸牌阶段上下文；空字典表示没有等待阶段开始、摸牌或完成回调。
## 与额外弃牌阶段的区别：本阶段会把公开阶段与阶段角色切换为获得阶段者（摸牌窗口与阶段日志需要正确的阶段归属），
## 因此额外保存原回合展示字段，完成时完整恢复。
var _active_extra_draw_phase: Dictionary = {}

## 当前由技能插入、可属于非当前回合角色的独立额外出牌阶段；保存原回合展示与技能完成回调，空字典表示没有活动阶段。
var _active_independent_play_phase: Dictionary = {}

## 出牌阶段实例号；每次进入任意（普通 / 转换 / 排队额外 / 独立额外）出牌阶段由 _note_play_phase_entered 递增。
## 取值含义：0 表示尚未进入过任何出牌阶段；>= 1 为当前阶段实例号。它让轮回节额度拥有身份，旧阶段额度在新阶段自动失效。
## 需要随存档存取（turn_flow），否则读档后计数器归零会让既有额度被误判为新阶段而清空。
var _play_phase_scope_sequence: int = 0
## 等待嵌套规则选择结束后继续的技能结算队列；仅保存技能 ID、持有者 ID 与可序列化上下文，不持有 Callable 或技能对象。
var _deferred_skill_settlements: Array[Dictionary] = []

## 下一条技能续结算的稳定编号；从1递增，重新开局时恢复为1。
var _next_skill_settlement_id: int = 1

## 当前正在恢复的技能续结算语义键；空字符串表示未处于continue_settlement回调内。
var _active_skill_settlement_key: String = ""

## 当前技能续结算因果链已访问的语义键次数；子步骤继承深拷贝，独立初始步骤互不影响。
var _active_skill_settlement_visits: Dictionary = {}

## 当前技能续结算因果链已执行的步数；初始步骤为1，子步骤逐一增加。
var _active_skill_settlement_chain_steps: int = 0

## 统一结算管线是否正在同步排空；true时的重入请求只登记唯一延后唤醒。
var _settlement_pipeline_running: bool = false

## 是否已经向场景树登记一次延后结算唤醒；同一时刻最多为true一次。
var _settlement_resume_scheduled: bool = false

## 结算延后唤醒代次；重新开局或拆除运行时时递增，使旧call_deferred回调自动失效。
var _settlement_resume_generation: int = 1

## 当前帧唤醒的唯一信号连接；默认空Callable，接管、重置或离树时主动断开，避免旧连接积累。
var _settlement_resume_callback: Callable = Callable()

## 最近一次统一结算故障的可序列化摘要；空字典表示本局尚未发生局部熔断。
var _last_settlement_fault: Dictionary = {}

## 本局统一结算局部熔断的累计次数；仅供诊断与测试，不修改任何玩法数值。
var _settlement_fault_count: int = 0

## 被嵌套选择中断的通用规则续接栈；响应、救援、重铸和父牌收尾只保存稳定类型与可序列化上下文。
var _rule_continuations: RuleContinuationQueue = RuleContinuationQueue.new()

## 开发者调试效果队列；与规则续接队列同生命周期，重新开局、终局与拆除运行时时统一重置。
## 惰性创建以绑定本控制器为宿主：服务需要回调宿主公开端口，不能在成员初始化阶段引用尚未构造完成的自身。
var _developer_effects: DeveloperEffectService = null

## 当前正在恢复的通用规则续接语义键；空字符串表示未处于续接回调内。
var _active_rule_continuation_key: String = ""

## 当前通用规则续接因果链的语义键访问次数；新的独立父流程不继承旧记录。
var _active_rule_continuation_visits: Dictionary = {}

## 当前通用规则续接因果链已执行步数；子续接在父回调内登记时递增。
var _active_rule_continuation_chain_steps: int = 0

## 已预约临时退出但仍等待结算管线排空的下一回合角色；-1表示没有挂起的边界重试。
var _pending_conquest_boundary_player_id: int = -1

## 当前全局回合内各角色已经“使用”过的逻辑牌定义；响应牌仅在规则明确视为使用时由对应流程登记。
var _cards_used_this_turn_by_player: Dictionary = {}

## 局域网客户端最近一次收到的观察者裁剪快照；只供远端 UI 预览与渲染，不重建或替代权威 GameState。
var _remote_snapshot: Dictionary = {}

## 当前由控制器内部 AI 调度提交动作的玩家嵌套计数；仅此上下文可执行托管玩家动作，网络封包无法伪造该权限。
var _ai_submission_depth_by_player: Dictionary = {}

## 最近一次权威动作拒绝原因；网络命令入口在同步提交失败后读取并只返回给原发送者。
var _last_action_rejection_message: String = ""


## 绑定场景中的解耦组件并初始化身份规则服务。
func _ready() -> void:
	event_bus = get_node("RuleEventBus") as RuleEventBus
	_configure_rule_dispatch_guards()
	ai_coordinator = get_node("AICoordinator") as AICoordinator
	network_gateway = get_node("NetworkGateway") as NetworkGateway
	opportunity_system = get_node_or_null("OpportunitySystem") as OpportunitySystem
	if opportunity_system == null:
		opportunity_system = OpportunitySystem.new()
		opportunity_system.name = "OpportunitySystem"
		add_child(opportunity_system)
	ahha_moment_system = get_node_or_null("AhhaMomentSystem") as AhhaMomentSystem
	if ahha_moment_system == null:
		ahha_moment_system = AhhaMomentSystem.new()
		ahha_moment_system.name = "AhhaMomentSystem"
		add_child(ahha_moment_system)
	# 阿哈时刻开始事件只转发给表现层；连接一次即可，组件在重新开局时不会重建。
	if not ahha_moment_system.moment_started.is_connected(_on_ahha_moment_started):
		ahha_moment_system.moment_started.connect(_on_ahha_moment_started)
	gameplay_pause_service = get_node_or_null("GameplayPauseService") as GameplayPauseService
	if gameplay_pause_service == null:
		gameplay_pause_service = GameplayPauseService.new()
		gameplay_pause_service.name = "GameplayPauseService"
		add_child(gameplay_pause_service)
	game_flow_pacer = get_node_or_null("GameFlowPacer") as GameFlowPacer
	if game_flow_pacer == null:
		game_flow_pacer = GameFlowPacer.new()
		game_flow_pacer.name = "GameFlowPacer"
		add_child(game_flow_pacer)
	game_flow_transition_coordinator = get_node_or_null("GameFlowTransitionCoordinator")
	if game_flow_transition_coordinator == null:
		game_flow_transition_coordinator = GAME_FLOW_TRANSITION_COORDINATOR_SCRIPT.new()
		game_flow_transition_coordinator.name = "GameFlowTransitionCoordinator"
		add_child(game_flow_transition_coordinator)
	game_flow_transition_coordinator.bind(game_flow_pacer)
	event_scheduler = get_node_or_null("EventScheduler") as EventScheduler
	if event_scheduler == null:
		event_scheduler = EventScheduler.new()
		event_scheduler.name = "EventScheduler"
		add_child(event_scheduler)
	stall_watchdog = get_node_or_null("StallWatchdogService") as StallWatchdogService
	if stall_watchdog == null:
		stall_watchdog = StallWatchdogService.new()
		stall_watchdog.name = "StallWatchdogService"
		add_child(stall_watchdog)
	stall_watchdog.bind(self)
	_connect_event_runtime()
	identity_rules = IdentityRules.new()
	card_use_event_service = CardUseEventService.new()
	if trigger_manager == null:
		trigger_manager = TriggerManager.new()
	timing_service = RuleTimingService.new(event_bus, trigger_manager, state)
	timing_service.set_trigger_pause_condition(Callable(self, "_should_pause_rule_timing_dispatch"))
	network_gateway.command_received.connect(_on_network_command_received)
	if not network_gateway.choice_response_received.is_connected(_on_network_choice_response_received):
		network_gateway.choice_response_received.connect(_on_network_choice_response_received)
	if not network_gateway.snapshot_received.is_connected(_on_network_snapshot_received):
		network_gateway.snapshot_received.connect(_on_network_snapshot_received)
	if not network_gateway.choice_request_received.is_connected(_on_network_choice_request_received):
		network_gateway.choice_request_received.connect(_on_network_choice_request_received)
	if not network_gateway.game_event_received.is_connected(_on_network_game_event_received):
		network_gateway.game_event_received.connect(_on_network_game_event_received)
	if not network_gateway.lan_match_peer_disconnected.is_connected(_on_lan_match_peer_disconnected):
		network_gateway.lan_match_peer_disconnected.connect(_on_lan_match_peer_disconnected)
	if not network_gateway.lan_match_peer_reconnected.is_connected(_on_lan_match_peer_reconnected):
		network_gateway.lan_match_peer_reconnected.connect(_on_lan_match_peer_reconnected)
	if not log_added.is_connected(_replicate_log_event):
		log_added.connect(_replicate_log_event)
	if not card_presentation_requested.is_connected(_replicate_card_presentation_event):
		card_presentation_requested.connect(_replicate_card_presentation_event)
	if not card_transfer_requested.is_connected(_replicate_card_transfer_event):
		card_transfer_requested.connect(_replicate_card_transfer_event)
	if not draw_presentation_batch_started.is_connected(_replicate_draw_batch_started_event):
		draw_presentation_batch_started.connect(_replicate_draw_batch_started_event)
	if not draw_presentation_batch_finished.is_connected(_replicate_draw_batch_finished_event):
		draw_presentation_batch_finished.connect(_replicate_draw_batch_finished_event)
	if not card_animation_ownership_reset_requested.is_connected(_replicate_card_animation_reset_event):
		card_animation_ownership_reset_requested.connect(_replicate_card_animation_reset_event)
	if not skill_activated.is_connected(_replicate_skill_activated_event):
		skill_activated.connect(_replicate_skill_activated_event)
	if not skill_target_indicated.is_connected(_replicate_skill_target_indicated_event):
		skill_target_indicated.connect(_replicate_skill_target_indicated_event)
	if not equipment_activated.is_connected(_replicate_equipment_activated_event):
		equipment_activated.connect(_replicate_equipment_activated_event)
	if not voice_presentation_requested.is_connected(_replicate_voice_presentation_event):
		voice_presentation_requested.connect(_replicate_voice_presentation_event)
	if not public_card_choice_display_changed.is_connected(_replicate_public_card_choice_display_event):
		public_card_choice_display_changed.connect(_replicate_public_card_choice_display_event)
	if not match_finished.is_connected(_replicate_match_finished_event):
		match_finished.connect(_replicate_match_finished_event)
	if not ahha_moment_started.is_connected(_replicate_ahha_moment_started_event):
		ahha_moment_started.connect(_replicate_ahha_moment_started_event)
	if not GameSettings.ai_response_delay_changed.is_connected(_on_ai_response_delay_changed):
		GameSettings.ai_response_delay_changed.connect(_on_ai_response_delay_changed)
	if not GameSettings.game_speed_changed.is_connected(_on_game_speed_changed):
		GameSettings.game_speed_changed.connect(_on_game_speed_changed)
	if not GameSettings.control_all_characters_changed.is_connected(_on_control_all_characters_changed):
		GameSettings.control_all_characters_changed.connect(_on_control_all_characters_changed)
	if not gameplay_pause_service.pause_state_changed.is_connected(_on_gameplay_pause_state_changed):
		gameplay_pause_service.pause_state_changed.connect(_on_gameplay_pause_state_changed)
	_on_ai_response_delay_changed(GameSettings.ai_response_delay_seconds)
	_on_game_speed_changed(GameSettings.game_speed_interval_seconds)


## 连接事件运行时信号并把只读摘要同步到 GameState；界面和网络只读取状态快照。
func _connect_event_runtime() -> void:
	if event_scheduler == null:
		return
	if not event_scheduler.event_started.is_connected(_on_runtime_event_started):
		event_scheduler.event_started.connect(_on_runtime_event_started)
	if not event_scheduler.event_finished.is_connected(_on_runtime_event_finished):
		event_scheduler.event_finished.connect(_on_runtime_event_finished)
	if not event_scheduler.choice_requested.is_connected(_on_runtime_choice_requested):
		event_scheduler.choice_requested.connect(_on_runtime_choice_requested)
	if not event_scheduler.choice_resolved.is_connected(_on_runtime_choice_resolved):
		event_scheduler.choice_resolved.connect(_on_runtime_choice_resolved)
	if not event_scheduler.event_faulted.is_connected(_on_runtime_event_faulted):
		event_scheduler.event_faulted.connect(_on_runtime_event_faulted)


## 申请一个对局级暂停令牌；调用方必须保存返回值，并只释放自己持有的令牌。
func acquire_gameplay_pause(reason: String) -> int:
	return gameplay_pause_service.acquire_pause(reason) if gameplay_pause_service != null else -1


## 释放指定对局级暂停令牌；其他调用方仍持有令牌时不会恢复对局或 AI。
func release_gameplay_pause(token_id: int) -> bool:
	return gameplay_pause_service.release_pause(token_id) if gameplay_pause_service != null else false


## 返回对局是否正被任一接口令牌暂停；AI 调度、测试和调试器共用该只读入口。
func is_gameplay_paused() -> bool:
	return gameplay_pause_service != null and gameplay_pause_service.is_paused()


## 把对局级暂停状态同步到事件运行时；全局 token 保证任何直接 drain 调用也不能跨暂停推进规则。
func _on_gameplay_pause_state_changed(paused: bool, _active_reasons: Array[String]) -> void:
	if event_scheduler == null:
		return
	if paused:
		if _gameplay_event_pause_token < 0:
			_gameplay_event_pause_token = event_scheduler.pause_registry.acquire("gameplay", -1, "gameplay_pause_interface")
		return
	if _gameplay_event_pause_token >= 0:
		# 当前事件运行时暂停 token；先清空字段再恢复，避免 drain 期间重入重复释放同一 token。
		var runtime_pause_token: int = _gameplay_event_pause_token
		_gameplay_event_pause_token = -1
		event_scheduler.resume(runtime_pause_token, "gameplay_resumed")
	call_deferred("_resume_ai_after_gameplay_pause")


## 对局恢复后补齐暂停前尚未安排的 AI 入口；已经存在的暂停感知计时器会自行继续，不会重复创建。
func _resume_ai_after_gameplay_pause() -> void:
	if is_gameplay_paused() or state == null or state.game_over:
		return
	if _redrive_pre_game_ai_progress():
		return
	_ensure_ai_progress_after_resolution()


## 按当前预开局阶段补齐AI驱动；托管接管、暂停恢复与停滞修复共用本唯一分派，避免多份阶段清单彼此漂移。
## 返回true表示当前处于预开局阶段且已执行对应驱动；手气卡驱动后所有玩家可能已确认，此时必须走唯一完成出口。
func _redrive_pre_game_ai_progress() -> bool:
	if state == null or state.game_over:
		return false
	if state.current_phase == "character_selection":
		_drive_ai_character_selection()
		return true
	if state.current_phase == "wheel_duel_selection":
		_drive_ai_wheel_duel_selection()
		return true
	if state.current_phase == "starting_hand_mulligan":
		_drive_ai_starting_hand_mulligan()
		# AI补齐后可能全部玩家均已确认；服务不再活动时复制开局入口的完成检查，防止阶段停在已结束的手气卡。
		if starting_hand_mulligan != null and not starting_hand_mulligan.active:
			_complete_pre_game_start()
		return true
	return false


## 返回对局停滞诊断快照；看门狗只依赖本端口判断“是否可监控、是否有人类待办、对局是否仍在推进”。
## 指纹覆盖事件历史、动作序号、待办请求、暂停令牌、阶段与机缘进度，任何真实推进都会改变指纹。
func get_stall_diagnostics() -> Dictionary:
	return _stall_recovery_service.get_stall_diagnostics()


## 返回当前是否存在人类可以实际操作的待办；只要该函数为真，看门狗永远不会执行强制修复。
## 死亡角色的待办没有任何人能应答，因此不计入人类等待；离场但存活的角色仍可作答（机缘规则允许）。
func is_waiting_for_human_input() -> bool:
	return _stall_recovery_service.is_waiting_for_human_input()


## 返回指定玩家是否是“可以实际作答的人类”；AI、托管、死亡、无效ID与无人认领的座位都返回false。
## 离场但存活的角色不排除：机缘选择与部分效果允许离场角色继续作答，其界面待办仍然有效。
func _is_answerable_human_actor(player_id: int) -> bool:
	return _stall_recovery_service._is_answerable_human_actor(player_id)


## 执行指定级别的对局停滞自修复并返回可序列化报告；空字典表示当前不允许修复（非权威端或无对局）。
## human_reminder只重发界面提示绝不代替玩家选择；soft只重排既有异步任务；hard才清理孤儿令牌与不可应答请求。
func perform_stall_self_repair(repair_kind: String) -> Dictionary:
	return _stall_recovery_service.perform_stall_self_repair(repair_kind)


## 释放不可能再被任何代码解决的孤儿暂停令牌；返回“通道#令牌ID”列表供修复报告记录。
## 判定规则按通道独立：gameplay与conquest_replacement对照各自的权威状态标志，choice对照待办请求，其余对照所属事件是否已终结。
func _release_orphan_runtime_pause_tokens() -> Array[String]:
	return _stall_recovery_service._release_orphan_runtime_pause_tokens()


## 为仍在等待的同时无懈窗口逐个重启AI延时响应任务；返回实际重启数量。
## 统一AI进度入口对无懈非空直接返回（各窗口设计上自带计时器），因此控全切换、托管恢复与停滞修复必须使用本入口补排。
func _redrive_pending_negation_ai_tasks() -> int:
	return _stall_recovery_service._redrive_pending_negation_ai_tasks()


## 返回开局请求的前置校验错误；空字符串表示可以安全进入会替换旧局的初始化阶段。
## mode_id 空时读取 GameSettings.next_match_mode；人数与模式组合不支持时返回明确中文原因。
func get_match_start_validation_error(player_count: int = -1, mode_id: String = "") -> String:
	# 实际玩家人数；未指定时使用检查器默认值。
	var actual_player_count: int = default_player_count if player_count < 0 else player_count
	# 规范化模式；空字符串回退全局下一局设置，再由身份规则兜底为 identity。
	var actual_mode: String = _resolve_match_mode(mode_id)
	if not identity_rules.supports_player_count(actual_mode, actual_player_count):
		if actual_mode == IdentityRules.MODE_DOUDIZHU:
			return "斗地主仅支持3人或5人。"
		if actual_mode == IdentityRules.MODE_TEAM2V2:
			return "2v2仅支持4名玩家。"
		if actual_mode == IdentityRules.MODE_WHEEL_DUEL:
			return "1v1车轮战仅支持2名玩家。"
		if actual_mode == IdentityRules.MODE_CONQUEST:
			return "过关斩将角色总数只支持2、4、6或8（1至4名玩家与等量敌人）。"
		return "标准身份局仅支持2至10名玩家。"
	if actual_mode == IdentityRules.MODE_CONQUEST and network_gateway != null and network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		# 联机过关斩将只允许房主创建，且必须为2至4名玩家（角色总数4、6、8）；客户端与远程模式不能创建权威对局。
		if not network_gateway.is_lan_host():
			return "过关斩将联机对局只能由局域网房主创建。"
		if actual_player_count < 4:
			return "局域网过关斩将需要2至4名玩家（角色总数4、6或8）。"
	if not GameDatabase.validation_errors.is_empty():
		return "数据配置校验失败：%s" % "；".join(GameDatabase.validation_errors)
	if actual_mode == IdentityRules.MODE_WHEEL_DUEL:
		var wheel_candidate_total: int = GameSettings.wheel_duel_face_up_candidate_count + GameSettings.wheel_duel_face_down_candidate_count
		if wheel_candidate_total < WheelDuelSelectionService.DRAFTED_CHARACTER_COUNT_PER_PLAYER * 2:
			return "1v1车轮战的明置与暗置候选合计至少需要10名。"
		if GameDatabase.get_selectable_character_ids().size() < wheel_candidate_total:
			return "当前武将数量不足，无法生成%d名不重复的车轮战候选武将。" % wheel_candidate_total
	return ""


## 规范化对局模式；空值优先读取 GameSettings.next_match_mode，再回退到身份局。
func _resolve_match_mode(mode_id: String = "") -> String:
	# 调用方显式模式优先；否则使用全局下一局设置。
	var raw_mode: String = mode_id
	if raw_mode.is_empty() and GameSettings != null:
		raw_mode = str(GameSettings.next_match_mode)
	return identity_rules.normalize_mode(raw_mode)


## 解析本局座次补偿开关并锁定到 state.match_options；仅胜者为王使用该选项，其余模式恒为 false。
## 局域网房主以房间开关为权威（客户端由房主快照覆盖），离线与客户端回退到本地持久化设置。
func _resolve_seat_compensation_enabled(mode_id: String) -> bool:
	if identity_rules.normalize_mode(mode_id) != IdentityRules.MODE_WINNER_TAKES_ALL:
		return false
	if network_gateway != null and network_gateway.is_lan_host():
		return network_gateway.is_lan_seat_compensation_enabled()
	return GameSettings != null and GameSettings.seat_compensation_enabled


## 返回本局锁定的座次补偿开关；菜单在开局后的修改只作用于下一局，不会改变进行中的对局。
func is_seat_compensation_enabled() -> bool:
	if state == null:
		return false
	return bool(state.match_options.get("seat_compensation_enabled", false))


## 返回指定玩家在本局的规则座次（1起始）；玩家不属于本局时返回 0。
## 座次索引在创建玩家时排定、开局前只按首任身份旋转一次，此后本局不再变动，因此可作为座次补偿的稳定依据。
func get_player_seat_number(player: PlayerState) -> int:
	if state == null or player == null:
		return 0
	# 当前物理座次下标；-1 表示该玩家不属于本局。
	var seat_index: int = state.players.find(player)
	return seat_index + 1 if seat_index >= 0 else 0


## 返回指定零起始座次在本局应追加的座次补偿初始手牌数；非胜者为王或未开启补偿时返回 0。
func _get_seat_compensation_hand_bonus_for_seat(seat_index: int) -> int:
	return identity_rules.get_seat_compensation_hand_bonus(str(state.match_mode), seat_index + 1, is_seat_compensation_enabled())


## 返回指定玩家在本局应追加的座次补偿体力上限；非胜者为王或未开启补偿时返回 0。
func _get_seat_compensation_max_hp_bonus(player: PlayerState) -> int:
	return identity_rules.get_seat_compensation_max_hp_bonus(str(state.match_mode), get_player_seat_number(player), is_seat_compensation_enabled())


## 解析本局唯一随机种子；显式非零值保持可复现，自动值混合跨进程系统时间、进程内单调时间、进程号与重开序号。
func _resolve_match_seed(requested_seed: int) -> int:
	if requested_seed != 0:
		return requested_seed
	_automatic_match_seed_serial += 1
	# 跨进程系统时间分量；退出游戏再进入时不依赖相近的菜单操作耗时，微秒精度用于区分快速连续启动。
	var wall_clock_microseconds: int = int(Time.get_unix_time_from_system() * float(AUTOMATIC_MATCH_SEED_MICROSECONDS_PER_SECOND))
	# 当前进程单调时间分量；同一进程内快速重开时提供比毫秒更细的启动间隔差异。
	var monotonic_microseconds: int = Time.get_ticks_usec()
	# 当前进程分量；极短时间内关闭并重启时进一步区分不同游戏进程。
	var process_component: int = OS.get_process_id() * AUTOMATIC_MATCH_SEED_PROCESS_STEP
	# 连续重开序号分量；同一微秒内的多个入口仍不会得到相同自动种子。
	var serial_component: int = _automatic_match_seed_serial * AUTOMATIC_MATCH_SEED_SERIAL_STEP
	# 混合后的自动种子；异或避免高位系统时间掩盖较小分量，同时保持完整64位结果供回放记录。
	var resolved_seed: int = wall_clock_microseconds ^ monotonic_microseconds ^ process_component ^ serial_component
	return resolved_seed if resolved_seed != 0 else serial_component


## 创建并开始一局；seed 为0时使用系统随机种子，mode_id 空时读取 GameSettings.next_match_mode。
func start_match(player_count: int = -1, seed: int = 0, mode_id: String = "") -> bool:
	# 实际玩家人数；未指定时使用检查器默认值。
	var actual_player_count: int = default_player_count if player_count < 0 else player_count
	# 本次是否使用自动种子；只允许自动开局应用跨局防重复约束，显式种子必须保持完全可复现。
	var uses_automatic_match_seed: bool = seed == 0
	# 本局模式；在破坏旧状态前完成校验，失败时调用方可保留原局。
	var actual_mode: String = _resolve_match_mode(mode_id)
	# 开局前置校验错误；任何错误都在破坏旧对局状态和表现之前同步拒绝。
	var validation_error: String = get_match_start_validation_error(actual_player_count, actual_mode)
	if not validation_error.is_empty():
		action_rejected.emit(validation_error)
		return false
	_teardown_previous_match_runtime()
	# 上一局的断线座位预约到此失效；重开新局时掉线玩家已被移出真人映射，其座位由 AI 正常补位。
	_invalidate_lan_seat_reservations()

	# 本局实际随机种子；全部无显式种子的入口共用解析函数，保证菜单返回、局内重开与完整重启都重新随机。
	var resolved_match_seed: int = _resolve_match_seed(seed)
	# 无论种子由调用方显式指定还是自动生成，都必须在本局开始前写入唯一随机源；显式种子供回放与测试复现，自动种子供菜单重开与退出重进获得新牌局。
	_rng.seed = resolved_match_seed
	# 局域网房主的本地玩家 ID 已由大厅位置顺序映射确定；联机过关斩将的真人只占偶数玩家座位，因此优先采用网关映射。
	# 离线过关斩将固定本地玩家为一号位，其他离线对局继续使用原有随机座次逻辑。
	var lan_local_player_id: int = network_gateway.get_local_lan_player_id() if network_gateway != null and network_gateway.is_lan_host() else -1
	if lan_local_player_id >= 0:
		local_human_player_id = lan_local_player_id
	elif actual_mode == IdentityRules.MODE_CONQUEST and local_human_player_id >= 0:
		local_human_player_id = 0
	else:
		_assign_local_human_player_seat(actual_player_count)
	# 本局的协议身份基线；离线恒等于本地座次，房主恒等于大厅映射座位。
	# 局域网客户端的绑定值由 _bind_lan_bound_player_id() 在开局绑定时写入。
	_lan_bound_player_id = local_human_player_id
	CardInstance._next_uid = 1
	state = GameState.new()
	state.match_id = "%d-%d" % [Time.get_unix_time_from_system(), _rng.randi()]
	# 本局锁定的模式；菜单之后的模式切换只写入 GameSettings，不改进行中的规则。
	state.match_mode = actual_mode
	ai_coordinator.reset_identity_observations()
	state.random_seed = resolved_match_seed
	state.deck_id = default_deck_id
	# 本局锁定的房主权威开局选项；菜单之后的修改只作用于下一局，不会改变进行中的选将或手气卡阶段。
	_all_character_selection_enabled = GameSettings.custom_character_assignment_enabled and actual_mode != IdentityRules.MODE_WHEEL_DUEL
	_custom_character_assignment_enabled = _all_character_selection_enabled and actual_mode != IdentityRules.MODE_CONQUEST
	_customize_ai_characters_enabled = GameSettings.customize_ai_characters_enabled and actual_mode != IdentityRules.MODE_CONQUEST
	_mulligan_limit = GameSettings.mulligan_limit
	_ai_uses_mulligan_enabled = GameSettings.ai_uses_mulligan_enabled
	_control_all_characters_enabled = network_gateway != null and network_gateway.mode == NetworkGateway.Mode.OFFLINE and local_human_player_id >= 0 and GameSettings.control_all_characters_enabled
	_primary_offline_human_player_id = local_human_player_id
	_offline_manually_controlled_player_id = -1
	_character_replacement_count = GameSettings.get_character_replacement_count_for_mode(actual_mode)
	_character_candidate_count = GameSettings.get_character_candidate_count_for_mode(actual_mode)
	_wheel_duel_face_up_candidate_count = GameSettings.wheel_duel_face_up_candidate_count
	_wheel_duel_face_down_candidate_count = GameSettings.wheel_duel_face_down_candidate_count
	# 检查器兼容字段；运行时同步为房主设置锁定值，旧诊断与外部只读代码仍能看到本局实际候选数量。
	character_candidate_count = _character_candidate_count
	state.match_options = {
		"custom_character_assignment_enabled":_custom_character_assignment_enabled,
		"all_character_selection_enabled":_all_character_selection_enabled,
		"customize_ai_characters_enabled":_customize_ai_characters_enabled,
		"mulligan_limit":_mulligan_limit,
		"ai_uses_mulligan_enabled":_ai_uses_mulligan_enabled,
		"control_all_characters_enabled":_control_all_characters_enabled,
		"character_replacement_count":_character_replacement_count,
		"character_candidate_count":_character_candidate_count,
		"wheel_duel_face_up_candidate_count":_wheel_duel_face_up_candidate_count,
		"wheel_duel_face_down_candidate_count":_wheel_duel_face_down_candidate_count,
		"conquest_difficulty":GameSettings.conquest_difficulty,
		"conquest_opportunity_choice_mode":GameSettings.conquest_opportunity_choice_mode,
		"opportunity_system_enabled":opportunity_enabled_mode_ids.has(actual_mode) or opportunity_manual_mode_ids.has(actual_mode),
		"lan_custom_identity_enabled":network_gateway != null and network_gateway.is_lan_host() and network_gateway.is_lan_custom_identity_enabled(),
		"lan_fixed_seat_enabled":network_gateway != null and network_gateway.is_lan_host() and network_gateway.is_lan_fixed_seat_enabled(),
		"seat_compensation_enabled":_resolve_seat_compensation_enabled(actual_mode),
	}
	if opportunity_system != null:
		opportunity_system.configure(self, state, _rng, opportunity_enabled_mode_ids.has(actual_mode) or opportunity_manual_mode_ids.has(actual_mode), opportunity_enabled_mode_ids.has(actual_mode))
	if ahha_moment_system != null:
		# 阿哈时刻对所有模式生效；场上没有可执行欢愉技时组件在判定第一行即返回，因此不会改变任何现有对局的流程。
		ahha_moment_system.configure(self, state, _rng, true)
	_rebuild_match_rule_services_and_root_event()
	character_selection = CharacterSelectionService.new()
	wheel_duel_selection = WheelDuelSelectionService.new() if actual_mode == IdentityRules.MODE_WHEEL_DUEL else null
	conquest_mode = ConquestModeService.new() if actual_mode == IdentityRules.MODE_CONQUEST else null
	ai_character_adjustment = AICharacterAdjustmentService.new()
	starting_hand_mulligan = StartingHandMulliganService.new()
	_reset_per_match_progress_state()

	_create_players(actual_player_count, uses_automatic_match_seed)
	# 最终离线主操作者；自动斗地主防重复可能在创建玩家前改选本地座次，控制归属必须以调整后的稳定ID为准。
	_primary_offline_human_player_id = local_human_player_id
	# 本机真人身份影子值随本局主真人建立；它与 local_human_player_id 只在回合操控接管期间发生分歧。
	_offline_human_identity_id = local_human_player_id
	_offline_delegated_view_active = false
	_offline_delegated_viewer_id = -1
	if conquest_mode != null and state.players.size() >= 2 and state.players.size() % 2 == 0:
		# 过关斩将按“玩家1、敌人1、玩家2、敌人2……”交替建位：偶数座次索引为红方玩家，奇数为蓝方敌人。
		# 关卡状态在选将前建立，后续初始机缘与换将均复用稳定ID；单人局退化为一号位玩家对二号位敌人。
		# 补充：当前关卡状态还会锁定本局难度，并通过稳定机缘ID为每名玩家授予对应开局增益。
		var conquest_player_ids: Array[int] = []
		var conquest_enemy_ids: Array[int] = []
		for conquest_seat_index: int in range(state.players.size()):
			if conquest_seat_index % 2 == 0:
				conquest_player_ids.append(state.players[conquest_seat_index].player_id)
			else:
				conquest_enemy_ids.append(state.players[conquest_seat_index].player_id)
		conquest_mode.configure_participants(state, _rng, conquest_player_ids, conquest_enemy_ids, int(state.match_options.get("conquest_difficulty", GameSettings.DEFAULT_CONQUEST_DIFFICULTY)))
	_create_and_shuffle_deck()
	_record_runtime_event("identity.start", "mode", {"player_count":actual_player_count, "seed":resolved_match_seed, "mode":state.match_mode})
	state.current_phase = "wheel_duel_selection" if actual_mode == IdentityRules.MODE_WHEEL_DUEL else "character_selection"
	# 可用武将 ID；服务只持有字符串副本，不接触全局配置的可修改引用。
	var available_character_ids: Array[String] = GameDatabase.get_selectable_character_ids()
	# 领袖技武将 ID；依据技能元数据自动识别，选将服务只接收纯字符串数组并保持与数据库解耦。
	var leader_skill_character_ids: Array[String] = _get_leader_skill_character_ids(available_character_ids)
	# 选将初始化错误；空字符串表示领袖候选已生成。
	var selection_error: String = wheel_duel_selection.begin(state.players, available_character_ids, _wheel_duel_face_up_candidate_count, _wheel_duel_face_down_candidate_count, _rng) if wheel_duel_selection != null else character_selection.begin(state.players, available_character_ids, _character_candidate_count, _rng, _custom_character_assignment_enabled, _character_replacement_count, leader_skill_character_ids, str(state.match_mode), _all_character_selection_enabled)
	if not selection_error.is_empty():
		_discard_failed_match_start()
		action_rejected.emit(selection_error)
		return false
	# 选将日志；身份局保留领袖优先亮将文案，斗地主改为全员同时选将。
	if str(state.match_mode) == IdentityRules.MODE_WHEEL_DUEL:
		add_log("选将开始：后手先选，按122221顺序从%d名明置与%d名暗置候选中抓将。" % [_wheel_duel_face_up_candidate_count, _wheel_duel_face_down_candidate_count])
	elif str(state.match_mode) == IdentityRules.MODE_DOUDIZHU:
		add_log("选将开始：斗地主全员同时从%d张随机候选中选择武将（身份明置，不公开武将）。" % mini(_character_candidate_count, available_character_ids.size()))
	elif str(state.match_mode) == IdentityRules.MODE_TEAM2V2:
		add_log("选将开始：2v2全员同时从%d张随机候选中选择武将（蓝红身份明置，座次一/四同队、二/三同队）。" % mini(_character_candidate_count, available_character_ids.size()))
	elif str(state.match_mode) == IdentityRules.MODE_CONQUEST:
		add_log("选将开始：过关斩将中玩家先从%d张随机候选中选择武将，确认后敌方AI再随机选将。" % mini(_character_candidate_count, available_character_ids.size()))
	else:
		var first_player_title: String = _identity_text(identity_rules.get_first_player_identity(state.match_mode))
		add_log("选将开始：%s先从%d张普通随机候选及%d张领袖技固定候选中选择并亮出。" % [first_player_title, mini(_character_candidate_count, maxi(available_character_ids.size() - leader_skill_character_ids.size(), 0)), leader_skill_character_ids.size()])
	# 同一局域网房间内的重开必须重新广播开局绑定：客户端上一局的表现幂等窗口与实体 UID 认领记录仍然保留，
	# 而本局的牌面表现序号与卡牌实体 UID 都从1重新开始，只有客户端同步重置表现状态才能继续播放使用飞牌与目标指示线。
	# 首次开局的 `_lan_match_active` 仍为 false，因此本分支只覆盖“房主在同一房间内再来一局”的重开路径。
	if network_gateway != null and network_gateway.is_lan_host() and network_gateway.is_lan_match_active():
		network_gateway.rebroadcast_prepared_lan_match()
	_emit_state()
	if wheel_duel_selection != null:
		_drive_ai_wheel_duel_selection()
	else:
		_drive_ai_character_selection()
	return true


## 释放上一局全部运行时残留；普通开局与存档恢复开局共用本入口，保证两条路径的清理清单不彼此漂移。
## 包含流程计时器、机缘组件、过关斩将服务、技能与卡牌运行时实例、额外回合与阶段队列、规则续接和判定请求。
func _teardown_previous_match_runtime() -> void:
	if game_flow_transition_coordinator != null:
		game_flow_transition_coordinator.cancel_pending("match_runtime_teardown")
	if game_flow_pacer != null:
		game_flow_pacer.cancel_all()
	_cancel_conquest_replacement_opportunity_preview()
	if opportunity_system != null:
		opportunity_system.shutdown()
	if ahha_moment_system != null:
		ahha_moment_system.shutdown()
	if conquest_mode != null:
		conquest_mode.reset()
	_uninstall_all_character_skills()
	_uninstall_all_card_runtimes()
	_uninstall_all_player_effects()
	_conquest_temporary_exit_requested = false
	_turn_order.reset()
	_extra_play_phase_counts.clear()
	_extra_play_phase_returns_to_finish.clear()
	_extra_play_phase_return_points.clear()
	_active_extra_play_phase_context.clear()
	_main_phase_play_conversions.clear()
	_active_converted_play_phase_context.clear()
	_active_extra_discard_phase.clear()
	_active_extra_draw_phase.clear()
	_active_independent_play_phase.clear()
	_deferred_skill_settlements.clear()
	_rule_continuations.reset()
	_get_developer_effects().reset()
	_reset_settlement_runtime_guard()
	_clear_pending_judgment_request()
	_cards_used_this_turn_by_player.clear()


## 以当前 state 重建全部规则服务并创建新的长期根事件；普通开局与存档恢复开局共用本入口。
## 调用前 state 必须已经创建并写入 match_id、match_mode 与 deck_id，根事件元数据直接引用这些字段。
func _rebuild_match_rule_services_and_root_event() -> void:
	card_rules = CardRuleService.new(state, self)
	player_mark_service = PlayerMarkService.new(state)
	# 角色持续效果服务随规则服务一起重建；效果实例本身由角色身上的持久状态决定，因此重建不丢失任何效果。
	if player_effect_service == null:
		player_effect_service = PlayerEffectService.new(state)
	else:
		player_effect_service.state = state
	player_effect_service.configure(self)
	if reincarnation_skill_service == null:
		reincarnation_skill_service = ReincarnationSkillService.new()
	reincarnation_skill_service.configure(self)
	# 主演服务随规则服务一起重建；主演状态本身保存在角色角标条目中，因此重建不丢失任何主演事实。
	if starring_role_service == null:
		starring_role_service = StarringRoleService.new()
	starring_role_service.configure(self)
	if player_zone_abolition_service == null:
		player_zone_abolition_service = PlayerZoneAbolitionService.new()
	player_zone_abolition_service.configure(self)
	effect_resolver = CardEffectResolver.new(self, state)
	card_movement = CardMovementService.new(state)
	_bind_card_movement_service()
	modifier_pipeline = RuleModifierPipeline.new()
	rule_query = RuleQuery.new(state, card_rules, modifier_pipeline)
	trigger_manager = TriggerManager.new()
	_configure_rule_dispatch_guards()
	if timing_service == null:
		timing_service = RuleTimingService.new(event_bus, trigger_manager, state)
	else:
		timing_service.configure(event_bus, trigger_manager, state)
	timing_service.set_trigger_pause_condition(Callable(self, "_should_pause_rule_timing_dispatch"))
	skill_instances_by_player.clear()
	card_runtime_instances.clear()
	_uninstall_all_player_effects()
	event_scheduler.reset()
	_gameplay_event_pause_token = -1
	# 根事件只保存规则启动元数据；后续身份、阶段和卡牌事件通过 parent_id 关联到该入口。
	var root_event: GameEvent = event_scheduler.create_event("RootGameEvent", "root", [], {"rules_snapshot":"noname-v1.10.16", "mode":state.match_mode, "match_id":state.match_id, "deck_id":state.deck_id})
	_runtime_root_event_id = root_event.event_id
	event_scheduler.begin_root(_runtime_root_event_id, true)
	if is_gameplay_paused():
		_gameplay_event_pause_token = event_scheduler.pause_registry.acquire("gameplay", -1, "gameplay_pause_interface")
	state.current_event_id = _runtime_root_event_id
	state.event_history = event_scheduler.get_event_history_reference_copy()
	# 角色持续效果按角色自己的持久状态重建；存档恢复开局与普通开局共用本入口，
	# 因此施加者已经换将或已失去技能时，挂在目标身上的效果依旧会被完整恢复。
	if player_effect_service != null:
		player_effect_service.restore_effects()


## 重置所有按局清零的进度、AI 调度与请求字段；普通开局与存档恢复开局共用本入口。
## 该函数不接触 state 的玩家或牌区数据，只保证控制器的每局私有游标从干净状态开始。
func _reset_per_match_progress_state() -> void:
	_starting_hand_count = 4
	# 开局前分发窗口；每局开始时必须回到“不在分发中”，否则整局都不会产生获得批次。
	_before_match_start_deal_active = false
	_ai_drive_token += 1
	_scheduled_ai_drive_token = -1
	_scheduled_ai_choice_request_id = -1
	_ai_choice_submit_failures.clear()
	_ai_actions_this_turn = 0
	_pending_card_choice.clear()
	_pending_negation_choices.clear()
	_deferred_skill_settlements.clear()
	_rule_continuations.reset()
	_get_developer_effects().reset()
	_pending_conquest_boundary_player_id = -1
	_reset_settlement_runtime_guard()
	_negation_round_sequence = 0
	_resolved_card_choice_uids.clear()
	_resolved_equipment_material_uids.clear()
	_resolved_response_skill_id = ""
	_negation_resume_results.clear()
	_active_card_resolutions.clear()
	_card_use_contexts.clear()
	_hand_view_as_turn_expiries.clear()
	_conquest_replacement_transition_active = false
	_started_phase_lifecycles.clear()
	_queued_equipment_triggers.clear()
	_current_turn_event_id = -1
	_play_choice_request_id = -1
	_play_choice_event_id = -1
	_play_choice_actor_id = -1
	_play_choice_match_id = ""
	_card_presentation_sequence = 0
	_draw_presentation_batch_sequence = 0
	_active_draw_presentation_batch.clear()
	# 出牌阶段实例号属于每局私有游标；重开一局必须归零，避免上一局的阶段身份被新一局误认为“本阶段”。
	_play_phase_scope_sequence = 0
	_judgment_flow_token += 1
	_judgment_flow_in_progress = false
	_clear_pending_judgment_request()
	ai_coordinator._policies.clear()
	_ai_submission_depth_by_player.clear()
	# 回合操控登记的跨局清理：登记事实随玩家状态一同重建，过程索引、降级诊断与客户端代理授权缓存都必须归零，
	# 否则上一局的授权列表会残留到新一局，让本机在新局开局即持有不应有的代理权。
	_turn_input_delegation_turns.clear()
	_turn_input_delegator_diagnostic_reason = ""
	_lan_proxy_actor_ids.clear()
	_offline_delegated_view_active = false
	_offline_delegated_viewer_id = -1
	if network_gateway != null and network_gateway.is_lan_host():
		_rebuild_lan_proxy_authorizations()


## 丢弃已进入初始化阶段但未能建立选将流程的半成品对局；失败后控制器恢复与首次进入主菜单相同的空状态。
func _discard_failed_match_start() -> void:
	if game_flow_transition_coordinator != null:
		game_flow_transition_coordinator.cancel_pending("failed_match_start")
	if game_flow_pacer != null:
		game_flow_pacer.cancel_all()
	_cancel_conquest_replacement_opportunity_preview()
	# 临时退出预约随对局一同丢弃；主动放弃对局后旧预约不得影响下一局的回合边界。
	_conquest_temporary_exit_requested = false
	if opportunity_system != null:
		opportunity_system.shutdown()
	if ahha_moment_system != null:
		ahha_moment_system.shutdown()
	_uninstall_all_character_skills()
	_uninstall_all_card_runtimes()
	_uninstall_all_player_effects()
	if event_scheduler != null:
		event_scheduler.reset()
	ai_coordinator._policies.clear()
	_ai_submission_depth_by_player.clear()
	skill_instances_by_player.clear()
	card_runtime_instances.clear()
	character_selection = null
	wheel_duel_selection = null
	if conquest_mode != null:
		conquest_mode.reset()
	conquest_mode = null
	ai_character_adjustment = null
	starting_hand_mulligan = null
	card_rules = null
	player_mark_service = null
	player_effect_service = null
	effect_resolver = null
	card_movement = null
	modifier_pipeline = null
	rule_query = null
	trigger_manager = null
	timing_service = null
	_runtime_root_event_id = -1
	_current_turn_event_id = -1
	_gameplay_event_pause_token = -1
	_ai_drive_token += 1
	_scheduled_ai_drive_token = -1
	_scheduled_ai_choice_request_id = -1
	_ai_choice_submit_failures.clear()
	_is_driving_character_selection = false
	_rule_continuations.reset()
	_get_developer_effects().reset()
	_reset_settlement_runtime_guard()
	_clear_pending_judgment_request()
	state = null


## 返回当前武将库中全部拥有领袖技的武将 ID；顺序继承数据库武将索引，供选将固定候选稳定排列。
func _get_leader_skill_character_ids(character_ids: Array[String]) -> Array[String]:
	# 领袖技武将结果；同一武将即使配置多个领袖技也只加入一次。
	var result: Array[String] = []
	for character_id: String in character_ids:
		# 当前武将定义；技能数组只保存稳定技能 ID，不实例化运行时技能对象。
		var character_definition: Dictionary = GameDatabase.get_character(character_id)
		for skill_id_variant: Variant in character_definition.get("skills", []) as Array:
			# 当前技能元数据；leader_skill=true表示该武将需要进入领袖固定候选区。
			var skill_definition: Dictionary = GameDatabase.get_skill(str(skill_id_variant))
			if bool(skill_definition.get("leader_skill", false)):
				result.append(character_id)
				break
	return result


## 主动放弃当前对局并回到空闲入口；主菜单使用该接口退出进行中或已结束的本地权威状态。
## 该操作不结算胜负、不写入回放，也不改变跨局显示设置，仅释放本局运行时服务和延迟任务。
func abandon_match() -> void:
	if state == null:
		return
	_discard_failed_match_start()


## 为本局分配有效的本地人类座次；随机模式使用对局随机源，固定模式把检查器配置限制到实际人数范围。
func _assign_local_human_player_seat(player_count: int) -> void:
	if local_human_player_id < 0:
		return
	local_human_player_id = _rng.randi_range(0, player_count - 1) if randomize_local_human_seat else clampi(local_human_player_id, 0, player_count - 1)


## 提交一名玩家的选将结果；所有人类、AI与网络入口共用相同阶段和候选校验。
func select_character(player_id: int, character_id: String, seat_number: int = -1, identity: String = "") -> bool:
	if state == null or state.game_over or state.current_phase != "character_selection" or character_selection == null:
		return _reject("当前不在选将阶段。")
	# 本次提交前是否处于首任领袖阶段；服务可能在成功后立即进入自选阶段，因此必须提前保存。
	var was_initial_leader_selection: bool = character_selection.phase == CharacterSelectionService.PHASE_LEADER
	# 本次提交前是否处于最终自选阶段；该阶段每名玩家确认时立即写入当前预览座次身份，完成时不得再次重置武将。
	var was_custom_character_selection: bool = character_selection.phase == CharacterSelectionService.PHASE_CUSTOM
	# 斗地主同时选将阶段；提交前相位为 PHASE_OTHERS，完成后统一亮将，确认过程中仅投射自选座次身份。
	var was_doudizhu_simultaneous_selection: bool = character_selection.uses_simultaneous_selection() and character_selection.phase == CharacterSelectionService.PHASE_OTHERS
	# 本次提交是否只确认首任领袖的座次身份；该武将已在领袖阶段应用并公开，不能再次改写稳定武将ID。
	# 该分支只处理AI首任领袖延后占用剩余名额；真人首任领袖不会产生第二次提交。
	var confirms_retained_initial_leader_character: bool = character_selection.is_retaining_initial_leader_character(player_id)
	# 真人首任领袖一次性提交完整性；AI可以先公开武将并等待真人占用名额，真人不得退回会再次弹框的旧式分步协议。
	var requires_initial_human_assignment: bool = was_initial_leader_selection and character_selection.custom_assignment_enabled and not ai_coordinator.is_ai_controlled(player_id)
	if requires_initial_human_assignment and (seat_number < 1 or identity.is_empty()):
		return _reject("请选择武将、座次与身份后再确认。")
	# 选将服务返回的校验错误；空字符串表示选择已经记录并可能推进阶段。
	var selection_error: String = character_selection.select_character(player_id, character_id, seat_number, identity)
	if not selection_error.is_empty():
		# 自选模式可能因其他真人先确认同一座次或身份名额而冲突；立即重发最新可用按钮快照。
		_emit_state()
		return _reject(selection_error)
	state.action_sequence += 1
	# 权威确认座次；自选模式记录服务完成一号位/领袖联动后的最终值，普通模式保留无效默认值。
	var confirmed_seat_number: int = character_selection.get_selected_seat_number(player_id) if character_selection.custom_assignment_enabled else seat_number
	# 权威确认身份；回放历史不能保存联动前的请求值，否则一号位自动领袖会与最终状态不一致。
	var confirmed_identity: String = character_selection.get_selected_identity(player_id) if character_selection.custom_assignment_enabled else identity
	state.random_history.append({"kind":"character_selection", "player_id":player_id, "character_id":character_id, "seat_number":confirmed_seat_number, "identity":confirmed_identity, "candidates":character_selection.get_candidates(player_id)})
	if was_custom_character_selection:
		# 已确认自选先投射当前完整座次身份；随后只应用本次玩家的新武将，避免结算末尾再次覆盖已经显示的牌面。
		_apply_custom_assignment_preview()
		if not confirms_retained_initial_leader_character:
			# 当前确认玩家；预览重排后按稳定玩家ID重新查询，保证领袖体力加值按最终身份计算。
			var custom_selected_player: PlayerState = state.get_player(player_id)
			_apply_character(custom_selected_player, character_id, true)
		else:
			# 首任领袖最终身份可能改为非领袖；只按最终身份刷新基础体力，不重新写入或随机选择武将。
			_refresh_pre_game_character_stats(state.get_player(player_id))
	elif was_doudizhu_simultaneous_selection and character_selection.custom_assignment_enabled:
		# 斗地主自选：阶段完成前不逐人亮将（统一由 _finish_character_selection 亮出），但座次/身份需即时投射到牌桌。
		_apply_custom_assignment_preview()
	if was_initial_leader_selection:
		# 领袖选择立即写入并公开，其他玩家候选只会在此之后生成。
		var leader: PlayerState = state.get_player(player_id)
		_apply_character(leader, character_id, true)
		add_log("领袖%s亮出武将【%s】。" % [leader.display_name, GameDatabase.resolve_character_name(character_id)])
		if character_selection.custom_assignment_enabled:
			# 初次自选默认值已是有效的真实座次身份；进入界面前立即投射，避免一号位和领袖只停留在按钮高亮。
			_apply_custom_assignment_preview()
			# 首任领袖的武将与座次身份已经在同一次提交中落定；投射最终身份后重算体力，避免领袖加成沿用提交前身份。
			_refresh_pre_game_character_stats(state.get_player(player_id))
			add_log("首任领袖选将完成，其他未确认玩家开始自选武将、座次与身份。")
		else:
			add_log("其他玩家开始同时选将，每人随机展示%d张候选武将牌。" % character_selection.candidate_count)
	if character_selection.phase == CharacterSelectionService.PHASE_COMPLETE:
		_finish_character_selection()
	else:
		_emit_state()
		if not _is_driving_character_selection:
			_drive_ai_character_selection()
	return true


## 提交1v1车轮战的一次公共候选抓取；权威服务按当前批次、行动玩家与稳定槽ID重新校验。
func pick_wheel_duel_candidate(player_id: int, slot_id: int) -> bool:
	return _pregame_service.pick_wheel_duel_candidate(player_id, slot_id)


## 提交1v1车轮战三名武将的固定出场顺序；顺序仅对本人和权威端可见，完成后不可再次修改。
func submit_wheel_duel_lineup(player_id: int, ordered_character_ids: Array[String]) -> bool:
	return _pregame_service.submit_wheel_duel_lineup(player_id, ordered_character_ids)


## 驱动车轮战内置AI完成当前抓将或阵容确认；AI仍通过标准PlayerAction入口接受完整权威校验。
func _drive_ai_wheel_duel_selection() -> void:
	_pregame_service._drive_ai_wheel_duel_selection()


## 使用一张换将卡替换本人当前选将框中的指定普通候选；规则服务负责次数、锁定候选与随机池校验。
func replace_character_candidate(player_id: int, character_id: String) -> bool:
	if state == null or state.game_over or state.current_phase != "character_selection" or character_selection == null:
		return _reject("当前不在选将阶段。")
	# 换将服务错误；失败不会消耗次数或改变候选，仍重发当前私有状态供界面恢复按钮。
	var replacement_error: String = character_selection.replace_candidate(player_id, character_id)
	if not replacement_error.is_empty():
		_emit_state()
		return _reject(replacement_error)
	state.action_sequence += 1
	state.random_history.append({"kind":"character_candidate_replacement", "player_id":player_id, "replaced_character_id":character_id, "candidates":character_selection.get_candidates(player_id), "remaining":character_selection.get_replacement_cards_remaining(player_id)})
	_emit_state()
	return true


## 预览自选模式中的座次与身份改动；玩家尚未确认武将时即时重排角色，但保留仍为领袖的首次公开武将。
func preview_custom_assignment(player_id: int, seat_number: int, identity: String) -> bool:
	if state == null or state.game_over or state.current_phase != "character_selection" or character_selection == null:
		return _reject("当前不在自选座次与身份阶段。")
	if ai_coordinator.is_ai_controlled(player_id):
		return _reject("AI 不会提交自选座次与身份预览。")
	# 服务校验结果；预览不会写入最终名额，但会与已确认结果及其他玩家主动预览保持互斥。
	var preview_error: String = character_selection.preview_custom_assignment(player_id, seat_number, identity)
	if not preview_error.is_empty():
		_emit_state()
		return _reject(preview_error)
	_apply_custom_assignment_preview()
	state.action_sequence += 1
	state.random_history.append({"kind":"custom_assignment_preview", "player_id":player_id, "seat_number":character_selection.get_preview_seat_number(player_id), "identity":character_selection.get_preview_identity(player_id)})
	_emit_state()
	return true


## 判断换将过渡中的操作是否属于当前机缘流程；请求类型、选择者、请求ID和上下文必须全部匹配。
func _is_conquest_replacement_opportunity_action_allowed(action: PlayerAction) -> bool:
	if action == null:
		return false
	if action.action_type == "choose_opportunity":
		return true
	if action.action_type not in ["choose_cards", "choice_response"]:
		return false
	if _pending_card_choice.is_empty():
		return false
	# 换将过渡期内唯一合法的普通提交：与当前权威待办完全匹配的选择动作。
	# 机缘效果通过通用规则入口（获得装备、区域选牌等）嵌套创建的标准选择不带opportunity_前缀，同样必须放行；
	# 只按kind前缀过滤曾把这类嵌套选择全部拒绝，与结算管线的过渡门控形成循环等待并确认为对局死锁。
	# 旧回合遗留请求在过渡开始前已经清空或完成，请求ID与选择者的双重匹配足以阻挡任何过期或伪造提交。
	return action.actor_id == int(_pending_card_choice.get("chooser_id", -1)) \
		and int(action.payload.get("request_id", -1)) == int(_pending_card_choice.get("request_id", -2))


## 接受来自人类、AI 或网络的统一行为指令；返回是否通过规则校验并执行。
## submitter_player_id 表示本次提交的动作提供者稳定ID；小于0时按本机协议身份解析（全部界面与AI路径都走该默认值）。
## 显式传入只用于两种场景：①网络入口已由 peer 反查出真实提供者；②自动化测试需要模拟“被操控者本人提交”。
## 它**不改变**动作的 actor 归属：actor_id 仍然是动作执行者，本参数只参与输入锁定与授权判定。
func submit_action(action: PlayerAction, submitter_player_id: int = -1) -> bool:
	return _action_submission_service.submit_action(action, submitter_player_id)


## 返回指定玩家是否已进入托管；该查询只读取权威状态，供动作权限与测试使用。
func is_player_auto_managed(player_id: int) -> bool:
	return _action_submission_service.is_player_auto_managed(player_id)


## 应用玩家托管状态并接入已有基础 AI；该函数只由已验证的手动开关或 LAN 掉线回调调用。
func _set_player_auto_management(player_id: int, enabled: bool, offline: bool) -> void:
	_action_submission_service._set_player_auto_management(player_id, enabled, offline)


## 把仍在等待该玩家的选择重新交给真人界面；取消手动托管后不需要重新创建规则请求。
func _republish_manual_player_choice(player_id: int) -> void:
	_action_submission_service._republish_manual_player_choice(player_id)


## 返回玩家当前是否为托管状态；内部入口统一处理空状态与不存在玩家，避免调用点直接持有 PlayerState。
func _is_player_auto_managed(player_id: int) -> bool:
	return _action_submission_service._is_player_auto_managed(player_id)


## 让 AI 通过标准动作入口提交，并在调用栈内短暂登记来源；托管权限不会暴露给 UI 或网络封包。
func _submit_ai_action(action: PlayerAction) -> bool:
	return _action_submission_service._submit_ai_action(action)


## 返回当前玩家可执行的全部基础动作，供 AI 决策与 UI 辅助使用。
func get_legal_actions(player_id: int) -> Array[Dictionary]:
	# 合法动作结果；每项均可直接转换为 PlayerAction。
	var result: Array[Dictionary] = []
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "play":
		return result
	# 当前玩家状态；其手牌决定所有使用牌与重铸候选。
	var player: PlayerState = state.get_player(player_id)
	for card: CardInstance in player.get_playable_cards():
		# 当前卡牌定义；用于目标模式与 AI 展示字段。
		var definition: Dictionary = GameDatabase.get_card(card.definition_id)
		# 当前卡牌目标模式；决定候选目标组合的生成方式。
		var target_mode: String = str(definition.get("target_mode", ""))
		if target_mode == "response_only":
			continue
		if bool(definition.get("recast", false)) and card.zone == "hand":
			result.append({"action_type":"recast_card", "actor_id":player_id, "card_uid":card.uid, "target_ids":[], "card_definition_id":card.definition_id})
		# 当前卡牌源码；复杂多目标组合可在自身文件追加完整动作并接管默认枚举。
		var source_definition: CardDefinition = GameDatabase.get_card_definition(card.definition_id)
		if source_definition != null and source_definition.append_play_phase_card_actions(self, player_id, card, result):
			continue
		if target_mode == "all_players" or target_mode == "all_others":
			_append_if_legal(result, player_id, card, [])
			continue
		# 当前卡牌所有单目标候选；铁索连环当前基础 AI 先使用单目标形式。
		var legal_targets: Array[int] = card_rules.list_legal_targets(player_id, card)
		for target_id: int in legal_targets:
			_append_if_legal(result, player_id, card, [target_id])
	# 装备主动动作；每件当前装备自行向统一结果追加 AI 可执行动作。
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；定义缺失时安全跳过。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null:
			equipment_definition.append_play_phase_actions(self, player_id, equipment_card, result)
	# 武将技能动作；每个运行时技能实例自行判断阶段、次数、资源和目标组合。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；样例或纯被动技能默认不会追加动作。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null or not skill.can_use_effect():
			continue
		# 本实例追加动作的起始下标；只改写本实例刚追加的那一段，不触碰其他技能或卡牌的动作。
		var appended_start_index: int = result.size()
		skill.append_play_phase_actions(result)
		# 统一把本实例追加的技能动作标识改写为**实例键**。
		# 内容技能文件仍按 get_id()（技能ID）书写动作，无需逐个文件改动；首实例的实例键就是技能ID，
		# 因此单实例场景下这里写入的值与技能ID完全相同，既有 AI 与测试断言不受影响。
		# 同名技能的第二份实例由此获得可区分的标识：AI 能各自评分，_is_play_action_represented_by_choice
		# 也能把它精确对应到请求下发的 button_ids 中的那一项。
		var instance_key: String = skill.get_instance_key()
		var base_skill_id: String = skill.get_id()
		if instance_key == base_skill_id:
			continue
		for action_index: int in range(appended_start_index, result.size()):
			# 当前追加动作；只有技能动作需要改写，卡牌动作不会出现在这一段里。
			var appended_action: Dictionary = result[action_index]
			if str(appended_action.get("action_type", "")) != "use_skill":
				continue
			# 当前动作负载副本；保留技能追加的其他可序列化参数，只替换技能标识。
			var appended_payload: Dictionary = (appended_action.get("payload", {}) as Dictionary).duplicate(true)
			# 只改写确实属于本技能的负载，技能追加的嵌套结构保持原样。
			if str(appended_payload.get("skill_id", base_skill_id)) != base_skill_id:
				continue
			appended_payload["skill_id"] = instance_key
			appended_action["payload"] = appended_payload
			appended_action["skill_id"] = instance_key
	return result


## 返回指定卡牌与当前目标顺序的只读交互预览，供 UI 展示合法目标、步骤提示与确认状态。
func get_card_use_preview(player_id: int, card_uid: int, selected_target_ids: Array[int] = []) -> Dictionary:
	if network_gateway != null and network_gateway.is_lan_client():
		return _get_remote_card_use_preview(player_id, card_uid, selected_target_ids)
	# 预览默认结果；任何不可操作状态都会返回明确原因且不暴露权威对象引用。
	var result: Dictionary = {
		"card_found": false,
		"can_submit": false,
		"validation_error": "当前卡牌不可用。",
		"legal_target_ids": [],
		"normalized_target_ids": [],
		"target_mode": "",
		"min_targets": 0,
		"max_targets": 0,
		"description": "",
	}
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "play":
		return result
	# 行动玩家状态；只用于查找其手牌或木牛“粮”。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return result
	# 指定实体牌；UI 始终使用稳定 UID，不依赖手牌数组位置。
	var card: CardInstance = player.find_playable_card(card_uid)
	if card == null:
		return result
	# 卡牌定义；预览只返回界面需要的基础元数据。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 当前目标模式；用于 UI 决定是否自动选择自己或由核心展开全体目标。
	var target_mode: String = str(definition.get("target_mode", ""))
	# 规范化目标；全体目标牌由规则服务按存活座次自动展开。
	var normalized_targets: Array[int] = card_rules.normalize_targets(player_id, card, selected_target_ids)
	# 玩家提交目标的校验快照；必须在技能改写之前留存。
	# 目标改写由技能在整牌时机自动施加，可能改变目标数量（【支离】把“唯一目标的【杀】”改写为原目标的相邻角色，
	# 三人及以上局面会变成两名目标），这类改写不是玩家做出的选择，也不改变“玩家选择本身是否合法”。
	# 若用改写后的目标去校验，单目标【杀】会因超出 max_targets=1 被判为“目标数量不符合卡牌规则”，
	# 使确认按钮永久不可点击；而真实提交路径 _prevalidate_play_action 校验的正是改写前的目标，
	# 因此预览必须与提交路径使用同一份目标，才能保证预览与结算口径完全一致。
	var submitted_targets: Array[int] = normalized_targets.duplicate()
	# 技能目标改写预览；【支离】等技能会在整牌时机把目标整体改写，此处让界面提前看到真实目标。
	# 预览与真实结算使用同一份判定条件；被改写掉的原目标不再是本牌目标，因此不再显示其目标指示。
	normalized_targets = preview_skill_card_use_targets(player_id, definition, normalized_targets)
	# 当前完整组合的规则校验结果；空字符串表示确认按钮可以提交。
	var validation_error: String = card_rules.validate_use(player_id, card, submitted_targets)
	# 下一步合法候选目标；候选会结合已有目标顺序验证当前卡牌的完整目标组合。
	var legal_target_ids: Array[int] = []
	for candidate: PlayerState in state.players:
		if not candidate.alive or selected_target_ids.has(candidate.player_id):
			continue
		# 候选目标顺序；把当前候选追加到已有选择末尾以保留顺序语义。
		var candidate_targets: Array[int] = selected_target_ids.duplicate()
		candidate_targets.append(candidate.player_id)
		# 候选完整校验结果；达到最少目标数后可直接使用完整校验。
		var candidate_error: String = card_rules.validate_use(player_id, card, candidate_targets)
		if candidate_error.is_empty():
			legal_target_ids.append(candidate.player_id)
			continue
		# 部分目标允许继续选择；单目标合法性由服务查询，双目标牌首目标也由该查询覆盖。
		if selected_target_ids.is_empty() and card_rules.list_legal_targets(player_id, card).has(candidate.player_id):
			legal_target_ids.append(candidate.player_id)
	result["card_found"] = true
	result["can_submit"] = validation_error.is_empty()
	result["validation_error"] = validation_error
	result["legal_target_ids"] = legal_target_ids
	result["normalized_target_ids"] = normalized_targets
	result["target_mode"] = target_mode
	result["min_targets"] = int(definition.get("min_targets", 0))
	result["max_targets"] = card_rules.get_maximum_target_count(player_id, card)
	result["description"] = str(definition.get("description", ""))
	return result


## 返回任意出牌阶段主动装备的只读交互预览；具体字段由对应装备文件生成。
func get_equipment_action_preview(player_id: int, equipment_uid: int, payload: Dictionary, selected_target_ids: Array[int] = []) -> Dictionary:
	if network_gateway != null and network_gateway.is_lan_client():
		return _get_remote_equipment_action_preview(player_id, equipment_uid, payload, selected_target_ids)
	if state == null:
		return {}
	# 当前武器实体；兼容 UI 入口只负责按 UID 定位装备源码。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return {}
	# 当前装备实体；按 UID 遍历全部槽位，支持武器、防具和宝物主动动作。
	var equipment_card: CardInstance
	for equipment_variant: Variant in player.equipment.values():
		var candidate: CardInstance = equipment_variant as CardInstance
		if candidate.uid == equipment_uid:
			equipment_card = candidate
			break
	if equipment_card == null:
		return {}
	# 当前武器定义；具体材料、目标和说明全部由装备文件提供。
	var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
	if equipment_definition == null:
		return {}
	return equipment_definition.get_play_phase_action_preview(self, player_id, equipment_uid, payload, selected_target_ids)


## 返回当前出牌阶段可以直接点击发动的装备实体 UID；结果只供界面候选位移和 chooseToUse 请求使用。
func get_play_phase_equipment_action_uids(player_id: int) -> Array[int]:
	# 可点击装备结果；装备条件不满足时保持空数组。
	var result: Array[int] = []
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "play":
		return result
	# 当前玩家；每件装备自行检查手牌、次数、目标与其他发动条件。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return result
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；可用性钩子为 true 时进入界面候选。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null and equipment_definition.is_play_phase_action_available(self, player_id, equipment_card):
			result.append(equipment_card.uid)
	return result


## 按动作类型查找当前玩家装备区中声明该主动动作的唯一卡牌定义。
func _get_play_phase_equipment_action_definition(player_id: int, action_type: String) -> CardDefinition:
	if action_type.is_empty():
		return null
	# 当前玩家；不存在时没有装备主动动作。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return null
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；动作类型由其源码定义声明。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null and equipment_definition.get_play_phase_action_types().has(action_type):
			return equipment_definition
	return null


## 按主动动作类型返回当前玩家用于进入chooseToUse的装备实体UID；材料牌只属于装备的后续专用选择，不能替代该入口。
func _get_play_phase_equipment_action_uid(player_id: int, action_type: String) -> int:
	if action_type.is_empty():
		return -1
	# 当前玩家；不存在时没有可用于提交请求的装备入口。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null:
		return -1
	# 当前玩家装备遍历项；每个值都应是公开装备区中的实体牌。
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；只有其定义明确声明同一主动动作类型时才返回稳定UID。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		# 当前装备定义；内容文件拥有动作类型，控制器不维护具体装备白名单。
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null and equipment_definition.get_play_phase_action_types().has(action_type):
			return equipment_card.uid
	return -1


## 返回当前是否存在等待玩家或 AI 提交的选择窗口；牌、目标和组合请求都会暂停后续结算。
func has_pending_card_choice() -> bool:
	if network_gateway != null and network_gateway.is_lan_client():
		# 远端当前选择请求；出牌阶段 use 请求属于常驻动作入口，不视为效果结算中的临时选择窗口。
		var remote_choice: Dictionary = _remote_snapshot.get("current_choice_request", {}) as Dictionary
		return not remote_choice.is_empty() and int(remote_choice.get("actor_id", -1)) == local_human_player_id and str(remote_choice.get("choice_type", "")) != "use"
	return not _pending_card_choice.is_empty() or not _pending_negation_choices.is_empty()


## 返回出牌阶段是否仍有未完成的交互结算；包含临时选择与会创建下一段选择的技能流程间隔，避免星落等多步技能在弹窗间隔空窗期误开 chooseToUse。
func has_pending_play_interaction() -> bool:
	if has_pending_card_choice():
		return true
	# 连续虚拟用牌等技能后续队列仍属于当前主动技能；队列排空前不得提前重建普通chooseToUse。
	if _has_blocking_deferred_skill_settlement():
		return true
	# 仅技能多步选牌间隔阻塞出牌窗口恢复；response_prompt 与 phase_transition 有各自恢复路径，不得因残留计时器卡住 chooseToUse。
	return game_flow_pacer != null and game_flow_pacer.has_pending_skill_interval()


## 判断延后结算队列是否真的阻塞当前出牌阶段的交互恢复；纯查询，不修改任何队列。
##
## 存在活动独立额外出牌阶段、且栈顶父序列正在等待该子阶段时，**归属外层序列**的延后条目
## （`registered_play_phase_id = -1`，或属于其他子阶段实例）在该子阶段内不可能被消费：
## 统一结算管线被“父序列等待子阶段”的屏障挡住，这些条目只能等子阶段结束，
## 而子阶段本身又要等出牌窗口与AI驱动恢复——两者互相等待就是零进展死锁，
## 外部表现恰好与既有“阶段归属”缺陷同形：延后队列恒非空、`has_pending_play_interaction()` 恒为真、
## `chooseToUse` 窗口与AI动作永不恢复（实测触发场景：开局时【风口】在 `gameStart` 登记的父序列条目
## 与【巡礼】在首回合 `phaseBegin` 插入的三段额外阶段同时存在）。
## 因此屏障生效期间只把「归属等于当前子阶段实例」的条目视为阻塞，其余条目继续由管线按原顺序处理。
func _has_blocking_deferred_skill_settlement() -> bool:
	if _deferred_skill_settlements.is_empty():
		return false
	if not _top_sequence_waits_for_child_phase():
		return true
	# 当前活动独立额外出牌阶段实例号；额外摸牌与额外弃牌阶段期间为空，此时不存在需要恢复的出牌窗口。
	var active_phase_id: int = int(_active_independent_play_phase.get("phase_id", -1))
	if active_phase_id < 0:
		return true
	return _has_phase_scoped_deferred_settlement(active_phase_id)


## 在多步技能或流程间隔结束后尝试恢复正式出牌窗口；已有选择、间隔任务或活动 chooseToUse 时安全忽略。
## 活动 chooseToUse 只忽略重复建窗；完整内容结束后仍复核AI驱动，保留原请求ID且不重复广播。
func resume_play_phase_choice() -> void:
	if state == null or state.game_over or state.current_phase != "play":
		return
	# 请求与AI驱动是两份独立的所有权；已有出牌窗口不能代表延后技能结算之后仍有有效AI任务。
	# 同时检查完整内容边界，保证补驱动不会越过尚未结束的原生牌或本阶段规则子内容。
	if has_pending_play_interaction() or _has_current_play_phase_content():
		return
	if not _has_active_play_choice():
		_begin_play_choice(state.current_player_id)
		_emit_state()
	# 无论窗口是保留的还是刚重建的，都在同一个空闲结算出口确认下一次AI行动已经安排。
	_ensure_ai_progress_after_resolution()


## 返回开发者调试效果队列实例；首次访问时以本控制器为宿主创建，保证任何调用点都不会拿到空引用。
func _get_developer_effects() -> DeveloperEffectService:
	if _developer_effects == null:
		_developer_effects = DeveloperEffectService.new(self)
	return _developer_effects


## 提交一条开发者调试效果请求；离线特权表面，联机模式下由调用方保证不可达。
## 请求只入队，真正的执行发生在统一结算管线到达空闲边界时（见 `_run_settlement_pipeline_pass`）。
## 返回 true 表示已受理（可能仍在排队），false 表示未受理（无对局 / 已终局 / 联机中 / 队列已满 / 目标不可用 / 数值非法）。
func request_developer_effect(effect_kind: String, target_player_id: int, amount: int, payload: Dictionary = {}) -> bool:
	if state == null or state.game_over:
		return false
	# 开发者菜单是离线特权表面；联机（含房主）一律拒绝，与 docs/内容制作指南.md 的离线多角色控制口径一致。
	# 界面入口的显隐已做过一次判定，这里再做一次纵深防御，保证即使有调用方绕过界面也无法在联机中触发。
	if network_gateway != null and network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		return false
	if not _get_developer_effects().enqueue(effect_kind, target_player_id, amount, state.match_id, payload):
		return false
	# 与 defer_skill_settlement() 同构：已在管线内时当前 while 会自然取下一项；否则登记唯一延后唤醒。
	# 这一句是「对局静止时点击也能生效」的唯一保证：管线空闲时没有任何人在跑，
	# 若只入队不登记唤醒，条目会一直躺在队列里等到下一次无关的结算推进才被执行。
	# 注意“已在管线内”并不保证当次循环一定能消费到本项——排空可能因为待选请求或独立子阶段提前返回，
	# 且管线入口会作废旧唤醒，因此活跃性由 _resume_settlement_pipeline() 末尾的待办复查统一兜底
	# （前提是挂钩 4 已把开发者队列纳入 _has_unresolved_settlement_work()）。
	if not _settlement_pipeline_running and not has_pending_card_choice():
		_schedule_settlement_pipeline_resume()
	return true


## 返回当前待执行的开发者效果数量；只读诊断，供界面显示「已排队 N 项」，不暴露队列本体。
func get_developer_effect_pending_count() -> int:
	return _get_developer_effects().pending_count()


## 发布一条开发者效果执行结果；服务只提供纯数据结果，日志与信号统一由控制器发布。
## 日志进入权威战斗记录供回溯，信号供离线调试界面即时显示状态行。
func report_developer_effect_result(result_data: Dictionary) -> void:
	# 可读结果文本；空文本不产生噪音日志。
	var result_text: String = str(result_data.get("text", ""))
	if not result_text.is_empty():
		add_log(result_text)
	developer_effect_resolved.emit(result_data)


## 供技能流程间隔到期后重新进入统一结算管线；已有选择、判定或终局时内部入口会安全忽略。
func resume_settlement_pipeline() -> void:
	_resume_settlement_pipeline()
	if event_scheduler != null:
		event_scheduler.drain()


## 登记唯一的延后结算唤醒；多个技能、时机或停滞修复同帧请求时只保留一个call_deferred。
## 唤醒实际通过process_frame跨帧执行；直接接管和离树时释放连接，代次校验作为额外的过期回调保护。
func _schedule_settlement_pipeline_resume() -> void:
	if _settlement_resume_scheduled or state == null or state.game_over or not is_inside_tree():
		return
	_settlement_resume_scheduled = true
	_settlement_resume_generation += 1
	# 本次延后唤醒捕获的对局代次；重开或拆除后与当前值不等时直接失效。
	var resume_generation: int = _settlement_resume_generation
	_settlement_resume_callback = _run_scheduled_settlement_pipeline_resume.bind(resume_generation)
	get_tree().process_frame.connect(_settlement_resume_callback, CONNECT_ONE_SHOT)


## 执行已登记的延后结算唤醒；只有代次一致的唯一任务能重新进入管线。
func _run_scheduled_settlement_pipeline_resume(resume_generation: int) -> void:
	if resume_generation != _settlement_resume_generation:
		return
	_invalidate_scheduled_settlement_resume()
	_resume_settlement_pipeline()
	# 回合边界在结算管线排空前被暂缓时，排空后重新尝试同一边界；不创建新的回合或出牌窗口。
	if _pending_conquest_boundary_player_id >= 0 and _conquest_temporary_exit_requested:
		var boundary_player_id: int = _pending_conquest_boundary_player_id
		if _try_capture_conquest_temporary_exit(boundary_player_id):
			_pending_conquest_boundary_player_id = -1
		elif _conquest_temporary_exit_requested:
			_schedule_settlement_pipeline_resume()
		else:
			_pending_conquest_boundary_player_id = -1


## 释放当前帧唤醒的信号所有权；显式恢复、重开和离树复用，不能仅清布尔值而留下活动连接。
func _invalidate_scheduled_settlement_resume() -> void:
	if is_inside_tree() and _settlement_resume_callback.is_valid() and get_tree().process_frame.is_connected(_settlement_resume_callback):
		get_tree().process_frame.disconnect(_settlement_resume_callback)
	_settlement_resume_callback = Callable()
	_settlement_resume_generation += 1
	_settlement_resume_scheduled = false


## 节点离树后不再拥有对局帧唤醒；避免被释放的控制器留下绑定方法的延迟连接。
func _exit_tree() -> void:
	_invalidate_scheduled_settlement_resume()


## 使全部旧延后唤醒失效并重置技能续结算诊断；重新开局、放弃对局与半成品回滚共用。
func _reset_settlement_runtime_guard() -> void:
	_rule_sequences.clear()
	_sequence_runtime.executing.clear()
	_active_rule_timing_events.clear()
	_invalidate_scheduled_settlement_resume()
	_settlement_pipeline_running = false
	_next_skill_settlement_id = 1
	_active_skill_settlement_key = ""
	_active_skill_settlement_visits.clear()
	_active_skill_settlement_chain_steps = 0
	_active_rule_continuation_key = ""
	_active_rule_continuation_visits.clear()
	_active_rule_continuation_chain_steps = 0
	_last_settlement_fault.clear()
	_settlement_fault_count = 0


## 返回最近一次统一结算局部熔断摘要；返回值为深拷贝，调试器不能改写真实运行时。
func get_last_settlement_fault() -> Dictionary:
	return _last_settlement_fault.duplicate(true)


## 返回本局统一结算局部熔断次数；该数值会纳入停滞指纹，但不参与玩法计算。
func get_settlement_fault_count() -> int:
	return _settlement_fault_count


## 记录一次统一结算局部熔断；详情合并当前阶段、队列与故障序号后发送只读信号。
func _record_settlement_fault(reason: String, details: Dictionary = {}) -> void:
	_settlement_fault_count += 1
	# 故障摘要；基础字段先建立，业务详情只能追加稳定可序列化数据。
	var fault_data: Dictionary = {
		"reason":reason,
		"fault_count":_settlement_fault_count,
		"phase":state.current_phase if state != null else "",
		"current_player_id":state.current_player_id if state != null else -1,
		"deferred_skill_settlement_count":_deferred_skill_settlements.size(),
		"rule_continuation_count":_rule_continuations.size(),
		"trigger_dispatch_count":trigger_manager.get_deferred_dispatch_count() if trigger_manager != null else 0,
	}
	for detail_key_variant: Variant in details.keys():
		# 当前详情键；统一转为字符串，保证网络、回放与JSON诊断具有相同形态。
		var detail_key: String = str(detail_key_variant)
		fault_data[detail_key] = details[detail_key_variant]
	_last_settlement_fault = fault_data.duplicate(true)
	settlement_faulted.emit(fault_data.duplicate(true))
	add_log("【流程保护】已终止异常结算步骤（%s），对局继续运行。" % reason)


## 取消指定请求的延时响应提示任务；请求已提交、中断或关闭后必须立即释放，否则 GameFlowPacer 残留任务会让 has_pending_play_interaction 误判为仍在交互中。
func _cancel_paced_response_prompt(request_id: int) -> void:
	if request_id < 0 or game_flow_pacer == null:
		return
	game_flow_pacer.cancel("response_prompt:%d" % request_id)


## 按独立出牌阶段身份判断未完成内容；外层父内容不能阻止其插入的子阶段，但本阶段父牌必须完整排空。
func _has_current_play_phase_content() -> bool:
	# 当前独立出牌阶段身份；标准阶段为-1，与规则内容创建时使用同一口径。
	var phase_id: int = int(_active_independent_play_phase.get("phase_id", -1))
	# 未完成的原生用牌；其规则内容可能暂时已空，不能据此提前重建普通出牌请求。
	for card_context: Dictionary in _card_use_contexts.values():
		if int(card_context.get("enclosing_play_phase_id", -1)) == phase_id:
			return true
	# 当前阶段自己的规则内容；外层等待独立阶段的序列保留原阶段身份，不能与子阶段互等。
	for sequence: RuleStepSequence in _rule_sequences.values():
		if sequence.enclosing_play_phase_id == phase_id:
			return true
	# 当前动作登记的模式后继仍属于该阶段；父牌刚归档时也不能在转场前抢开chooseToUse。
	for continuation: Dictionary in _rule_continuations.to_array():
		if (continuation.get("context", {}) as Dictionary).has("after_native_event_id") and int((continuation.context as Dictionary).get("enclosing_play_phase_id", -1)) == phase_id:
			return true
	if not _top_sequence_waits_for_child_phase():
		return not _queued_equipment_triggers.is_empty() or (trigger_manager != null and trigger_manager.has_deferred_dispatches())
	return false


## 为当前角色创建可持续的 chooseToUse 请求；普通牌候选只包含可直接使用或重铸的实体，技能与装备材料由对应入口另行开放。
func _begin_play_choice(player_id: int, phase_entry: bool = false) -> void:
	if state == null or state.game_over or state.current_phase != "play" or state.current_player_id != player_id:
		return
	if _has_active_play_choice():
		return
	if not phase_entry and _has_current_play_phase_content():
		return
	# 已预约临时退出时，出牌询问重建点就是“每次操作结算完成后”的最近空闲存档点；
	# 捕获成功后本窗口不再创建，界面层随即保存退出，恢复时会重新建立等价询问。
	if _try_capture_conquest_temporary_exit_at_play_idle():
		return
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return
	# 出牌选择时机数据；主动入口同时包含阶段主动和用牌询问，技能命中任意一个即可加入候选。
	var timing_data: Dictionary = {"phase":"play", "active_entries":["phaseUse", "chooseToUse"]}
	# 使用牌选择前事件；取消表示本次不再建立选择窗口并直接结束当前出牌阶段。
	var before_event: RuleEvent = _emit_rule_timing("chooseToUseBefore", player_id, player_id, -1, timing_data)
	if before_event != null and (before_event.cancelled or before_event.neutralized):
		_end_play_phase(player_id)
		return
	# 持续出牌请求事件；挂到运行时当前根，缓存根ID可能因reset失效。
	var event: GameEvent = event_scheduler.create_event("chooseToUse", "choice", [], {"player_id":player_id, "phase":"play"}, event_scheduler.root_event_id)
	event.player_id = player_id
	# 使用牌选择开始事件；在 ChoiceRequest 登记前派发，触发器可阻止本次窗口但不能伪造候选。
	var begin_event: RuleEvent = _emit_rule_timing("chooseToUseBegin", player_id, player_id, -1, timing_data, event.event_id)
	if begin_event != null and (begin_event.cancelled or begin_event.neutralized):
		event.cancel("choose_to_use_cancelled")
		_end_play_phase(player_id)
		return
	var request: ChoiceRequest = ChoiceRequest.new(event.event_id, player_id, "use", "请选择要使用的牌或结束出牌阶段")
	request.min_count = 0
	request.max_count = 1
	request.can_cancel = true
	request.forced = false
	# 当前完整合法动作；具体装备和技能动作名全部由内容源码追加。
	var legal_actions: Array[Dictionary] = get_legal_actions(player_id)
	# 当前动作类型集合；结束出牌始终可用，其他类型从合法动作动态去重。
	var action_types: Array[String] = ["end_play"]
	for legal_action: Dictionary in legal_actions:
		var action_type: String = str(legal_action.get("action_type", ""))
		if not action_type.is_empty() and not action_types.has(action_type):
			action_types.append(action_type)
	# 当前两个主动入口的合法技能；请求只公开实例键，实际发动仍由 can_activate_skill 与 activate_skill 复核。
	# 这里使用实例键而非技能ID：同名技能的多份实例必须各自成为一个按钮，否则第二份实例永远点不到。
	# 字段名沿用 active_skill_ids 保持不变，以免破坏局域网请求与界面既有的读取约定。
	var active_skill_ids: Array[String] = get_active_skill_keys(player_id, "phaseUse", timing_data)
	for choose_to_use_skill_id: String in get_active_skill_keys(player_id, "chooseToUse", timing_data):
		if not active_skill_ids.has(choose_to_use_skill_id):
			active_skill_ids.append(choose_to_use_skill_id)
	request.base_context = {"phase":"play", "action_types":action_types, "active_entries":["phaseUse", "chooseToUse"], "active_skill_ids":active_skill_ids}
	request.active_context = request.base_context.duplicate(true)
	request.button_ids = active_skill_ids.duplicate()
	for legal_action: Dictionary in legal_actions:
		# 当前动作类型；只有普通用牌与重铸能让动作自身的card_uid成为可直接点击手牌，技能或装备材料必须等待对应入口选中后再点亮。
		var candidate_action_type: String = str(legal_action.get("action_type", ""))
		if candidate_action_type not in ["use_card", "recast_card"]:
			continue
		# 当前可直接点击实体UID；同一张牌的多个目标动作只登记一次。
		var candidate_uid: int = int(legal_action.get("card_uid", -1))
		if candidate_uid >= 0 and not request.card_ids.has(candidate_uid):
			request.card_ids.append(candidate_uid)
	# 出牌请求允许提交的目标玩家；具体牌的数量、距离与组合语义仍由动作预校验和 CardRuleService 权威复核。
	for target_player: PlayerState in state.players:
		if target_player.alive and not target_player.out_of_game:
			request.target_ids.append(target_player.player_id)
	for equipment_uid: int in get_play_phase_equipment_action_uids(player_id):
		if not request.card_ids.has(equipment_uid):
			request.card_ids.append(equipment_uid)
	if event_scheduler.request_choice(request) == null:
		return
	_play_choice_request_id = request.request_id
	_play_choice_event_id = event.event_id
	_play_choice_actor_id = player_id
	_play_choice_match_id = state.match_id
	# 出牌选择是 phaseUse 下的真实等待事件；长期根事件保持开放时由此把请求压入调度栈。
	event_scheduler.drain()


## 返回当前 chooseToUse 是否仍是本局、本回合的活动请求；旧对局请求不会阻塞规则测试或新开局。
func _has_active_play_choice() -> bool:
	if _play_choice_request_id < 0 or state == null or _play_choice_match_id != state.match_id or _play_choice_actor_id != state.current_player_id:
		return false
	return event_scheduler.has_pending_choice(_play_choice_request_id, _play_choice_event_id)


## 返回当前活动chooseToUse的只读请求快照；请求已经结束或不属于当前记录时返回空字典。
func _get_active_play_choice_snapshot() -> Dictionary:
	if not _has_active_play_choice():
		return {}
	# 当前待处理请求快照；只返回与控制器记录的请求ID和事件ID同时一致的一项。
	return event_scheduler.get_choice_snapshot(_play_choice_request_id, _play_choice_event_id)


## 判断一条最新合法动作能否由既有chooseToUse快照表达；技能、普通牌与装备分别校验各自独立入口。
func _is_play_action_represented_by_choice(action: Dictionary, request_snapshot: Dictionary) -> bool:
	# 当前动作类型；结束阶段不需要牌或技能候选即可提交取消响应。
	var action_type: String = str(action.get("action_type", ""))
	if action_type == "end_play":
		return true
	if action_type == "use_skill":
		# 当前技能ID；优先读取标准负载，兼容合法动作顶层保留的索引字段。
		var skill_payload: Dictionary = action.get("payload", {}) as Dictionary
		# 当前技能稳定ID；必须已经登记为请求按钮候选。
		var skill_id: String = str(skill_payload.get("skill_id", action.get("skill_id", "")))
		return not skill_id.is_empty() and (request_snapshot.get("button_ids", []) as Array).has(skill_id)
	# 当前装备入口UID；木牛等动作的card_uid是材料牌，因此必须反查装备本体。
	var equipment_uid: int = _get_play_phase_equipment_action_uid(int(action.get("actor_id", -1)), action_type)
	if equipment_uid >= 0:
		return (request_snapshot.get("card_ids", []) as Array).has(equipment_uid)
	if action_type in ["use_card", "recast_card"]:
		return (request_snapshot.get("card_ids", []) as Array).has(int(action.get("card_uid", -1)))
	return false


## AI决策前重建已经落后于动态合法动作的chooseToUse快照；返回true表示本次确实完成了一次无副作用刷新。
func _refresh_stale_ai_play_choice(player_id: int, legal_actions: Array[Dictionary]) -> bool:
	if state == null or state.current_player_id != player_id or not _has_active_play_choice():
		return false
	# 当前活动请求快照；只读比较候选，不修改请求内部选择状态。
	var request_snapshot: Dictionary = _get_active_play_choice_snapshot()
	if request_snapshot.is_empty():
		return false
	# 当前最新合法动作；任何一项缺少请求入口都说明整个快照已经落后。
	for legal_action: Dictionary in legal_actions:
		if _is_play_action_represented_by_choice(legal_action, request_snapshot):
			continue
		# 旧请求只由系统取消，不执行结束出牌阶段；新请求立即按最新技能、装备与普通牌候选重新生成。
		_cancel_active_play_choice("refresh_stale_ai_play_choice")
		_begin_play_choice(player_id)
		return true
	return false


## 把现有 UI/AI 高层动作转换为当前 chooseToUse 的标准 ChoiceResponse，并交给事件运行时校验。
func _submit_play_choice_response(action: PlayerAction) -> bool:
	if not _has_active_play_choice():
		# 无 match_id 的纯规则测试直接调用控制器公开接口时，不强制依赖场景级出牌请求。
		return state.match_id.is_empty()
	var response: ChoiceResponse = ChoiceResponse.new(_play_choice_request_id, _play_choice_event_id, action.actor_id, action.action_type != "end_play")
	if action.action_type == "use_skill":
		response.button_ids = [str(action.payload.get("skill_id", ""))]
	elif action.action_type != "end_play":
		# 装备主动入口UID；木牛等动作把card_uid用于材料牌，chooseToUse实际消费的始终是此前点亮的装备本体。
		var equipment_uid: int = _get_play_phase_equipment_action_uid(action.actor_id, action.action_type)
		response.card_ids = [equipment_uid if equipment_uid >= 0 else action.card_uid]
	response.target_ids = action.target_ids.duplicate()
	response.client_sequence = action.client_sequence
	response.source = "ai" if ai_coordinator.is_ai_controlled(action.actor_id) else ("network" if network_gateway.mode != NetworkGateway.Mode.OFFLINE else "local")
	if not event_scheduler.submit_choice(response):
		return _reject("当前出牌选择已经失效或所选卡牌不合法。")
	_emit_rule_timing("chooseToUseAfter", action.actor_id, action.actor_id, -1, {"confirmed":response.confirmed, "action_type":action.action_type, "card_ids":response.card_ids.duplicate(), "target_ids":response.target_ids.duplicate()}, _play_choice_event_id)
	_play_choice_request_id = -1
	_play_choice_event_id = -1
	_play_choice_actor_id = -1
	_play_choice_match_id = ""
	return true


## 关闭仍属于上一回合的 chooseToUse 请求；换回合、死亡转交和测试强制转交都不能让旧请求继续阻塞根事件栈。
func _cancel_active_play_choice(reason: String) -> void:
	if not _has_active_play_choice():
		return
	# 系统取消响应；空卡牌与 confirmed=false 等价于结束旧选择窗口，但不会执行 end_play 的弃牌和阶段逻辑。
	var response: ChoiceResponse = ChoiceResponse.new(_play_choice_request_id, _play_choice_event_id, _play_choice_actor_id, false)
	response.source = "system:%s" % reason
	event_scheduler.submit_choice(response)
	_play_choice_request_id = -1
	_play_choice_event_id = -1
	_play_choice_actor_id = -1
	_play_choice_match_id = ""


## 在消费 chooseToUse 请求前执行无副作用预校验；失败动作不会关闭玩家当前出牌窗口。
func _prevalidate_play_action(action: PlayerAction) -> String:
	if action.action_type == "end_play":
		return "" if state.current_phase == "play" else "当前不能结束出牌阶段。"
	var actor: PlayerState = state.get_player(action.actor_id)
	if actor == null or state.current_phase != "play":
		return "当前不在可操作的出牌阶段。"
	if action.action_type == "use_card":
		var card: CardInstance = actor.find_playable_card(action.card_uid)
		if card == null:
			return "指定手牌不存在。"
		var normalized_targets: Array[int] = card_rules.normalize_targets(action.actor_id, card, action.target_ids)
		return card_rules.validate_use(action.actor_id, card, normalized_targets)
	if action.action_type == "recast_card":
		var recast_card: CardInstance = actor.find_hand_card(action.card_uid)
		if recast_card == null or not bool(GameDatabase.get_card(recast_card.definition_id).get("recast", false)):
			return "该卡牌当前不能重铸。"
		return ""
	# 装备主动动作定义；具体材料、目标、次数与区域条件由对应装备文件校验。
	var equipment_definition: CardDefinition = _get_play_phase_equipment_action_definition(action.actor_id, action.action_type)
	if equipment_definition != null:
		return equipment_definition.validate_play_phase_action(self, action)
	return "未知行为类型：%s" % action.action_type


## 创建统一选择请求；默认用于选牌，包装接口可通过上下文切换为选目标或牌目标组合。
func request_card_choice(chooser_id: int, title: String, prompt: String, candidates: Array[Dictionary], min_select: int, max_select: int, allow_cancel: bool, context: Dictionary) -> Array[int]:
	return _choice_request_service.request_card_choice(chooser_id, title, prompt, candidates, min_select, max_select, allow_cancel, context)


## 创建单项文字选项请求；选项 ID 参与权威校验，显示标签仅供界面呈现，具体效果由恢复上下文决定。
func request_control_choice(chooser_id: int, title: String, prompt: String, options: Array[Dictionary], allow_cancel: bool = true, context: Dictionary = {}) -> String:
	return _choice_request_service.request_control_choice(chooser_id, title, prompt, options, allow_cancel, context)


## 创建「自由控制项」请求；用于合法答案无法预先枚举的窗口（组合枚举、自由文本牌名）。
##
## 【为什么不能复用 request_control_choice】该入口固定写入 choice_type="control" 并把 options 当作
## 权威白名单（`ChoiceRequest.validate_response` 会用 `control_ids.has(control_id)` 拒绝未登记项）。
## 组合技能有 23 × 24 种合法答案、造牌牌名是任意文本，逐项枚举既不现实也会让每个请求携带数百条无效选项。
## 因此这里改用调用方指定的 choice_type，并把请求标记为 allow_free_control_id，由 `_submit_card_choice`
## 按该类型的结构规则做等价强度的校验（键必须属于本次声明的池、牌名必须通过格式与唯一性校验）。
## options 仅作为界面提示文本使用，**不**参与权威校验，也不写入 control_ids。
func request_free_control_choice(chooser_id: int, title: String, prompt: String, choice_type: String, allow_cancel: bool = true, context: Dictionary = {}) -> String:
	return _choice_request_service.request_free_control_choice(chooser_id, title, prompt, choice_type, allow_cancel, context)


## 从候选键中按权威随机源抽取不重复的若干项；供「默认只展示 2 个候选」这类随机提供项使用。
##
## 【为什么必须走这里】随机结果会改变后续可选内容，直接调用 randi() 会让回放与联机对局无法复现。
## 每一次抽取都独立写入 random_history（kind 由调用方给出，data 里带抽取序号），
## 因此读档重放时按同一顺序重放抽取即可得到同一批候选。
func pick_random_distinct_keys(candidate_keys: Array, count: int, history_kind: String, history_data: Dictionary = {}) -> Array[String]:
	return _choice_request_service.pick_random_distinct_keys(candidate_keys, count, history_kind, history_data)


## 创建目标与文字选项同时提交的复合请求；目标和选项均由同一权威ChoiceResponse复核。
func request_target_control_choice(chooser_id: int, title: String, prompt: String, target_ids: Array[int], options: Array[Dictionary], allow_cancel: bool = true, context: Dictionary = {}) -> Dictionary:
	return _choice_request_service.request_target_control_choice(chooser_id, title, prompt, target_ids, options, allow_cancel, context)


## 发布一条兼容选择请求；响应牌窗口按游戏速度延时显示，其他选牌与目标请求保持立即可操作。
func _publish_card_choice_request(choice_data: Dictionary, paced_response: bool) -> void:
	_choice_request_service._publish_card_choice_request(choice_data, paced_response)


## 发出仍然有效的延时响应提示；请求已提交、取消或重开时不显示过期窗口。
func _emit_paced_card_choice_request(request_id: int) -> void:
	_choice_request_service._emit_paced_card_choice_request(request_id)


## 创建统一选目标请求；该接口复用同一事件、暂停、AI、网络与恢复协议，不生成只供技能使用的旁路状态机。
func request_target_choice(chooser_id: int, prompt: String, target_ids: Array[int], min_select: int = 1, max_select: int = 1, allow_cancel: bool = true, context: Dictionary = {}) -> Array[int]:
	return _choice_request_service.request_target_choice(chooser_id, prompt, target_ids, min_select, max_select, allow_cancel, context)


## 创建统一选牌并选目标请求；返回同步测试结果，正式本地、AI或网络流程通过技能 continue_selection 异步恢复。
func request_card_target_choice(chooser_id: int, title: String, prompt: String, candidates: Array[Dictionary], target_ids: Array[int], min_cards: int, max_cards: int, min_targets: int, max_targets: int, allow_cancel: bool, context: Dictionary = {}) -> Dictionary:
	return _choice_request_service.request_card_target_choice(chooser_id, title, prompt, candidates, target_ids, min_cards, max_cards, min_targets, max_targets, allow_cancel, context)


## 写入一份全体观察者可见的公共选牌展示；规则卡牌负责生成牌位与归属，界面只消费序列化副本。
func set_public_card_choice_display(display_data: Dictionary) -> void:
	_choice_request_service.set_public_card_choice_display(display_data)


## 清理指定类型的公共选牌展示；kind 为空时无条件清理，避免旧卡牌结算误关同步创建的新展示。
func clear_public_card_choice_display(kind: String = "") -> void:
	_choice_request_service.clear_public_card_choice_display(kind)


## 安排一条 AI 选牌响应；与普通 AI 出牌共用延迟参数，但使用请求 ID 防止旧窗口在新请求中误提交。
func _schedule_ai_card_choice_response(request_id: int, chooser_id: int) -> void:
	if is_gameplay_paused() or request_id < 0 or _scheduled_ai_choice_request_id == request_id:
		return
	# 当前阶段令牌；重开、换回合或终局后旧响应不会继续提交到新状态。
	var token: int = _ai_drive_token
	_scheduled_ai_choice_request_id = request_id
	_run_ai_card_choice_after_delay(request_id, chooser_id, token)


## 等待设置的响应时间后提交 AI 选择；决策和最终提交仍复用与玩家完全一致的标准动作入口。
func _run_ai_card_choice_after_delay(request_id: int, chooser_id: int, token: int) -> void:
	# AI 计时器不在场景树暂停期间推进；恢复后从剩余等待时间继续，而不是立即补交动作。
	_schedule_ai_response(_resolve_ai_card_choice.bind(request_id, chooser_id, token))


## 计时只表示允许尝试提交；先核对原请求及控制权，过期任务不能接管新窗口。
func _resolve_ai_card_choice(request_id: int, chooser_id: int, token: int) -> void:
	if _scheduled_ai_choice_request_id == request_id:
		_scheduled_ai_choice_request_id = -1
	if is_gameplay_paused() or state == null or state.game_over or _pending_card_choice.is_empty():
		return
	if int(_pending_card_choice.get("request_id", -1)) != request_id or int(_pending_card_choice.get("chooser_id", -1)) != chooser_id or not ai_coordinator.is_ai_controlled(chooser_id):
		return
	if token != _ai_drive_token:
		# 阶段令牌在等待期间被死亡结算、回合切换或额外阶段递增；同一请求仍是当前权威待办时必须按新令牌重排。
		# 静默作废会让该请求永远无人提交（重排入口曾被request_id去重挡回），这是已确认的对局卡死根因。
		_schedule_ai_card_choice_response(request_id, chooser_id)
		return
	# 当前运行时请求；待选快照使用 chooser_id/runtime_event_id 字段，恢复时显式映射到 ChoiceRequest 的 actor_id/event_id 协议。
	var runtime_request: ChoiceRequest = ChoiceRequest.new(int(_pending_card_choice.get("runtime_event_id", -1)), chooser_id, str(_pending_card_choice.get("choice_type", "card")), str(_pending_card_choice.get("prompt", "")))
	# 当前请求稳定 ID；策略生成的 ChoiceResponse 必须携带此 ID，避免迟到响应误命中新窗口。
	runtime_request.request_id = request_id
	runtime_request.min_count = int(_pending_card_choice.get("min_select", 0))
	runtime_request.max_count = int(_pending_card_choice.get("max_select", 1))
	runtime_request.min_card_count = int(_pending_card_choice.get("min_card_select", runtime_request.min_count))
	runtime_request.max_card_count = int(_pending_card_choice.get("max_card_select", runtime_request.max_count))
	runtime_request.min_target_count = int(_pending_card_choice.get("min_target_select", -1))
	runtime_request.max_target_count = int(_pending_card_choice.get("max_target_select", -1))
	for candidate_variant: Variant in _pending_card_choice.get("candidates", []) as Array:
		runtime_request.card_ids.append(int((candidate_variant as Dictionary).get("uid", -1)))
	runtime_request.target_ids = _int_array(_pending_card_choice.get("target_ids", []) as Array)
	for option_variant: Variant in _pending_card_choice.get("control_options", []) as Array:
		runtime_request.control_ids.append(str((option_variant as Dictionary).get("id", "")))
	# 当前请求的合法兼容动作；每项仍会在提交时复核请求序号、候选 UID 和数量。
	var legal_actions: Array[Dictionary] = _build_card_choice_actions(_pending_card_choice)
	# 当前 AI 权威快照；策略只读取快照，不能取得可写的对局状态引用。
	var full_snapshot: Dictionary = state.to_dict(chooser_id, true)
	_append_limited_skill_usage_to_snapshot(full_snapshot)
	# AI 选择结果；空结果或异常结果随后使用同一候选集中的保守回退动作。
	var ai_response: ChoiceResponse = ai_coordinator.request_choice(chooser_id, full_snapshot, runtime_request, _pending_card_choice, legal_actions, get_ai_hand_pressure(chooser_id))
	var action_data: Dictionary = {}
	if ai_response != null:
		# AI 的标准选牌动作；事件 ID 与请求 ID 都由当前运行时请求提供，防止迟到响应进入新窗口。
		var ai_action: PlayerAction = PlayerAction.new("choose_cards", chooser_id)
		ai_action.payload = {"request_id":request_id, "event_id":ai_response.event_id, "selected_card_uids":ai_response.card_ids.duplicate(), "selected_target_ids":ai_response.target_ids.duplicate(), "selected_control_id":ai_response.control_id, "confirmed":ai_response.confirmed}
		action_data = ai_action.to_dict()
	if not action_data.is_empty() and _submit_ai_action(PlayerAction.from_dict(action_data)):
		return
	# 规则回退动作；直接复用合法动作枚举，保证固定牌组、转化技能ID和多维数量约束不会在回退路径丢失。
	var fallback_action_data: Dictionary = _build_ai_choice_fallback_action(_pending_card_choice)
	if not fallback_action_data.is_empty() and _submit_ai_action(PlayerAction.from_dict(fallback_action_data)):
		return
	_handle_failed_ai_choice_submission(request_id, chooser_id)


## 返回当前待办选择在规则层生成的合法兼容动作；空数组表示当前没有可提交的选择窗口。
## 该只读查询供自动化测试与诊断工具在不猜测窗口类型的前提下驱动一个必然合法的选择结果，
## 它只转发现有枚举入口，不新增任何合法性口径，也不写任何状态。
func get_pending_choice_legal_actions() -> Array[Dictionary]:
	if _pending_card_choice.is_empty():
		return [] as Array[Dictionary]
	return _build_card_choice_actions(_pending_card_choice)


## 判断选择请求是否声明弃置自身牌；技能使用 ai_discard_cost，阶段请求兼容既有类型与上下文。
func is_discard_auto_selection_request(choice_request: Dictionary) -> bool:
	# 请求上下文；显式弃牌语义由内容层声明，不依赖提示文字或具体技能名称。
	var context: Dictionary = choice_request.get("context", {}) as Dictionary
	# 请求类型；普通弃牌阶段通过 discard 类型表达，其他旧阶段请求使用稳定 kind。
	var choice_type: String = str(choice_request.get("choice_type", "card"))
	# 请求种类；兼容尚未显式声明 ai_discard_cost 的阶段选择。
	var choice_kind: String = str(context.get("kind", ""))
	return choice_type == "discard" or bool(context.get("ai_discard_cost", false)) or choice_kind in ["discard_phase", "extra_discard_phase", "adjust_hand_size"]


## 为本地弃牌界面的“自动选择”按钮返回补选实体 UID；只读请求与快照，不提交动作、不修改任何状态。
## 该查询接受界面当前展示的请求副本，因此局域网客户端即使没有本机 _pending_card_choice 也能复用同一 AI 牌值排序。
## excluded_uids 是玩家已经点选、必须保留并占用选中位的牌；required_count 是仍需补选的张数。
func get_discard_auto_selection_uids(choice_request: Dictionary, authoritative_snapshot: Dictionary, excluded_uids: Array[int], required_count: int) -> Array[int]:
	if ai_coordinator == null or required_count <= 0:
		return [] as Array[int]
	# 请求选择者；自动选择只服务本地真人，不替其他玩家或 AI 座位决定弃牌。
	var chooser_id: int = int(choice_request.get("chooser_id", -1))
	if chooser_id < 0 or chooser_id != local_human_player_id:
		return [] as Array[int]
	# 只接受明确声明弃牌语义的请求，不把其他选牌误认为弃置。
	if not is_discard_auto_selection_request(choice_request):
		return [] as Array[int]
	# 可补选候选 UID；排除已选牌，避免同一实体重复占用选中位。
	var candidate_uids: Array[int] = []
	for candidate_variant: Variant in choice_request.get("candidates", []) as Array:
		# 当前候选快照；无效 UID 或玩家已选牌不进入 AI 排序。
		var candidate: Dictionary = candidate_variant as Dictionary
		var candidate_uid: int = int(candidate.get("uid", -1))
		if candidate_uid >= 0 and int(candidate.get("owner_id", -1)) == chooser_id and str(candidate.get("zone", "")) in ["hand", "equipment", "wooden_ox"] and not excluded_uids.has(candidate_uid):
			candidate_uids.append(candidate_uid)
	return ai_coordinator.suggest_low_value_card_uids(chooser_id, authoritative_snapshot, candidate_uids, required_count)


## 从规则层合法动作中提交首个可确认结果；成功时返回true，没有可确认动作时为false。
## 仅供自动化测试与诊断使用：它保证提交内容一定来自规则层枚举，避免测试自行拼装负载而误判窗口类型。
## 选择者由内置AI控制时改经内部AI提交通道，因为该座位的操作只能由它的AI提供（回合操控登记同样按此口径锁定）。
func submit_first_legal_pending_choice() -> bool:
	# 当前选择者；无效ID没有可提交对象。
	var chooser_id: int = int(_pending_card_choice.get("chooser_id", -1))
	if chooser_id < 0:
		return false
	# 该座位是否由内置AI控制；决定提交必须走哪一条权限通道。
	var chooser_is_ai: bool = ai_coordinator != null and ai_coordinator.is_ai_controlled(chooser_id)
	for action_data: Dictionary in get_pending_choice_legal_actions():
		# 该合法动作的负载；确认标志位于 payload 内部，与标准 choose_cards 协议一致。
		var payload: Dictionary = action_data.get("payload", {}) as Dictionary
		if not bool(payload.get("confirmed", false)):
			continue
		if chooser_is_ai:
			if _submit_ai_action(PlayerAction.from_dict(action_data)):
				return true
		elif submit_action(PlayerAction.from_dict(action_data)):
			return true
	return false


## 从规则层生成的合法选择中构建保守回退动作；可取消请求优先取消，强制请求选择稳定枚举中的首个确认结果。
func _build_ai_choice_fallback_action(choice_request: Dictionary) -> Dictionary:
	# 当前全部标准合法动作；其中已经包含固定组合、响应转换技能和文字选项所需字段。
	var legal_actions: Array[Dictionary] = _build_card_choice_actions(choice_request)
	if legal_actions.is_empty():
		return {}
	if bool(choice_request.get("allow_cancel", false)):
		for action: Dictionary in legal_actions:
			# 可取消请求的取消动作；异常策略不应在回退路径额外消耗资源。
			var payload: Dictionary = action.get("payload", {}) as Dictionary
			if not bool(payload.get("confirmed", false)):
				return action.duplicate(true)
	return legal_actions[0].duplicate(true)


## 处理AI策略与规则回退均提交失败的请求；有限重试耗尽后只中断该请求，防止永久占用选择暂停令牌。
func _handle_failed_ai_choice_submission(request_id: int, chooser_id: int) -> void:
	if _pending_card_choice.is_empty() or int(_pending_card_choice.get("request_id", -1)) != request_id:
		return
	# 当前请求连续失败次数；初次双重提交失败计为1，后续每次重新决策继续累加。
	var failure_count: int = int(_ai_choice_submit_failures.get(request_id, 0)) + 1
	_ai_choice_submit_failures[request_id] = failure_count
	if failure_count <= max_ai_choice_submit_retries:
		_schedule_ai_card_choice_response(request_id, chooser_id)
		return
	_abort_unresolvable_ai_choice(request_id, "ai_choice_submit_retries_exhausted")


## 中断一条已经无法通过权威入口提交的AI选择并恢复其父流程；正常技能取消与规则失败不得调用本入口。
func _abort_unresolvable_ai_choice(request_id: int, reason: String) -> void:
	if _pending_card_choice.is_empty() or int(_pending_card_choice.get("request_id", -1)) != request_id:
		return
	# 失效请求快照；清理前保存原阶段与业务类型，便于恢复阶段并输出长期诊断信息。
	var failed_choice: Dictionary = _pending_card_choice.duplicate(true)
	var failed_kind: String = str((failed_choice.get("context", {}) as Dictionary).get("kind", "unknown"))
	_cancel_paced_response_prompt(request_id)
	_pending_card_choice.clear()
	_scheduled_ai_choice_request_id = -1
	_ai_choice_submit_failures.erase(request_id)
	state.current_phase = str(failed_choice.get("resume_phase", state.current_phase))
	# 事件调度器只释放本请求的选择令牌；同一父事件中的其他暂停来源仍保持有效。
	event_scheduler.abort_choice(request_id, reason)
	_reject("AI选择连续提交失败，已中断失效请求并恢复流程：%s。" % failed_kind)
	# 被失效选择阻塞的通用续列；各组件只处理自身队列，不在本保护函数内识别具体技能ID。
	# 被失效选择阻塞的所有后续步骤仍经过同一优先级管线，单个请求中断不会改变父事件顺序。
	_resume_settlement_pipeline()
	event_scheduler.drain()
	_emit_state()
	_ensure_ai_progress_after_resolution()


## 所有自动操作和空候选判定使用同一个请求枚举器。提交时仍按当前状态复核。
func _build_card_choice_actions(choice_request: Dictionary) -> Array[Dictionary]:
	return CHOICE_ACTION_BUILDER.new(choice_request, max_ai_choice_combinations).build(get_skill_instance, YINLANG_AI_CANDIDATE_LIMIT)


## 校验并接受统一选择动作；同步 AI 返回给调用栈，人类和网络提交则恢复牌与目标对应的规则上下文。
func _submit_card_choice(action: PlayerAction) -> bool:
	return _choice_submission_service._submit_card_choice(action)


## 派发已完成选择的After窗口；父响应结果等待该窗口及其子选择全部完成。
func _emit_completed_choice_after(sequence: RuleStepSequence, completed_choice: Dictionary, runtime_response: ChoiceResponse) -> void:
	_choice_submission_service._emit_completed_choice_after(sequence, completed_choice, runtime_response)


## 恢复已被权威接受的选择事实；嵌套选择不能覆盖父选择的牌、目标或装备费用槽。
func _continue_completed_choice(_sequence: RuleStepSequence, completed_choice: Dictionary, runtime_response: ChoiceResponse, equipment_material_uids: Array[int], selected_response_skill_id: String) -> void:
	_choice_submission_service._continue_completed_choice(_sequence, completed_choice, runtime_response, equipment_material_uids, selected_response_skill_id)


## 公开添加一条永久语义日志；UI、回放与调试器均可订阅同一信号。
func add_log(message: String) -> void:
	log_added.emit(message)


## 返回日志用角色名“武将名（X号位）”；武将未亮出或缺失时回退显示名。
func format_player_log_name(player_id: int) -> String:
	if state == null:
		return "未知角色"
	return format_player_state_log_name(state.get_player(player_id), player_id)


## 返回日志用角色名；seat 取当前 players 数组顺序（一号位起）。
func format_player_state_log_name(player: PlayerState, fallback_player_id: int = -1) -> String:
	if player == null:
		return "未知角色"
	# 座次序号；players 数组下标+1 与快照 seat_number 一致。
	var seat_number: int = fallback_player_id + 1
	if state != null:
		var seat_index: int = state.players.find(player)
		if seat_index >= 0:
			seat_number = seat_index + 1
	# 座次中文；超出映射时退回阿拉伯数字，保证日志仍可读。
	var seat_text: String = SEAT_NUMBER_CN[seat_number] if seat_number >= 1 and seat_number < SEAT_NUMBER_CN.size() else str(maxi(seat_number, 1))
	# 武将显示名；优先解析 character_id，缺失时用 display_name。
	var character_name: String = GameDatabase.resolve_character_name(player.character_id) if not player.character_id.is_empty() else ""
	if character_name.is_empty() or character_name == player.character_id:
		character_name = player.display_name if not player.display_name.is_empty() else "未知角色"
	return "%s（%s号位）" % [character_name, seat_text]


## 将目标 ID 列表格式化为“甲、乙”日志片段；空列表返回空串。
func format_target_log_names(target_ids: Array) -> String:
	# 已格式化目标名；按声明顺序去重，避免同一目标重复出现。
	var names: Array[String] = []
	for target_variant: Variant in target_ids:
		var target_id: int = int(target_variant)
		if target_id < 0:
			continue
		var target_name: String = format_player_log_name(target_id)
		if not names.has(target_name):
			names.append(target_name)
	if names.is_empty():
		return ""
	return "、".join(names)


## 返回实体牌在日志中的显示文本；含花色与点数，格式如“♠A【杀】”，虚拟牌无花色点数时仅显示【牌名】。
func format_card_log_name(card: CardInstance) -> String:
	if card == null:
		return "【未知牌】"
	# 当前卡牌定义；用于解析当前名称模式。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 牌名主体；统一包在中文方括号内，与历史日志阅读习惯一致。
	# 走实例基础牌名入口：运行时造出的牌在日志里必须报出自己的牌名，而不是被复制牌的原名。
	# 这里刻意不取武器攻击范围后缀——日志的既有格式只写牌名，本行改写后无自定义名的牌仍逐字节不变。
	var card_name_text: String = "【%s】" % GameSettings.resolve_instance_card_name(card.to_dict(), definition)
	# 点数字符串；11至13显示为J、Q、K，1显示为A；无点数的虚拟牌不追加点数。
	var rank_text: String = "" if card.rank <= 0 else str({1:"A", 11:"J", 12:"Q", 13:"K"}.get(card.rank, str(card.rank)))
	# 花色显示文本；仅四花色输出符号，none 或未知花色不追加前缀。
	var suit_text: String = {"spade":"♠", "heart":"♥", "club":"♣", "diamond":"♦"}.get(card.suit, "")
	if suit_text.is_empty() and rank_text.is_empty():
		return card_name_text
	return "%s%s%s" % [suit_text, rank_text, card_name_text]


## 返回技能在公开日志中的中文名称；未知定义不泄露内部稳定ID，以“未知技能”明确表示内容登记异常。
## 参数接受实例键或技能ID：实例键先还原成技能ID再查库，因此同名技能的多份实例在日志中显示同一个技能名。
func format_skill_log_name(skill_id: String) -> String:
	# 技能静态元数据；正式技能均由目录扫描注册并必须提供中文name字段。
	var skill_metadata: Dictionary = GameDatabase.get_skill(SkillDefinition.base_skill_id_of(skill_id))
	# 技能中文名称；空名称与未知ID使用统一可读回退，不把英文配置键显示给玩家。
	var skill_name: String = str(skill_metadata.get("name", "")).strip_edges()
	return skill_name if not skill_name.is_empty() else "未知技能"


## 返回日志中的规则原因；技能与卡牌稳定ID解析为中文显示名，普通中文原因保持原文。
func format_log_reason(reason: String) -> String:
	if reason.is_empty():
		return "规则效果"
	# 技能元数据；命中时优先按中文技能名称格式化，避免公开日志出现内部英文ID。
	# 同样按技能ID查库：规则原因里可能出现实例键，直接查库会漏命中而把英文键暴露给玩家。
	var skill_metadata: Dictionary = GameDatabase.get_skill(SkillDefinition.base_skill_id_of(reason))
	if not skill_metadata.is_empty():
		return "【%s】" % format_skill_log_name(reason)
	# 卡牌元数据；以卡牌ID作为原因的通用端口同样转换为当前名称模式下的牌名。
	var card_metadata: Dictionary = GameDatabase.get_card(reason)
	if not card_metadata.is_empty():
		return format_card_definition_log_name(reason)
	return reason


## 判断实体牌是否已被当前全部存活角色知晓；知识集合是唯一依据，不能仅凭进入手牌前曾经展示推断。
func is_card_known_to_all_players(card: CardInstance) -> bool:
	if card == null or state == null:
		return false
	# 当前需要知晓牌面的角色数量；没有存活角色时不把任何牌误判为全公开。
	var relevant_player_count: int = 0
	# 当前对局角色；死亡角色不再接收规则日志，全部存活角色均须位于知识集合。
	for player: PlayerState in state.players:
		if not player.alive:
			continue
		relevant_player_count += 1
		if not card.known_to.has(player.player_id):
			return false
	return relevant_player_count > 0


## 返回获得牌日志中的牌面文本；全体存活角色均已知时写出花色点数牌名，否则使用调用方提供的隐藏描述。
func format_gained_card_log_name(card: CardInstance, hidden_text: String = "一张牌") -> String:
	return format_card_log_name(card) if is_card_known_to_all_players(card) else hidden_text


## 返回定义 ID 对应的【牌名】日志文本。
func format_card_definition_log_name(definition_id: String) -> String:
	var definition: Dictionary = GameDatabase.get_card(definition_id)
	if definition.is_empty():
		return "【%s】" % definition_id
	return "【%s】" % GameSettings.resolve_card_name(definition)


## 返回阶段中文名；未知阶段回退原字符串。
func format_phase_log_name(phase_id: String) -> String:
	return str(PHASE_LOG_NAMES.get(phase_id, phase_id))


## 写入阶段开始日志；额外出牌阶段不加技能括号。
func log_phase_begin(phase_id: String, extra_phase: bool = false) -> void:
	var phase_name: String = format_phase_log_name(phase_id)
	if phase_name.is_empty():
		return
	if extra_phase and phase_id in ["play", "phaseUse"]:
		add_log("额外出牌阶段开始。")
	else:
		add_log("%s开始。" % phase_name)


## 写入阶段结束日志。
func log_phase_end(phase_id: String, extra_phase: bool = false) -> void:
	var phase_name: String = format_phase_log_name(phase_id)
	if phase_name.is_empty():
		return
	if extra_phase and phase_id in ["play", "phaseUse"]:
		add_log("额外出牌阶段结束。")
	else:
		add_log("%s结束。" % phase_name)


## 返回适合界面显示的一张实体牌描述，名称模式由全局配置决定。
func describe_card(card: CardInstance) -> String:
	if card == null:
		return "未知牌"
	# 实体牌定义；用于解析当前名称模式。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 点数字符串；11至13显示为J、Q、K，1显示为A。
	var rank_text: String = "" if card.rank <= 0 else str({1:"A", 11:"J", 12:"Q", 13:"K"}.get(card.rank, str(card.rank)))
	# 花色显示文本；保持短文本便于日志阅读。
	var suit_text: String = {"spade":"♠", "heart":"♥", "club":"♣", "diamond":"♦", "none":"虚拟"}.get(card.suit, card.suit)
	return "%s%s %s" % [suit_text, rank_text, GameSettings.resolve_instance_card_name(card.to_dict(), definition)]


## 为指定玩家摸若干牌；摸牌与获得牌前置窗口全部完成后才移动实体。
func draw(player_id: int, count: int, announce: bool = true, allow_out_of_game: bool = false) -> void:
	if state == null or state.game_over:
		return
	# 当前摸牌内容服务；每次调用创建独立序列，嵌套摸牌不覆盖外层计数或表现批次。
	var draw_service: RefCounted = preload("res://scripts/core/draw_resolution_service.gd").new(self)
	draw_service.draw(player_id, count, announce, allow_out_of_game)


## 回复体力并限制在体力上限内；模式或离场技可通过allow_out_of_game显式允许仍存活的离场目标。
func recover(source_id: int, target_id: int, amount: int, reason: String = "", allow_out_of_game: bool = false) -> void:
	if state == null or state.game_over:
		return
	# 独立回复内容；每次调用拥有自己的选择边界和最终事实。
	var recovery_service: RefCounted = preload("res://scripts/core/recovery_resolution_service.gd").new(self)
	recovery_service.recover(source_id, target_id, amount, reason, allow_out_of_game)


## 为每次角色状态请求创建独立结果；所有前置、提交和后置均属于同一规则内容。
func _begin_player_state_change(kind: String, source_id: int, target_id: int, amount: int, reason: String, options: Dictionary = {}) -> RefCounted:
	# 本次唯一状态内容；不共享其他目标或嵌套调用的事实结果。
	var resolution: RefCounted = preload("res://scripts/core/player_state_change_resolution_service.gd").new(self)
	resolution.begin(kind, source_id, target_id, amount, reason, options)
	return resolution


## 使指定角色获得护盾；护盾没有上限且只会在受到伤害时优先扣减，普通失去体力不会消耗护盾。
## 返回独立完成结果；下一规则步骤读取success、amount或count，pending不是同步失败。
func shield(target_id: int, amount: int, source_id: int = -1, reason: String = "") -> RefCounted:
	return _begin_player_state_change("hujia", source_id, target_id, maxi(amount, 0), reason)


## 调整角色护甲值；正数复用 shield 获得流程，负数直接扣减且最低为0，返回实际带符号变化量。
## 返回独立完成结果；下一规则步骤读取success、amount或count，pending不是同步失败。
func change_hujia(target_id: int, delta: int, source_id: int = -1, reason: String = "") -> RefCounted:
	return _begin_player_state_change("hujia", source_id, target_id, delta, reason)


## 增加或减少角色体力上限；模式或离场技可显式允许仍存活的离场目标，返回实际带符号变化量。
## resolve_dying为false仅供已经位于dyingBegin内部的效果使用，避免同一次濒死因上限变化递归创建第二条濒死流程。
## 返回独立完成结果；下一规则步骤读取success、amount或count，pending不是同步失败。
func change_max_hp(target_id: int, delta: int, source_id: int = -1, reason: String = "", allow_out_of_game: bool = false, resolve_dying: bool = true) -> RefCounted:
	return _begin_player_state_change("max_hp", source_id, target_id, delta, reason, {"allow_out_of_game":allow_out_of_game, "resolve_dying":resolve_dying})


## 增加角色的永久额外手牌上限；模式可显式允许仍存活的离场角色，当前仅接受正数累加。
func add_hand_limit_bonus(player_id: int, amount: int, reason: String = "", allow_out_of_game: bool = false) -> int:
	# 获得加成的角色；死亡、离场或非正数请求不改变状态。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or amount <= 0:
		return 0
	player.hand_limit_bonus += amount
	add_log("%s的手牌上限因%s增加%d点（额外上限%d）。" % [format_player_state_log_name(player), format_log_reason(reason), amount, player.hand_limit_bonus])
	_emit_state()
	return amount


## 增减角色的永久额外手牌上限；刷新机缘等需要撤销旧加成时使用，最终额外上限始终不低于0。
func change_hand_limit_bonus(player_id: int, delta: int, reason: String = "", allow_out_of_game: bool = false) -> int:
	# 手牌上限修正对象；死亡、未获明确离场许可的离场角色与零变化都不写入状态。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or delta == 0:
		return 0
	# 实际变化量；减少时最多减至0，避免任意来源把永久额外上限写为负数。
	var actual_delta: int = delta if delta > 0 else -mini(-delta, maxi(player.hand_limit_bonus, 0))
	if actual_delta == 0:
		return 0
	player.hand_limit_bonus += actual_delta
	# 公开日志的变化方向；数值始终显示正数，减少时用独立文字避免将负号混入本地化句式。
	var change_verb: String = "增加" if actual_delta > 0 else "减少"
	add_log("%s的手牌上限因%s%s%d点（额外上限%d）。" % [format_player_state_log_name(player), format_log_reason(reason), change_verb, absi(actual_delta), player.hand_limit_bonus])
	_emit_state()
	return actual_delta


## 增减角色的**回合域**额外手牌上限；专供「手牌上限±N直到回合结束」类技能效果使用。
##
## 【与 change_hand_limit_bonus 的分工】后者改的是永久加成（机缘等），控制器从不清零；
## 本端口改的是 turn_hand_limit_bonus，由回合结束与死亡清理统一清零。
## 若把「直到回合结束」的负数写进永久字段，技能被压制或角色换将后那笔负数会永久留下，压低手牌上限且无法恢复。
## 因此本端口**允许负值**（缺陷池的 -1 是正常输入），最终手牌上限由 PlayerState.get_hand_limit() 收敛到不低于0。
## 离场角色不接受本端口写入：回合域状态只对仍在场上的角色有意义，且离场本身会触发清理。
func add_turn_hand_limit_bonus(player_id: int, amount: int, source_id: int = -1, reason: String = "") -> int:
	# 获得加成的角色；死亡、离场或零变化都不写入状态。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or player.out_of_game or amount == 0:
		return 0
	player.turn_hand_limit_bonus += amount
	# 公开日志的变化方向；数值始终显示正数，减少时用独立文字避免将负号混入本地化句式。
	var change_verb: String = "增加" if amount > 0 else "减少"
	add_log("%s的手牌上限因%s%s%d点直到回合结束（本回合额外上限%d）。" % [format_player_state_log_name(player), format_log_reason(reason), change_verb, absi(amount), player.turn_hand_limit_bonus])
	_emit_state()
	return amount


## 清零指定角色的回合域手牌上限加成；回合结束与死亡/离场清理共用本入口。
## 返回被清零前的加成值，便于调用方在需要时写日志；无变化时返回0且不派发状态。
func clear_turn_hand_limit_bonus(player_id: int, reason: String = "") -> int:
	# 待清理的角色；不存在的角色无状态可清。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or player.turn_hand_limit_bonus == 0:
		return 0
	# 清零前的加成值；用于日志与返回值。
	var previous_bonus: int = player.turn_hand_limit_bonus
	player.turn_hand_limit_bonus = 0
	add_log("%s的回合域手牌上限加成已失效（原%d）。" % [format_player_state_log_name(player), previous_bonus])
	_emit_state()
	return previous_bonus


## 登记或撤销「不可响应其他角色使用的牌直到回合结束」。
##
## 【登记内容】除开关本身外，还必须记录**登记时所在回合的角色与回合号**：
## 到期判定用这两项双重匹配，因此其他角色的回合结束不会误清除本登记
## （与回合操控登记同一口径，见 _clear_turn_input_delegation）。
## 【撤销】blocked=false 时无条件清除，供技能被移除或显式撤销使用。
## 返回登记状态是否发生变化；目标角色无效时返回 false 且零副作用。
func set_response_blocked_until_turn_end(target_id: int, blocked: bool, source_id: int = -1, reason: String = "") -> bool:
	# 登记对象；死亡或离场角色不写入回合域状态（离场本身会触发清理）。
	var target: PlayerState = state.get_player(target_id) if state != null else null
	if target == null or not target.alive or target.out_of_game:
		return false
	if not blocked:
		if target.response_blocked_until_turn.is_empty():
			return false
		target.response_blocked_until_turn = {}
		add_log("%s不再受%s的响应限制。" % [format_player_state_log_name(target), format_log_reason(reason)])
		_emit_state()
		return true
	target.response_blocked_until_turn = {
		RESPONSE_BLOCK_TURN_PLAYER_ID: state.current_player_id,
		RESPONSE_BLOCK_TURN_NUMBER: state.turn_number,
		RESPONSE_BLOCK_SOURCE_ID: source_id,
	}
	add_log("%s因%s本回合不能响应其他角色使用的牌。" % [format_player_state_log_name(target), format_log_reason(reason)])
	_emit_state()
	return true


## 查询角色当前是否处于「不可响应」状态；界面候选构建与规则放行必须调用同一个入口。
## 已死亡或离场角色的登记一律视为失效，避免残留登记在复活后意外生效。
func is_response_blocked_until_turn_end(player_id: int) -> bool:
	# 被查询角色；不存在的角色没有登记可读。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or player.out_of_game:
		return false
	return not player.response_blocked_until_turn.is_empty()


## 清除**指定回合角色与回合号**上登记的不可响应状态；回合结束统一调用本入口。
## 匹配条件为「登记时的回合角色 + 回合号」同时成立，因此无关角色的回合结束不会误清除别的登记。
## 返回值：确实清除了至少一名角色的登记时为 true。
func clear_response_blocked_for_turn(turn_player_id: int, turn_number: int) -> bool:
	if state == null:
		return false
	# 是否发生了清除；用于返回值与是否派发状态。
	var cleared_any: bool = false
	for player: PlayerState in state.players:
		if player == null or player.response_blocked_until_turn.is_empty():
			continue
		# 当前登记；空字典在上面已跳过，此处必然非空。
		var entry: Dictionary = player.response_blocked_until_turn
		if int(entry.get(RESPONSE_BLOCK_TURN_PLAYER_ID, -1)) != turn_player_id:
			continue
		if int(entry.get(RESPONSE_BLOCK_TURN_NUMBER, -1)) != turn_number:
			continue
		player.response_blocked_until_turn = {}
		cleared_any = true
	if cleared_any:
		_emit_state()
	return cleared_any


## 清除某名角色身上**全部**回合域不可响应登记；死亡与离场清理使用。
## 与 clear_response_blocked_for_turn 的分工：本入口不按回合匹配，因为它服务的是「承载者已经不在了」这种无条件失效场景。
func clear_response_blocked_for_player(player_id: int) -> bool:
	# 被清理角色；不存在的角色没有登记可清。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or player.response_blocked_until_turn.is_empty():
		return false
	player.response_blocked_until_turn = {}
	_emit_state()
	return true


## 交换两名角色在权威座次数组中的位置；玩家ID、身份、技能与牌区随角色整体移动，当前回合归属保持稳定ID不变。
func swap_player_seats(first_player_id: int, second_player_id: int, reason: String = "") -> bool:
	if state == null or state.game_over or first_player_id == second_player_id:
		return false
	# 第一名角色原座次索引；默认-1表示尚未找到。
	var first_index: int = -1
	# 第二名角色原座次索引；默认-1表示尚未找到。
	var second_index: int = -1
	for seat_index: int in range(state.players.size()):
		# 当前座次角色；稳定玩家ID用于定位整体角色对象。
		var seated_player: PlayerState = state.players[seat_index]
		if seated_player.player_id == first_player_id:
			first_index = seat_index
		elif seated_player.player_id == second_player_id:
			second_index = seat_index
	if first_index < 0 or second_index < 0:
		return false
	# 第一名角色对象；数组交换后对象携带的全部状态与技能归属仍由稳定ID关联。
	var first_player: PlayerState = state.players[first_index]
	# 第二名角色对象；用于日志记录交换后的新座次。
	var second_player: PlayerState = state.players[second_index]
	state.players[first_index] = second_player
	state.players[second_index] = first_player
	state.random_history.append({"kind":"seat_swap", "reason":reason, "first_player_id":first_player_id, "second_player_id":second_player_id, "first_old_seat":first_index + 1, "second_old_seat":second_index + 1})
	add_log("%s与%s交换了座位。" % [format_player_state_log_name(first_player), format_player_state_log_name(second_player)])
	_emit_state()
	return true


## 交换两名角色的武将牌资料；只交换武将ID、武将牌基础体力上限和武将固有技能，身份、当前体力来源与局内获得技能仍归原角色。
func swap_player_character_cards(first_player_id: int, second_player_id: int, reason: String = "") -> bool:
	if state == null or state.game_over or first_player_id == second_player_id:
		return false
	# 第一名交换角色；死亡、离场或未亮出武将的角色不能参与武将牌交换。
	var first_player: PlayerState = state.get_player(first_player_id)
	# 第二名交换角色；与第一名使用相同的公开状态约束。
	var second_player: PlayerState = state.get_player(second_player_id)
	if first_player == null or second_player == null or not first_player.alive or not second_player.alive or first_player.out_of_game or second_player.out_of_game or first_player.character_id.is_empty() or second_player.character_id.is_empty():
		return false
	# 双方原武将ID；用于定位应卸载的武将固有技能并写入可回放历史。
	var first_character_id: String = first_player.character_id
	var second_character_id: String = second_player.character_id
	# 双方当前体力上限；用于保留游戏过程中由身份、模式或效果产生的独立增减值。
	var first_max_hp: int = first_player.max_hp
	var second_max_hp: int = second_player.max_hp
	# 双方原武将牌基础体力上限；武将定义缺失时回退4点，避免异常数据制造非法上限。
	var first_character_base_max_hp: int = maxi(int(GameDatabase.get_character(first_character_id).get("max_hp", 4)), 1)
	var second_character_base_max_hp: int = maxi(int(GameDatabase.get_character(second_character_id).get("max_hp", 4)), 1)
	# 双方随角色保留的局内体力上限修正；正值与负值都必须在换将后继续归属于原角色。
	var first_runtime_max_hp_delta: int = first_max_hp - first_character_base_max_hp
	var second_runtime_max_hp_delta: int = second_max_hp - second_character_base_max_hp
	# 双方原武将固有技能；局内获得、临时与模式技能不在该数组中，因此不会随武将牌移动。
	var first_native_skill_ids: Array = GameDatabase.get_character(first_character_id).get("skills", []) as Array
	var second_native_skill_ids: Array = GameDatabase.get_character(second_character_id).get("skills", []) as Array
	first_player.character_id = second_character_id
	second_player.character_id = first_character_id
	# 双方都获得新的武将牌实例；旧武将已经登记的异步时机不得由交换后的同名技能继续接管。
	first_player.character_generation += 1
	second_player.character_generation += 1
	# 新上限由交换得到的武将牌基础值与原角色局内修正组成，不能直接交换当前总上限。
	first_player.max_hp = maxi(second_character_base_max_hp + first_runtime_max_hp_delta, 1)
	second_player.max_hp = maxi(first_character_base_max_hp + second_runtime_max_hp_delta, 1)
	# 当前体力不属于武将牌；仅在新体力上限更低的时候收敛到上限，避免产生当前体力高于上限的非法状态。
	var first_previous_hp: int = first_player.hp
	var second_previous_hp: int = second_player.hp
	first_player.hp = mini(first_player.hp, first_player.max_hp)
	second_player.hp = mini(second_player.hp, second_player.max_hp)
	_replace_native_character_skills(first_player, first_native_skill_ids, second_native_skill_ids)
	_replace_native_character_skills(second_player, second_native_skill_ids, first_native_skill_ids)
	if first_player.hp != first_previous_hp:
		_emit_rule_timing("changeHp", first_player_id, -1, first_player_id, {"amount":first_previous_hp - first_player.hp, "hp":first_player.hp, "max_hp":first_player.max_hp, "reason":reason, "change_type":"character_card_swap_clamp"})
	if second_player.hp != second_previous_hp:
		_emit_rule_timing("changeHp", second_player_id, -1, second_player_id, {"amount":second_previous_hp - second_player.hp, "hp":second_player.hp, "max_hp":second_player.max_hp, "reason":reason, "change_type":"character_card_swap_clamp"})
	state.random_history.append({"kind":"character_card_swap", "reason":reason, "first_player_id":first_player_id, "second_player_id":second_player_id, "first_old_character_id":first_character_id, "second_old_character_id":second_character_id, "first_old_max_hp":first_max_hp, "second_old_max_hp":second_max_hp, "first_runtime_max_hp_delta":first_runtime_max_hp_delta, "second_runtime_max_hp_delta":second_runtime_max_hp_delta})
	add_log("%s与%s交换了武将牌。" % [format_player_state_log_name(first_player), format_player_state_log_name(second_player)])
	_emit_state()
	return true


## 将一名角色的武将牌替换为指定武将；特殊武将只能通过本显式规则入口出现，身份、区域、标记及局内获得技能保持原归属。
func replace_player_character_card(player_id: int, new_character_id: String, reason: String = "", preserve_runtime_max_hp_delta: bool = true) -> bool:
	if state == null or state.game_over or new_character_id.is_empty():
		return false
	# 被替换角色；死亡、离场或尚未配置武将牌的角色不能在普通技能流程中换形态。
	var player: PlayerState = state.get_player(player_id)
	# 新武将静态定义；直接查完整数据库，因此special=true的定义只在本显式入口可用。
	var new_character_definition: Dictionary = GameDatabase.get_character(new_character_id)
	if player == null or not player.alive or player.out_of_game or player.character_id.is_empty() or new_character_definition.is_empty() or player.character_id == new_character_id:
		return false
	# 原武将定义与技能；只替换武将牌固有内容，不触碰模式、临时或局内获得来源。
	var old_character_id: String = player.character_id
	# 旧武将静态定义；提供旧基础体力上限与固有技能集合。
	var old_character_definition: Dictionary = GameDatabase.get_character(old_character_id)
	# 旧武将牌固有技能ID；换形时只卸载不再由任何来源保留的条目。
	var old_native_skill_ids: Array = old_character_definition.get("skills", []) as Array
	# 新武将牌固有技能ID；换形后以独立实例安装缺失条目。
	var new_native_skill_ids: Array = new_character_definition.get("skills", []) as Array
	# 旧武将牌基础上限；用于分离游戏过程中独立产生的体力上限修正。
	var old_base_max_hp: int = maxi(int(old_character_definition.get("max_hp", 4)), 1)
	# 新武将牌基础上限；特殊形态同样必须提供至少1点合法上限。
	var new_base_max_hp: int = maxi(int(new_character_definition.get("max_hp", 4)), 1)
	# 角色当前局内体力上限修正；preserve=false时形态直接采用新牌基础值。
	var runtime_max_hp_delta: int = player.max_hp - old_base_max_hp if preserve_runtime_max_hp_delta else 0
	# 替换前体力与上限；写入可回放历史并在新上限更低时派发体力收敛时机。
	var previous_hp: int = player.hp
	# 替换前的实际体力上限；用于记录换形历史并追溯运行时修正。
	var previous_max_hp: int = player.max_hp
	player.character_id = new_character_id
	player.character_generation += 1
	player.max_hp = maxi(new_base_max_hp + runtime_max_hp_delta, 1)
	player.hp = mini(player.hp, player.max_hp)
	_replace_native_character_skills(player, old_native_skill_ids, new_native_skill_ids)
	if player.hp != previous_hp:
		_emit_rule_timing("changeHp", player_id, -1, player_id, {"amount":previous_hp - player.hp, "hp":player.hp, "max_hp":player.max_hp, "reason":reason, "change_type":"character_card_replace_clamp"})
	state.random_history.append({"kind":"character_card_replace", "reason":reason, "player_id":player_id, "old_character_id":old_character_id, "new_character_id":new_character_id, "old_max_hp":previous_max_hp, "new_max_hp":player.max_hp, "runtime_max_hp_delta":runtime_max_hp_delta})
	add_log("%s的武将牌替换为【%s】。" % [format_player_state_log_name(player), GameDatabase.resolve_character_name(new_character_id)])
	_emit_rule_timing("changeSkillsAfter", player_id, player_id, player_id, {"change_type":"replace_character_card", "old_skill_ids":old_native_skill_ids.duplicate(), "skill_ids":new_native_skill_ids.duplicate(), "reason":reason})
	_emit_state()
	return true


## 同步设置角色整个装备区与判定区；整个装备区等价于全部五个基础装备栏，保留旧内容调用方的四参数用法。
## 返回独立完成结果；success表示至少一个区域实际变化，completed包括全部牌与After子内容。
func set_player_zones_abolished(player_id: int, equipment_abolished: bool, judgment_abolished: bool, reason: String = "", source_player_id: int = -1) -> RefCounted:
	_ensure_player_zone_abolition_service()
	return player_zone_abolition_service.set_zones_abolished(player_id, equipment_abolished, judgment_abolished, reason, source_player_id)


## 废除或恢复指定装备栏；栏位ID固定为weapon、armor、offensive_mount、defensive_mount与treasure。
func set_player_equipment_slots_abolished(player_id: int, slots: Array, abolished: bool, reason: String = "", source_player_id: int = -1) -> RefCounted:
	_ensure_player_zone_abolition_service()
	# 弱类型输入的栏位数组；网络、回放和动态技能上下文均在公开边界收窄为字符串数组。
	var typed_slots: Array[String] = []
	for slot_variant: Variant in slots:
		typed_slots.append(str(slot_variant))
	return player_zone_abolition_service.set_equipment_slots_abolished(player_id, typed_slots, abolished, reason, source_player_id)


## 废除或恢复指定角色的判定区；恢复只重新开放区域，不返还废除时离区的延时锦囊。
func set_player_judgment_area_abolished(player_id: int, abolished: bool, reason: String = "", source_player_id: int = -1) -> RefCounted:
	_ensure_player_zone_abolition_service()
	return player_zone_abolition_service.set_judgment_area_abolished(player_id, abolished, reason, source_player_id)


## 返回指定角色的某个装备栏是否已废除；只读查询可供技能、AI与测试共用。
func is_player_equipment_slot_abolished(player_id: int, slot: String) -> bool:
	# 待查询玩家；无效ID或未知栏位统一返回false。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	return player != null and player.is_equipment_slot_abolished(slot)


## 返回指定角色按标准顺序排列的已废除装备栏ID副本。
func get_player_abolished_equipment_slot_ids(player_id: int) -> Array[String]:
	# 待查询玩家；无效ID返回空强类型数组。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	return player.get_abolished_equipment_slot_ids() if player != null else []


## 确保区域废除服务绑定当前控制器；规则测试替换state后也能安全重用。
func _ensure_player_zone_abolition_service() -> void:
	if player_zone_abolition_service == null:
		player_zone_abolition_service = PlayerZoneAbolitionService.new()
	player_zone_abolition_service.configure(self)


## 仅替换一名角色的武将固有技能；对局中获得、临时和模式技能实例保持原归属与现有使用次数。
func _replace_native_character_skills(player: PlayerState, old_native_skill_ids: Array, new_native_skill_ids: Array) -> void:
	if player == null:
		return
	# 当前玩家全部已安装技能；只移除不再属于新武将且没有其他来源的旧固有技能。
	var player_skills: Dictionary = skill_instances_by_player.get(player.player_id, {}) as Dictionary
	# 模式技能ID；斗地主地主技等由身份与模式提供，不属于武将牌交换范围。
	var mode_skill_ids: Array[String] = identity_rules.get_mode_skill_ids(player.identity, str(state.match_mode))
	for old_skill_id_variant: Variant in old_native_skill_ids:
		# 旧武将固有技能ID；新武将同样拥有或仍有其他运行时来源时保留原实例。
		var old_skill_id: String = str(old_skill_id_variant)
		if new_native_skill_ids.has(old_skill_id) or mode_skill_ids.has(old_skill_id) or player.temporary_skills.has(old_skill_id) or player.acquired_skills.has(old_skill_id):
			continue
		# 待卸载旧固有技能实例；卸载会清理事件订阅与规则修正器。
		var old_skill: SkillDefinition = player_skills.get(old_skill_id) as SkillDefinition
		if old_skill != null:
			old_skill.uninstall()
		player_skills.erase(old_skill_id)
		# 旧固有轮回技的权威进度；换形后该技能不再安装，必须清除登记。
		# 否则技能脚本自身的运行时字段（例如“上次指定目标”）随实例一起销毁，而轮回节被保留，
		# 会造成轮回节停在需要旧字段的分支且永久无法发动。
		if reincarnation_skill_service != null:
			reincarnation_skill_service.clear_skill_state(player.player_id, old_skill_id)
	for new_skill_id_variant: Variant in new_native_skill_ids:
		# 新武将固有技能ID；已有其他来源实例时直接复用，避免重复订阅同一技能。
		var new_skill_id: String = str(new_skill_id_variant)
		if player_skills.has(new_skill_id):
			continue
		# 新固有技能实例；领袖技仍遵守身份限制，非领袖交换到该武将牌时不获得领袖技效果。
		var new_skill: SkillDefinition = GameDatabase.create_skill(new_skill_id)
		if new_skill == null or new_skill.leader_skill and player.identity != "leader":
			continue
		# 固有技能永远安装为首实例（实例键 == 技能ID），显式写入避免依赖“未设置即回落”的隐式约定。
		new_skill.set_instance_key(new_skill_id)
		new_skill.bind(self, player.player_id)
		player_skills[new_skill_id] = new_skill
		new_skill.install()
	# 仍由新武将、模式或局内来源保留的实例继续保存自身次数，但必须重建订阅并绑定到交换后的武将代次。
	for retained_skill_variant: Variant in player_skills.values():
		# 当前保留技能实例；卸载与安装只重建订阅和修正器，不重置技能自身使用记录。
		var retained_skill: SkillDefinition = retained_skill_variant as SkillDefinition
		if retained_skill != null:
			retained_skill.uninstall()
			retained_skill.bind(self, player.player_id)
			retained_skill.install()
	skill_instances_by_player[player.player_id] = player_skills
	# 武将牌交换同样会装入新武将的固有技能，因此在映射更新后统一落实「武将牌始终背面向上」类锁定规则。
	enforce_face_down_lock(player.player_id)


## 复原一名角色武将牌上的全部固有技能；限定、觉醒、轮回、每回合与每出牌阶段次数均回到未发动状态。
func restore_character_card_skills(player_id: int, reason: String = "") -> bool:
	if state == null or state.game_over:
		return false
	# 待复原角色；角色不存在或尚未配置武将牌时没有可复原技能。
	var player: PlayerState = state.get_player(player_id)
	if player == null or player.character_id.is_empty():
		return false
	# 当前武将固有技能ID；模式、临时与局内获得技能不属于“武将牌上的技能”。
	var native_skill_ids: Array = GameDatabase.get_character(player.character_id).get("skills", []) as Array
	# 当前玩家全部技能实例；只替换固有技能对应键，其他来源实例和次数保持原状。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	for native_skill_id_variant: Variant in native_skill_ids:
		# 当前固有技能稳定ID；用于卸载旧实例并创建全新未使用实例。
		var native_skill_id: String = str(native_skill_id_variant)
		# 原技能实例；卸载会清理持续标记、时机订阅与纯查询修正器。
		var previous_skill: SkillDefinition = player_skills.get(native_skill_id) as SkillDefinition
		if previous_skill != null:
			previous_skill.uninstall()
		# 新技能实例；新建对象自然复原各技能脚本自行保存的回合、阶段与限定状态。
		var restored_skill: SkillDefinition = GameDatabase.create_skill(native_skill_id)
		if restored_skill == null or restored_skill.leader_skill and player.identity != "leader":
			player_skills.erase(native_skill_id)
			continue
		if reincarnation_skill_service != null:
			reincarnation_skill_service.reset_skill(player_id, native_skill_id, true, false)
		# 固有技能永远安装为首实例（实例键 == 技能ID），显式写入避免依赖“未设置即回落”的隐式约定。
		restored_skill.set_instance_key(native_skill_id)
		restored_skill.bind(self, player_id)
		player_skills[native_skill_id] = restored_skill
		restored_skill.install()
	skill_instances_by_player[player_id] = player_skills
	# 技能变化时机只公开复原事实和稳定ID，不传递运行时技能对象。
	_emit_rule_timing("changeSkillsAfter", player_id, player_id, player_id, {"change_type":"restore_character_card_skills", "skill_ids":native_skill_ids.duplicate(), "reason":reason})
	_emit_state()
	return true


## 返回一名角色已经消耗固有额度的限定技**实例键**；默认排除觉醒技，供“已发动的限定技”选择与公开按钮状态共用。
## 返回实例键而非技能ID：同名限定技的多份实例各自消耗自己的额度，必须逐份进入候选，否则第二份实例永远无法被复原。
## 界面比较技能是否变淡、内容脚本查找“自己是否已发动”都应改用本实例的实例键（get_instance_key）比较。
func get_used_limited_skill_ids(player_id: int, include_awakening_skills: bool = false) -> Array[String]:
	# 已发动限定技结果；保持技能安装顺序，使文字选项、AI与回放具有稳定顺序。
	var result: Array[String] = []
	# 当前角色技能实例；固有、模式、临时与局内获得技能都可按自身元数据参与精确查询。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_id_variant: Variant in player_skills.keys():
		# 当前技能实例；限定额度仍可用时不属于“已发动”的候选。
		var skill: SkillDefinition = player_skills.get(skill_id_variant) as SkillDefinition
		if skill == null or not skill.limited or skill.has_available_intrinsic_use():
			continue
		if skill.awakening and not include_awakening_skills:
			continue
		result.append(str(skill_id_variant))
	return result


## 复原一名角色指定限定技的一次固有发动额度；不重置其他技能、轮回进度或阶段次数，觉醒技不属于本入口候选。
## 参数接受实例键或技能ID：传技能ID时复原该技能的首实例，因此“唯一限定技”的既有调用方行为不变。
func restore_limited_skill_use(player_id: int, skill_id: String, reason: String = "") -> bool:
	if state == null or state.game_over or skill_id.is_empty():
		return false
	# 待复原角色；死亡或离场角色不能在回合尾获得新的限定技发动额度。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 待复原技能；只接受已经消耗额度的普通限定技，拒绝普通技能、觉醒技和伪造ID。
	var skill: SkillDefinition = get_skill_instance(player_id, skill_id)
	if skill == null or not skill.limited or skill.awakening or skill.has_available_intrinsic_use():
		return false
	skill.restore_limited_use()
	# 技能变化时机；只公开单项限定额度已复原，不传递运行时对象或扩大到其他技能状态。
	_emit_rule_timing("changeSkillsAfter", player_id, player_id, player_id, {"change_type":"restore_limited_skill_use", "skill_ids":[skill_id], "reason":reason})
	add_log("%s的【%s】已复原。" % [format_player_state_log_name(player), format_skill_log_name(skill_id)])
	_emit_state()
	return true


## 复原一名角色指定技能在本出牌阶段的发动额度，使其视为本回合未发动过；【奇袭】等内容通过该端口调用。
## 与复原限定技、重置全部技能不同：本入口只改写该技能自己的阶段额度，不触碰限定次数、轮回进度、其他技能与持续效果。
## 技能没有约定阶段额度字段时返回false，调用方无需区分“无该字段”与“复原失败”，两者都表示本次没有任何额度被改写。
func reset_skill_play_phase_usage(player_id: int, skill_id: String) -> bool:
	if state == null or state.game_over or skill_id.is_empty():
		return false
	# 目标技能实例；失去技能、换将或异常ID不会改写任何其他角色的同名技能。
	var skill: SkillDefinition = get_skill_instance(player_id, skill_id)
	if skill == null or not skill.matches_character_generation() or not skill.can_use_effect():
		return false
	if not skill.reset_play_phase_usage():
		return false
	# 阶段额度属于界面按钮可用性来源；复原后必须重建公开快照，否则技能按钮仍显示为已用完。
	_emit_state()
	return true


## 将一名仍存活角色移出游戏；离场期间其不参与行动、距离、响应、普通技能与目标选择，回合自然尾部可关闭中断调度。
func remove_player_from_game(player_id: int, reason: String = "", interrupt_current_turn: bool = true) -> bool:
	if state == null or state.game_over:
		return false
	# 离场角色；死亡、未知或已经离场的角色不会重复派发移出时机。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 移出前时机；规则可在状态写入前取消本次离场。
	var before_event: RuleEvent = _emit_rule_timing("removeCharacterBefore", player_id, player_id, player_id, {"reason":reason, "turn_number":state.turn_number})
	if before_event != null and (before_event.cancelled or before_event.neutralized):
		return false
	player.out_of_game = true
	player.out_of_game_until_round = -1
	add_log("%s移出游戏。" % format_player_state_log_name(player))
	_emit_rule_timing("removeCharacterEnd", player_id, player_id, player_id, {"reason":reason, "turn_number":state.turn_number})
	_emit_state()
	# 当前回合角色离场后立即结束回合；阶段尾部使用独立中断入口，不伪造未进入阶段的End与After。
	if interrupt_current_turn and state.current_player_id == player_id:
		_advance_after_current_player_out_of_game(player_id)
	return true


## 令一名角色离场直到当前轮结束；下一轮roundStart之前自动返回，普通永久离场不会被该机制误恢复。
func remove_player_until_round_end(player_id: int, reason: String = "") -> bool:
	if state == null or state.game_over:
		return false
	# 机缘结算期间先完成全体机缘队列；当前回合角色的中断在机缘恢复入口统一处理，避免提前启动下一回合。
	var interrupt_current_turn: bool = state.current_phase != "opportunity"
	if not remove_player_from_game(player_id, reason, interrupt_current_turn):
		return false
	# 离场所属轮数；下一次普通新轮开始时仅恢复标记早于新轮轮数的角色。
	var player: PlayerState = state.get_player(player_id)
	player.out_of_game_until_round = state.round_number
	_emit_state()
	return true


## 令一名尚存活的离场角色返回游戏；座次、区域、体力与历史均保持离场前状态。
func restore_player_to_game(player_id: int, reason: String = "") -> bool:
	if state == null or state.game_over:
		return false
	# 返回角色；只有仍存活且确实离场的角色可以恢复。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or not player.out_of_game:
		return false
	player.out_of_game = false
	player.out_of_game_until_round = -1
	add_log("%s回到游戏。" % format_player_state_log_name(player))
	_emit_rule_timing("enterGame", player_id, player_id, player_id, {"reason":reason, "turn_number":state.turn_number})
	_emit_state()
	return true


## 在下一轮roundStart之前恢复“直到本轮结束”的离场角色；返回人数只供测试和日志校验。
func _restore_round_limited_out_of_game_players(new_round_number: int) -> int:
	# 实际返回人数；普通离场标记为-1，不参与自动恢复。
	var restored_count: int = 0
	for player: PlayerState in state.players:
		if player != null and player.alive and player.out_of_game and player.out_of_game_until_round >= 0 and player.out_of_game_until_round < new_round_number:
			if restore_player_to_game(player.player_id, "round_end"):
				restored_count += 1
	return restored_count


## 设置角色连环状态；状态确实变化时依次派发 linkBefore、linkBegin、linkEnd 和 linkAfter。
## 返回独立完成结果；下一规则步骤读取success、amount或count，pending不是同步失败。
func set_player_linked(target_id: int, linked: bool, source_id: int = -1, reason: String = "") -> RefCounted:
	return _begin_player_state_change("link", source_id, target_id, 1, reason, {"linked":linked})


## 切换角色连环状态；具体设置与时机顺序统一委托给 set_player_linked。
func toggle_player_linked(target_id: int, source_id: int = -1, reason: String = "") -> RefCounted:
	# 当前目标；不存在时不能推导反向状态。
	var target: PlayerState = state.get_player(target_id) if state != null else null
	return set_player_linked(target_id, not target.chained if target != null else false, source_id, reason)


## 翻转角色武将牌正反面；依次派发 turnOverBefore、turnOverEnd 和 turnOverAfter，返回状态是否改变。
## 返回独立完成结果；下一规则步骤读取success、amount或count，pending不是同步失败。
func turn_over_player(target_id: int, source_id: int = -1, reason: String = "") -> RefCounted:
	return _begin_player_state_change("turn_over", source_id, target_id, 1, reason)


## 使指定角色失去体力；该流程绕过护盾、装备修正、伤害事件、伤害历史与属性连环，离场技可显式允许离场持有者结算。
## 返回独立完成结果；下一规则步骤读取success、amount或count，pending不是同步失败。
func lose_hp(source_id: int, target_id: int, amount: int, reason: String = "", allow_out_of_game: bool = false) -> RefCounted:
	return _begin_player_state_change("lose_hp", source_id, target_id, maxi(amount, 0), reason, {"allow_out_of_game":allow_out_of_game})


## 解析牌效结算期间的有效来源角色ID；使用者仍存活时返回其稳定player_id，已经阵亡时返回-1表示无来源。
## 设计意图：牌的使用事实在声明使用时已经成立，使用者在结算中途阵亡不应撤销整张牌，
## 而是让后续伤害按“无来源”结算；需要使用者本人继续选牌或指定的牌由卡牌定义另行声明为整体失效。
## 使用场景：卡牌源码在派发以使用者为来源的时机与伤害前调用，界面与测试可读取同一判定结果。
func resolve_card_effect_source_id(actor_id: int) -> int:
	# 使用者状态；不存在的座次同样视为没有可用来源。
	var actor: PlayerState = state.get_player(actor_id) if state != null and actor_id >= 0 else null
	if actor == null or not actor.alive:
		return -1
	return actor_id


## 返回指定牌的使用者是否仍可作为本牌的来源继续结算；阵亡后依赖使用者的牌必须整体失效。
func is_card_effect_actor_available(actor_id: int) -> bool:
	return resolve_card_effect_source_id(actor_id) >= 0


## 返回指定卡牌是否声明“结算中必须由使用者本人选牌或指定”；控制器据此判断使用者阵亡后整张牌是否失效。
func requires_card_effect_actor(card_definition_id: String) -> bool:
	# 当前卡牌源码定义；未注册或已失效的定义不声明任何依赖。
	var definition: CardDefinition = GameDatabase.get_card_definition(card_definition_id)
	return definition != null and definition.requires_actor_choice()


## 造成伤害并执行防具修正、濒死、死亡及属性连环传导。
func damage(source_id: int, target_id: int, amount: int, nature: String = "normal", card_id: String = "", chain_transfer: bool = false, ignore_armor: bool = false, source_context: Dictionary = {}) -> void:
	if state == null or state.game_over:
		return
	# 受伤目标状态；死亡或无效目标不重复结算。
	var target: PlayerState = state.get_player(target_id)
	if target == null or not target.alive or target.out_of_game or amount <= 0:
		return
	# 受伤武将入场代次；伤害异步等待期间即使同一座次换上新武将，尾部也只属于本次受伤的旧武将。
	var target_character_generation: int = target.character_generation
	# 造成伤害的牌实际使用者；默认等于伤害来源，决斗等“原使用者与最终伤害来源不同”的牌效必须通过source_context显式覆盖。
	# 必须在来源降级之前读取：牌的使用事实在声明使用时即已成立，来源死亡只取消伤害归属，不改变“谁使用了这张牌”。
	var card_user_id: int = int(source_context.get("card_user_id", source_id))
	# 伤害来源角色；无来源伤害保持空值，不伪造来源武将代次。
	var damage_source_player: PlayerState = state.get_player(source_id) if source_id >= 0 else null
	# 来源死亡降级；伤害来源角色已经阵亡时本次伤害改为无来源，来源ID统一取-1。
	# 设计意图：使用牌在声明时已经成立，来源在结算中途死亡不撤销牌效，只让本段伤害不再归属任何角色，
	# 因此既不计入死者的累计造成伤害与击杀统计，也不会触发“你造成伤害后”这类以来源身份为前提的技能。
	if damage_source_player != null and not damage_source_player.alive:
		source_id = -1
		damage_source_player = null
	# 来源武将入场代次；-1表示无角色来源，来源技能只能响应与本代次一致的伤害尾部。
	var source_character_generation: int = damage_source_player.character_generation if damage_source_player != null else -1
	# 最终伤害值；先应用武器增伤，再应用防具修正与事件处理器。
	var final_amount: int = amount
	# 造成伤害加成机缘；机缘历史是唯一来源，过关斩将与普通机缘模式都通过同一查询生效。
	final_amount += get_acquired_opportunity_effect_total(source_id, "damage_bonus")
	# 伤害父事件；多级 Begin、扣血、濒死和来源事件均通过该 ID 建立可回放关系。
	var damage_event_id: int = _record_runtime_event("DamageEvent", "damage", {"source_id":source_id, "target_id":target_id, "source_character_generation":source_character_generation, "target_character_generation":target_character_generation, "amount":amount, "nature":nature, "card_id":card_id, "card_user_id":card_user_id, "chain_transfer":chain_transfer})
	# 伤害生命周期共享数据；四个修改窗口逐次读取上一时机写回的 amount，保证数值修改链可预测。
	var timing_data: Dictionary = {"amount":final_amount, "nature":nature, "card_id":card_id, "card_user_id":card_user_id, "chain_transfer":chain_transfer, "damage_event_id":damage_event_id, "source_character_generation":source_character_generation, "target_character_generation":target_character_generation}
	for source_context_key_variant: Variant in source_context.keys():
		# 来源牌上下文字段；父牌UID、逻辑目标数等稳定数据需要贯穿全部伤害修改窗口，但不得覆盖核心伤害字段。
		var source_context_key: String = str(source_context_key_variant)
		if not timing_data.has(source_context_key):
			timing_data[source_context_key] = source_context[source_context_key_variant]
	# 伤害编排组件；独立窗口步骤使用已有规则续接栈，调用方仍通过同一damage入口。
	var damage_resolution: DamageResolutionService = DamageResolutionService.new(self)
	damage_resolution.resolve({
		"source_id":source_id, "target_id":target_id,
		"source_character_generation":source_character_generation, "target_character_generation":target_character_generation,
		"amount":final_amount, "nature":nature, "card_id":card_id, "card_user_id":card_user_id,
		"chain_transfer":chain_transfer, "ignore_armor":ignore_armor, "damage_event_id":damage_event_id,
		"timing_data":timing_data, "source_context":source_context.duplicate(true),
	})


## 消耗一张符合响应模式的牌；八卦阵与丈八蛇矛的转化也通过该入口处理。
func consume_response(player_id: int, response_pattern: String) -> bool:
	# 统一响应上下文；旧规则调用方仍可使用布尔接口，但实际选择先通过询问组件完成。
	var context: Dictionary = {"kind":"generic_response", "responder_id":player_id, "response_pattern":response_pattern}
	return request_response_card(player_id, response_pattern, "请选择是否响应%s。" % response_pattern, context) != null


## 向指定角色询问是否打出一张响应牌；玩家与 AI 共用选择请求和 choose_cards 提交入口。
func request_response_card(player_id: int, response_pattern: String, prompt: String, context: Dictionary) -> CardInstance:
	return _card_response_service.request_response_card(player_id, response_pattern, prompt, context)


## 向指定角色同时询问多种响应牌；候选共享同一个时机和窗口，所选实体牌仍按自身响应模式校验并消耗。
func request_response_card_patterns(player_id: int, response_patterns: Array[String], prompt: String, context: Dictionary) -> CardInstance:
	return _card_response_service.request_response_card_patterns(player_id, response_patterns, prompt, context)


## 从响应上下文读取需要整体停用的装备槽位；缺失或格式异常时返回空数组，保持原有全部候选。
func _read_ignored_equipment_slots(response_context: Dictionary) -> Array[String]:
	return _card_response_service._read_ignored_equipment_slots(response_context)


## 返回装备实体当前所在的装备槽名；不在任何槽位时返回空字符串。
func _find_equipment_slot_for_card(player: PlayerState, equipment_card: CardInstance) -> String:
	return _card_response_service._find_equipment_slot_for_card(player, equipment_card)


## 构造指定玩家在同一响应模式集合下的私有候选；普通逐人响应与无懈同时响应共用此入口。
func _build_response_choice_candidates(player: PlayerState, allowed_patterns: Array[String], excluded_card_uids: Array[int] = [], ignored_equipment_slots: Array[String] = []) -> Array[Dictionary]:
	return _card_response_service._build_response_choice_candidates(player, allowed_patterns, excluded_card_uids, ignored_equipment_slots)


## 在独立装备被取消或判定型装备失败后重开同一响应时机，并永久排除本次已经处理的装备 UID。
func _retry_response_after_equipment_attempt(context: Dictionary, responder_id: int, response_patterns: Array[String], equipment_uid: int) -> CardInstance:
	return _card_response_service._retry_response_after_equipment_attempt(context, responder_id, response_patterns, equipment_uid)


## 把可空响应牌转换为续接安全快照；空字典稳定表示本次明确放弃或响应失效。
func _serialize_optional_response_card(response_card: CardInstance) -> Dictionary:
	return _card_response_service._serialize_optional_response_card(response_card)


## 从续接上下文恢复可空响应牌；既有 UID 不会消耗新的实体编号。
func _deserialize_optional_response_card(response_card_data: Dictionary) -> CardInstance:
	return _card_response_service._deserialize_optional_response_card(response_card_data)


## 恢复判定型装备的异步响应结果；失败时排除本装备并重开原响应窗口，成功时按原技能、卡牌或装备路由继续。
func continue_async_equipment_judgment_response(context: Dictionary, response_card: CardInstance, failed_equipment_uid: int) -> void:
	_card_response_service.continue_async_equipment_judgment_response(context, response_card, failed_equipment_uid)


## 独立装备判定完成后的结果接收；不登记第二套响应恢复类型。
func _continue_independent_equipment_response(sequence: RuleStepSequence) -> void:
	_card_response_service._continue_independent_equipment_response(sequence)


## 把一次响应选择接入可等待消费与唯一接收路由；调用方无需手工登记失牌后的恢复状态。
func begin_response_choice(context: Dictionary, selected_uids: Array[int], response_patterns: Array[String], route: String) -> RefCounted:
	return _card_response_service.begin_response_choice(context, selected_uids, response_patterns, route)


## 仅在响应全部窗口结束后调用原接收者；每个路由仍按稳定ID复核原技能或父牌。
func _dispatch_resolved_response(context: Dictionary, response_card: CardInstance, route: String) -> void:
	_card_response_service._dispatch_resolved_response(context, response_card, route)


## 按选择请求提交的 UID 消耗响应牌；再次校验区域和响应模式后进入弃牌堆并播放动画。
func _consume_response_card_uid(player_id: int, card_uid: int, response_pattern: String) -> CardInstance:
	return _card_response_service._consume_response_card_uid(player_id, card_uid, response_pattern)


## 按候选响应模式集合消耗一张实体牌；用于【桃】与【酒】等共享时机但牌名不同的单一询问窗口。
## 本入口严格区分“使用”与“打出”：两者都经处理区进入弃牌堆，都不构成一次“弃置牌”动作。
func _consume_response_card_uid_patterns(player_id: int, card_uid: int, response_patterns: Array[String], equipment_material_uids: Array[int] = [], response_skill_id: String = "", response_context: Dictionary = {}) -> CardInstance:
	return _card_response_service._consume_response_card_uid_patterns(player_id, card_uid, response_patterns, equipment_material_uids, response_skill_id, response_context)


## 创建可等待响应内容；结果对象不进入快照，由调用者的运行期步骤持有。
func begin_response_resolution(player_id: int, card_uid: int, response_patterns: Array[String], equipment_material_uids: Array[int] = [], response_skill_id: String = "", response_context: Dictionary = {}) -> RefCounted:
	return _card_response_service.begin_response_resolution(player_id, card_uid, response_patterns, equipment_material_uids, response_skill_id, response_context)


## 返回一张牌实际能够提供的响应模式；映射基于牌效语义，避免所有可被无懈的普通锦囊都被误当成【无懈可击】。
func _get_provided_response_pattern(definition: Dictionary) -> String:
	return _card_response_service._get_provided_response_pattern(definition)


## 解析一次响应请求的卡牌动作类别；优先读取内容层在响应上下文中显式声明的 response_action。
## 未显式声明时按响应模式回落：【无懈可击】【桃】【酒】只有“使用”一种合法动作，
## 【杀】与【闪】既可能被使用也可能被打出，必须由发起响应的内容显式声明，缺省按“打出”处理。
## response_patterns 故意声明为无类型 Array：内容层会以 ["shan"] 这类字面量数组直接调用本端口，
## 而 GDScript 的 Array[String] 形参在运行时拒绝无类型数组实参并抛错，因此这里只做逐元素字符串读取。
func resolve_response_action(response_context: Dictionary, response_patterns: Array) -> String:
	return _card_response_service.resolve_response_action(response_context, response_patterns)


## 返回一次卡牌动作对应的主体时机名；使用走 useCard，打出走 respond，两者互斥且不会同时派发。
func _get_card_action_main_timing(action: String) -> String:
	return _card_response_service._get_card_action_main_timing(action)


## 返回一次卡牌动作对应的音频动作模式；两种动作共用同一份音效，该字段只影响解析与诊断。
func _get_card_action_voice_mode(action: String) -> String:
	return _card_response_service._get_card_action_voice_mode(action)


## 构造一次使用或打出的公开日志；动词由动作类别决定，实体牌名沿用统一牌名格式化。
func _build_card_action_log(player: PlayerState, card: CardInstance, action: String) -> String:
	return _card_response_service._build_card_action_log(player, card, action)


## 恢复无懈可击选择；延时锦囊回到原判定步骤，普通锦囊恢复当前目标效果。
func _continue_trick_negation_choice(context: Dictionary, selected_uids: Array[int]) -> void:
	_negation_round_service._continue_trick_negation_choice(context, selected_uids)


## 把一张已经消费的无懈写入奇偶链并继续下一轮；空响应只推进当前询问游标。
func _continue_consumed_trick_negation(context: Dictionary, responder_id: int, final_negated: bool, counter_card: CardInstance) -> void:
	_negation_round_service._continue_consumed_trick_negation(context, responder_id, final_negated, counter_card)


## 记录一张实际打出的【无懈可击】并更新可回放的奇偶状态；该状态始终绑定原锦囊的当前目标。
func _record_wuxie_chain_response(context: Dictionary, responder_id: int, counter_card: CardInstance) -> void:
	_negation_round_service._record_wuxie_chain_response(context, responder_id, counter_card)


## 从当前游标继续询问无懈可击；返回 pending 表示等待选择，返回完成结果表示本轮所有角色均已放弃。
## 并行响应补充：正式对局会在同一轮为全部存活玩家登记请求，最先提交合法无懈的玩家取得本轮结算权。
func _advance_trick_negation_chain(context: Dictionary) -> Dictionary:
	return _negation_round_service._advance_trick_negation_chain(context)


## 返回是否仍有未完成无懈链；预演让出帧也视为等待，不仅检查真人选择。
func has_pending_trick_negation() -> bool:
	return _negation_round_service.has_pending_trick_negation()


## 为一名玩家登记本轮私有无懈请求；候选为空时只保留公共高亮，不创建阻塞窗口。
func _register_simultaneous_negation_choice(responder_id: int, round_context: Dictionary) -> void:
	_negation_round_service._register_simultaneous_negation_choice(responder_id, round_context)


## 等待统一 AI 响应延迟后提交本轮决定；所有 AI 计时器并行启动，先到达的合法无懈立即获胜。
func _run_simultaneous_negation_ai_after_delay(request_id: int, responder_id: int, round_id: int) -> void:
	_negation_round_service._run_simultaneous_negation_ai_after_delay(request_id, responder_id, round_id)


## 校验并提交一名玩家在同时无懈轮次中的响应；成功出牌后原子关闭同轮其他请求。
func _submit_simultaneous_negation_choice(action: PlayerAction) -> bool:
	return _negation_round_service._submit_simultaneous_negation_choice(action)


## 写入一张已经取得本轮结算权的无懈并开启下一轮；完整一轮无人响应时才恢复原锦囊。
func _continue_consumed_simultaneous_negation(context: Dictionary, responder_id: int, counter_card: CardInstance) -> void:
	_negation_round_service._continue_consumed_simultaneous_negation(context, responder_id, counter_card)


## 完成一条不再等待下一轮的同时无懈链，并恢复原卡牌、判定或出牌阶段的唯一后续流程。
func _finish_simultaneous_negation_submission(context: Dictionary) -> void:
	_negation_round_service._finish_simultaneous_negation_submission(context)


## 以系统放弃响应关闭本轮剩余请求；请求历史保留取消结果，但不会再次进入链恢复分支。
func _close_remaining_simultaneous_negation_choices() -> void:
	_negation_round_service._close_remaining_simultaneous_negation_choices()


## 把本地玩家仍活动的并行请求写入单请求兼容快照；其他玩家候选继续只通过各自网络请求传递。
func _refresh_simultaneous_choice_snapshot() -> void:
	_negation_round_service._refresh_simultaneous_choice_snapshot()


## 返回指定观察者本人仍在等待提交的全部请求 ID；普通兼容选择与同时无懈共用一个稳定清单。
## 联机客户端按“本人当前请求”解释快照字段，而单槽位 current_choice_request 只能表达一条请求：
## 并行无懈同时为多名玩家登记请求时，其他玩家的请求编号会覆盖该槽位，客户端据此对账就会把
## 自己仍在等待的无懈窗口误判为已失效并清空，表现为询问一闪而过后既不能使用也无法放弃。
## 因此这里按观察者投射本人请求清单，使界面只在权威端确实不再等待该请求时才关闭窗口。
func _get_pending_choice_request_ids(viewer_id: int) -> Array[int]:
	return _negation_round_service._get_pending_choice_request_ids(viewer_id)


## 完成异步无懈链并恢复原目标；被抵消时只跳过当前目标，未抵消时从同一目标的效果入口继续。
func _finish_trick_negation_chain(context: Dictionary, final_negated: bool) -> void:
	_negation_round_service._finish_trick_negation_chain(context, final_negated)


## 消耗并返回响应实体牌或虚拟牌；返回 null 表示玩家无法响应。
func consume_response_card(player_id: int, response_pattern: String) -> CardInstance:
	# 所有响应牌都通过统一选择请求；该入口保留给旧规则与扩展技能复用。
	var context: Dictionary = {"kind":"generic_response", "responder_id":player_id, "response_pattern":response_pattern}
	return request_response_card(player_id, response_pattern, "请选择是否响应%s。" % response_pattern, context)


## 返回一条响应选择中被点击装备的源码定义；普通手牌、失效装备或不支持当前模式时返回 null。
func _get_equipment_response_definition(choice_data: Dictionary, selected_uid: int) -> CardDefinition:
	return _card_response_service._get_equipment_response_definition(choice_data, selected_uid)


## 消耗若干已经由装备源码验证的普通手牌，并生成按材料聚合花色与颜色的虚拟响应牌。
## 装备转化的响应同样区分“使用”与“打出”，材料经处理区进入弃牌堆，不构成一次“弃置牌”动作。
func consume_virtual_equipment_response(player_id: int, equipment_uid: int, material_card_uids: Array[int], response_pattern: String, virtual_card_definition_id: String, log_message: String, response_context: Dictionary = {}) -> CardInstance:
	return _card_response_service.consume_virtual_equipment_response(player_id, equipment_uid, material_card_uids, response_pattern, virtual_card_definition_id, log_message, response_context)


## 处理普通锦囊的【无懈可击】响应链；附加上下文用于阶段型锦囊在异步响应后回到原步骤。
func resolve_trick_negation(source_id: int, target_id: int, trick_id: String, continuation_context: Dictionary = {}) -> bool:
	return _negation_round_service.resolve_trick_negation(source_id, target_id, trick_id, continuation_context)


## 返回当前是否有一条判定正在等待判定前技能或其后续选择完成；内容脚本只读取该布尔状态，不取得内部请求字典。
func has_pending_judgment_request(request_id: int = -1) -> bool:
	return not _pending_judgment_request.is_empty() if request_id < 0 else _pending_judgment_request.has(request_id)


## 建立一次可暂停判定；judgment_ai_context 公开有利/不利条件与角色价值，供【戏法】等改判定 AI 作阵营决策。
## continuation 只保存 skill 或 card 接收者的稳定 ID 与基础上下文；同步完成时直接返回判定牌，曾暂停时由对应 continue_judgment 恢复。
func request_judgment(player_id: int, reason: String, continuation: Dictionary = {}, judgment_ai_context: Dictionary = {}) -> CardInstance:
	# 同步兼容包装；结果对象准确区分本次等待与外层仍活动的判定。
	var resolution: RefCounted = begin_judgment_resolution(player_id, reason, continuation, judgment_ai_context)
	return resolution.result if resolution.completed else null


## 创建独立判定内容；每次请求拥有唯一身份，允许在任一外层判定窗口内继续创建子判定。
func begin_judgment_resolution(player_id: int, reason: String, continuation: Dictionary = {}, judgment_ai_context: Dictionary = {}) -> RefCounted:
	# 本次结果对象；失效请求也返回明确完成的空结果，不借用外层请求状态。
	var judgment_service: RefCounted = preload("res://scripts/core/judgment_resolution_service.gd").new(self)
	# 当前判定角色；死亡或离场不能发起新的取牌操作。
	var judgment_player: PlayerState = state.get_player(player_id) if state != null else null
	if state == null or state.game_over or judgment_player == null or not judgment_player.alive or judgment_player.out_of_game:
		judgment_service.completed = true
		return judgment_service
	_judgment_request_sequence += 1
	# 判定前公开数据；所有改判定策略使用同一稳定请求身份与AI上下文。
	var judge_before_data: Dictionary = {"reason":reason, "judgment_request_id":_judgment_request_sequence, "judgment_ai_context":judgment_ai_context.duplicate(true)}
	# 请求登记表仅保存稳定数据；多个判定各自完成和删除，不清空其它仍活动的请求。
	var request: Dictionary = {"request_id":_judgment_request_sequence, "player_id":player_id, "reason":reason, "event_data":judge_before_data, "continuation":continuation.duplicate(true), "was_paused":false, "parent_event_id":_current_rule_parent_event_id()}
	_pending_judgment_request[_judgment_request_sequence] = request
	judgment_service.resolve(request)
	return judgment_service


## 执行一次判定并将判定牌置入弃牌堆；返回牌对象供调用方读取花色与点数。
## 判定牌遵循无名杀 judge -> judgeResult -> cardsDiscard 顺序，并在判定者位置公开展示后由同一表现接管弃牌动画。
## 兼容旧同步调用的判定入口；没有判定前交互时立即返回结果，出现选择时返回 null 并由请求状态机完成牌面与历史收尾。
func perform_judgment(player_id: int, reason: String) -> CardInstance:
	return request_judgment(player_id, reason)


## 完成当前判定请求并在确实发生过暂停时交回稳定技能或卡牌接收者；同步调用者直接使用返回的 CardInstance。
func _complete_pending_judgment_request(judgment_card: CardInstance, request_id: int) -> CardInstance:
	if not _pending_judgment_request.has(request_id):
		return null
	# 完成请求的独立快照；先只移除自身，再执行其接收者，外层判定保持原有身份。
	var completed_request: Dictionary = (_pending_judgment_request[request_id] as Dictionary).duplicate(true)
	_pending_judgment_request.erase(request_id)
	if bool(completed_request.get("was_paused", false)):
		_dispatch_judgment_continuation(completed_request.get("continuation", {}) as Dictionary, judgment_card)
	return judgment_card


## 把异步判定结果交回创建请求的技能或卡牌定义；只按稳定 ID 定位当前实例，不保存 Callable 或内容对象引用。
func _dispatch_judgment_continuation(continuation: Dictionary, judgment_card: CardInstance) -> void:
	# 接收者类型；skill 定位本局技能实例，card 定位无状态卡牌源码定义。
	var receiver_type: String = str(continuation.get("receiver_type", ""))
	# 业务上下文；牌 UID、目标和响应信息均使用基础可序列化值。
	var context: Dictionary = (continuation.get("context", {}) as Dictionary).duplicate(true)
	if receiver_type == "skill":
		# 技能持有者与稳定技能 ID；换将或失去技能后旧判定结果安全失效。
		var skill_owner_id: int = int(continuation.get("skill_owner_id", -1))
		# 当前运行时技能实例；优先按 instance_key 精确命中，角色代次必须与请求建立时一致。
		var skill: SkillDefinition = _resolve_skill_instance_from_context(continuation)
		if skill != null and skill.matches_character_generation(int(continuation.get("skill_character_generation", -1))) and skill.can_use_effect(bool(context.get("locked_skill_segment", false))):
			skill.continue_judgment(context, judgment_card)
		return
	if receiver_type == "card":
		# 卡牌或装备源码定义；其自身根据 context.kind 复核父牌、目标和当前区域。
		var definition: CardDefinition = GameDatabase.get_card_definition(str(continuation.get("card_definition_id", "")))
		if definition != null:
			definition.continue_judgment(self, context, judgment_card)


## 清空当前判定运行时；重新开局、换回合与终局均调用本入口，防止旧选择恢复到新状态。
func _clear_pending_judgment_request() -> void:
	_pending_judgment_request.clear()


## 将处理区中的装备放入对应槽位，并处理旧装备离开时的效果。
func equip_from_processing(player_id: int, card: CardInstance) -> RefCounted:
	# 整组装备内容；与替换离区、持续实例安装共享完整等待边界。
	var resolution: RefCounted = preload("res://scripts/core/equipment_resolution_service.gd").new(self)
	resolution.begin(player_id, card.uid if card != null else -1, str(GameDatabase.get_card(card.definition_id).get("slot", "")) if card != null else "")
	return resolution


## 将处理区中的延时锦囊放入目标判定区。
func place_delayed_trick(target_id: int, card: CardInstance) -> CardMoveResolutionService:
	# 原实体身份；失败时原生父牌回收仍在处理区的材料。
	var card_uid: int = card.uid if card != null else -1
	return begin_card_move(card_uid, "judgment", target_id, "add_judge", {"allowed_source_zones":["processing"], "on_complete":Callable(self, "_complete_delayed_placement").bind(card_uid)})


## 延时牌安装完整结束后记录实际结果；取消不写入虚假的判定区日志。
func _complete_delayed_placement(result: Dictionary, card_uid: int) -> void:
	# 本次真实安装事实；移牌After再次离区也不撤销原事实。
	var installed: bool = bool(result.get("success", false))
	# 原父用牌；未成功进入判定区时恢复正常弃牌回收。
	var use_context: Dictionary = _card_use_contexts.get(card_uid, {}) as Dictionary
	if not use_context.is_empty():
		use_context["destination"] = "judgment" if installed else "discard"
		use_context["content_complete"] = true
	if installed:
		add_log("%s的判定区加入了%s。" % [format_player_log_name(int(result.target_player_id)), format_card_log_name((_find_card_location_by_uid(int(result.get("card_uid", card_uid))) as Dictionary).get("card"))])



## 请求来源角色自主选择并弃置目标区域的一张牌；候选固定按手牌、装备、判定区排列。
func discard_one_from_player(_source_id: int, target_id: int, parent_card_uid: int = -1) -> void:
	# 目标全部区域牌；不可见手牌只公开牌背，受保护装备仍保留暗置展示所需的只读牌面。
	var display_candidates: Array[Dictionary] = _build_player_zone_candidates(_source_id, target_id)
	# 实际可弃置候选；目标技能拒绝的防具或宝物不会进入权威提交集合。
	var candidates: Array[Dictionary] = []
	for candidate: Dictionary in display_candidates:
		# 当前候选实体；按区域和槽位复核目标技能的弃置保护规则。
		var candidate_card: CardInstance = _find_player_zone_card(target_id, int(candidate.get("uid", -1)))
		if can_discard_player_card(_source_id, target_id, candidate_card, str(candidate.get("zone", "")), str(candidate.get("slot", ""))):
			candidates.append(candidate)
	# 本次选择上下文；人类稍后提交时据此恢复过河拆桥结算并收尾处理区卡牌。
	var context: Dictionary = {"kind":"discard_target", "source_id":_source_id, "target_id":target_id, "parent_card_uid":parent_card_uid, "display_candidates":display_candidates}
	# 选择结果；AI 会通过 choose_cards 同步返回，人类则保持请求挂起。
	var selected_uids: Array[int] = request_card_choice(_source_id, "选择弃置牌", "请选择目标区域内的一张牌", candidates, 1, 1, false, context)
	if has_pending_card_choice() or selected_uids.is_empty():
		return
	_discard_selected_player_card(target_id, selected_uids[0], _source_id)


## 请求来源角色自主选择并获得目标区域的一张牌；所有区域共用同一个选择组件。
func take_one_from_player(source_id: int, target_id: int, parent_card_uid: int = -1) -> void:
	# 目标区域候选；顺序与界面要求一致，手牌位于最上方。
	var candidates: Array[Dictionary] = _build_player_zone_candidates(source_id, target_id)
	# 本次选择上下文；延迟提交后用于恢复顺手牵羊结算。
	var context: Dictionary = {"kind":"steal_target", "source_id":source_id, "target_id":target_id, "parent_card_uid":parent_card_uid}
	# 选择结果；AI 与人类都只能从本次候选 UID 中提交。
	var selected_uids: Array[int] = request_card_choice(source_id, "选择获得牌", "请选择要获得的一张牌", candidates, 1, 1, false, context)
	if has_pending_card_choice() or selected_uids.is_empty():
		return
	_take_selected_player_card(source_id, target_id, selected_uids[0])


## 返回来源角色当前可以弃置的目标区域候选；目标技能保护规则在生成候选与最终移动时各复核一次。
func get_opportunity_discard_candidates(source_id: int, target_id: int) -> Array[Dictionary]:
	# 目标全部区域候选；隐藏手牌保留牌背语义，公开装备与判定牌保留完整牌面。
	var display_candidates: Array[Dictionary] = _build_player_zone_candidates(source_id, target_id)
	# 实际可弃置候选；任一保护技能拒绝的牌不会进入结果。
	var result: Array[Dictionary] = []
	for candidate: Dictionary in display_candidates:
		# 当前候选实体；用于读取真实区域和装备槽并执行技能保护纯查询。
		var candidate_card: CardInstance = _find_player_zone_card(target_id, int(candidate.get("uid", -1)))
		if can_discard_player_card(source_id, target_id, candidate_card, str(candidate.get("zone", "")), str(candidate.get("slot", ""))):
			result.append(candidate.duplicate(true))
	return result


## 弃置目标区域内玩家明确选择的多张牌；每张独立复核位置与保护规则，返回实际弃置数量。
func discard_selected_player_cards(target_id: int, selected_uids: Array[int], source_id: int = -1, on_complete: Callable = Callable()) -> int:
	# 结果仅在没有暂停时同步返回；费用后续应使用on_complete或begin_discard_cards结果槽。
	var resolution: RefCounted = begin_discard_cards(target_id, selected_uids, ["hand", "equipment", "judgment"], source_id, "discard_selected_player_cards", on_complete)
	return resolution.count if resolution.completed else 0


## 创建可等待的批量弃牌；最终数量在completed后读取，或由on_complete接收一次。
func begin_discard_cards(player_id: int, selected_uids: Array[int], zones: Array[String] = ["hand", "equipment", "judgment"], source_id: int = -1, reason: String = "discard", on_complete: Callable = Callable(), trigger_loss_effects: bool = true) -> RefCounted:
	# 本批次独立结果；嵌套弃牌不会覆盖或混入其他批次。
	var resolution: RefCounted = preload("res://scripts/core/card_batch_resolution_service.gd").new(self)
	resolution.begin(player_id, selected_uids, "discard", zones, source_id, -1, reason, on_complete, false, trigger_loss_effects)
	return resolution


## 创建获得区域牌的可等待批次；原区域与接收者代次在每张移动前重新校验。
func begin_gain_cards(receiver_id: int, target_id: int, selected_uids: Array[int], zones: Array[String] = ["hand", "equipment", "judgment"], reason: String = "gain", on_complete: Callable = Callable(), allow_out_of_game: bool = false) -> RefCounted:
	# 获得结果；不允许同角色同区移动制造获得事实。
	var resolution: RefCounted = preload("res://scripts/core/card_batch_resolution_service.gd").new(self)
	if receiver_id == target_id:
		resolution.completed = true
		if on_complete.is_valid():
			on_complete.call(0)
		return resolution
	resolution.begin(target_id, selected_uids, "gain", zones, -1, receiver_id, reason, on_complete, allow_out_of_game)
	return resolution


## 将目标区域内一张明确选择的牌交给来源角色；公开包装保留内部统一移牌、装备离开与动画逻辑。
func take_selected_player_card(source_id: int, target_id: int, card_uid: int) -> CardMoveResolutionService:
	return _take_selected_player_card(source_id, target_id, card_uid)


## 构建一名角色可选择的手牌、装备和判定牌快照；顺序严格为手牌区、装备区、判定区。
func _build_player_zone_candidates(viewer_id: int, target_id: int, include_hand: bool = true, include_equipment: bool = true, include_judgment: bool = true) -> Array[Dictionary]:
	# 候选结果；每项包含稳定 UID、区域和可见性，供同一选择组件分区展示。
	var result: Array[Dictionary] = []
	# 被查看目标；无效 ID 返回空候选。
	var target: PlayerState = state.get_player(target_id)
	if target == null:
		return result
	if include_hand:
		for hand_card: CardInstance in target.hand:
			# 手牌是否对选择者可见；本人选择自己的牌时展示正面，其他角色默认只见牌背。
			var hand_visible: bool = viewer_id == target_id
			result.append(_serialize_choice_candidate(hand_card, target_id, "hand", hand_visible))
	if include_equipment:
		for slot: String in ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]:
			if target.equipment.has(slot):
				result.append(_serialize_choice_candidate(target.equipment[slot] as CardInstance, target_id, "equipment", true, slot))
	if include_judgment:
		for judgment_card: CardInstance in target.judgment_area:
			result.append(_serialize_choice_candidate(judgment_card, target_id, "judgment", true))
	return result


## 按稳定 UID 查找目标手牌、装备或判定区中的实体；只读查询不改变任何区域顺序。
func _find_player_zone_card(target_id: int, card_uid: int) -> CardInstance:
	# 目标玩家；不存在时没有可查询区域。
	var target: PlayerState = state.get_player(target_id) if state != null else null
	if target == null:
		return null
	# 普通手牌；优先命中可避免遍历公开装备。
	var hand_card: CardInstance = target.find_hand_card(card_uid)
	if hand_card != null:
		return hand_card
	for equipment_variant: Variant in target.equipment.values():
		# 当前装备实体；UID匹配时返回原对象供保护技能纯查询。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		if equipment_card != null and equipment_card.uid == card_uid:
			return equipment_card
	for judgment_card: CardInstance in target.judgment_area:
		if judgment_card.uid == card_uid:
			return judgment_card
	return null


## 把实体牌转换为选择候选；隐藏候选只保留 UID 和牌背语义，不携带牌面定义。
func _serialize_choice_candidate(card: CardInstance, owner_id: int, zone: String, visible: bool, slot: String = "") -> Dictionary:
	# 可见牌面数据；隐藏手牌不发送定义、花色和点数。
	var card_data: Dictionary = card.to_dict() if visible else {"uid":card.uid, "definition_id":"", "suit":"none", "rank":0, "zone":zone, "owner_id":owner_id}
	return {"uid":card.uid, "owner_id":owner_id, "zone":zone, "slot":slot, "visible":visible, "card_data":card_data}


## 弃置目标区域内指定 UID 的牌；区域查找基于实体 UID，不依赖候选数组下标。
func _discard_selected_player_card(target_id: int, card_uid: int, source_id: int = -1) -> CardMoveResolutionService:
	return _begin_single_discard(card_uid, target_id, ["hand", "equipment", "judgment"], source_id)


## 将目标区域内指定 UID 的牌交入来源角色手牌，并发出从目标武将到获得者的移动动画。
func _take_selected_player_card(source_id: int, target_id: int, card_uid: int) -> CardMoveResolutionService:
	# 获得者状态；所有取得牌最终进入其手牌。
	var source: PlayerState = state.get_player(source_id)
	# 失去牌的目标状态；无效玩家直接失败。
	var target: PlayerState = state.get_player(target_id)
	# 实际取得牌；按 UID 搜索三个区域，搜索顺序不影响玩家已经作出的选择。
	var taken_card: CardInstance = _find_player_zone_card(target_id, card_uid) if target != null else null
	# 移动前区域；表现层据此从目标角色锚点开始飞行。
	# 该来源现由 CardMovementService 在移动前写入统一事件，避免获得牌出现两次动画。
	return begin_card_move(card_uid, "hand", source_id, "gain", {"enabled":source != null and target != null and taken_card != null, "source_player_id":target_id, "allowed_source_zones":["hand", "equipment", "judgment"], "visible_to":[source_id], "on_complete":_log_taken_player_card.bind(source_id, target_id)})


## 区域取得的事实日志；仅在移动和其After完成后记录，前置取消不记取得。
func _log_taken_player_card(result: Dictionary, source_id: int, target_id: int) -> void:
	if not bool(result.get("success", false)):
		return
	# 当前实体；After中再次移走时不重建牌对象。
	var taken_card: CardInstance = (_find_card_location_by_uid(int(result.get("card_uid", -1))) as Dictionary).get("card") as CardInstance
	add_log("%s获得了%s的%s。" % [state.get_player(source_id).display_name, state.get_player(target_id).display_name, format_gained_card_log_name(taken_card) if taken_card != null else "一张牌"])


## 恢复延迟的过河拆桥或顺手牵羊选择，并在效果完成后把原锦囊移入弃牌堆。
func _continue_target_card_choice(context: Dictionary, selected_uids: Array[int], is_steal: bool) -> void:
	if selected_uids.is_empty():
		return
	# 先完成移动及其子技能，再推进父目标；完成步骤不通过全局有无选择推测。
	var steps: Array[Callable] = [_apply_target_card_choice, _finish_target_card_choice]
	run_rule_sequence(steps, {"rule_context":context, "selected_uids":selected_uids, "is_steal":is_steal})


## 区域选择主体；恢复时由移动入口重新校验实体UID和所在区域。
func _apply_target_card_choice(sequence: RuleStepSequence) -> void:
	# 已接受的选择上下文；父牌、来源和目标均使用稳定ID。
	var context: Dictionary = sequence.context.rule_context
	# 来源角色 ID；顺手牵羊需要把牌交给该角色。
	var source_id: int = int(context.get("source_id", -1))
	# 目标角色 ID；所选 UID 必须仍位于其区域。
	var target_id: int = int(context.get("target_id", -1))
	# 来源有效性复核；等待选择期间来源阵亡时【过河拆桥】【顺手牵羊】已经整体失效，
	# 既不能继续移动目标区域的牌，更不能把牌交给已经阵亡的角色；牌仍由后续步骤正常收尾进弃牌堆。
	if resolve_card_effect_source_id(source_id) < 0:
		return
	if bool(sequence.context.is_steal):
		_take_selected_player_card(source_id, target_id, int(sequence.context.selected_uids[0]))
	else:
		_discard_selected_player_card(target_id, int(sequence.context.selected_uids[0]), source_id)


## 区域移动触发的技能与装备事件必须先结算；父锦囊目标完成步骤只登记一次稳定续接点。
func _finish_target_card_choice(sequence: RuleStepSequence) -> void:
	# 原父牌UID；完成入口会忽略已经失效的牌。
	var parent_card_uid: int = int(sequence.context.rule_context.get("parent_card_uid", -1))
	_complete_active_card_target(parent_card_uid)


## 弃置指定手牌 UID；返回是否成功，供火攻与装备技能复用。
func discard_card_from_hand(player_id: int, card_uid: int) -> CardMoveResolutionService:
	# 原手牌实体只在提交时离区；取消或代次变化时仍保留在原数组。
	return _begin_single_discard(card_uid, player_id, ["hand"])


## 弃置指定角色当前全部普通手牌；使用UID副本逐张移动，等待期间新增手牌不会被追溯加入本次效果。
func discard_all_hand_cards(player_id: int, source_id: int = -1, reason: String = "discard_all_hand") -> RefCounted:
	# 本次手牌UID副本；实体移动期间原数组会缩短，不能直接遍历并删除。
	var hand_uids: Array[int] = get_hand_card_uids(player_id)
	return begin_discard_cards(player_id, hand_uids, ["hand"], source_id, reason, func(discarded_count: int) -> void:
		if discarded_count <= 0:
			return
		add_log("%s因%s弃置了全部手牌。" % [format_player_log_name(player_id), format_log_reason(reason)])
		if source_id >= 0:
			observe_skill_identity_behavior(source_id, [player_id], {"target_result":-1.0})
	)


## 将一名其他角色当前全部普通手牌依次交给获得者；手牌副本锁定结算开始时的范围，进入手牌的牌不会再次转移。
func gain_all_hand_cards(receiver_id: int, target_id: int, reason: String = "gain_all_hand") -> int:
	# 当前手牌副本；之后进入目标手牌的实体不追溯加入本次获得。
	var resolution: RefCounted = begin_gain_cards(receiver_id, target_id, get_hand_card_uids(target_id), ["hand"], reason)
	return resolution.count if resolution.completed else 0


## 弃置玩家区域内至多指定数量的牌；选择顺序为手牌、装备、判定区。
func discard_n_from_player(player_id: int, count: int) -> void:
	# 按原先手牌、装备、判定顺序锁定有限UID清单，取消不导致同一张被无限重试。
	var selected_uids: Array[int] = []
	for candidate: Dictionary in _build_player_zone_candidates(player_id, player_id):
		if selected_uids.size() >= maxi(count, 0):
			break
		selected_uids.append(int(candidate.get("uid", -1)))
	begin_discard_cards(player_id, selected_uids, ["hand", "equipment", "judgment"], player_id, "discard_n_from_player")


## 返回玩家手牌、装备与判定区的可弃置牌总数。
func get_discardable_count(player_id: int) -> int:
	# 指定玩家状态；不存在时数量为0。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return 0
	return player.hand.size() + player.equipment.size() + player.judgment_area.size()


## 返回指定角色当前普通手牌UID副本；交换手牌时先锁定原集合，后续获得的新牌不追溯加入。
func get_hand_card_uids(player_id: int) -> Array[int]:
	# 手牌UID结果；不存在的角色返回空数组。
	var result: Array[int] = []
	# 指定角色；只读取当前普通手牌，不包含木牛“粮”。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null:
		return result
	for card: CardInstance in player.hand:
		result.append(card.uid)
	return result


## 将权威状态中任意牌堆、弃牌堆或角色区域实体按UID交入指定角色手牌；装备离区效果与私有知识由统一移动端口处理。
func gain_card_to_hand_by_uid(receiver_id: int, card_uid: int, reason: String = "gain_card", allow_out_of_game: bool = false, source_snapshot: Dictionary = {}, commit_validation: Callable = Callable()) -> CardMoveResolutionService:
	# 获得者；死亡角色不能获得牌，离场角色仅在明确模式效果下允许。
	# 玩家区域的有效性在移动服务的前置和提交边界统一复核。
	# 实体当前位置；包含牌对象、区域、原持有者和装备槽，等待期间变化会使本次UID安全失败。
	var location: Dictionary = _find_card_location_by_uid(card_uid)
	# 待获得实体；处理区中的牌属于未完成规则，不允许被独立获得效果截走。
	var card: CardInstance = location.get("card") as CardInstance
	# 真实来源区域；决定公共牌堆获牌的私有知识重置策略。
	var source_zone: String = str(location.get("zone", ""))
	# 真实来源持有者；登记到请求，防止异步期间获得另一持有者的同一实体。
	var source_owner_id: int = int(location.get("owner_id", -1))
	# 装备离区持有者；白银狮子、木牛流马和持续装备实例必须在实体移动前完成统一清理。
	# 离区效果由移动服务在实际提交后、后置时机前执行，前置取消不能产生副作用。
	# 牌堆与弃牌堆进入手牌时重置为接收者私有知识；公开角色区域牌沿用已经公开的历史知识。
	# 当前知识说明：已由全部存活角色知晓的公开弃牌堆实体属于例外，移动后继续保留历史知识并显示具体获得牌。
	# 移动前公开知识；公开弃牌堆选择若已被全部存活角色知晓，进入手牌后仍保持该历史知识并在日志中写出牌面。
	var source_card_known_to_all: bool = card != null and is_card_known_to_all_players(card)
	# 摸牌堆实体始终重置为接收者私有；弃牌堆中并非全体已知的检索结果同样隐藏，公开选定实体则保留知识。
	var reset_hand_knowledge: bool = source_zone == "draw_pile" or (source_zone == "discard_pile" and not source_card_known_to_all)
	# 请求约束；批量调用者可以锁定最初位置和双方代次，防止等待后消费新武将区域。
	var options: Dictionary = {"source_player_id":source_owner_id, "allowed_source_zones":["hand", "equipment", "judgment", "wooden_ox", "draw_pile", "discard_pile"], "visible_to":[receiver_id], "reset_hand_knowledge":reset_hand_knowledge, "allow_out_of_game":allow_out_of_game, "on_complete":_log_single_card_gain.bind(receiver_id, reason)}
	if not source_snapshot.is_empty():
		options["source_player_id"] = int(source_snapshot.get("owner_id", -1))
		options["source_zone"] = str(source_snapshot.get("zone", ""))
		options["source_character_generation"] = int(source_snapshot.get("character_generation", -1))
		if source_snapshot.has("receiver_character_generation"):
			options["target_character_generation"] = int(source_snapshot.receiver_character_generation)
	if commit_validation.is_valid():
		options["commit_validation"] = commit_validation
	return begin_card_move(card_uid, "hand", receiver_id, reason, options)


## 创建独立单牌移动；结果对象completed为true后再读取result.success，调用后下一条规则步骤自动等待。
func begin_card_move(card_uid: int, to_zone: String, target_player_id: int = -1, reason: String = "move", options: Dictionary = {}) -> CardMoveResolutionService:
	# 当前请求的唯一游标；嵌套操作创建独立对象，不覆盖祖先结果。
	var movement: CardMoveResolutionService = CardMoveResolutionService.new(self)
	movement.resolve(card_uid, to_zone, target_player_id, reason, options)
	return movement


## 实际获得及其After结束后记录事实；被前置取消的请求不写虚假获得日志。
func _log_single_card_gain(result: Dictionary, receiver_id: int, reason: String) -> void:
	if not bool(result.get("success", false)):
		return
	# 已移动实体的当前位置；After再次移动不会抹去已发生的获得事实。
	var card: CardInstance = (_find_card_location_by_uid(int(result.get("card_uid", -1))) as Dictionary).get("card") as CardInstance
	# 可读牌面；已经不在权威区域中的实体不重建对象或泄露旧私有牌面。
	var card_text: String = format_gained_card_log_name(card) if card != null else "一张牌"
	add_log("%s因%s获得了%s。" % [format_player_log_name(receiver_id), format_log_reason(reason), card_text])


## 返回指定回合角色在指定全局回合的出牌阶段进入弃牌堆、且当前仍留在弃牌堆的实体牌候选。
## suit 为空时返回全部四花色牌，指定花色时只保留完全匹配项；结果按首次符合条件的移动历史顺序排列。
func get_turn_play_discard_candidates(_viewer_id: int, turn_number: int, turn_player_id: int, suit: String = "") -> Array[Dictionary]:
	# 最终候选；弃牌堆属于公开区域，viewer_id 仅保留与其他候选接口一致的观察者参数语义。
	var result: Array[Dictionary] = []
	if state == null or turn_number <= 0 or turn_player_id < 0:
		return result
	# 当前仍位于弃牌堆的实体映射；等待期间离开的旧 UID 不会重新进入候选。
	var discard_cards_by_uid: Dictionary = {}
	for discarded_card: CardInstance in state.discard_pile:
		discard_cards_by_uid[discarded_card.uid] = discarded_card
	# 已加入结果的 UID；同一实体在本阶段多次进入弃牌堆时仍只展示一次。
	var appended_uids: Dictionary = {}
	_ensure_card_movement()
	# 当前历史移动；只统计指定回合、指定行动角色、play 阶段真实进入弃牌堆的记录。
	# 该筛选现已在移牌组件写入索引时完成，控制器直接读取符合上述条件的UID短桶。
	# 本回合候选UID；移牌组件已按回合号和行动角色索引，查询范围不再随整局历史长度增长。
	var indexed_card_uids: Array[int] = card_movement.get_turn_play_discard_uids(turn_number, turn_player_id)
	# 当前索引桶实体UID；循环只处理目标回合的短数组，不接触其他回合历史。
	for card_uid: int in indexed_card_uids:
		# 当前实体 UID；必须仍在弃牌堆且尚未加入结果。
		if appended_uids.has(card_uid) or not discard_cards_by_uid.has(card_uid):
			continue
		# 当前弃牌实体；无花色虚拟牌不满足任何实体花色条件。
		var card: CardInstance = discard_cards_by_uid[card_uid] as CardInstance
		if card == null or card.suit not in ["spade", "heart", "club", "diamond"] or (not suit.is_empty() and card.suit != suit):
			continue
		appended_uids[card_uid] = true
		result.append(_serialize_choice_candidate(card, -1, "discard_pile", true))
	return result


## 获得一张仍符合指定回合出牌阶段弃牌历史的牌；选择等待期间离区、换花色条件或旧回合 UID 均会失败。
func gain_turn_play_discard_card(receiver_id: int, card_uid: int, turn_number: int, turn_player_id: int, suit: String, reason: String = "gain_turn_play_discard") -> CardMoveResolutionService:
	# 当前合法候选；最终移动前再次按完整历史和现区域复核，客户端不能仅凭旧窗口 UID 取得其他弃牌。
	if not _is_current_turn_play_discard_gain_valid(receiver_id, card_uid, turn_number, turn_player_id, suit):
		return begin_card_move(card_uid, "hand", receiver_id, reason, {"enabled":false})
	return gain_card_to_hand_by_uid(receiver_id, card_uid, reason, false, {}, Callable(self, "_is_current_turn_play_discard_gain_valid").bind(receiver_id, card_uid, turn_number, turn_player_id, suit))


## 同一条件在请求前和提交前各校验一次；只读索引与当前牌面，不移动实体或派发效果。
func _is_current_turn_play_discard_gain_valid(receiver_id: int, card_uid: int, turn_number: int, turn_player_id: int, suit: String) -> bool:
	# 原回合候选；使用短索引桶及当前弃牌堆，不扫描整局历史。
	var candidates: Array[Dictionary] = get_turn_play_discard_candidates(receiver_id, turn_number, turn_player_id, suit)
	# 当前候选；前置窗口改变花色或离区后不再满足原请求。
	for candidate: Dictionary in candidates:
		if int(candidate.get("uid", -1)) == card_uid:
			return true
	return false


## 返回一张实体牌的当前权威位置；结果只供控制器语义端口使用，不向客户端公开对象引用。
func get_card_location_snapshot(card_uid: int) -> Dictionary:
	# 权威位置；实体引用仅在本函数内部用于提取身份。
	var location: Dictionary = _find_card_location_by_uid(card_uid)
	if location.is_empty():
		return {}
	# 当前持有者；公共区域代次固定-1。
	var owner: PlayerState = state.get_player(int(location.get("owner_id", -1))) if state != null else null
	return {"card_uid":card_uid, "zone":str(location.get("zone", "")), "owner_id":int(location.get("owner_id", -1)), "slot":str(location.get("slot", "")), "character_generation":owner.character_generation if owner != null else -1}


## 查回内部牌实体；内容侧应使用get_card_location_snapshot获取不含引用的稳定位置。
func _find_card_location_by_uid(card_uid: int) -> Dictionary:
	for card: CardInstance in state.draw_pile:
		if card.uid == card_uid:
			return {"card":card, "zone":"draw_pile", "owner_id":-1, "slot":""}
	for card: CardInstance in state.discard_pile:
		if card.uid == card_uid:
			return {"card":card, "zone":"discard_pile", "owner_id":-1, "slot":""}
	for card: CardInstance in state.processing_area:
		if card.uid == card_uid:
			return {"card":card, "zone":"processing", "owner_id":-1, "slot":""}
	for player: PlayerState in state.players:
		for card: CardInstance in player.hand:
			if card.uid == card_uid:
				return {"card":card, "zone":"hand", "owner_id":player.player_id, "slot":""}
		# 木牛流马“粮”；与普通手牌同属可使用或打出的牌源，缺少该分支会让“粮”在标准移牌流程中找不到来源区域而静默失败。
		# 区域名必须返回稳定标识 "wooden_ox"，与 CardMovementService 的区域读写、移牌生命周期 lose 判定保持同一字符串。
		for card: CardInstance in player.wooden_ox_storage:
			if card.uid == card_uid:
				return {"card":card, "zone":"wooden_ox", "owner_id":player.player_id, "slot":""}
		for card: CardInstance in player.judgment_area:
			if card.uid == card_uid:
				return {"card":card, "zone":"judgment", "owner_id":player.player_id, "slot":""}
		for slot_variant: Variant in player.equipment.keys():
			# 当前装备槽与实体；交换和全场获得需要保留槽位信息。
			var slot: String = str(slot_variant)
			var equipment_card: CardInstance = player.equipment[slot] as CardInstance
			if equipment_card != null and equipment_card.uid == card_uid:
				return {"card":equipment_card, "zone":"equipment", "owner_id":player.player_id, "slot":slot}
	# 持久虚拟牌的额外原材料；内部区域不成为普通区域候选，但按UID查询和存档仍可追踪。
	var roots: Array[CardInstance] = []
	roots.assign(state.processing_area)
	for player: PlayerState in state.players:
		roots.append_array(player.equipment.values())
		roots.append_array(player.judgment_area)
	for primary: CardInstance in roots:
		for material: CardInstance in primary.persistent_materials:
			if material.uid == card_uid:
				return {"card":material, "zone":"persistent_material", "owner_id":primary.owner_id, "slot":"", "parent_card_uid":primary.uid}
	return {}


## 返回牌堆、弃牌堆和全场装备区/判定区中的全部装备牌UID；手牌中的装备牌不属于“场上的牌”。
func get_all_global_equipment_card_uids() -> Array[int]:
	# 全部装备牌UID；牌堆和弃牌堆按顶部向下，场上按座次与标准装备槽顺序排列。
	var result: Array[int] = []
	for draw_index: int in range(state.draw_pile.size() - 1, -1, -1):
		# 摸牌堆候选；只按静态type识别装备牌。
		var draw_card: CardInstance = state.draw_pile[draw_index]
		if str(GameDatabase.get_card(draw_card.definition_id).get("type", "")) == "equipment":
			result.append(draw_card.uid)
	for discard_index: int in range(state.discard_pile.size() - 1, -1, -1):
		# 弃牌堆候选；已经在结果中的实体不会重复出现于其他权威区域。
		var discard_card: CardInstance = state.discard_pile[discard_index]
		if str(GameDatabase.get_card(discard_card.definition_id).get("type", "")) == "equipment":
			result.append(discard_card.uid)
	for player: PlayerState in state.players:
		for slot: String in ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]:
			if player.equipment.has(slot):
				result.append((player.equipment[slot] as CardInstance).uid)
		for judgment_card: CardInstance in player.judgment_area:
			if str(GameDatabase.get_card(judgment_card.definition_id).get("type", "")) == "equipment":
				result.append(judgment_card.uid)
	return result


## 从牌堆和弃牌堆顶部方向选出至多指定张牌名互不相同的延时锦囊牌UID；本函数只锁定实体，不执行移动。
func get_distinct_delayed_trick_card_uids(count: int) -> Array[int]:
	# 结果UID与已选定义ID；“牌名不同”使用稳定definition_id判定，不受双名称设置影响。
	var result: Array[int] = []
	var selected_definition_ids: Dictionary = {}
	# 按规则检索顺序拼接摸牌堆顶部向下与弃牌堆顶部向下的实体。
	var ordered_cards: Array[CardInstance] = []
	for draw_index: int in range(state.draw_pile.size() - 1, -1, -1):
		ordered_cards.append(state.draw_pile[draw_index])
	for discard_index: int in range(state.discard_pile.size() - 1, -1, -1):
		ordered_cards.append(state.discard_pile[discard_index])
	for card: CardInstance in ordered_cards:
		# 当前延时锦囊定义；必须同时属于锦囊牌且delayed=true。
		var definition: Dictionary = GameDatabase.get_card(card.definition_id)
		if str(definition.get("type", "")) != "trick" or not bool(definition.get("delayed", false)) or selected_definition_ids.has(card.definition_id):
			continue
		selected_definition_ids[card.definition_id] = true
		result.append(card.uid)
		if result.size() >= maxi(count, 0):
			break
	return result


## 为“每名角色区域内随机若干张牌”锁定随机UID；接收者自己的普通手牌已归其所有，不进入无意义获得候选。
func get_random_zone_card_uids_for_each_player(receiver_id: int, count_each: int) -> Array[int]:
	# 最终随机UID；按座次逐名角色追加，每名角色最多贡献count_each张。
	var result: Array[int] = []
	for player: PlayerState in state.players:
		if player == null or not player.alive:
			continue
		# 当前角色可实际移入接收者手牌的区域UID；自己仅包含装备和判定牌。
		var candidate_uids: Array[int] = []
		if player.player_id != receiver_id:
			for hand_card: CardInstance in player.hand:
				candidate_uids.append(hand_card.uid)
		for slot: String in ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]:
			if player.equipment.has(slot):
				candidate_uids.append((player.equipment[slot] as CardInstance).uid)
		for judgment_card: CardInstance in player.judgment_area:
			candidate_uids.append(judgment_card.uid)
		# Fisher-Yates洗牌只影响本次候选副本，权威区域顺序保持不变。
		for shuffle_index: int in range(candidate_uids.size() - 1, 0, -1):
			var swap_index: int = _rng.randi_range(0, shuffle_index)
			var temporary_uid: int = candidate_uids[shuffle_index]
			candidate_uids[shuffle_index] = candidate_uids[swap_index]
			candidate_uids[swap_index] = temporary_uid
		for candidate_index: int in range(mini(maxi(count_each, 0), candidate_uids.size())):
			result.append(candidate_uids[candidate_index])
	state.random_history.append({"kind":"opportunity_random_zone_cards", "receiver_id":receiver_id, "count_each":count_each, "card_uids":result.duplicate()})
	return result


## 从候选集合中等概率取一项并写入随机历史；技能随机效果必须经此入口，禁止自建随机源或裸随机数。
## 使用全局 _rng，保证固定种子下可复现、存档 rng_state 恢复后结果一致、联机各端判定统一。
## 返回索引而非元素：调用方保留自己对候选数组的类型控制，异构候选无需统一返回值类型。
## candidate_count 不大于0时返回-1，表示没有可选项，由调用方按“本次无效果”处理而不在此抛错。
func pick_random_candidate_index(candidate_count: int, history_kind: String = "", history_data: Dictionary = {}) -> int:
	if candidate_count <= 0:
		return -1
	# 权威随机索引；与区域内随机取牌共用同一套随机流，闭区间取值覆盖全部候选。
	var picked_index: int = _rng.randi_range(0, candidate_count - 1)
	# 随机历史条目；固定kind便于测试与复盘检索，候选规模与命中索引始终记录以支持复现。
	var history_entry: Dictionary = {
		"kind":(history_kind if not history_kind.is_empty() else "skill_random_pick"),
		"candidate_count":candidate_count,
		"picked_index":picked_index,
	}
	history_entry.merge(history_data, true)
	state.random_history.append(history_entry)
	return picked_index


## 将指定角色当前全部普通手牌持续视为同一牌名，实体离开该角色手牌区时由统一移动边界自动恢复原定义。
func set_all_hand_cards_view_as(player_id: int, view_as_definition_id: String, source_id: String = "runtime", allow_out_of_game: bool = false) -> int:
	# 目标角色；无效定义、死亡或未获许可的离场角色不修改任何实体牌。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or GameDatabase.get_card(view_as_definition_id).is_empty():
		return 0
	# 实际建立或已经满足视为名称的手牌数；用于日志和测试确认范围。
	var affected_count: int = 0
	for card: CardInstance in player.hand:
		if card.definition_id == view_as_definition_id or card.set_hand_view_as(view_as_definition_id, source_id):
			affected_count += 1
	if affected_count > 0:
		add_log("%s的%d张手牌视为%s，直到各自离开手牌区。" % [format_player_state_log_name(player), affected_count, format_card_definition_log_name(view_as_definition_id)])
		_emit_state()
	return affected_count


## 将指定角色的一张普通手牌持续视为指定牌名，并在同一视为中复制该牌的花色与点数；实体离开该角色手牌区时自动恢复。
## 与 set_all_hand_cards_view_as 的差别只在牌面：本入口用于“连花色点数一起视为”，覆写后的花色点数会被全部既有规则读取点直接读到。
## 本端口只负责写入视为与记录日志，不判断发动次数、时机或目标合法性，这些规则属于调用方技能内容。
func set_hand_card_view_as_with_face(player_id: int, card_uid: int, view_as_definition_id: String, suit: String, rank: int, source_id: String = "runtime") -> bool:
	# 目标持有者；死亡或离场角色不能获得新的手牌视为，避免效果落在已失效的座位上。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or player.out_of_game:
		return false
	# 逻辑牌定义；不存在的牌名不允许写入，避免产生无法解析的实体牌名。
	if GameDatabase.get_card(view_as_definition_id).is_empty():
		return false
	# 目标实体牌；必须仍位于该角色的普通手牌区，装备区与木牛“粮”不属于手牌区。
	var card: CardInstance = player.find_hand_card(card_uid)
	if card == null or not card.set_hand_view_as_with_face(view_as_definition_id, suit, rank, source_id):
		return false
	# 日志文本复用统一实体牌描述；describe_card 读取的正是覆写后的逻辑牌名与逻辑花色点数。
	add_log("%s的一张手牌视为%s，直到离开其手牌区。" % [format_player_state_log_name(player), describe_card(card)])
	_emit_state()
	return true


## 为指定持有者的一张普通手牌写入通用标记标签；标签不改变牌名，并在实体离开当前手牌区时自动清除。
func set_hand_card_mark_tag(holder_id: int, card_uid: int, tag_id: String, tag_data: Dictionary) -> bool:
	# 当前手牌持有者；死亡、离场或不存在的角色不能获得新的手牌标记。
	var holder: PlayerState = state.get_player(holder_id) if state != null else null
	# 当前手牌实体；UID必须仍位于指定角色的普通手牌区。
	var card: CardInstance = holder.find_hand_card(card_uid) if holder != null else null
	if holder == null or not holder.alive or holder.out_of_game or card == null or not card.set_hand_mark_tag(tag_id, tag_data):
		return false
	_emit_state()
	return true


## 返回两名角色交换装备区时的完整实体与目标槽位快照；解析器会先清空双方装备区再按本快照装入对方。
func get_equipment_swap_entries(first_player_id: int, second_player_id: int) -> Array[Dictionary]:
	# 交换条目；每项保存原持有者、目标持有者、槽位和实体UID。
	var result: Array[Dictionary] = []
	for pair_variant: Variant in [[first_player_id, second_player_id], [second_player_id, first_player_id]]:
		# 当前方向数组；索引0为原持有者，索引1为目标持有者。
		var pair: Array = pair_variant as Array
		var source: PlayerState = state.get_player(int(pair[0]))
		if source == null:
			continue
		for slot: String in ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]:
			if source.equipment.has(slot):
				result.append({"card_uid":(source.equipment[slot] as CardInstance).uid, "source_player_id":int(pair[0]), "target_player_id":int(pair[1]), "slot":slot})
	return result


## 将指定装备实体移入公共处理区并执行离开装备区效果；交换装备使用该中间态避免同槽覆盖丢牌。
func move_equipment_card_to_processing(player_id: int, card_uid: int, reason: String = "equipment_swap") -> CardMoveResolutionService:
	return begin_card_move(card_uid, "processing", -1, reason, {"source_player_id":player_id, "allowed_source_zones":["equipment"], "handle_equipment_loss":true})


## 将交换处理区装备装入空栏；持续实例仅在实际提交成功后安装。
func move_processing_card_to_equipment(player_id: int, card_uid: int, slot: String, reason: String = "equipment_swap") -> CardMoveResolutionService:
	return begin_card_move(card_uid, "equipment", player_id, reason, {"allowed_source_zones":["processing"], "target_slot":slot, "on_committed":Callable(self, "_install_committed_equipment")})


## 成功提交后的持续实例安装；Before取消时不提前卸载其他实例。
func _install_committed_equipment(result: Dictionary) -> void:
	_install_card_runtime((_find_card_location_by_uid(int(result.card_uid)) as Dictionary).get("card") as CardInstance, int(result.target_player_id))



## 返回玩家手牌区与装备区的牌数；装备技能的“弃置牌”费用和寒冰剑只允许操作这两个区域。
func get_hand_equipment_card_count(player_id: int) -> int:
	# 指定玩家状态；不存在时数量为0。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return 0
	return player.hand.size() + player.equipment.size()


## 从玩家手牌区和装备区依次弃置至多指定数量的牌；不会错误弃置判定区中的延时锦囊。
func discard_n_from_hand_equipment(player_id: int, count: int) -> RefCounted:
	# 有限源UID；前置取消不以区域仍非空为条件无限重试。
	var selected_uids: Array[int] = []
	# 原手牌和装备候选；保持先手牌后装备的既有选择顺序。
	for candidate: Dictionary in get_hand_equipment_candidates(player_id, player_id):
		if selected_uids.size() >= maxi(count, 0):
			break
		selected_uids.append(int(candidate.get("uid", -1)))
	return begin_discard_cards(player_id, selected_uids, ["hand", "equipment"], player_id, "discard_n_from_hand_equipment")


## 把一张普通手牌交给指定存活角色，并在进入其手牌区后赋予临时视为牌名；目标可以与来源相同。
func transfer_hand_card_as(from_id: int, to_id: int, card_uid: int, view_as_definition_id: String, source_skill_id: String, expire_next_turn_end: bool = false) -> CardMoveResolutionService:
	# 交牌来源；必须仍存活、在场并实际持有所选普通手牌。
	var source: PlayerState = state.get_player(from_id) if state != null else null
	# 交牌目标；“一名角色”允许来源本人，但死亡或离场角色不能获得手牌。
	var target: PlayerState = state.get_player(to_id) if state != null else null
	# 被交出的实体牌；等待期间离开来源手牌区时本次效果失效且不消费技能次数。
	var card: CardInstance = source.find_hand_card(card_uid) if source != null else null
	# 本次声明是否有效；后续仍由统一服务重新复核角色代次与区域。
	var enabled: bool = source != null and source.alive and not source.out_of_game and target != null and target.alive and not target.out_of_game and card != null and not GameDatabase.get_card(view_as_definition_id).is_empty()
	# 交给自己不产生无效的同区域移动事件，只在原手牌上建立临时牌名；实体UID、顺序与牌面知识保持不变。
	if enabled and from_id == to_id:
		# 无移牌的原子规则结果；明确标记in_place，不能伪造lose/gain或move_id。
		var movement: CardMoveResolutionService = CardMoveResolutionService.new(self)
		movement.result = {"success":true, "card_uid":card_uid, "in_place":true, "target_player_id":to_id, "target_character_generation":target.character_generation}
		_apply_hand_transfer_view_as(movement.result, to_id, view_as_definition_id, source_skill_id, expire_next_turn_end)
		movement.result["success"] = bool(movement.result.get("view_as_applied", false))
		movement.completed = true
		if bool(movement.result.success):
			add_log("%s将%s交给了自己。" % [source.display_name, format_gained_card_log_name(card, "一张手牌")])
		return movement
	# 临时牌名只在实体已属于目标手牌时建立；后续离手由统一移动边界自动恢复原始定义。
	return begin_card_move(card_uid, "hand", to_id, "give", {"enabled":enabled, "source_player_id":from_id, "allowed_source_zones":["hand"], "visible_to":[to_id], "on_committed":_apply_hand_transfer_view_as.bind(to_id, view_as_definition_id, source_skill_id, expire_next_turn_end), "on_complete":_log_hand_transfer.bind(from_id, to_id)})


## 提交交牌附加牌名；After再次转移该牌时不向错误区域补写视为状态。
func _apply_hand_transfer_view_as(result: Dictionary, to_id: int, view_as_definition_id: String, source_skill_id: String, expire_next_turn_end: bool) -> void:
	# 实际接收者；换将和再次移动会使旧附加操作失效。
	var target: PlayerState = state.get_player(to_id) if state != null else null
	# 当前仍在目标手牌的实体；不使用等待前的引用。
	var card: CardInstance = target.find_hand_card(int(result.get("card_uid", -1))) if target != null else null
	if card == null or target.character_generation != int(result.get("target_character_generation", -1)):
		result["view_as_applied"] = false
		return
	if expire_next_turn_end:
		result["view_as_applied"] = set_hand_card_view_as_until_next_turn_end(to_id, card.uid, view_as_definition_id, source_skill_id)
	else:
		result["view_as_applied"] = card.definition_id == view_as_definition_id or card.set_hand_view_as(view_as_definition_id, source_skill_id)


## 仅记录实际给予事实；After子效果改变当前位置，不把已发生的给予误判为失败。
func _log_hand_transfer(result: Dictionary, from_id: int, to_id: int) -> void:
	if not bool(result.get("success", false)):
		return
	# 当前牌实体；离开权威区域时使用通用文案，不构造新实体或泄露旧私有牌面。
	var card: CardInstance = (_find_card_location_by_uid(int(result.get("card_uid", -1))) as Dictionary).get("card") as CardInstance
	add_log("%s将%s交给了%s。" % [state.get_player(from_id).display_name, format_gained_card_log_name(card, "一张手牌") if card != null else "一张手牌", state.get_player(to_id).display_name])


## 令指定持有者的一张手牌持续视为目标牌名，直到该实体离开手牌区或持有者的下个回合结束。
func set_hand_card_view_as_until_next_turn_end(holder_id: int, card_uid: int, view_as_definition_id: String, source_skill_id: String) -> bool:
	# 当前持有者；等待期间死亡或不存在时不能建立到期效果。
	var holder: PlayerState = state.get_player(holder_id) if state != null else null
	# 当前手牌实体；等待期间发生转移时不能把旧效果登记到新区域。
	var card: CardInstance = holder.find_hand_card(card_uid) if holder != null else null
	if holder == null or card == null or GameDatabase.get_card(view_as_definition_id).is_empty():
		return false
	# 已经是目标牌名且没有视为来源时无需创建到期记录；实体本身的真实牌名不会在回合尾被错误恢复。
	if card.definition_id == view_as_definition_id and not card.has_hand_view_as():
		return true
	if card.definition_id != view_as_definition_id and not card.set_hand_view_as(view_as_definition_id, source_skill_id):
		return false
	# 到期记录；expire_turn_number为-1表示尚未进入持有者的下个回合，创建于其当前回合时不会提前到期。
	_hand_view_as_turn_expiries[card_uid] = {
		"holder_id":holder_id,
		"source_skill_id":source_skill_id,
		"expire_turn_number":-1,
	}
	_emit_state()
	return true


## 执行“交给一名角色并视为牌”的完整移动；来源装备只允许交给自己，并先通过统一装备离区流程收入手牌。
func transfer_hand_or_self_equipment_card_as_until_next_turn_end(from_id: int, to_id: int, card_uid: int, view_as_definition_id: String, source_skill_id: String) -> CardMoveResolutionService:
	# 实体当前位置；只接受来源角色实际持有的区域实体。
	var location: Dictionary = _find_card_location_by_uid(card_uid)
	# 实体来源区域；普通手牌可交给任意目标，装备只允许持有者收回自己手牌。
	var source_zone: String = str(location.get("zone", ""))
	if source_zone == "hand" and int(location.get("owner_id", -1)) == from_id:
		return transfer_hand_card_as(from_id, to_id, card_uid, view_as_definition_id, source_skill_id, true)
	return begin_card_move(card_uid, "hand", to_id, source_skill_id, {"enabled":to_id == from_id and not GameDatabase.get_card(view_as_definition_id).is_empty(), "source_player_id":from_id, "allowed_source_zones":["equipment"], "visible_to":[to_id], "on_committed":_apply_hand_transfer_view_as.bind(to_id, view_as_definition_id, source_skill_id, true), "on_complete":_log_single_card_gain.bind(to_id, source_skill_id)})


## 在一名角色进入回合时锁定其待到期手牌视为效果；本回合内新获得的同类效果会等待再下一个回合。
## 被翻面跳过的回合同样会锁定回合号，但该回合没有回合结束，因此清理顺延到其下一个真正结束的回合。
func _arm_hand_view_as_expiries_for_turn(player_id: int) -> void:
	for card_uid_variant: Variant in _hand_view_as_turn_expiries.keys():
		# 当前实体UID；作为到期记录与权威牌实体的稳定关联键。
		var card_uid: int = int(card_uid_variant)
		# 当前实体到期记录；只处理属于本回合角色且尚未锁定到期回合的效果。
		var expiry: Dictionary = _hand_view_as_turn_expiries.get(card_uid_variant, {}) as Dictionary
		if int(expiry.get("holder_id", -1)) != player_id or int(expiry.get("expire_turn_number", -1)) >= 0:
			continue
		expiry["expire_turn_number"] = state.turn_number
		_hand_view_as_turn_expiries[card_uid] = expiry


## 在持有者真正结束的回合清理已经锁定到期的手牌视为效果；牌已离区时仅移除陈旧记录。
## 锁定回合号可能早于当前回合：持有者的那一次回合被翻面跳过时没有回合结束，
## 按统一规则效果顺延到其下一个真正结束的回合，因此这里消费“锁定回合不晚于当前回合”的记录。
func _expire_hand_view_as_effects_for_turn(player_id: int) -> void:
	# 是否实际恢复过手牌定义；只有牌面发生变化时才需要额外广播状态。
	var changed: bool = false
	for card_uid_variant: Variant in _hand_view_as_turn_expiries.keys():
		# 当前实体UID；字典遍历期间使用键副本，可安全删除已处理记录。
		var card_uid: int = int(card_uid_variant)
		# 当前到期数据；必须先匹配持有者，再看锁定回合号。
		var expiry: Dictionary = _hand_view_as_turn_expiries.get(card_uid_variant, {}) as Dictionary
		if int(expiry.get("holder_id", -1)) != player_id:
			continue
		# 已锁定的到期回合号；-1 表示效果建立后尚未经过持有者的回合开始，必须留到下一次。
		var expire_turn_number: int = int(expiry.get("expire_turn_number", -1))
		if expire_turn_number < 0 or expire_turn_number > state.turn_number:
			continue
		# 到期效果持有者；回合结束时重新取得权威角色状态。
		var player: PlayerState = state.get_player(player_id)
		# 到期手牌实体；仅清理仍由同一技能来源建立的视为效果，避免覆盖后续规则重新赋予的新效果。
		var card: CardInstance = player.find_hand_card(card_uid) if player != null else null
		if card != null and card.has_hand_view_as() and card.hand_view_as_source_skill_id == str(expiry.get("source_skill_id", "")):
			card.clear_hand_view_as()
			# 到期表现清理；限时视为在持有者手牌内恢复原牌时不是“离手展示”，必须同步移除旧逻辑牌横条。
			card.clear_hand_view_as_presentation()
			changed = true
		_hand_view_as_turn_expiries.erase(card_uid_variant)
	if changed:
		_emit_state()


## 令指定角色从摸牌堆或弃牌堆获得最顶上的指定牌；先完整检索摸牌堆，缺失时才检索弃牌堆。
func gain_top_named_card_from_draw_or_discard(player_id: int, definition_id: String, reason: String = "gain_named_card", allow_out_of_game: bool = false) -> CardMoveResolutionService:
	return _pile_operation_service.gain_top_named_card_from_draw_or_discard(player_id, definition_id, reason, allow_out_of_game)


## 按类型、花色、规则牌名或定义ID分组，从摸牌堆或弃牌堆为角色获得每组指定数量的牌。
## 摸牌堆优先于弃牌堆，同一区域从顶部向下检索；某组不足时获得现存数量且不以其他组补足。
func gain_group_cards_from_draw_or_discard(player_id: int, group_kind: String, groups: Array, count_each: int, reason: String = "gain_group_cards", allow_out_of_game: bool = false) -> int:
	return _pile_operation_service.gain_group_cards_from_draw_or_discard(player_id, group_kind, groups, count_each, reason, allow_out_of_game)


## 从摸牌堆与弃牌堆获得指定数量且结算牌名字数相同的牌；优先选可取得数量最多的字数组，数量相同则优先含有更顶端牌的字数组。
func gain_same_name_length_cards_from_draw_or_discard(player_id: int, requested_count: int, reason: String = "gain_same_name_length_cards", allow_out_of_game: bool = false) -> int:
	return _pile_operation_service.gain_same_name_length_cards_from_draw_or_discard(player_id, requested_count, reason, allow_out_of_game)


## 令指定角色从摸牌堆获得最顶上的固定牌名字数卡牌；普通牌按《崩铁杀》自定义牌名计算，属性【杀】等规则名牌优先按规则名计算。
func gain_top_draw_card_by_name_length(player_id: int, name_length: int, reason: String = "gain_name_length_card") -> CardMoveResolutionService:
	return _pile_operation_service.gain_top_draw_card_by_name_length(player_id, name_length, reason)


## 令指定角色从摸牌堆顶向下获得首张满足序列化过滤条件的牌；弃牌堆与重洗流程不参与本次检索。
func gain_top_draw_card_matching(player_id: int, filter: Dictionary, reason: String = "gain_matching_draw_card") -> CardMoveResolutionService:
	return _pile_operation_service.gain_top_draw_card_matching(player_id, filter, reason)


## 判断一张摸牌堆实体是否满足通用检索过滤器；全部已声明字段采用“且”关系，未声明字段不参与限制。
func _does_draw_card_match_filter(card: CardInstance, filter: Dictionary) -> bool:
	return _pile_operation_service._does_draw_card_match_filter(card, filter)


## 把从牌堆或弃牌堆获得的实体恢复为仅获得者知晓的手牌信息；技能即使写明牌名也不向其他角色保留牌面知识。
func _prepare_hidden_pile_gain(card: CardInstance, player_id: int) -> void:
	_pile_operation_service._prepare_hidden_pile_gain(card, player_id)


## 记录一张牌在当前回合未能对指定目标产生预期效果；只保存稳定定义ID和玩家ID，不持有牌或玩家对象。
func record_failed_card_target(actor_id: int, card_definition_id: String, target_id: int) -> void:
	# 行动者状态；无效玩家、牌ID或目标不写入AI行为记忆。
	var actor: PlayerState = state.get_player(actor_id) if state != null else null
	if actor == null or card_definition_id.is_empty() or target_id < 0:
		return
	# 当前牌的失败目标数组；复制后写回可避免弱类型数组被外部引用修改。
	var failed_target_ids: Array[int] = []
	for target_variant: Variant in actor.ai_failed_card_target_ids.get(card_definition_id, []) as Array:
		failed_target_ids.append(int(target_variant))
	if not failed_target_ids.has(target_id):
		failed_target_ids.append(target_id)
	actor.ai_failed_card_target_ids[card_definition_id] = failed_target_ids


## 返回卡牌用于名字数结算的Unicode字符数；存在规则名时优先读取规则名，否则读取《崩铁杀》自定义牌名，不受当前显示名称模式影响。
func get_card_original_name_length(definition_id: String) -> int:
	# 卡牌静态定义；提供规则名的牌可声明与牌面不同的结算名称，例如火、雷【杀】均按“杀”计算。
	var definition: Dictionary = GameDatabase.get_card(definition_id)
	# 规则结算名称；非空时覆盖牌面名称，保证属性【杀】继续按1个汉字参与名字数规则。
	var rule_name: String = str(definition.get("rule_name", ""))
	if not rule_name.is_empty():
		return rule_name.length()
	# 崩铁杀牌面名称；未声明规则名的普通牌固定按此字段计数，缺失时才回退原版名称以兼容扩展内容。
	var custom_name: String = str(definition.get("custom_name", definition.get("original_name", "")))
	return custom_name.length()


## 弃置目标全部装备；水淹七军、死亡与领袖惩罚可复用此操作。
func discard_all_equipment(target_id: int, trigger_loss_effects: bool = true) -> RefCounted:
	# 原装备UID；新进入的装备不追溯加入本批次。
	var selected_uids: Array[int] = []
	# 原装备候选；持续区域的实际离开只由移动服务提交。
	for candidate: Dictionary in get_equipment_candidates(target_id, target_id):
		selected_uids.append(int(candidate.get("uid", -1)))
	return begin_discard_cards(target_id, selected_uids, ["equipment"], -1, "discard_all_equipment", Callable(), trigger_loss_effects)


## 弃置指定装备栏中的实体牌并执行标准离区效果；空栏或无效玩家返回false。
func discard_equipment_slot(player_id: int, slot: String, trigger_loss_effects: bool = true) -> CardMoveResolutionService:
	return _discard_equipment_slot(player_id, slot, trigger_loss_effects)


## 将指定角色判定区内全部延时锦囊按当前顺序置入弃牌堆。
func discard_all_judgment_area_cards(player_id: int) -> void:
	# 当前判定区快照；取消的牌留在原区，已移走的UID不会重复弃置。
	var selected_uids: Array[int] = []
	for candidate: Dictionary in get_judgment_candidates(player_id, player_id):
		selected_uids.append(int(candidate.get("uid", -1)))
	begin_discard_cards(player_id, selected_uids, ["judgment"], player_id, "clear_judgment")


## 转移一个装备槽中的牌；借刀杀人使用该操作将武器交给来源角色手牌。
func transfer_equipment(from_id: int, to_id: int, slot: String) -> CardMoveResolutionService:
	# 原持有者状态；指定槽为空时不执行。
	var from_player: PlayerState = state.get_player(from_id)
	# 接收者状态；借刀杀人将武器交入其手牌而非直接装备。
	var to_player: PlayerState = state.get_player(to_id)
	# 被转移的装备实体牌；离开装备区后触发丢失装备效果。
	var card: CardInstance = from_player.equipment.get(slot) as CardInstance if from_player != null else null
	# 移动前区域；借刀杀人的获得动画从原持有者武将牌飞向获得者。
	# 该来源现由 CardMovementService 在移动前写入统一事件，目标界面只消费一次移动增量。
	return begin_card_move(card.uid if card != null else -1, "hand", to_id, "gain", {"enabled":to_player != null, "source_player_id":from_id, "allowed_source_zones":["equipment"], "visible_to":[to_id], "on_complete":_log_successful_card_operation.bind("%s将武器交给了%s。" % [from_player.display_name, to_player.display_name] if from_player != null and to_player != null else "")})


## 返回玩家指定装备槽中的卡牌配置 ID；空槽返回空字符串。
func get_equipment_id(player_id: int, slot: String) -> String:
	# 指定玩家状态；无效 ID 视为空槽。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.equipment.has(slot):
		return ""
	# 装备槽中的实体牌；返回其定义 ID。
	var card: CardInstance = player.equipment[slot] as CardInstance
	return card.definition_id


## 检查玩家是否装备指定配置 ID，不要求调用方知道其槽位。
func player_has_equipment(player_id: int, definition_id: String) -> bool:
	# 指定玩家状态；不存在时返回 false。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return false
	for card_variant: Variant in player.equipment.values():
		# 当前装备实体牌；逐项比较定义 ID。
		var card: CardInstance = card_variant as CardInstance
		if card.definition_id == definition_id:
			return true
	return false


## 返回指定装备槽当前实体对应的卡牌源码定义；空槽或失效定义返回 null。
func get_equipment_definition(player_id: int, slot: String) -> CardDefinition:
	# 指定玩家状态；无效玩家没有装备定义。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.equipment.has(slot):
		return null
	# 当前装备实体；定义通过自动扫描数据库按稳定 ID 定位。
	var card: CardInstance = player.equipment[slot] as CardInstance
	return GameDatabase.get_card_definition(card.definition_id)


## 返回指定装备槽中的权威实体牌；卡牌源码只用于保存和复核稳定 UID，不得直接移动该对象。
func get_equipment_card(player_id: int, slot: String) -> CardInstance:
	# 指定玩家状态；无效玩家或空槽返回 null。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.equipment.has(slot):
		return null
	# 当前装备实体；调用方只能读取 UID、定义 ID、花色和点数。
	var card: CardInstance = player.equipment[slot] as CardInstance
	return card


## 从指定玩家开始返回全部存活角色的行动顺序副本；卡牌源码只能读取结果。
func get_alive_players_in_action_order(start_player_id: int) -> Array[PlayerState]:
	return _get_alive_players_in_action_order(start_player_id)


## 返回两个身份的基础 AI 阵营态度；装备源码可复用该只读目标策略。
func get_identity_attitude(from_identity: String, to_identity: String) -> int:
	return _identity_attitude(from_identity, to_identity)


## 转发技能文件已经成功执行的公开目标行为；身份观察只读权威快照，不参与技能效果、费用或合法性判断。
func observe_skill_identity_behavior(actor_id: int, target_ids: Array[int], ai_profile: Dictionary) -> void:
	if state == null or ai_coordinator == null or state.get_player(actor_id) == null or ai_profile.is_empty():
		return
	ai_coordinator.observe_public_behavior(state.to_dict(-1, true), actor_id, ai_profile, target_ids, local_human_player_id)
	# 技能公开行为同步给远端客户端；非房主发动的技能同样进入各客户端本地身份推断。
	_broadcast_identity_behavior(actor_id, ai_profile, target_ids)


## 请求玩家决定是否发动一件仍在装备区的非锁定装备；选择装备实体表示发动，取消表示不发动且不消耗装备。
func request_equipment_trigger(player_id: int, definition_id: String, title: String, prompt: String, context: Dictionary, ai_prefer_select: bool = true) -> bool:
	# 当前装备实体；等待前必须存在，恢复时具体效果仍会再次校验其实体 UID。
	var equipment_card: CardInstance = _get_equipment_card_by_definition(player_id, definition_id)
	if equipment_card == null:
		return false
	# 装备候选；公开装备使用独立选择面板，选择只表达发动意愿，不会移动实体牌。
	# 本地玩家是上述表现规则的例外：桌面会把本人 equipment 候选留在左侧装备区内联选择；规则层仍只提供相同公开候选且不感知具体界面。
	var candidates: Array[Dictionary] = [_serialize_choice_candidate(equipment_card, player_id, "equipment", true, str(GameDatabase.get_card(definition_id).get("slot", "")))]
	# 完整触发上下文；稳定装备 UID 防止响应等待期间换装后误发动新装备。
	var trigger_context: Dictionary = context.duplicate(true)
	trigger_context["equipment_id"] = definition_id
	trigger_context["equipment_uid"] = equipment_card.uid
	trigger_context["ai_prefer_select"] = ai_prefer_select
	# 发动选择；正式对局异步等待，纯规则测试没有选择策略时保守返回不发动。
	var selected_uids: Array[int] = request_card_choice(player_id, title, prompt, candidates, 0, 1, true, trigger_context)
	if has_pending_card_choice():
		return false
	return selected_uids.has(equipment_card.uid)


## 返回一名玩家手牌区与装备区的可选实体快照；装备技能费用和目标弃牌效果使用同一稳定 UID 边界。
func get_hand_equipment_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	return _build_player_zone_candidates(viewer_id, target_id, true, true, false)


## 返回目标手牌、装备与判定区的完整选择候选；技能可用于“弃置一名角色的一张牌”，最终移动仍需调用权威弃置端口复核。
func get_player_zone_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	return _build_player_zone_candidates(viewer_id, target_id, true, true, true)


## 返回全部存活在场角色装备区与判定区中的可弃置候选，即规则概念中的「场上」。
## 「场上」只含装备区与判定区，不含手牌区；include_self 决定是否纳入来源角色自己的场地牌。
## 候选沿用统一区域候选结构，实际移动仍必须调用 discard_selected_player_card() 复核保护规则。
func get_field_card_candidates(viewer_id: int, include_self: bool = true) -> Array[Dictionary]:
	# 场上候选结果；按权威座次顺序聚合，界面、AI与回放据此稳定复现。
	var result: Array[Dictionary] = []
	if state == null:
		return result
	for player: PlayerState in state.players:
		if player == null or not player.alive or player.out_of_game:
			continue
		if not include_self and player.player_id == viewer_id:
			continue
		# 当前角色场上候选；与单角色查询共用同一构建入口，两处顺序与过滤口径永远一致。
		result.append_array(_build_field_card_candidates(viewer_id, player))
	return result


## 返回指定角色装备区与判定区中的可弃置候选，即该角色自己的「场上」；手牌区不参与。
## 供“先选择一名场上有牌的角色，再弃置其场上的一张牌”的两步技能使用；实际移动仍走权威弃置端口。
func get_player_field_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	# 目标角色；无效角色没有任何场上候选。
	var target: PlayerState = state.get_player(target_id) if state != null else null
	if target == null:
		return [] as Array[Dictionary]
	return _build_field_card_candidates(viewer_id, target)


## 返回全部存活在场角色中「场上」至少有一张可弃置牌的角色ID。
## 这是两步技能第一步的角色候选：只把装备区或判定区有牌的角色列为可选，避免玩家选中必然空过的目标。
## include_self 决定是否纳入来源角色自己；顺序保持权威座次，界面、AI与回放据此稳定复现。
func get_field_card_owner_ids(viewer_id: int, include_self: bool = true) -> Array[int]:
	# 角色ID结果；同一角色只会出现一次，且只在确实有可弃置场上牌时写入。
	var result: Array[int] = []
	if state == null:
		return result
	for player: PlayerState in state.players:
		if player == null or not player.alive or player.out_of_game:
			continue
		if not include_self and player.player_id == viewer_id:
			continue
		# 当前角色场上候选；为空表示该角色的场上没有任何可弃置的牌。
		if _build_field_card_candidates(viewer_id, player).is_empty():
			continue
		result.append(player.player_id)
	return result


## 构建一名角色「场上」的可弃置候选；装备区在前、判定区在后，与统一区域候选顺序语义保持一致。
## 已废除的装备栏位与已废除的判定区不产生候选，受目标保护技能拒绝的牌同样被剔除。
func _build_field_card_candidates(viewer_id: int, player: PlayerState) -> Array[Dictionary]:
	# 场上候选结果；只读查询，不移动任何牌。
	var result: Array[Dictionary] = []
	# 装备区候选；逐槽判断废除状态，已废除的栏位不产生候选，与区域废除语义保持一致。
	for slot: String in PlayerState.EQUIPMENT_SLOT_ORDER:
		if player.is_equipment_slot_abolished(slot):
			continue
		# 当前槽位装备实体；空槽位不产生候选。
		var equipment_card: CardInstance = player.equipment.get(slot) as CardInstance
		if equipment_card == null:
			continue
		if not can_discard_player_card(viewer_id, player.player_id, equipment_card, "equipment", slot):
			continue
		result.append(_serialize_choice_candidate(equipment_card, player.player_id, "equipment", true, slot))
	# 判定区候选；整区废除时该角色的判定区牌不进入场上。
	if player.judgment_area_abolished:
		return result
	for judgment_card: CardInstance in player.judgment_area:
		if judgment_card == null:
			continue
		if not can_discard_player_card(viewer_id, player.player_id, judgment_card, "judgment"):
			continue
		result.append(_serialize_choice_candidate(judgment_card, player.player_id, "judgment", true))
	return result


## 返回指定角色当前可执行的欢愉技稳定ID列表；按参演编号升序、技能稳定ID字典序排列。
## 排序口径与阿哈时刻参演序列完全一致，"令其发动欢愉技"因此与常规演出选中同一优先级最高者。
func get_joy_skill_ids(player_id: int) -> Array[String]:
	# 欢愉技ID结果；角色不存在、已死亡、已离场或没有可执行欢愉技时返回空数组。
	var result: Array[String] = []
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or player.out_of_game:
		return result
	# 欢愉技条目；先收集编号与ID再排序，避免排序回调内反复查询技能实例。
	var entries: Array[Dictionary] = []
	# 当前角色技能实例表；与阿哈时刻读取同一索引，不额外缓存技能对象。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；非欢愉技、效果失效或持有者状态不满足时跳过，与参演筛选口径一致。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null or not skill.is_joy_skill() or not skill.can_perform_joy_skill():
			continue
		# 当前技能稳定ID；本入口对外承诺“稳定ID列表”，因此同名欢愉技的多份实例在这里合并为一项。
		var joy_skill_id: String = skill.get_id()
		# 去重判定；已登记过同一技能ID时跳过，避免多实例技能在列表里重复出现。
		var already_recorded: bool = false
		for recorded_entry: Dictionary in entries:
			if str(recorded_entry.get("skill_id", "")) == joy_skill_id:
				already_recorded = true
				break
		if already_recorded:
			continue
		entries.append({"skill_id":joy_skill_id, "performance_number":skill.get_performance_number()})
	entries.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		# 主排序键；编号越小优先级越高。
		var left_number: int = int(left.get("performance_number", 0))
		var right_number: int = int(right.get("performance_number", 0))
		if left_number != right_number:
			return left_number < right_number
		# 次排序键；编号相同时按技能稳定ID字典序，保证结果与排序调用无关。
		return str(left.get("skill_id", "")) < str(right.get("skill_id", ""))
	)
	for entry: Dictionary in entries:
		result.append(str(entry.get("skill_id", "")))
	return result


## 由来源角色弃置目标区域内指定UID的一张牌；成功返回true，装备保护与等待期间区域变化会在移动前再次校验。
func discard_selected_player_card(source_player_id: int, target_player_id: int, card_uid: int) -> CardMoveResolutionService:
	return _discard_selected_player_card(target_player_id, card_uid, source_player_id)


## 返回一名玩家普通手牌区的可选实体快照；木牛“粮”和装备牌不会混入要求弃置手牌的装备效果。
func get_hand_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	return _build_player_zone_candidates(viewer_id, target_id, true, false, false)


## 返回仅向指定观看者发送的完整手牌牌面候选；本查询不修改shown、known_to或任何公开快照字段。
func get_private_hand_view_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	# 私有观看结果；viewer_id保留为权限语义边界，候选只会进入该观看者的定向选择请求。
	var result: Array[Dictionary] = []
	# 被观看角色；死亡、离场或无效角色均不提供旧手牌信息。
	var target: PlayerState = state.get_player(target_id) if state != null else null
	if viewer_id < 0 or target == null or not target.alive or target.out_of_game:
		return result
	for hand_card: CardInstance in target.hand:
		result.append(_serialize_choice_candidate(hand_card, target_id, "hand", true))
	return result


## 返回「目标角色的完整手牌牌面 + 其装备区」的候选；供「观看其手牌，并在其明置的手牌与装备区中选择一张获得」类效果使用。
## 与 get_player_zone_candidates 的区别有两点，都是本端口存在的理由：
## ① 手牌按**完整牌面**发送（观看语义），而通用区域候选对其他角色只发牌背；
## ② 明确**排除判定区**：延时锦囊不属于该角色"拥有的牌"，把它列进获得候选会与「获得其一张牌」的描述不符。
## 实现上直接复用既有的「私有手牌」与「区域候选」两个构建入口，因此装备槽顺序与手牌序列化格式都只有一处来源。
func get_private_hand_and_equipment_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	# 候选结果；先取完整手牌牌面，再追加仅含装备区的区域候选。
	var result: Array[Dictionary] = get_private_hand_view_candidates(viewer_id, target_id)
	result.append_array(_build_player_zone_candidates(viewer_id, target_id, false, true, false))
	return result



## 返回目标判定区中的选牌候选；viewer_id 保留与其他区域候选 API 一致，判定区牌默认公开。
func get_judgment_candidates(viewer_id: int, target_id: int) -> Array[Dictionary]:
	return _build_player_zone_candidates(viewer_id, target_id, false, false, true)


## 仅弃置玩家手牌中被明确选择的实体；装备与判定区 UID 不会被本端口处理。
func discard_selected_hand_cards(player_id: int, selected_uids: Array[int], on_complete: Callable = Callable()) -> int:
	# 只允许普通手牌；不预先take_hand_card，前置取消时仍完整保留源区域。
	var resolution: RefCounted = begin_discard_cards(player_id, selected_uids, ["hand"], player_id, "discard_selected_hand_cards", on_complete)
	return resolution.count if resolution.completed else 0


## 弃置目标判定区中被明确选择的一张牌；成功返回 true。
func discard_selected_judgment_card(target_id: int, card_uid: int) -> CardMoveResolutionService:
	return _begin_single_discard(card_uid, target_id, ["judgment"])


## 判断两名玩家是否为队友；队友不包括自己，模式取自当前对局。
func are_teammates(from_player_id: int, to_player_id: int) -> bool:
	if state == null:
		return false
	return identity_rules.are_teammates(state.get_player(from_player_id), state.get_player(to_player_id), str(state.match_mode))


## 判断目标是否为来源的友方；友方包括自己，其他友方等于队友。
func is_friendly(from_player_id: int, to_player_id: int) -> bool:
	if state == null:
		return false
	return identity_rules.is_friendly(state.get_player(from_player_id), state.get_player(to_player_id), str(state.match_mode))


## 返回指定玩家可用作视为牌材料的全部自有牌；包含手牌、木牛“粮”与装备区。
func get_skill_material_candidates(player_id: int) -> Array[Dictionary]:
	# 材料候选结果；按手牌、木牛“粮”、标准装备槽顺序返回，保证UI、AI与回放枚举一致。
	var result: Array[Dictionary] = []
	# 材料持有者；不存在、阵亡或离场时不暴露任何可选实体。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or player.out_of_game:
		return result
	for hand_card: CardInstance in player.hand:
		result.append(_serialize_choice_candidate(hand_card, player_id, "hand", true))
	for stored_card: CardInstance in player.wooden_ox_storage:
		result.append(_serialize_choice_candidate(stored_card, player_id, "wooden_ox", true))
	for slot: String in ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]:
		if player.equipment.has(slot):
			result.append(_serialize_choice_candidate(player.equipment[slot] as CardInstance, player_id, "equipment", true, slot))
	return result


## 返回除指定角色外的全部其他存活玩家 ID；顺序沿用当前状态座次数组，技能可直接作为目标选择候选。
func get_other_alive_player_ids(excluded_player_id: int) -> Array[int]:
	# 目标结果；只包含仍存活且不等于排除角色的稳定玩家 ID。
	var result: Array[int] = []
	if state == null:
		return result
	for player: PlayerState in state.players:
		if player.alive and not player.out_of_game and player.player_id != excluded_player_id:
			result.append(player.player_id)
	return result


## 返回来源角色当前攻击范围内的其他存活角色；excluded_player_ids 用于排除已被当前效果处理的角色。
func get_players_in_attack_range(source_id: int, excluded_player_ids: Array[int] = []) -> Array[int]:
	# 合法范围结果；保持权威座次顺序，界面、AI与回放会得到相同候选排列。
	var result: Array[int] = []
	if state == null or card_rules == null:
		return result
	# 攻击来源；死亡或离场角色没有可用于技能选择的攻击范围。
	var source: PlayerState = state.get_player(source_id)
	if source == null or not source.alive or source.out_of_game:
		return result
	# 当前攻击范围；武器范围和进攻、防御坐骑距离修正均由卡牌规则服务统一计算。
	var attack_range: int = card_rules.get_attack_range(source_id)
	for target: PlayerState in state.players:
		if not target.alive or target.out_of_game or target.player_id == source_id or excluded_player_ids.has(target.player_id):
			continue
		if card_rules.calculate_distance(source_id, target.player_id) <= attack_range:
			result.append(target.player_id)
	return result


## 将指定存活角色加入额外完整回合队列；技能侧应通过 `who.addPhase()` 调用本端口。
func add_phase(player_id: int, reason: String = "", allow_out_of_game: bool = false) -> bool:
	return _extra_phase_service.add_phase(player_id, reason, allow_out_of_game)


## 将当前角色本回合尚未执行的四个主要阶段直接转换为出牌阶段；转换不产生跳过时机，也不登记额外阶段。
func convert_current_turn_main_phases_to_play(player_id: int, reason: String = "") -> bool:
	return _extra_phase_service.convert_current_turn_main_phases_to_play(player_id, reason)


## 判断指定原主要阶段是否在当前回合被直接转换为出牌阶段；普通出牌阶段本身无需特殊调度上下文。
func _is_main_phase_converted_to_play(player_id: int, phase_name: String) -> bool:
	return _extra_phase_service._is_main_phase_converted_to_play(player_id, phase_name)


## 返回指定角色当前能否排队额外出牌阶段；阶段必须仍属于该角色的当前回合或其正在执行的额外弃牌阶段。
func can_add_play_phase(player_id: int) -> bool:
	return _extra_phase_service.can_add_play_phase(player_id)


## 为指定角色排队一个额外出牌阶段；当前角色可在出牌阶段或弃牌阶段触发点登记。
func add_play_phase(player_id: int, reason: String = "") -> bool:
	return _extra_phase_service.add_play_phase(player_id, reason)


## 执行一个可属于非当前回合角色的独立额外出牌阶段；阶段结束后通过稳定技能上下文交回创建者。
func request_extra_play_phase(player_id: int, source_id: int, reason: String, completion_context: Dictionary) -> bool:
	return _extra_phase_service.request_extra_play_phase(player_id, source_id, reason, completion_context)


## 建立独立额外出牌阶段的完整phaseUse生命周期，并复用普通出牌合法性、界面与AI入口。
func _start_independent_extra_play_phase(change_completed: bool = false) -> void:
	_extra_phase_service._start_independent_extra_play_phase(change_completed)


## 完成或中断独立额外出牌阶段，恢复原回合展示并把控制权交回创建技能。
func _complete_active_independent_play_phase(interrupted: bool = false) -> void:
	_extra_phase_service._complete_active_independent_play_phase(interrupted)


## 判断当前是否为指定玩家自己的出牌阶段；读取选择窗口背后的真实规则阶段。
## 供轮回技额度登记等业务代码使用：嵌套选择期间公开阶段会临时写成choice，裸比较会整条漏记额度。
func is_play_phase_of(player_id: int) -> bool:
	return _extra_phase_service.is_play_phase_of(player_id)


## 返回当前出牌阶段实例号；仅供状态服务判断既有额度是否仍属于本阶段，不参与任何结算顺序。
func get_play_phase_scope_id() -> int:
	return _extra_phase_service.get_play_phase_scope_id()


## 进入任意出牌阶段时唯一的重置入口；所有阶段入口只能调用本函数，不得直接调用轮回状态服务。
## 递增实例号后再交给服务：即使某个阶段入口漏调本函数，实例号错配也会让旧额度自动失效。
func _note_play_phase_entered(player_id: int) -> void:
	_extra_phase_service._note_play_phase_entered(player_id)


## 消费指定角色队首的一个额外出牌阶段，并把其稳定后继写入当前活动上下文。
func _consume_extra_play_phase(player_id: int) -> bool:
	return _extra_phase_service._consume_extra_play_phase(player_id)


## 执行一个由技能插入的额外弃牌阶段；阶段开始、弃牌选择和完成回调都经过统一时机与选择协议。
func request_extra_discard_phase(player_id: int, source_id: int, reason: String, completion_context: Dictionary) -> bool:
	return _extra_phase_service.request_extra_discard_phase(player_id, source_id, reason, completion_context)


## 额外弃牌Before和Begin均完成后才计算主体；不靠公开阶段恢复入口猜测。
func _begin_active_extra_discard_body() -> void:
	_extra_phase_service._begin_active_extra_discard_body()


## 取消未进入主体的额外阶段；不发放以完整阶段为条件的技能收益。
func _cancel_active_extra_discard_phase() -> void:
	_extra_phase_service._cancel_active_extra_discard_phase()


## 恢复额外弃牌阶段的强制选牌；只弃置仍在本人普通手牌区中的合法实体。
func _continue_extra_discard_phase_choice(context: Dictionary, selected_uids: Array[int]) -> void:
	_extra_phase_service._continue_extra_discard_phase_choice(context, selected_uids)


## 完成额外弃牌阶段并把控制权交回创建它的技能实例；阶段字典先清空以允许回调继续创建新阶段。
func _complete_active_extra_discard_phase() -> void:
	_extra_phase_service._complete_active_extra_discard_phase()


## 执行一个由技能插入的额外摸牌阶段；阶段开始、数量窗口、摸牌与完成回调都经过统一时机协议。
##
## 与额外出牌阶段同构：本阶段会把公开阶段与阶段角色切换为获得阶段者，完成后再完整恢复原回合展示，
## 因为 phaseDraw 的窗口、日志与动画都需要正确的阶段归属。
## 与额外弃牌阶段的差异：本阶段使用实例范围生命周期，避免与该角色仍在等待的普通摸牌阶段互相覆盖。
## 完成契约：**无论阶段正常结束还是被 Before 取消**，创建技能都会收到 continue_extra_phase 回调，
## 并在上下文里读到 phase_interrupted 标记；“摸牌→出牌→弃牌”这类多段阶段链因此不会因为一次取消而永久停摆。
func request_extra_draw_phase(player_id: int, source_id: int, reason: String, completion_context: Dictionary) -> bool:
	return _extra_phase_service.request_extra_draw_phase(player_id, source_id, reason, completion_context)


## 建立额外摸牌阶段的完整 phaseDraw 生命周期并复用标准摸牌数量窗口。
func _start_active_extra_draw_phase(change_completed: bool = false) -> void:
	_extra_phase_service._start_active_extra_draw_phase(change_completed)


## 额外摸牌阶段的 Before 与 Begin 全部完成（且未被取消）后执行唯一一次摸牌。
func _begin_active_extra_draw_body() -> void:
	_extra_phase_service._begin_active_extra_draw_body()


## Before 窗口取消额外摸牌阶段：本阶段没有摸到任何牌，但仍回调创建者结束它的阶段链。
func _cancel_active_extra_draw_phase() -> void:
	_extra_phase_service._cancel_active_extra_draw_phase()


## 收尾额外摸牌阶段；摸牌尚未开始（阶段角色在Begin之后失效）时补齐End与After，已经摸过牌时直接进入完成回调。
func _finish_active_extra_draw_phase() -> void:
	_extra_phase_service._finish_active_extra_draw_phase()


## 完成额外摸牌阶段并把控制权交回创建它的技能实例；活动字典先清空以允许回调继续创建下一项阶段。
func _complete_active_extra_draw_phase() -> void:
	_extra_phase_service._complete_active_extra_draw_phase()


## 结束当前出牌阶段；武将技能通过该公开端口实现“跳过出牌阶段”，不直接调用控制器私有流程。
func end_current_play_phase(player_id: int) -> bool:
	return _extra_phase_service.end_current_play_phase(player_id)


## 跳过当前角色正在进行的主要阶段；阶段开始技确认后可调用，其他阶段与其他角色请求会被拒绝。
func skip_current_main_phase(player_id: int, phase_name: String, reason: String = "") -> bool:
	return _extra_phase_service.skip_current_main_phase(player_id, phase_name, reason)


## 返回一名玩家装备区的公开候选快照；可选槽位列表为空时按标准顺序返回全部装备。
func get_equipment_candidates(_viewer_id: int, target_id: int, requested_slots: Array[String] = []) -> Array[Dictionary]:
	# 装备候选结果；公开装备不因查看者不同而隐藏牌面。
	var result: Array[Dictionary] = []
	# 装备所有者；不存在时返回空数组。
	var target: PlayerState = state.get_player(target_id)
	if target == null:
		return result
	# 实际槽位顺序；卡牌文件可只声明自身需要操作的槽位子集。
	var slots: Array[String] = requested_slots.duplicate()
	if slots.is_empty():
		slots = ["weapon", "armor", "offensive_mount", "defensive_mount", "treasure"]
	for slot: String in slots:
		if target.equipment.has(slot):
			result.append(_serialize_choice_candidate(target.equipment[slot] as CardInstance, target_id, "equipment", true, slot))
	return result


## 返回公共处理区中指定 UID 的公开候选；展示牌选择只暴露仍位于处理区的实体。
func get_processing_candidates(card_uids: Array[int]) -> Array[Dictionary]:
	# 公共候选结果；顺序与传入 UID 顺序一致。
	var candidates: Array[Dictionary] = []
	for card_uid: int in card_uids:
		# 当前处理区实体；等待期间已移动的牌不会继续显示为候选。
		var card: CardInstance = _find_processing_card(card_uid)
		if card != null:
			candidates.append(_serialize_choice_candidate(card, -1, "processing", true))
	return candidates


## 公开并展示一张仍在指定玩家手牌区的牌；返回实体供卡牌源码继续读取花色与点数。
func reveal_hand_card(player_id: int, card_uid: int, reason: String) -> CardInstance:
	# 展示者状态；无效玩家不能展示手牌。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return null
	# 被展示手牌；只公开牌面，不改变其所属区域。
	var card: CardInstance = player.find_hand_card(card_uid)
	if card == null:
		return null
	_ensure_card_movement()
	card_movement.reveal_card(card)
	add_log("%s展示了%s。" % [player.display_name, describe_card(card)])
	# 展示事件 ID；表现层使用正式卡牌视图从武将区域飞入中央牌桌。
	var show_cards_event_id: int = _record_runtime_event("showCards", "card_presentation", {"player_id":player_id, "card_uids":[card.uid], "reason":reason}, {}, _current_rule_parent_event_id())
	_request_card_presentation(card, player_id, [], "showCards", show_cards_event_id, false)
	return card


## 标记逐目标卡牌的当前目标完成；卡牌源码在异步选择恢复后通过该端口推进目标游标。
func complete_card_target(parent_card_uid: int) -> void:
	_complete_active_card_target(parent_card_uid)


## 完成整牌型卡牌处理并依据定义移动父牌；只供已结束全部异步步骤的卡牌源码调用。
func finish_processing_card(parent_card_uid: int) -> void:
	_finalize_processing_card(parent_card_uid)


## 更新一张活动卡牌共享结算上下文中的单个可序列化字段；装备源码不能直接访问控制器内部字典。
func set_active_card_resolution_value(parent_card_uid: int, key: String, value: Variant) -> bool:
	return _card_use_resolution_service.set_active_card_resolution_value(parent_card_uid, key, value)


## 将一张仍处于使用生命周期的牌对指定目标标记为无效；只跳过该目标内容，不取消其他合法目标。
func exclude_card_target(card_uid: int, target_id: int, _reason: String = "") -> bool:
	return _card_use_resolution_service.exclude_card_target(card_uid, target_id, _reason)


## 将一张仍处于使用生命周期的牌对指定目标标记为直击；响应流程会跳过该目标的可响应牌询问。
func add_card_direct_hit_target(card_uid: int, target_id: int, _reason: String = "") -> bool:
	return _card_use_resolution_service.add_card_direct_hit_target(card_uid, target_id, _reason)


## 为当前使用牌对指定目标累加伤害加值；数据保存在使用牌共享customArgs中并随目标内容读取。
func add_card_target_damage_bonus(card_uid: int, target_id: int, amount: int, _reason: String = "") -> bool:
	return _card_use_resolution_service.add_card_target_damage_bonus(card_uid, target_id, amount, _reason)


## 返回当前使用牌对指定目标已经登记的伤害加值；没有活动上下文时返回0。
func get_card_target_damage_bonus(card_uid: int, target_id: int) -> int:
	return _card_use_resolution_service.get_card_target_damage_bonus(card_uid, target_id)


## 替换一次正在结算的用牌的目标数组；供技能在异步恢复后把目标改写落到权威结算。
## 目标数组允许包含重复项：重复项表示该牌对该角色结算多次，与 normalize_targets 的保留重复项语义一致，
## 因此本入口不做去重，是否去重由技能按自身牌面语义决定。
## 同时写共享上下文与等待窗口，缺一不可：只写共享上下文会被提交时的派发前快照整体覆盖。
## 返回值：找到对应的活动用牌上下文并写入时返回true；牌已结算完毕或不存在时返回false且不产生副作用。
func replace_card_use_targets(card_uid: int, target_ids: Array[int], reason: String = "") -> bool:
	return _card_use_resolution_service.replace_card_use_targets(card_uid, target_ids, reason)


## 为一名角色的一次用牌补记“不计入使用次数限制”的豁免历史；供技能在使用牌声明之后追加豁免。
## 与声明步骤（_card_use_step_declare）的写入口径完全一致：整局与出牌阶段两份豁免历史同时递增，
## 因此次数查询的净计数“使用 - 豁免”会减少，已经达到上限的牌族重新变为可用，无需改动任何校验分支。
## 上述两份同时递增仅适用于该角色自己的出牌阶段；阶段外用牌没有阶段使用记录，也不得追加阶段豁免。
## 只改次数统计，不修改已经发生的使用事实，不移动牌、不创建选择，也不广播状态快照。
## 幂等性由调用方技能负责：同一次用牌重复调用会重复豁免，使该牌族的可使用次数被额外放宽。
## 返回值：目标角色不存在或牌定义为空时返回false。
func mark_card_use_limit_exempt(player_id: int, card_definition_id: String) -> bool:
	return _card_use_resolution_service.mark_card_use_limit_exempt(player_id, card_definition_id)


## 记录一张牌收到的一次直接响应及响应者；只累计直接以该牌为父对象的实际打出，不递归计算响应牌受到的反响应。
func record_card_direct_response(card_uid: int, responder_id: int = -1) -> bool:
	return _card_use_resolution_service.record_card_direct_response(card_uid, responder_id)


## 返回一张仍处于使用生命周期中的牌累计收到的直接响应数；生命周期外或无响应时返回0。
func get_card_direct_response_count(card_uid: int) -> int:
	return _card_use_resolution_service.get_card_direct_response_count(card_uid)


## 返回除指定角色外的直接响应牌数量；用于“其他角色响应”语义，未知旧记录按其他角色处理以保持兼容。
func get_card_direct_response_count_excluding_player(card_uid: int, excluded_player_id: int) -> int:
	return _card_use_resolution_service.get_card_direct_response_count_excluding_player(card_uid, excluded_player_id)


## 返回一张仍处于使用生命周期中的牌的最终目标数；使用牌时机增删目标后读取最新权威数组。
func get_card_use_target_count(card_uid: int) -> int:
	return _card_use_resolution_service.get_card_use_target_count(card_uid)


## 从响应上下文登记对父牌的一次直接响应；缺少父牌UID的救援、装备询问和独立响应不会误计数。
func _record_direct_response_from_context(context: Dictionary) -> void:
	_card_use_resolution_service._record_direct_response_from_context(context)


## 按稳定 UID 弃置玩家手牌区或装备区中被明确选择的牌；不存在或已移动的 UID 会安全跳过。
func discard_selected_hand_equipment(player_id: int, selected_uids: Array[int], on_complete: Callable = Callable()) -> int:
	# 自有费用只能来自手牌或装备；判定区不是费用材料。
	var resolution: RefCounted = begin_discard_cards(player_id, selected_uids, ["hand", "equipment"], player_id, "discard_selected_hand_equipment", on_complete)
	return resolution.count if resolution.completed else 0


## 返回玩家武将配置中的性别；未知或缺失配置返回 unknown。
func get_player_gender(player_id: int) -> String:
	# 指定玩家状态；用于取得武将 ID。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return "unknown"
	return str(GameDatabase.get_character(player.character_id).get("gender", "unknown"))


## 从牌堆顶亮出指定数量的公共牌并放入处理区。
func reveal_top_cards(count: int) -> Array[CardInstance]:
	return _pile_operation_service.reveal_top_cards(count)


## 返回仅供指定观察者观看的牌堆顶候选；牌仍留在摸牌堆，选择暂停期间不会公开移动或改变原顺序。
func get_top_draw_card_candidates(viewer_id: int, count: int) -> Array[Dictionary]:
	return _pile_operation_service.get_top_draw_card_candidates(viewer_id, count)


## 将仍位于摸牌堆中的指定实体交给角色手牌；用于观看牌堆后的精确获得，不要求该牌仍是最顶端。
func gain_draw_pile_card_by_uid(player_id: int, card_uid: int, reason: String = "gain_viewed_draw_card") -> CardMoveResolutionService:
	return _pile_operation_service.gain_draw_pile_card_by_uid(player_id, card_uid, reason)


## 记录明确完成的事实文案；失败、取消和无实体请求不写成功日志。
func _log_successful_card_operation(result: Dictionary, log_message: String) -> void:
	_pile_operation_service._log_successful_card_operation(result, log_message)


## 将指定摸牌堆实体按双行结果放回牌堆顶或牌堆底；ordered_uids中前top_count张属于顶行。
func arrange_draw_pile_cards(ordered_uids: Array[int], top_count: int, reason: String = "pile_arrangement") -> bool:
	return _pile_operation_service.arrange_draw_pile_cards(ordered_uids, top_count, reason)


## 按卡牌定义创建一张实体牌并按位次加入摸牌堆；返回新实体牌的 UID，失败返回 -1 且不产生任何副作用。
## 适用场景：专属锦囊牌（卡牌元数据 `exclusive: true`）等正常情况下**不加入游戏**、
## 只有被其他角色的技能或其他情况触发时才会按要求加入游戏的内容。
## 牌面取值优先级（自上而下，先命中者生效）：
## ① 调用方显式给出的合法 suit/rank；② 卡牌定义自带的 `suit`/`rank` 元数据；
## ③ 本局权威随机源 `_rng` 现场抽取。第③档结果与位次随机都会写入 `state.random_history`，
## 因此「随机加入五张」在存档恢复与回放重演时会得到同一组牌面与同一组位次（调用方禁止自行使用非权威随机源）。
## position 取值：DRAW_PILE_POSITION_TOP（1，牌堆顶第一张，最先被摸到）、DRAW_PILE_POSITION_SECOND（2，第二张），
## 或 DRAW_PILE_POSITION_RANDOM（0，由权威随机源在整副牌堆中均匀选一个位次）。
## 本端口只做「一次确定性地插入一张牌」，**不内置**「随机加入 N 张」的批量语义；插入几张、何时插入由调用方决定。
func create_and_insert_card_into_draw_pile(definition_id: String, suit: String = "", rank: int = 0, position: int = DRAW_PILE_POSITION_TOP) -> int:
	return _pile_operation_service.create_and_insert_card_into_draw_pile(definition_id, suit, rank, position)


## 从游戏外创建一张具有定义牌面的实体牌并交给指定角色；成功返回实体 UID。
## 该入口不经过牌堆，适合开局获得专属牌；无效定义或角色返回 -1。
## 返回可等待的获得句柄；result.card_uid在completed且success后为真正入手实体UID，失败时没有新实体入区。
func create_card_in_player_hand(player_id: int, definition_id: String) -> CardMoveResolutionService:
	return _pile_operation_service.create_card_in_player_hand(player_id, definition_id)


## 将角色手牌、装备区或判定区的一张牌秘密置于牌堆顶指定位置。
## 不公开牌面与位次；移动服务负责维护原区域与装备状态。
## 返回可等待结果；私有移动本体原子提交，装备离区子效果结束后才completed。
func place_player_zone_card_on_draw_pile_top(player_id: int, card_uid: int, position: int) -> CardMoveResolutionService:
	return _pile_operation_service.place_player_zone_card_on_draw_pile_top(player_id, card_uid, position)


## 预算让帧后的秘密置牌仍要求持有者在场；普通死亡清区的移牌服务不共享此限制。
func _can_commit_secret_placement(player_id: int, card_uid: int) -> bool:
	return _pile_operation_service._can_commit_secret_placement(player_id, card_uid)


## 真实提交时清除全部原材料的知识和一次性手牌状态；不能在取消或等待期间提前隐藏其他角色的牌。
func _prepare_secret_pile_placement(card: CardInstance) -> void:
	_pile_operation_service._prepare_secret_pile_placement(card)


## 私有放置不写公开牌名、原因或位次日志；全部离区子内容结束后刷新各观察者自己的快照。
func _complete_secret_placement(result: Dictionary) -> void:
	_pile_operation_service._complete_secret_placement(result)


## 写入一条「其他角色不可知」的置牌事实；成功返回 true。
## 该字段是私有事实的**唯一写点**：只有使用者本人与权威快照能读到它，其他观察者、AI 快照与回放都读不到。
## turn_player_id / turn_number 记录放置发生时所在的回合角色与全局回合号，供技能在本回合结束时做双重匹配，
## 避免跨回合把过期事实误判成本回合的置牌（与【万死】等既有时机的双重匹配口径一致）。
func set_private_pile_placement(player_id: int, card_uid: int, position: int, turn_player_id: int, turn_number: int) -> bool:
	return _pile_operation_service.set_private_pile_placement(player_id, card_uid, position, turn_player_id, turn_number)


## 返回指定角色当前待结算的置牌事实副本；没有事实时返回空字典。
## 本端口只供权威侧（技能结算、存档、回放）读取，不得把结果转发给其他观察者的界面或 AI。
func get_private_pile_placement(player_id: int) -> Dictionary:
	return _pile_operation_service.get_private_pile_placement(player_id)


## 清除指定角色的置牌事实；确实清除了至少一条事实时返回 true。
func clear_private_pile_placement(player_id: int) -> bool:
	return _pile_operation_service.clear_private_pile_placement(player_id)


## 把指定玩家的一张**手牌**置于摸牌堆顶第一张或第二张；成功返回 true。
## 位次语义：position = 1 表示牌堆顶第一张（随后摸牌时最先被摸到），2 表示第二张。
## 本端口服务「其他角色不可知」：放置过程**不写公共日志、不派发 lose/gain 等公开时机、不产生公开表现事件**。
## 因此它刻意绕过 `_move_card_with_timings` 而直接调用唯一移牌边界（与 `_refresh_starting_hand` 的既有做法一致）：
## 否则「某人的手牌离区、原因是 X」会被派发给全部技能，其他角色即可据此推断出放置事实。
func place_hand_card_on_draw_pile_top(player_id: int, card_uid: int, position: int) -> bool:
	return _pile_operation_service.place_hand_card_on_draw_pile_top(player_id, card_uid, position)


## 构建「一张手牌 + 一个牌堆位次」组合请求的完整协议字段；返回可直接交给 request_card_choice 的上下文。
## 本函数是 card_position 协议的**唯一来源**：选择类型、三个文字选项、取消选项声明与两个维度的数量范围都只在这里写入，
## 因此控制器自用端口（request_hand_card_pile_position）与技能侧包装（SkillDefinition.request_hand_card_pile_position）
## 不会各自维护一份协议字段，也就不会出现「两处选项集合不一致」这类分叉。
## 入参 context 中的业务字段（kind、技能恢复参数等）原样保留；同名协议字段由本函数覆盖，调用方不得自行预写。
func build_card_position_context(context: Dictionary = {}) -> Dictionary:
	return _pile_operation_service.build_card_position_context(context)


## 创建「先选一张手牌、再选牌堆位次」的组合请求；返回值形状固定为 `{confirmed, card_uid, position}`。
## 位次选项固定三项，稳定 ID 见 PILE_SLOT_OPTION_*；只有选择了一张手牌才能确认前两项，取消始终可用。
## 候选只包含发起者自己的手牌，其他角色的手牌不会进入候选。
## 本入口是既有统一选择协议（ChoiceRequest）的组合使用，不引入第二套选择框架，也不新增归还逻辑。
## 适用场景：调用方**不需要**延迟恢复（纯规则测试、AI 直接提交、无界面结算）；
## 需要拿到延迟恢复结果的技能请改用 SkillDefinition.request_hand_card_pile_position()，它复用同一份协议上下文。
## allow_cancel 与 context 为可选补充参数：context 用于携带调用技能的 `kind` 与恢复上下文（须保持纯可序列化）。
func request_hand_card_pile_position(player_id: int, title: String, prompt: String, allow_cancel: bool = true, context: Dictionary = {}) -> Dictionary:
	return _pile_operation_service.request_hand_card_pile_position(player_id, title, prompt, allow_cancel, context)


## 将角色普通手牌数调整至指定值；不足时摸牌，超出时由该角色选择并弃置差额。
func adjust_hand_size(player_id: int, target_count: int, completion_context: Dictionary = {}) -> bool:
	return _pile_operation_service.adjust_hand_size(player_id, target_count, completion_context)


## 将五谷丰登亮出的牌交给指定玩家手牌。
func give_revealed_card(player_id: int, card: CardInstance) -> CardMoveResolutionService:
	return _pile_operation_service.give_revealed_card(player_id, card)


## 展示牌真实进入手牌后记录日志；前置取消不移除候选或宣布获得。
func _log_revealed_gain(result: Dictionary) -> void:
	_pile_operation_service._log_revealed_gain(result)


## 将未被选择的展示牌移入弃牌堆。
func discard_revealed_card(card: CardInstance) -> void:
	_pile_operation_service.discard_revealed_card(card)


## 将任意已由规则确认归属的实体牌置入弃牌堆；装备附属区清理使用同一权威移动端口。
func discard_card_instance(card: CardInstance) -> void:
	_pile_operation_service.discard_card_instance(card)


## 将一张普通手牌移动到指定装备附属区域；返回成功移动的实体牌。
func move_hand_card_to_equipment_attachment(owner_id: int, card_uid: int, attachment_zone: String, equipment_uid: int = -1) -> CardMoveResolutionService:
	return begin_card_move(card_uid, attachment_zone, owner_id, "equipment_attachment_store", {"source_player_id":owner_id, "allowed_source_zones":["hand"], "enabled":not attachment_zone.is_empty(), "commit_validation":Callable(self, "_is_attachment_equipment_valid").bind(owner_id, equipment_uid)})


## 提交前复核附属区对应的原装备仍在；存粮Before中丢失木牛时不再创建无主附属牌。
func _is_attachment_equipment_valid(owner_id: int, equipment_uid: int) -> bool:
	if equipment_uid < 0:
		return true
	# 当前装备位置；身份与原持有者都必须保持一致。
	var location: Dictionary = get_card_location_snapshot(equipment_uid)
	return str(location.get("zone", "")) == "equipment" and int(location.get("owner_id", -1)) == owner_id


## 整体转移装备与原附属快照；全部前置通过后先等待目标旧装备，再原子提交整组实体。
func transfer_equipment_with_attachments(from_id: int, to_id: int, slot: String, attachment_cards: Array[CardInstance], attachment_zone: String) -> RefCounted:
	# 原主装备；不在等待后改用同栏替代牌。
	var equipment_card: CardInstance = get_equipment_card(from_id, slot)
	# 原附件稳定身份；移动服务负责区域数组变化，调用者不能自行clear。
	var attachment_uids: Array[int] = []
	for card: CardInstance in attachment_cards:
		attachment_uids.append(card.uid)
	# 组请求结果；每次调用独立持有，不借用控制器全局批次。
	var resolution: RefCounted = preload("res://scripts/core/equipment_resolution_service.gd").new(self)
	resolution.begin(to_id, equipment_card.uid if equipment_card != null else -1, slot, "equipment_transfer", attachment_uids, attachment_zone)
	return resolution



## 按稳定 UID 查找公共处理区实体牌；选择等待期间数组位置变化不会影响结果。
func _find_processing_card(card_uid: int) -> CardInstance:
	for processing_card: CardInstance in state.processing_area:
		if processing_card.uid == card_uid:
			return processing_card
	return null


## 弃置装备槽并执行白银狮子、木牛流马等离开装备区效果。
func _discard_equipment_slot(player_id: int, slot: String, trigger_loss_effects: bool) -> CardMoveResolutionService:
	# 失去装备的玩家状态；空槽安全返回完成失败。
	var player: PlayerState = state.get_player(player_id)
	# 离开装备区的实体牌；不提前erase或卸载，前置取消保留原装备。
	var card: CardInstance = player.equipment.get(slot) as CardInstance if player != null else null
	return _begin_single_discard(card.uid if card != null else -1, player_id, ["equipment"], -2, "discard", -2, true, trigger_loss_effects)


## 处理装备离开后的附属状态与触发；不负责移动装备牌本身。
func _on_equipment_lost(player: PlayerState, card: CardInstance, trigger_loss_effects: bool, source_definition_id: String = "") -> void:
	_uninstall_card_runtime(card.uid)
	_trigger_equipment_leave_effect(player, source_definition_id if not source_definition_id.is_empty() else card.definition_id, trigger_loss_effects)


## 已卸载持续实例的原子复合移动复用此效果入口；每件装备只执行一次自身离区规则。
func _trigger_equipment_leave_effect(player: PlayerState, source_definition_id: String, trigger_loss_effects: bool) -> void:
	# 离区卡牌定义；木牛附属区和白银狮子回复等专属规则由各自源码处理。
	var definition: CardDefinition = GameDatabase.get_card_definition(source_definition_id)
	if definition != null:
		definition.on_leave_equipment(self, player, trigger_loss_effects)


## 为进入持续区域的实体牌创建独立源码实例；具体卡牌可在 install_runtime 中订阅规则事件或查询修正。
func _install_card_runtime(card: CardInstance, owner_player_id: int) -> void:
	if card == null:
		return
	_uninstall_card_runtime(card.uid)
	# 当前卡牌运行时实例；数据库静态定义不保存玩家或实体状态，因此必须从脚本重新创建。
	var runtime: CardDefinition = GameDatabase.create_card_runtime(card.definition_id)
	if runtime == null:
		return
	runtime.bind_runtime(self, owner_player_id, card.uid)
	card_runtime_instances[card.uid] = runtime
	runtime.install_runtime()


## 卸载指定实体牌的持续效果；换装、弃置、获得或死亡清区都通过稳定 UID 精确处理。
func _uninstall_card_runtime(card_uid: int) -> void:
	# 当前卡牌运行时实例；不存在表示该牌没有持续效果或已经完成卸载。
	var runtime: CardDefinition = card_runtime_instances.get(card_uid) as CardDefinition
	if runtime == null:
		return
	runtime.uninstall_runtime()
	card_runtime_instances.erase(card_uid)


## 卸载上一局全部持续卡牌实例；必须在替换事件总线或状态前释放订阅。
func _uninstall_all_card_runtimes() -> void:
	for runtime_variant: Variant in card_runtime_instances.values():
		# 当前卡牌运行时实例；无效实例跳过，避免场景退出期间重复访问。
		var runtime: CardDefinition = runtime_variant as CardDefinition
		if runtime != null:
			runtime.uninstall_runtime()
	card_runtime_instances.clear()


## 返回当前对局的角色持续效果服务；缺失时按当前权威状态惰性创建。
## 惰性创建让手工装配控制器的最小状态（测试、回放与调试入口）不需要额外补组件，
## 也不会与正式开局路径重复创建：两条路径都只在服务为空时建立一次实例。
func _ensure_player_effect_service() -> PlayerEffectService:
	if player_effect_service == null:
		player_effect_service = PlayerEffectService.new(state)
	else:
		# 权威状态可能已被整体替换；服务必须始终指向当前对局状态，否则读档重建会读到旧角色。
		player_effect_service.state = state
	player_effect_service.configure(self)
	return player_effect_service


## 为一名承载角色创建或复用一个持续效果实例；具体托管与生命周期由角色持续效果服务负责。
## 内容侧只传入效果 ID，因此新增效果不需要修改本控制器；返回 null 表示该效果 ID 未登记。
func install_player_effect(player_id: int, effect_id: String) -> PlayerEffect:
	return _ensure_player_effect_service().install_effect(player_id, effect_id)


## 移除一名角色身上的指定效果实例；承载者死亡、效果自然结束或重新开局时调用。
func remove_player_effect(player_id: int, effect_id: String) -> void:
	if player_effect_service == null:
		return
	player_effect_service.remove_effect(player_id, effect_id)


## 返回一名角色身上的指定效果实例；不存在时返回 null，调用方据此决定是否创建。
func get_player_effect(player_id: int, effect_id: String) -> PlayerEffect:
	if player_effect_service == null:
		return null
	return player_effect_service.get_effect(player_id, effect_id)


## 判断一名角色身上是否存在指定效果实例；供技能快速查询自己施加过的持续效果。
func has_player_effect(player_id: int, effect_id: String) -> bool:
	return get_player_effect(player_id, effect_id) != null


## 汇总指定角色身上全部效果声明的 AI 手牌压力；没有效果时返回0.0。
## 本端口是「效果影响 AI 倾向」的唯一出口：它只返回一个标量，因此既不会把隐藏事实带进任何快照，
## 也不会让 AI 层认识任何具体效果 ID。AI 决策在请求动作前调用它，并把结果交给策略作为本次决策的倾向值。
func get_ai_hand_pressure(player_id: int) -> float:
	if player_effect_service == null:
		return 0.0
	return player_effect_service.get_ai_hand_pressure(player_id)


## 移除一名角色身上的全部效果实例；角色死亡或需要完整清空某角色状态时调用。
func clear_player_effects(player_id: int) -> void:
	if player_effect_service == null:
		return
	player_effect_service.clear_player_effects(player_id)


## 卸载上一局全部角色持续效果实例；必须在替换事件总线或状态前释放订阅。
func _uninstall_all_player_effects() -> void:
	if player_effect_service == null:
		return
	player_effect_service.reset()


## 创建玩家并随机分配身份；武将、体力与技能相关状态统一在选将完成后初始化。
## automatic_match_seed为true时，离线斗地主会避免连续两局得到完全相同的本地座次与身份组合。
func _create_players(player_count: int, automatic_match_seed: bool = false) -> void:
	# 本局模式；决定身份表是否洗牌以及开局公开身份规则。
	var match_mode: String = identity_rules.normalize_mode(str(state.match_mode))
	# 身份配置副本；身份局整表洗牌；斗地主按座次固定；2v2 按座次固定后可整体互换蓝红。
	# 补充：斗地主现将身份数量池洗牌，确保每局由本局随机源重新决定哪名玩家成为地主。
	# 联机自选身份锁定标志；开启时大厅位置身份表原样按座次生效，不洗牌也不做2v2蓝红互换。
	var lan_custom_identity_enabled: bool = bool(state.match_options.get("lan_custom_identity_enabled", false))
	# 联机固定座位锁定标志；只用于记录本局座位是否随大厅位置固定，不改变身份表内容。
	var lan_fixed_seat_enabled: bool = bool(state.match_options.get("lan_fixed_seat_enabled", false))
	var identities: Array[String] = identity_rules.get_distribution(player_count, match_mode)
	# 自选身份下身份必须跟随大厅位置而不是跟随物理座次；座位随机开局时位置与座次不再一一对应，因此先按开局映射重排身份表。
	if lan_custom_identity_enabled:
		identities = _build_lan_slot_identity_distribution(match_mode, player_count, identities)
	if match_mode == IdentityRules.MODE_TEAM2V2:
		# 2v2：50% 概率整表互换蓝红，保持一号与四号同队、二号与三号同队；自选身份保持基准表使大厅蓝红选择生效。
		if not lan_custom_identity_enabled:
			identities = identity_rules.get_team2v2_distribution(_rng.randf() < 0.5)
	elif match_mode != IdentityRules.MODE_WHEEL_DUEL and match_mode != IdentityRules.MODE_CONQUEST:
		if not lan_custom_identity_enabled:
			_shuffle_array(identities)
	if automatic_match_seed and match_mode == IdentityRules.MODE_DOUDIZHU:
		_avoid_repeated_automatic_doudizhu_local_assignment(identities)
	# 局域网真人玩家 ID；房主大厅已按位置顺序绑定成员，离线模式保持只有 local_human_player_id 一名真人。
	# 联机过关斩将的真人由网关映射到偶数玩家座位，奇数敌方座位始终由内置 AI 补齐。
	var lan_human_player_ids: Array[int] = []
	if network_gateway != null and network_gateway.is_lan_host():
		lan_human_player_ids = network_gateway.get_lan_human_player_ids()
	for index: int in range(player_count):
		# 新建玩家状态；显示名保持稳定座次便于日志辨认。
		# 内置 AI 名称带有明确前缀，真实玩家保持“玩家X”；选将完成旋转座次后会按最终座次再次统一刷新。
		var is_human_player: bool = lan_human_player_ids.has(index) if not lan_human_player_ids.is_empty() else index == local_human_player_id
		# 当前玩家显示名；局域网真人沿用大厅昵称，离线真人与 AI 继续使用原有稳定座次名称。
		var default_player_name: String = network_gateway.get_lan_player_display_name(index) if not lan_human_player_ids.is_empty() and is_human_player else ("玩家%d" % (index + 1) if is_human_player else "[AI]玩家%d" % (index + 1))
		if match_mode == IdentityRules.MODE_CONQUEST:
			# 过关斩将按交替座位命名：偶数座位为“玩家K”（真人沿用大厅昵称），奇数座位固定为“[AI]敌人K”。
			default_player_name = _make_conquest_seat_display_name(index, is_human_player)
		# 当前新建玩家状态；稳定玩家 ID 使用原始创建索引，显示名使用本轮默认座次名称。
		var player: PlayerState = PlayerState.new(index, default_player_name)
		# 当前座次身份；身份局与斗地主均已洗牌，2v2、车轮战与过关斩将按各自固定规则赋值。
		player.identity = identities[index]
		player.identity_revealed = identity_rules.is_identity_public_at_start(player.identity, match_mode)
		player.character_id = ""
		player.character_revealed = false
		state.players.append(player)
		if not is_human_player:
			ai_coordinator.register_basic_ai(index)
	# 斗地主：洗牌后的身份数量池只决定“哪些玩家成为地主”，座次必须按模式固定身份表重排，
	# 因此这里在创建玩家之后立即把地主排到一号位（五人局另排到三号位），保证选将快照与最终座次完全一致。
	# 重排只调整数组顺序，不改变任何玩家的稳定 player_id 与身份，因此牌面、网络与回放归属保持稳定。
	if match_mode == IdentityRules.MODE_DOUDIZHU:
		_reorder_doudizhu_players_by_seat_identity()
	# 创建玩家后立即排成最终座次顺序：领袖优先模式（身份局）在此按首任身份旋转，使数组下标从选将第一帧起
	# 就等于最终座次，而不是等到身份确认完成、起始手牌发放之后再旋转。
	# 这与上一段斗地主的重排是同一意图：选将快照、牌桌座次标签、对局日志与开局后的最终座次必须同源，
	# 否则选将期间会同时存在“创建顺序”与“最终座次”两套口径，玩家看到对手座位与实际座位不符，并在选将完成后跳变。
	# 该调用对斗地主幂等（函数内部走同一重排）、对 2v2 / 过关斩将 / 车轮战因无首任身份而自然不旋转，
	# 同时统一刷新座次显示名，使显示名编号、牌桌座次标签与选将标题三者使用同一座次序。
	# 必须放在下方座次顺序快照之前，该快照才能对所有模式都记录真实的最终座次。
	_reorder_players_from_leader()
	# 座次顺序快照；斗地主重排后数组下标即最终座次，其他模式与创建顺序一致，供回放与诊断区分“稳定ID”与“座次”。
	# 补充：身份局等领袖优先模式同样在创建后立即按首任身份旋转，因此此处下标已对所有模式都是最终座次。
	var seat_player_ids: Array[int] = []
	for seated_player: PlayerState in state.players:
		seat_player_ids.append(seated_player.player_id)
	state.random_history.append({"kind":"identity_distribution", "mode":match_mode, "identities":identities.duplicate(), "seat_player_ids":seat_player_ids, "local_human_player_id":local_human_player_id, "human_player_ids":lan_human_player_ids.duplicate() if not lan_human_player_ids.is_empty() else [local_human_player_id], "lan_custom_identity_enabled":lan_custom_identity_enabled, "lan_fixed_seat_enabled":lan_fixed_seat_enabled})


## 返回自选身份开局按规则座次排列的身份表；大厅位置身份写入真正占用该座位的玩家。
## 固定座位下座位与大厅位置一一对应，结果与模式座次身份表完全一致；随机座位下身份继续跟随大厅位置而不跟随座位。
func _build_lan_slot_identity_distribution(match_mode: String, player_count: int, fallback_identities: Array[String]) -> Array[String]:
	# 大厅位置身份表；2v2 使用“上蓝下红”的大厅专属布局，其余模式沿用固定座次身份表。
	var lobby_identities: Array[String] = identity_rules.get_lobby_slot_identities(match_mode, player_count)
	if lobby_identities.is_empty():
		return fallback_identities
	# 本次开局的座位到大厅位置映射；非房主开局或映射缺失时为空，此时保持调用方传入的座次身份表。
	var seat_lobby_slots: Array[int] = []
	if network_gateway != null and network_gateway.is_lan_host():
		seat_lobby_slots = network_gateway.get_lan_seat_lobby_slots()
	# 映射尺寸必须与本次对局的角色总数一致才可使用；否则说明它属于上一局或另一种模式，整表回退到座次身份表以免身份错配。
	if seat_lobby_slots.size() != player_count:
		return fallback_identities
	# 结果身份表；每个座次取“占用该座位成员的大厅位置”对应身份，未映射座位回退到自身座次身份。
	var result: Array[String] = fallback_identities.duplicate()
	for seat_index: int in range(result.size()):
		# 当前座次占用者的大厅位置；-1表示该座位由 AI 补位，沿用该座次原有的身份。
		var lobby_slot: int = seat_lobby_slots[seat_index]
		if lobby_slot >= 0 and lobby_slot < lobby_identities.size():
			result[seat_index] = lobby_identities[lobby_slot]
	return result


## 避免自动斗地主连续两局向本地玩家展示完全相同的座次与身份；初次抽取仍来自本局随机源，只在命中上一局组合时改选地主玩家。
## 座次由“地主固定一号位（五人局另占三号位）”的固定身份表决定，因此本地玩家可见组合必须按重排后的座次索引与身份共同判定，
## 不能再用玩家创建索引代替座次，否则重排后可能出现相邻两局实际展示相同却被判定为不同的漏判。
func _avoid_repeated_automatic_doudizhu_local_assignment(identities: Array[String]) -> void:
	if network_gateway != null and network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		return
	if not randomize_local_human_seat or local_human_player_id < 0 or local_human_player_id >= identities.size() or identities.is_empty():
		return
	# 本局重排后的座次顺序；空数组表示身份池与模式身份表不兼容，此时不做任何去重改写。
	var seat_order: Array[int] = _resolve_doudizhu_seat_order(identities)
	if seat_order.is_empty():
		return
	# 本地玩家的可见座次索引与身份；两者共同构成玩家在选将标题与牌桌上实际观察到的开局分配。
	var current_seat_index: int = seat_order.find(local_human_player_id)
	var current_local_identity: String = identities[local_human_player_id]
	if current_seat_index == _last_automatic_doudizhu_local_seat_index and current_local_identity == _last_automatic_doudizhu_local_identity:
		# 首名地主在身份池中的下标；改写方式固定为“把它与另一名农民互换”，因此地主名额与其数量池始终一致。
		var first_landlord_index: int = identities.find("landlord")
		# 可与之互换的农民下标；先用本局随机源打乱，保证同一显式种子下改写结果仍可复现。
		var swap_candidates: Array[int] = []
		if first_landlord_index >= 0:
			for index: int in range(identities.size()):
				if index != first_landlord_index:
					swap_candidates.append(index)
			_shuffle_array(swap_candidates)
		for swap_index: int in swap_candidates:
			# 试算用身份池副本；只有确实产生不同可见组合时才写回原数组，避免把“换了个地主但玩家看到的完全一样”当成已去重。
			var candidate_identities: Array[String] = identities.duplicate()
			var swapped_identity: String = candidate_identities[swap_index]
			candidate_identities[swap_index] = candidate_identities[first_landlord_index]
			candidate_identities[first_landlord_index] = swapped_identity
			var candidate_seat_order: Array[int] = _resolve_doudizhu_seat_order(candidate_identities)
			if candidate_seat_order.is_empty():
				continue
			var candidate_seat_index: int = candidate_seat_order.find(local_human_player_id)
			var candidate_identity: String = candidate_identities[local_human_player_id]
			if candidate_seat_index == _last_automatic_doudizhu_local_seat_index and candidate_identity == _last_automatic_doudizhu_local_identity:
				continue
			for index: int in range(identities.size()):
				identities[index] = candidate_identities[index]
			current_seat_index = candidate_seat_index
			current_local_identity = candidate_identity
			break
	_last_automatic_doudizhu_local_seat_index = current_seat_index
	_last_automatic_doudizhu_local_identity = current_local_identity


## 把已确认武将应用到玩家状态；体力上限只在该入口初始化，避免界面与选将服务重复写数值。
func _apply_character(player: PlayerState, character_id: String, reveal_character: bool) -> void:
	if player == null:
		return
	# 新武将入场代次；即使稳定玩家ID不变，异步技能、伤害时机和选择也不能跨越本边界。
	player.character_generation += 1
	player.character_id = character_id
	player.character_revealed = reveal_character
	_refresh_pre_game_character_stats(player)


## 按玩家当前武将与最终身份刷新开局基础体力；该函数不修改武将ID、公开状态、候选或随机源。
func _refresh_pre_game_character_stats(player: PlayerState) -> void:
	if player == null or player.character_id.is_empty():
		return
	# 已选武将配置；基础体力上限取 max_hp，模式与身份可再叠加开局加值。
	var character: Dictionary = GameDatabase.get_character(player.character_id)
	# 模式开局体力上限加值；身份局领袖在不少于5人时+1，斗地主地主固定+1。
	var opening_max_hp_bonus: int = identity_rules.get_opening_max_hp_bonus(player.identity, state.players.size(), str(state.match_mode))
	# 座次补偿体力上限加值；仅胜者为王在开启补偿后按开局座次追加：1至4号+0，5至8号+1，9号及以后+2。
	var seat_compensation_hp_bonus: int = _get_seat_compensation_max_hp_bonus(player)
	player.max_hp = maxi(int(character.get("max_hp", 4)), 1) + opening_max_hp_bonus + seat_compensation_hp_bonus
	# 过关斩将敌方的体力与手牌上限从已获得关卡机缘重新汇总；其他角色不写模式专属字段。
	# 补充：玩家难度体力机缘不写模式专属字段，而在后续通用机缘历史入口单独计算。
	if conquest_mode != null and conquest_mode.is_enemy(player.player_id):
		player.max_hp += conquest_mode.get_max_hp_bonus()
		player.mode_hand_limit_bonus = conquest_mode.get_hand_limit_bonus()
	else:
		player.mode_hand_limit_bonus = 0
	# 过关斩将玩家由难度获得的体力上限机缘；敌方仍由关卡服务汇总，避免同一历史被重复计算。
	# 联机多人局中每名红方玩家都独立累加自己的机缘体力上限。
	if conquest_mode != null and conquest_mode.is_conquest_player(player.player_id):
		player.max_hp += get_acquired_opportunity_effect_total(player.player_id, "max_hp")
	player.hp = player.max_hp
	# 初始护盾值；选将应用角色时统一归零，后续只能通过护盾规则端口获得。
	player.shield = 0


## 从角色已获得机缘历史中累加指定效果数值；目录定义是伤害、摸牌与次数加成的唯一数值来源。
func get_acquired_opportunity_effect_total(player_id: int, effect_id: String) -> int:
	# 当前机缘持有者；无效来源或空效果名不产生任何修正，保证无来源伤害等路径安全。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or effect_id.is_empty():
		return 0
	# 缓存前后边界是否仍与已处理前缀一致；正式流程只追加，此校验额外兼容测试、回放工具直接清空或替换历史后再写入的情况。
	var opportunity_history_replaced: bool = player.opportunity_effect_cache_processed_count < 0 or player.opportunity_effect_cache_processed_count > player.acquired_opportunity_ids.size()
	if not opportunity_history_replaced and player.opportunity_effect_cache_processed_count > 0:
		opportunity_history_replaced = player.acquired_opportunity_ids.is_empty() \
			or player.acquired_opportunity_ids[0] != player.opportunity_effect_cache_first_processed_id \
			or player.acquired_opportunity_ids[player.opportunity_effect_cache_processed_count - 1] != player.opportunity_effect_cache_last_processed_id
	if opportunity_history_replaced:
		player.opportunity_effect_totals_cache.clear()
		player.opportunity_effect_cache_processed_count = 0
		player.opportunity_effect_cache_first_processed_id = ""
		player.opportunity_effect_cache_last_processed_id = ""
	while player.opportunity_effect_cache_processed_count < player.acquired_opportunity_ids.size():
		# 当前尚未汇总的机缘ID；未知历史项仍推进游标，避免每次规则查询重复验证同一损坏记录。
		var opportunity_id: String = player.acquired_opportunity_ids[player.opportunity_effect_cache_processed_count]
		# 当前机缘效果稳定ID；目录以不可变标量接口提供，避免在每次出牌合法性枚举中复制完整定义。
		var cached_effect_id: String = OpportunityCatalog.get_effect_id(opportunity_id)
		if not cached_effect_id.is_empty():
			player.opportunity_effect_totals_cache[cached_effect_id] = int(player.opportunity_effect_totals_cache.get(cached_effect_id, 0)) + OpportunityCatalog.get_effect_count(opportunity_id)
		player.opportunity_effect_cache_processed_count += 1
	if player.opportunity_effect_cache_processed_count > 0:
		# 已处理前缀边界；下次查询以两个常数时间哨兵识别常见的直接替换，正常追加路径无需重新扫描。
		player.opportunity_effect_cache_first_processed_id = player.acquired_opportunity_ids[0]
		player.opportunity_effect_cache_last_processed_id = player.acquired_opportunity_ids[player.opportunity_effect_cache_processed_count - 1]
	return int(player.opportunity_effect_totals_cache.get(effect_id, 0))


## 判断角色是否因已获得机缘永久跳过指定主要阶段；未登记映射、无历史或0层效果均返回false。
func has_acquired_opportunity_permanent_phase_skip(player_id: int, phase_name: String) -> bool:
	# 阶段对应的稳定效果ID；只允许目录声明的判定与弃牌阶段，其他主要阶段不会被本接口误跳过。
	var effect_id: String = str(OPPORTUNITY_PERMANENT_SKIP_EFFECT_BY_PHASE.get(phase_name, ""))
	return not effect_id.is_empty() and get_acquired_opportunity_effect_total(player_id, effect_id) > 0


## 用新的机缘历史替换角色已有历史，并同步重建该历史派生的技能、体力上限与额外手牌上限；一次性资源效果不会倒放或重复结算。
func replace_acquired_opportunity_history(player_id: int, replacement_opportunity_ids: Array[String], reason: String = "opportunity_history_replace") -> bool:
	# 历史所属角色；死亡角色不接收刷新，离场但存活角色允许机缘规则显式修改自身历史。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or not player.alive or replacement_opportunity_ids.is_empty():
		return false
	# 新历史合法性；未知卡ID会破坏后续缓存与详情展示，因此整次替换拒绝而不是部分写入。
	for replacement_opportunity_id: String in replacement_opportunity_ids:
		if not OpportunityCatalog.has_card(replacement_opportunity_id):
			return false
	# 原历史副本；先计算两类需要真实撤销的永久数值，之后再整体写入历史。
	var original_opportunity_ids: Array[String] = player.acquired_opportunity_ids.duplicate()
	# 旧体力上限机缘合计；此前每张机缘在结算时已经直接改变最大体力。
	var original_max_hp_bonus: int = _get_opportunity_effect_total_from_ids(original_opportunity_ids, "max_hp")
	# 新体力上限机缘合计；替换后只应用差额，不重放历史中的一次性体力变化。
	var replacement_max_hp_bonus: int = _get_opportunity_effect_total_from_ids(replacement_opportunity_ids, "max_hp")
	# 旧额外手牌上限合计；该值同样在机缘结算时写入PlayerState，不是纯查询修正。
	var original_hand_limit_bonus: int = _get_opportunity_effect_total_from_ids(original_opportunity_ids, "hand_limit")
	# 新额外手牌上限合计；通过差额撤销已失效机缘并保留不属于机缘的其他上限来源。
	var replacement_hand_limit_bonus: int = _get_opportunity_effect_total_from_ids(replacement_opportunity_ids, "hand_limit")
	# 旧机缘来源技能ID；只移除source为opportunity的记录，武将、模式、临时与过关斩将来源保持独立。
	var acquired_skill_ids: Array = player.acquired_skills.keys().duplicate()
	for acquired_skill_id_variant: Variant in acquired_skill_ids:
		# 当前局内技能记录；机缘刷新不应误卸载其他系统授予的同名技能。
		var acquired_skill_id: String = str(acquired_skill_id_variant)
		var acquired_skill_data: Dictionary = player.acquired_skills.get(acquired_skill_id, {}) as Dictionary
		if str(acquired_skill_data.get("source", "")) == "opportunity":
			remove_acquired_skill(player_id, acquired_skill_id)
	# 新机缘历史；必须在重新安装技能前写入，保证技能查询与右键详情立即读取同一权威来源。
	player.acquired_opportunity_ids = replacement_opportunity_ids.duplicate()
	# 公开快照缓存失效；整体替换可能保持相同长度和首尾ID，必须显式要求PlayerState在下一次广播生成新只读数组。
	player.invalidate_acquired_opportunity_snapshot_cache()
	# 增量缓存失效；刷新可能保留首尾ID却替换中间项，不能依赖普通追加路径的两个边界哨兵判断。
	player.opportunity_effect_totals_cache.clear()
	player.opportunity_effect_cache_processed_count = 0
	player.opportunity_effect_cache_first_processed_id = ""
	player.opportunity_effect_cache_last_processed_id = ""
	# 体力上限差额；降低上限仍经统一端口派发时机、压低当前体力并在必要时进入濒死流程。
	var max_hp_delta: int = replacement_max_hp_bonus - original_max_hp_bonus
	if max_hp_delta != 0:
		change_max_hp(player_id, max_hp_delta, player_id, reason, true)
	# 额外手牌上限差额；新端口只修改机缘原先写入的部分，不触碰模式专属上限字段。
	var hand_limit_delta: int = replacement_hand_limit_bonus - original_hand_limit_bonus
	if hand_limit_delta != 0:
		change_hand_limit_bonus(player_id, hand_limit_delta, reason, true)
	# 替换后仍存活时逐张恢复其授予的局内技能；同一技能重复出现会由统一授予端口自然去重。
	if player.alive:
		for replacement_opportunity_id: String in replacement_opportunity_ids:
			# 当前替换后的卡定义；仅三种“获得技能”效果会安装运行时实例，其他效果保持历史查询或已结算资源。
			var replacement_card: Dictionary = OpportunityCatalog.get_card(replacement_opportunity_id)
			var replacement_effect_id: String = str(replacement_card.get("effect", ""))
			if replacement_effect_id in ["grant_skill", "gain_group_and_skill", "gain_same_name_length_and_skill"]:
				grant_acquired_skill(player_id, str(replacement_card.get("skill_id", "")), int(replacement_card.get("per_turn_limit", 0)), int(replacement_card.get("total_limit", 0)), "opportunity", true, int(replacement_card.get("per_round_limit", 0)))
	_emit_state()
	return true


## 汇总指定机缘ID数组中某种数值效果的count；用于历史整体替换前后的差额计算，不修改缓存或角色状态。
func _get_opportunity_effect_total_from_ids(opportunity_ids: Array[String], effect_id: String) -> int:
	# 汇总结果；未知ID与不匹配效果按0处理，调用方已经在替换入口完成完整合法性校验。
	var total: int = 0
	for opportunity_id: String in opportunity_ids:
		if OpportunityCatalog.get_effect_id(opportunity_id) == effect_id:
			total += OpportunityCatalog.get_effect_count(opportunity_id)
	return total


## 把「实例键或技能ID」统一解析为容器中真实存在的实例键；空字符串表示未命中。
##
## 解析顺序：先按实例键精确匹配——既有调用方一律传技能ID，而单实例的键恰好等于技能ID，因此直接命中，
## 行为与「按技能ID取实例」完全一致；未命中且传入的是纯技能ID时，回退到该技能键序最小的实例。
## 显式实例键（含“#”序号）未命中时**不**回退：调用方明确要那一份实例，静默换一份会改错对象。
## 纯查询：不创建实例、不安装时机、不广播状态，因此可在 can_activate、AI 评分与时机回调中反复调用。
func _resolve_skill_instance_key(player_id: int, key_or_id: String) -> String:
	return _skill_roster_service._resolve_skill_instance_key(player_id, key_or_id)


## 返回指定玩家当前持有的技能实例；空结果表示玩家未选择武将、未配置该技能或对局尚未完成技能安装。
## 参数接受实例键或技能ID：传技能ID时返回该技能的首实例，语义与「同名技能只有一份」时完全一致。
func get_skill_instance(player_id: int, skill_id: String) -> SkillDefinition:
	return _skill_roster_service.get_skill_instance(player_id, skill_id)


## 从技能选择、响应或续接上下文里解析出**精确的那一份技能实例**。
##
## 【为什么必须优先 instance_key】同名技能可以拥有多份实例，每份实例各自创建独立的选择请求与续接上下文。
## 若只按 `skill_id` 解析，`get_skill_instance` 会返回**首实例**，于是第二份实例的选择结果会被交回第一份实例处理——
## 表现是「玩家在第二份【进程】的窗口里选完，效果却按第一份的配置结算」，属于最难排查的一类错配。
## 上下文的 `instance_key` 由 `SkillDefinition._build_selection_context()` 在创建请求时写入，
## 与 `skill_id` 并存而不是替换（`skill_id` 仍是日志、AI 与规则层沿用的技能身份）。
##
## 【回落语义】缺失 `instance_key` 时回落 `skill_id`：旧回放、旧存档与非组合技能请求都只有技能ID，
## 它们的语义就是「该技能的首实例」，因此回落与改动前逐字节一致。
## 返回 null 表示技能已不在场（等待期间被移除或换将），调用方必须安全跳过。
func _resolve_skill_instance_from_context(context: Dictionary) -> SkillDefinition:
	return _skill_roster_service._resolve_skill_instance_from_context(context)


## 返回指定技能的全部已安装实例，按键序（首实例优先）排列；未安装时返回空数组。
## 界面、AI 与「按实例分别结算」的技能用本入口取得同名技能的每一份实例。
func get_skill_instances(player_id: int, skill_id: String) -> Array[SkillDefinition]:
	return _skill_roster_service.get_skill_instances(player_id, skill_id)


## 返回指定角色当前全部已安装技能实例键（含同名技能的每一份实例）；界面按此逐项渲染技能栏。
## 与 get_installed_skill_ids 的分工：本入口保留实例粒度，后者按技能ID去重。
func get_installed_skill_keys(player_id: int) -> Array[String]:
	return _skill_roster_service.get_installed_skill_keys(player_id)


## 返回指定角色某份技能实例的实例键；传入的实例不在该角色名下时返回空字符串。
## 供内容层在保存实例级配置前取得稳定标识，避免自行拼接“技能ID#序号”而猜错实际序号。
func get_skill_instance_key(player_id: int, skill: SkillDefinition) -> String:
	return _skill_roster_service.get_skill_instance_key(player_id, skill)


## 读取某项技能实例的运行时配置深拷贝；未配置时返回空字典，调用方按默认行为处理。
## 键必须是实例键：同名技能的多份实例各有一份独立配置。
func get_runtime_skill_data(player_id: int, instance_key: String) -> Dictionary:
	return _skill_roster_service.get_runtime_skill_data(player_id, instance_key)


## 写入某项技能实例的运行时配置并广播状态；内容层在组合技能确定实例参数后调用。
## 传入空字典等价于清除该实例的配置；该数据进入公开快照与权威存档，因此只允许放可序列化值。
func set_runtime_skill_data(player_id: int, instance_key: String, data: Dictionary) -> void:
	_skill_roster_service.set_runtime_skill_data(player_id, instance_key, data)


## 为技能安装流程登记轮回技静态配置；非轮回技与无效玩家由服务拒绝且不创建状态。
func register_reincarnation_skill(player_id: int, skill_id: String, metadata: Dictionary) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.register_skill(player_id, skill_id, metadata)


## 返回指定轮回技的公开权威状态深拷贝；界面、AI与技能公式读取同一份轮回进度。
func get_reincarnation_skill_state(player_id: int, skill_id: String) -> Dictionary:
	return reincarnation_skill_service.get_skill_state(player_id, skill_id) if reincarnation_skill_service != null else {}


## 返回指定角色当前已登记的全部轮回技稳定ID副本；技能据此表达“令其所有轮回技进入下一个轮回（节）”。
## 该接口不筛选技能来源，固有、模式、局内获得与临时轮回技只要登记过就会一并返回。
func list_reincarnation_skill_ids(player_id: int) -> Array[String]:
	# 已登记轮回技ID；无轮回服务时返回空数组，调用方无需额外判空。
	var result: Array[String] = []
	if reincarnation_skill_service == null:
		return result
	result.assign(reincarnation_skill_service.list_skill_ids(player_id))
	return result


## 检查轮回技通用限次；具体技能条件仍由自身触发回调或can_activate负责。
func can_activate_reincarnation_skill(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.can_activate(player_id, skill_id)


## 开始一次轮回技效果；首次进入初始轮回节时由服务补发开始生命周期。
func begin_reincarnation_skill_activation(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.begin_activation(player_id, skill_id)


## 完成一次轮回技效果并推进到下一轮回节；最后一节和永劫状态自动进入下一轮回。
func complete_reincarnation_skill_activation(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.complete_activation(player_id, skill_id)


## 复位一次已经 begin 但效果未真正生效的轮回技发动；不登记额度、不推进轮回节。
## 供技能在费用支付或目标校验失败时补偿调用，避免陈旧的“本次发动归属节”被后续无关的 complete 误登记。
func cancel_reincarnation_skill_activation(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.cancel_activation(player_id, skill_id)


## 令指定轮回技进入下一个轮回节；永劫状态下保持当前节并增加轮回数。
func enter_next_reincarnation_section(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.enter_next_section(player_id, skill_id)


## 令指定轮回技直接进入下一轮回；普通状态回到①，永劫状态保持锁定轮回节。
func enter_next_reincarnation(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.enter_next_round(player_id, skill_id)


## 将轮回数重置为1并回到①；普通重置不解除永劫，完整技能复原会显式清除永劫。
func reset_reincarnation(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.reset_skill(player_id, skill_id)


## 清除指定技能的轮回权威登记；武将牌换形卸载旧轮回技时调用，保证技能重新安装后从①与轮回数1开始。
## 只清理进度登记，不触碰事件订阅、卡牌状态或其他技能，因此换形链不会继承旧形态的轮回节。
func clear_reincarnation_skill_state(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.clear_skill_state(player_id, skill_id)


## 令轮回技进入永劫并锁定当前轮回节；重复进入无事发生，每回合限制从成功进入后开始计数。
func enter_eternal_reincarnation_state(player_id: int, skill_id: String, per_turn_limit: int = 0) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.enter_eternal_state(player_id, skill_id, per_turn_limit)


## 解除轮回技的永劫状态；当前轮回数与轮回节保持不变，未处于永劫时无事发生。
func exit_eternal_reincarnation_state(player_id: int, skill_id: String) -> bool:
	return reincarnation_skill_service != null and reincarnation_skill_service.exit_eternal_state(player_id, skill_id)


## 轮回状态改变后的统一快照通知入口；状态服务无需知道离线、局域网与界面广播实现。
func notify_reincarnation_state_changed() -> void:
	_emit_state()


## 汇总指定玩家全部已安装技能的次数解除钩子；技能只读取卡牌定义，不修改使用历史。
func skill_ignores_play_count_limit(player_id: int, card_definition: Dictionary) -> bool:
	return _skill_rule_query_service.skill_ignores_play_count_limit(player_id, card_definition)


## 汇总指定玩家全部已安装技能的“不计入使用次数限制”钩子；该语义不解除使用前已经达到的上限。
func skill_card_use_does_not_count_toward_play_limit(player_id: int, card_definition: Dictionary) -> bool:
	return _skill_rule_query_service.skill_card_use_does_not_count_toward_play_limit(player_id, card_definition)


## 汇总指定玩家全部已安装技能对某张牌 play_limit 的额外次数加成；返回非负整数，由卡牌规则服务叠加到配置上限。
func skill_play_count_limit_bonus(player_id: int, card_definition: Dictionary) -> int:
	return _skill_rule_query_service.skill_play_count_limit_bonus(player_id, card_definition)


## 汇总指定玩家全部已安装技能的卡牌距离解除钩子；任一技能生效即可忽略该牌的距离限制。
func skill_ignores_card_distance_limit(player_id: int, card_definition: Dictionary) -> bool:
	return _skill_rule_query_service.skill_ignores_card_distance_limit(player_id, card_definition)


## 汇总指定玩家全部已安装技能对“某张牌指向某名目标”的距离解除钩子；任一技能生效即可忽略该目标上的距离限制。
## 与 skill_ignores_card_distance_limit 的分工：本入口携带目标ID；只看最远目标的技能必须走这里，
## 走无目标版本会让同一张牌对所有角色一并解限。两个入口并列取“或”，互不覆盖。
func skill_ignores_card_distance_limit_to_target(player_id: int, card_definition: Dictionary, target_id: int) -> bool:
	return _skill_rule_query_service.skill_ignores_card_distance_limit_to_target(player_id, card_definition, target_id)


## 汇总指定玩家全部已安装技能提供的“自己是自己使用某张牌的合法目标”规则；任一技能生效即可指定自己。
## 该入口与两个距离解除入口并列但语义不同：距离解除放宽的是“能打多远”，本入口放宽的是
## “使用者本人是否可以进入目标集合”，因此全体目标牌自动展开时也由本入口决定是否保留使用者自己。
func skill_allows_self_as_card_target(player_id: int, card_definition: Dictionary) -> bool:
	return _skill_rule_query_service.skill_allows_self_as_card_target(player_id, card_definition)


## 统计指定角色手牌中“不计入手牌上限”的实体牌数量；只在两个弃牌阶段计算溢出张数时使用。
## 判定来源是持有者全部已安装技能的纯查询钩子，因此同一套规则在普通弃牌阶段与额外弃牌阶段完全一致。
## 本函数不移动牌、不改变牌面，也不修改 PlayerState.get_hand_limit()，
## 因此界面与AI读取的手牌上限数值保持既有语义，只有“实际需要弃置的张数”被相应减少。
func count_hand_limit_exempt_cards(player_id: int) -> int:
	return _skill_rule_query_service.count_hand_limit_exempt_cards(player_id)


## 汇总指定玩家全部已安装技能对某张牌的目标改写预览；按技能安装顺序串联，前一项结果作为后一项输入。
## 该入口为只读查询：只让界面在提交前看到与规则结算一致的最终目标，不写入任何用牌上下文。
## 真实的目标改写发生在整牌 useCard 时机并经 replace_card_use_targets 端口提交，两者必须使用同一份判定条件。
func preview_skill_card_use_targets(player_id: int, card_definition: Dictionary, target_ids: Array[int]) -> Array[int]:
	return _skill_rule_query_service.preview_skill_card_use_targets(player_id, card_definition, target_ids)


## 汇总指定来源角色全部技能对某名目标的最终距离修正；技能按安装顺序串联，返回值最低为1。
func modify_skill_distance_to_target(player_id: int, target_id: int, current_distance: int) -> int:
	return _skill_rule_query_service.modify_skill_distance_to_target(player_id, target_id, current_distance)


## 汇总指定角色全部技能对最终攻击范围的修正；技能按安装顺序串联，返回值最低为1。
## 与 modify_skill_distance_to_target 完全同构：只遍历该角色**此刻实际安装**的技能实例，
## 因此换将、失去技能与再获得技能都会立即反映到攻击范围判定结果，无需额外清理。
## 传入的是武器结算后的基础范围（无武器为1），技能在此基础上加减。
func modify_skill_attack_range(player_id: int, current_range: int) -> int:
	return _skill_rule_query_service.modify_skill_attack_range(player_id, current_range)


## 汇总指定角色是否被任一已安装技能声明为「武将牌始终背面向上」；无此声明的角色恒返回false。
## 与距离改写等纯查询同构：只遍历该角色**此刻实际安装**的技能实例，不缓存、不记名单，
## 因此换将、失去技能与再获得技能都会立即反映到判定结果。
## 锁定后段不按「非锁定技失效」过滤：半锁定技被压制时，其锁定描述仍然成立。
func is_face_down_locked(player_id: int) -> bool:
	return _skill_rule_query_service.is_face_down_locked(player_id)


## 把「武将牌始终背面向上」的锁定规则落实到权威状态：仅在角色正面且被锁定时纠正为背面。
## 返回本次是否真的发生了纠正，幂等且可安全重复调用。
##
## 设计说明：这里直接写 face_down 而不是调用 turn_over_player，原因是本入口服务于
## **换将、复活与技能重装**这类状态复位流程——它们必须得到确定的最终状态，
## 不能因为某个技能取消了 turnOverBefore 窗口而停留在正面（那会与「始终」矛盾）；
## 同时复位流程中的事件派发会与外围回合推进叠加，保持既有复位点的写法更安全。
## 纠正方向固定为正面→背面，与「正面→背面不受锁定影响」的规则一致；
## 公开状态快照由调用方在其流程收尾时统一广播，因此本入口不重复发送快照。
func enforce_face_down_lock(player_id: int) -> bool:
	# 目标角色状态；不存在的角色没有可纠正的武将牌状态。
	# 有意不校验存活与离场：本规则约束的是「武将牌方向」本身，死亡与换将过程中的复位同样必须收敛到背面，
	# 否则车轮战换将（先安装再复位）与过关斩将复活（先复位再安装）两条相反顺序会留下正面状态。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null:
		return false
	# 锁定判定必须在写入之前完成；本函数自身的写入不能反过来影响这一次判定。
	if not is_face_down_locked(player_id):
		return false
	if player.face_down:
		return false
	player.face_down = true
	add_log("%s的武将牌因锁定技保持背面向上。" % format_player_state_log_name(player))
	return true


## 设置一名角色的公开标记；globally_unique用于“全场同ID仅一名角色拥有”的转移型标记。
func set_player_mark(player_id: int, mark_id: String, mark_data: Dictionary, globally_unique: bool = false) -> bool:
	if player_mark_service == null or not player_mark_service.set_mark(player_id, mark_id, mark_data, globally_unique):
		return false
	_emit_state()
	return true


## 移除一名角色的公开标记；标记不存在时返回false且不发送冗余快照。
func remove_player_mark(player_id: int, mark_id: String) -> bool:
	if player_mark_service == null or not player_mark_service.remove_mark(player_id, mark_id):
		return false
	_emit_state()
	return true


## 返回一名角色指定公开标记的深拷贝；空字典表示当前没有该标记。
func get_player_mark(player_id: int, mark_id: String) -> Dictionary:
	return player_mark_service.get_mark(player_id, mark_id) if player_mark_service != null else {}


## 按增量修改一名角色的公开标记数量；mark_data提供首次创建时的图标、名称和说明，结果为修改后的权威数量。
func change_player_mark_count(player_id: int, mark_id: String, amount: int, mark_data: Dictionary = {}) -> int:
	if player_mark_service == null or mark_id.is_empty() or amount == 0:
		return int(get_player_mark(player_id, mark_id).get("count", 0))
	# 当前标记数据；已存在时保留原图标、说明与来源，只更新数量。
	var current_mark: Dictionary = get_player_mark(player_id, mark_id)
	# 修改后的标记数量；统一收敛到公开标记服务支持的0至999范围。
	var changed_count: int = clampi(int(current_mark.get("count", 0)) + amount, 0, PlayerMarkService.MAX_MARK_COUNT)
	if changed_count <= 0:
		remove_player_mark(player_id, mark_id)
		return 0
	# 待写入标记数据；首次创建读取调用方配置，后续修改以既有权威字段为准。
	var changed_mark: Dictionary = mark_data.duplicate(true) if current_mark.is_empty() else current_mark.duplicate(true)
	changed_mark["count"] = changed_count
	set_player_mark(player_id, mark_id, changed_mark)
	return changed_count


## 添加或解除一项“非锁定技失效”来源；多个来源叠加时，只有全部解除后非锁定技才恢复生效。
func set_non_locked_skills_disabled(player_id: int, disabled: bool, source_id: String = "runtime", source_player_id: int = -1, reason: String = "") -> bool:
	if state == null or source_id.is_empty():
		return false
	# 目标角色；死亡角色仍允许清理旧来源，但不能新增长期失效状态。
	var player: PlayerState = state.get_player(player_id)
	if player == null or (disabled and not player.alive):
		return false
	# 修改前状态；用于避免无实质变化时发送冗余快照。
	var previous_sources: Dictionary = player.non_locked_skill_disable_sources.duplicate(true)
	if disabled:
		player.non_locked_skill_disable_sources[source_id] = {"source_player_id":source_player_id, "reason":reason}
	else:
		player.non_locked_skill_disable_sources.erase(source_id)
	player.non_locked_skills_disabled = not player.non_locked_skill_disable_sources.is_empty()
	if previous_sources == player.non_locked_skill_disable_sources:
		return false
	_emit_state()
	return true


## 查找指定来源创建的公开标记当前属于哪名角色；未找到返回-1。
func find_player_mark_owner(mark_id: String, source_player_id: int = -1) -> int:
	return player_mark_service.find_mark_owner(mark_id, source_player_id) if player_mark_service != null else -1


## 判断来源角色是否可以弃置目标角色区域内的指定牌；目标本人弃置自己的牌始终允许。
func can_discard_player_card(source_player_id: int, target_player_id: int, card: CardInstance, zone: String, slot: String = "") -> bool:
	if card == null or source_player_id == target_player_id or source_player_id < 0:
		return card != null
	# 目标角色技能实例表；保护规则由牌的当前拥有者提供，来源技能不能替目标放宽限制。
	var target_skills: Dictionary = skill_instances_by_player.get(target_player_id, {}) as Dictionary
	for skill_variant: Variant in target_skills.values():
		# 当前保护技能；任一技能拒绝即表示该牌不可由其他角色弃置。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and not skill.can_other_player_discard_card(source_player_id, card, zone, slot):
			return false
	return true


## 汇总指定玩家全部已安装技能的目标附加限制；首个非空错误会阻止目标进入使用指令。
func validate_skill_card_target_selection(player_id: int, card_definition: Dictionary, target_id: int, all_target_ids: Array[int]) -> String:
	# 当前玩家技能实例表；技能顺序与武将技能栏及临时技能安装顺序一致，保证拒绝原因稳定。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；目标校验必须保持纯查询，不能在此消费技能次数或牌。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null or not skill.can_use_effect():
			continue
		var validation_error: String = skill.validate_card_target_selection(card_definition, target_id, all_target_ids)
		if not validation_error.is_empty():
			return validation_error
	return ""


## 汇总指定角色全部已安装技能对“能否使用或打出这张实体牌”的限制；空字符串表示允许。
## 与 validate_skill_card_target_selection 并列但语义不同：本入口在目标筛选之前生效，回答“这张牌本身能不能用”，
## 因此被禁止的牌不会进入任何目标枚举、界面候选、AI 合法动作或响应窗口。
## 纯查询：不消费技能次数、不移动牌、不创建选择，因此可被界面预览与 AI 估值反复调用。
func validate_skill_card_action_permission(player_id: int, card: CardInstance, card_action: String) -> String:
	# 无效实体牌不产生限制；调用方负责在牌不存在时给出自己的拒绝原因。
	if card == null:
		return ""
	# 当前玩家技能实例表；遍历顺序与武将技能栏、临时技能安装顺序一致，保证拒绝原因稳定可复现。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	# 当前牌面定义；牌堆校验正常时不应为空，仍保留防御性空定义供技能按自身口径处理。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；非锁定技失效期间被禁用的技能不再限制用牌。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null or not skill.can_use_effect():
			continue
		var validation_error: String = skill.validate_card_action_permission(card, definition, card_action)
		if not validation_error.is_empty():
			return validation_error
	return ""


## 汇总目标角色全部已安装技能的来牌目标限制；用于黑色【杀】免疫等无需触发选择的规则。
func validate_incoming_skill_card_target_selection(target_id: int, actor_id: int, card_definition: Dictionary, card_color: String) -> String:
	# 目标角色技能实例表；临时授予的【琥珀】与固有技能使用相同查询路径。
	var target_skills: Dictionary = skill_instances_by_player.get(target_id, {}) as Dictionary
	for skill_variant: Variant in target_skills.values():
		# 当前目标技能；来牌校验只读取稳定定义、颜色和角色ID。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null or not skill.can_use_effect():
			continue
		var validation_error: String = skill.validate_incoming_card_target_selection(actor_id, card_definition, card_color)
		if not validation_error.is_empty():
			return validation_error
	return ""


## 永久授予一项数据库技能并立即安装；可配置每个全局回合次数与总发动次数，相同技能默认不会重复创建。
## 当前接口额外支持每轮次数，0表示对应维度不限制；新增参数置于末尾以兼容既有调用方。
## allow_duplicate 为 true 时允许同一角色持有同一技能的多个实例：新实例分配到独立的实例键与独立额度记录，
## 因此每份实例的每回合/每轮/总次数分别计算（这是「同名技能分别计算」的唯一入口）。
## allow_duplicate 为 false 时保持原有语义：只要该技能已有任一实例就直接拒绝并写日志。
func grant_acquired_skill(player_id: int, skill_id: String, per_turn_limit: int = 0, total_limit: int = 0, source: String = "runtime", allow_out_of_game: bool = false, per_round_limit: int = 0, allow_duplicate: bool = false) -> bool:
	return _skill_roster_service.grant_acquired_skill(player_id, skill_id, per_turn_limit, total_limit, source, allow_out_of_game, per_round_limit, allow_duplicate)


## 授予一项带**初始运行时配置**的局内技能；成功返回新实例的实例键，失败返回空字符串。
##
## 【为什么必须有这个端口】`grant_acquired_skill` 在授予过程中会立即调用 `skill.install()`，
## 而组合技能（【进程】/【缺陷】）的 `install()` 必须读到本实例的运行时配置才知道要订阅哪个时机。
## 若先授予、再补写配置，第一份实例会以「配置缺失」安装一次（不订阅任何时机）；之后即使补写配置，
## 订阅也不会重新建立，表现为「技能获得了、正文也对，但永远不触发」——而且没有任何报错。
## 因此本端口把「分配实例键 → 写入运行时配置 → 安装」收在同一处，保证 install() 一定能读到配置。
## 返回值是实例键（而不是布尔）：调用方需要它来写动态正文与后续查询，自行做差集既啰嗦又容易在
## 「同名技能已有多个实例」时定位错实例。
func grant_configured_skill(player_id: int, skill_id: String, runtime_data: Dictionary, per_turn_limit: int = 0, source: String = "runtime", allow_duplicate: bool = true) -> String:
	return _skill_roster_service.grant_configured_skill(player_id, skill_id, runtime_data, per_turn_limit, source, allow_duplicate)


## 判断一项已安装技能是否仍有局内获得来源配置的发动额度；非获得技能不受本接口限制。
## 参数接受实例键或技能ID：传技能ID时命中该技能的首实例，因此单实例语义与改动前完全一致。
func can_use_acquired_skill(player_id: int, skill_id: String) -> bool:
	return _skill_roster_service.can_use_acquired_skill(player_id, skill_id)


## 消耗一次已获得技能发动额度；普通固有技能返回true但不记录，达到总次数后立即失去该获得技能。
## 额度按实例键记账：同名技能的多份实例各自消耗自己的记录，互不影响。
func consume_acquired_skill_use(player_id: int, skill_id: String) -> bool:
	return _skill_roster_service.consume_acquired_skill_use(player_id, skill_id)


## 移除一项确由局内获得来源安装的技能实例；固有、模式与临时技能不会被本接口误卸载。
## 参数接受实例键或技能ID：传技能ID时只移除该技能的首实例，其余同名实例保持安装。
func remove_acquired_skill(player_id: int, skill_id: String) -> bool:
	return _skill_roster_service.remove_acquired_skill(player_id, skill_id)


## 动态授予一项数据库技能并立即安装；相同技能默认不会重复创建，失效信息记录在玩家公开运行时状态中。
## allow_duplicate 为 true 时允许同一角色持有同一临时技能的多个实例，每份实例占用独立实例键与独立失效轮次。
func grant_temporary_skill(player_id: int, skill_id: String, expires_at_round: int, allow_duplicate: bool = false) -> bool:
	return _skill_roster_service.grant_temporary_skill(player_id, skill_id, expires_at_round, allow_duplicate)


## 移除一项确由临时系统授予的技能实例；武将固有技能即使存在同名临时记录也始终保留。
## 参数接受实例键或技能ID：传技能ID时只移除该技能的首实例，其余同名实例保持安装。
func remove_temporary_skill(player_id: int, skill_id: String) -> bool:
	return _skill_roster_service.remove_temporary_skill(player_id, skill_id)


## 在新轮的roundStart触发前移除到期临时技能，确保“直到本轮结束”不延续到下一轮任何触发窗口。
func _expire_temporary_skills_for_round(round_number: int) -> void:
	_skill_roster_service._expire_temporary_skills_for_round(round_number)


## 查询处理区中的当前使用牌是否为黑色【杀】；供目标触发技能复用，不暴露实体对象写权限。
func is_processing_black_slash(card_uid: int) -> bool:
	# 当前处理区实体；虚拟牌同样拥有本次代理花色，可按材料继承结果判断颜色。
	var card: CardInstance = _find_processing_card(card_uid)
	if card == null:
		return false
	# 当前逻辑牌定义；普通、火与雷【杀】统一以effect_id=slash识别。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	return str(definition.get("effect_id", "")) == "slash" and card.get_color() == "black"


## 查询主动技能当前是否可发动；技能文件负责阶段、次数、目标和资源条件，控制器只提供统一入口。
func can_activate_skill(player_id: int, skill_id: String, context: Dictionary = {}) -> bool:
	if skill_id.is_empty():
		return false
	if network_gateway != null and network_gateway.is_lan_client():
		if player_id != local_human_player_id:
			return false
		# 远端持有者公开状态；死亡或离场后即使旧请求仍含技能白名单也不能继续点击发动。
		var remote_owner: Dictionary = {}
		for player_variant: Variant in _remote_snapshot.get("players", []) as Array:
			var remote_player: Dictionary = player_variant as Dictionary
			if int(remote_player.get("player_id", -1)) == player_id:
				remote_owner = remote_player
				break
		if remote_owner.is_empty() or not bool(remote_owner.get("alive", false)) or bool(remote_owner.get("out_of_game", false)):
			return false
		# 当前远端请求；房主已经完成技能入口、次数、资源和阶段校验，客户端只据其私有白名单控制按钮亮起。
		var remote_choice: Dictionary = _remote_snapshot.get("current_choice_request", {}) as Dictionary
		if int(remote_choice.get("actor_id", -1)) != player_id:
			return false
		# 活动上下文；优先读取技能 backup 后上下文，缺失时回退基础上下文。
		var active_context: Dictionary = remote_choice.get("active_context", remote_choice.get("base_context", {})) as Dictionary
		# 当前请求允许直接发动的主动技能 ID；仅用于客户端按钮提示，房主仍执行完整校验。
		# 列表按实例键下发，比较统一走 instance_key_list_has_skill，使同名技能的第二份实例按钮也能亮起。
		var active_skill_ids: Array = active_context.get("active_skill_ids", []) as Array
		if SkillDefinition.instance_key_list_has_skill(active_skill_ids, skill_id):
			return true
		# 响应转换技能；请求上下文会明确列出已逐材料校验通过的稳定技能 ID。
		var response_conversion_skill_ids: Array = context.get("response_conversion_skill_ids", active_context.get("response_conversion_skill_ids", [])) as Array
		return SkillDefinition.instance_key_list_has_skill(response_conversion_skill_ids, skill_id)
	# 本地权威技能持有者；死亡或离场角色不能通过旧按钮、网络动作或未完整自检的技能脚本发动主动技能。
	var owner: PlayerState = state.get_player(player_id) if state != null else null
	if owner == null or not owner.alive or owner.out_of_game:
		return false
	# 当前技能运行时实例；未安装的技能不能通过伪造动作直接发动。
	var skill: SkillDefinition = get_skill_instance(player_id, skill_id)
	if skill == null or not skill.can_use_effect(bool(context.get("locked_skill_segment", false))):
		return false
	if not skill.has_available_intrinsic_use():
		return false
	if skill.reincarnation and not skill.can_activate_reincarnation():
		return false
	if not can_use_acquired_skill(player_id, skill_id):
		return false
	# 当前响应候选声明的转化技能；候选已逐张通过can_convert_response_card权威校验，因此允许它在本次chooseToRespond中作为材料筛选入口出现。
	# 此分支不直接消费牌，提交阶段仍要求材料UID、response_skill_id和当前响应模式全部再次匹配。
	var response_conversion_skill_ids: Array = context.get("response_conversion_skill_ids", []) as Array
	if str(context.get("active_entry", "")) == "chooseToRespond" and response_conversion_skill_ids.has(skill_id):
		return true
	# 当前允许的主动入口；技能只需命中其中一个入口，复合 chooseToUse 与 phaseUse 请求不会要求重复声明。
	var active_entries: Array[String] = _resolve_active_entries(player_id, context)
	if not active_entries.is_empty():
		var supports_entry: bool = false
		for active_entry: String in active_entries:
			if skill.supports_active_entry(active_entry):
				supports_entry = true
				break
		if not supports_entry:
			return false
	return skill.can_activate(context)


## 返回指定玩家在当前主动入口可以发动的技能实例键；结果只包含已安装、入口匹配且 can_activate 通过的实例。
## 界面与 AI 必须使用本入口：同名技能的多份实例在这里各自成为一项，按实例键即可分别显示与分别评分。
func get_active_skill_keys(player_id: int, active_entry: String, context: Dictionary = {}) -> Array[String]:
	# 可发动技能结果；按技能安装顺序遍历，界面和 AI 得到稳定按钮顺序。
	var result: Array[String] = []
	if not RuleTimingCatalog.has_active_entry(active_entry):
		return result
	# 当前技能持有者；死亡或离场后不再向界面、AI或网络请求公开主动技能入口。
	var owner: PlayerState = state.get_player(player_id) if state != null else null
	if owner == null or not owner.alive or owner.out_of_game:
		return result
	# 当前玩家技能表；未选将或技能尚未安装时为空字典。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前技能实例；主动入口与自身规则条件必须同时满足。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null or not skill.can_use_effect() or not skill.has_available_intrinsic_use() or not skill.supports_active_entry(active_entry) or not can_use_acquired_skill(player_id, skill.get_instance_key()):
			continue
		if skill.reincarnation and not skill.can_activate_reincarnation():
			continue
		# 技能查询上下文；补充主动入口但不覆盖调用方其他可序列化参数。
		var activation_context: Dictionary = context.duplicate(true)
		activation_context["active_entry"] = active_entry
		if skill.can_activate(activation_context):
			result.append(skill.get_instance_key())
	return result


## 返回指定玩家在当前主动入口可以发动的技能ID（去重）；同名技能的多份实例在这里合并为一项。
## 既有调用方依赖「技能ID」语义时继续使用本入口；需要逐份实例区分时使用 get_active_skill_keys。
func get_active_skill_ids(player_id: int, active_entry: String, context: Dictionary = {}) -> Array[String]:
	# 技能ID结果；由实例键还原并去重，单实例场景与改动前逐元素相同。
	var result: Array[String] = []
	for skill_key: String in get_active_skill_keys(player_id, active_entry, context):
		# 当前实例键还原出的技能ID；已出现过的技能不会重复加入。
		var base_skill_id: String = SkillDefinition.base_skill_id_of(skill_key)
		if not base_skill_id.is_empty() and not result.has(base_skill_id):
			result.append(base_skill_id)
	return result


## 返回指定角色当前全部已安装技能稳定ID（去重）；结果只含字符串副本，技能可据此组合通用状态而不读取运行时实例。
## 同名技能的多份实例在这里合并为一项；需要逐份实例区分时使用 get_installed_skill_keys。
func get_installed_skill_ids(player_id: int) -> Array[String]:
	# 已安装技能表；固有、模式、临时与局内获得技能均由同一容器维护。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	# 稳定ID结果；沿用安装字典顺序，调用方不得据此依赖运行时对象。
	var result: Array[String] = []
	for skill_key_variant: Variant in player_skills.keys():
		# 当前实例键还原出的技能ID；同名技能的多份实例只保留首次出现的一项。
		var base_skill_id: String = SkillDefinition.base_skill_id_of(str(skill_key_variant))
		if not base_skill_id.is_empty() and not result.has(base_skill_id):
			result.append(base_skill_id)
	return result


## 判断指定角色此刻是否拥有指定技能；这是全项目「某角色是否拥有技能 X」的唯一权威查询入口。
##
## 判定口径 = 已安装技能实例 ∪ 已获得技能记录 ∪ 临时技能记录。三个来源必须同时检查：
## remove_skill() 的既有语义明确规定「实例为空但记录仍在时同样算拥有」，只读实例容器会漏判该状态。
## 因此固有技能、模式技能、临时技能与局内获得技能（含【升变】军功授予的【奇袭】这类“视为拥有”）都返回 true。
##
## 纯只读：不创建技能实例、不安装时机、不广播状态、不写日志，因此内容脚本可以安全地在 can_activate、
## 时机回调与 AI 评分中反复调用。不做存活过滤：死亡或离场角色的技能归属仍如实返回，
## 调用方按自身语义决定是否过滤（例如“所有拥有技能 X 的角色各摸一张牌”需要自行跳过已离场者）。
func has_skill(player_id: int, skill_id: String) -> bool:
	# 查询参数；空技能ID或无效对局没有任何可查询的技能。
	if skill_id.is_empty() or state == null:
		return false
	# 目标角色；未选将或ID越界时其技能表恒为空。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return false
	# 已安装技能实例表；固有、模式、临时与局内获得技能共用同一容器。
	# 键为实例键，必须还原成技能ID后比较：同名技能的第二份实例键为“<技能ID>#2”，直接 has() 会漏判。
	var player_skills: Dictionary = skill_instances_by_player.get(player_id, {}) as Dictionary
	if _container_has_skill_id(player_skills, skill_id):
		return true
	# 已获得/临时技能记录；实例为空但记录仍在时同样算“拥有”，与 remove_skill() 的清理口径保持一致。
	return _container_has_skill_id(player.acquired_skills, skill_id) or _container_has_skill_id(player.temporary_skills, skill_id)


## 判断以实例键为键的技能容器中是否存在指定技能ID的任一实例；纯查询，不创建实例也不广播状态。
## 先用精确键命中（单实例与首实例场景的快速路径），未命中时逐键还原技能ID比较。
func _container_has_skill_id(container: Dictionary, skill_id: String) -> bool:
	if container.has(skill_id):
		return true
	for skill_key_variant: Variant in container.keys():
		if SkillDefinition.base_skill_id_of(str(skill_key_variant)) == skill_id:
			return true
	return false


## 返回主动技能的只读交互预览；界面与 AI 可查询，但所有提交仍由技能 can_activate 与 activate 权威复核。
func get_skill_activation_preview(player_id: int, skill_id: String, context: Dictionary = {}) -> Dictionary:
	# 当前技能实例；未安装技能没有预览内容。
	var skill: SkillDefinition = get_skill_instance(player_id, skill_id)
	if skill == null or not skill.can_use_effect(bool(context.get("locked_skill_segment", false))):
		return {}
	return skill.get_activation_preview(context).duplicate(true)


## 通过统一动作入口发动技能；技能成功后记录稳定技能 ID，失败原因直接返回给动作提交者。
## bool仅表示本次请求是否受理；需要完整结果的调用方使用begin_skill_activation并在下一规则步骤读取。
func activate_skill(player_id: int, skill_id: String, context: Dictionary = {}) -> bool:
	# 响应技能按钮先提交原响应选择；实际生命周期在选择关闭后的响应子树中执行。
	var response_context: Dictionary = (_pending_card_choice.get("context", {}) as Dictionary).duplicate(true)
	if str(context.get("active_entry", response_context.get("active_entry", ""))) == "chooseToRespond" and int(_pending_card_choice.get("chooser_id", -1)) == player_id and str(_pending_card_choice.get("choice_type", "")) == "respond":
		response_context.merge(context, true)
		response_context["active_entry"] = "chooseToRespond"
		if not can_activate_skill(player_id, skill_id, response_context):
			return _reject("该技能当前不满足发动条件。")
		# 当前响应技能；材料预览按钮本身不消费资源，选中材料后才真正发动。
		var skill: SkillDefinition = get_skill_instance(player_id, skill_id)
		if not skill.get_cardless_response_definition_id(_string_array(response_context.get("response_patterns", []) as Array)).is_empty():
			return _submit_cardless_skill_response_choice(player_id, skill_id)
		return true
	if str(context.get("active_entry", "")) == "chooseToRespond":
		return _reject("当前响应请求已经结束，不能单独发动响应技能。")
	# 标准主动请求；没有阻塞窗口时仍同步得到明确失败，等待中表示请求已受理。
	var resolution: RefCounted = begin_skill_activation(player_id, skill_id, context)
	return not resolution.completed or resolution.success


## 独立主动技能结果；响应服务可在已关闭原选择后通过同一入口启动实际发动。
func begin_skill_activation(player_id: int, skill_id: String, context: Dictionary = {}, invoke_body: bool = true) -> RefCounted:
	# 本次唯一生命周期内容；不共享别的技能或嵌套发动结果。
	var resolution: RefCounted = preload("res://scripts/core/skill_activation_resolution_service.gd").new(self)
	resolution.begin(player_id, skill_id, context, invoke_body)
	return resolution


## 将无材料技能声明提交到当前响应选择；归属与牌型由_submit_card_choice复核，关闭原选择后才执行技能与费用。
## ResponseResolutionService等待完整技能声明与可交互费用，不信任客户端提供的已付款状态。
func _submit_cardless_skill_response_choice(player_id: int, skill_id: String) -> bool:
	if _pending_card_choice.is_empty() or int(_pending_card_choice.get("chooser_id", -1)) != player_id or str(_pending_card_choice.get("choice_type", "")) != "respond":
		return false
	# 标准选择动作；空实体数组与专用技能ID共同表达无材料响应，费用由权威内容实际支付一次。
	var action: PlayerAction = PlayerAction.new("choose_cards", player_id)
	action.payload = {
		"request_id":int(_pending_card_choice.get("request_id", -1)),
		"selected_card_uids":[],
		"selected_target_ids":[],
		"cardless_response_skill_id":skill_id,
		"confirmed":true,
	}
	return _submit_card_choice(action)


## 请求播放一次技能发动语音。
## 本端口是内容层显式调用与核心统一出口的共同入口：技能源码可在效果代码中调用它自定义播放时机。
## 同一次发动内的重复请求会被去重表拦截，因此显式调用不会与默认触发重复发声。
func request_skill_voice(player_id: int, skill_id: String) -> void:
	_voice_event_service.request_skill_voice(player_id, skill_id)


## 请求播放一次卡牌使用或打出语音。
## 本端口由核心统一出口调用（使用声明、响应消耗、技能转化响应），卡牌源码也可显式调用以自定义时机。
## 同一张牌的“使用”与“打出”共用同一份音效，仅动作模式字段不同。
func request_card_voice(player_id: int, card_definition_id: String, play_mode: String) -> void:
	_voice_event_service.request_card_voice(player_id, card_definition_id, play_mode)


## 请求播放一次全局效果音。
## 本端口与技能、卡牌语音共用同一条表现链路：单机本地播放，局域网由房主广播给全部客户端。
## 效果音不区分角色与性别，负载因此只含效果标识本身，随联机表现事件广播不会泄露任何隐藏信息。
func request_effect_voice(player_id: int, effect_id: String) -> void:
	_voice_event_service.request_effect_voice(player_id, effect_id)


## 请求播放一次武将阵亡语音。
## 本端口是死亡内容服务的统一出口：死亡事实成立时按阵亡者的武将ID请求一次发音。
## 负载只含玩家与武将ID，二者在死亡结算中均已公开，因此可随联机表现事件安全广播。
## character_id 留空时按该玩家当前武将回退，使“只传玩家”的调用同样可用。
func request_die_voice(player_id: int, character_id: String = "") -> void:
	_voice_event_service.request_die_voice(player_id, character_id)


## 推导一次伤害对应的效果音标识；与无名杀的伤害音效命名规则逐项对齐。
## 命名规则与无名杀保持一致：护盾实际吸收伤害时使用 hujia_damage 系列，否则使用 damage 系列；
## 火与雷属性追加属性后缀，2点及以上伤害追加“2”后缀。
## 项目只定义普通、火焰与雷电三种伤害属性，其余属性取值一律回退到基础音效，不会命中不存在的素材。
func _resolve_damage_effect_id(nature: String, amount: int, shield_absorbed: int) -> String:
	return _voice_event_service._resolve_damage_effect_id(nature, amount, shield_absorbed)


## 推导装备槽位对应的效果音标识；未登记槽位返回空字符串，由请求端口直接跳过。
func _resolve_equipment_effect_id(slot: String) -> String:
	return _voice_event_service._resolve_equipment_effect_id(slot)


## 技能发动的默认音频触发；内容层已显式播放或声明手动接管时跳过，保证不重复发声。
func _request_auto_skill_voice(player_id: int, skill_id: String, skill_metadata: Dictionary) -> void:
	_voice_event_service._request_auto_skill_voice(player_id, skill_id, skill_metadata)


## 请求桌面把目标指示器指向指定角色；技能可独立调用，不依赖发动提示与日志。
## 与 record_skill_activation 完全解耦：本端口只发布表现信号，不写日志、不发语音、不消耗技能次数，
## 也不创建或修改任何规则事件，因此技能可以在效果真正指向新目标的任意时刻调用它。
## 典型用法是目标改写完成后重新指示：#技能改写发生在“使用牌声明之后”，出牌时的原始指向线已经按旧目标播放。
## 来源与目标都必须是当前桌面存在的稳定玩家ID；找不到座位的角色由桌面跳过对应线段，不影响其余目标。
## 返回值：发布成功返回true；对局已结束或来源角色无效时返回false且不产生副作用。
func show_skill_target_indicator(source_player_id: int, target_player_ids: Array[int]) -> bool:
	if state == null or state.game_over:
		return false
	if state.get_player(source_player_id) == null:
		return false
	# 规范化目标数组；负数与重复ID不构成可绘制角色目标，同时剔除来源自己以外的无效角色。
	var stable_target_ids: Array[int] = []
	for target_variant: Variant in target_player_ids:
		var target_id: int = int(target_variant)
		if target_id < 0 or stable_target_ids.has(target_id):
			continue
		if state.get_player(target_id) == null:
			continue
		stable_target_ids.append(target_id)
	if stable_target_ids.is_empty():
		return false
	skill_target_indicated.emit(source_player_id, stable_target_ids)
	return true


## 写入一条实际成立的技能发动记录，并通知对局日志与桌面表现；内容技能只能通过本公开端口调用，不能直接改写历史数组。
## 参数接受实例键或技能ID：元数据、语音与日志名一律按技能ID求值，历史条目额外记录 instance_key 供按实例追溯。
func record_skill_activation(player_id: int, skill_id: String, context: Dictionary = {}) -> void:
	if state == null or state.game_over:
		return
	# 实例键与技能ID；实例键用于按实例追溯，技能ID用于查库取元数据、语音与显示名。
	var instance_key: String = skill_id
	var base_skill_id: String = SkillDefinition.base_skill_id_of(skill_id)
	# 技能元数据；离场技允许存活但离场的持有者记录真实成立的触发，普通技能仍保持在场限制。
	var skill_metadata: Dictionary = GameDatabase.get_skill(base_skill_id)
	# 发动者状态；未知或死亡角色不能留下新记录，离场角色仅在技能明确声明离场技时例外。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or (player.out_of_game and not bool(skill_metadata.get("out_of_game_skill", false))):
		return
	# 音频表现：技能实际发动成立时默认请求一次技能语音，覆盖主动技、触发技与领袖技的全部发动路径。
	# 语音按技能ID查找：同一技能的多份实例共用同一段配音，不因实例序号重复登记音频资源。
	_request_auto_skill_voice(player_id, base_skill_id, skill_metadata)
	# 技能名称；缺失时回退稳定 ID，保证日志与动画仍能定位来源。
	# 当前日志说明：稳定ID只保存在结构化历史中，玩家可见名称缺失时统一显示中文“未知技能”。
	var skill_name: String = format_skill_log_name(base_skill_id)
	# 永久历史条目；保存技能、触发事件、回合与内容上下文，供回放和未来统计读取。
	# skill_id 保持技能ID语义（既有读取方如【冰封】与机制测试都按技能ID比较），instance_key 供按实例追溯。
	player.skill_history.append({"skill_id":base_skill_id, "instance_key":instance_key, "skill_name":skill_name, "event_id":state.current_event_id, "turn_number":state.turn_number, "context":context.duplicate(true)})
	# 技能目标日志片段；有目标时追加“，目标为xx”。
	var skill_target_text: String = format_target_log_names(context.get("target_ids", []) as Array)
	if skill_target_text.is_empty():
		skill_target_text = format_target_log_names([context.get("target_id", -1)])
	if skill_target_text.is_empty():
		for fallback_key: String in ["recipient_id", "slash_user_id", "restricted_target_ids"]:
			if fallback_key == "restricted_target_ids":
				skill_target_text = format_target_log_names(context.get(fallback_key, []) as Array)
			else:
				skill_target_text = format_target_log_names([context.get(fallback_key, -1)])
			if not skill_target_text.is_empty():
				break
	if skill_target_text.is_empty():
		add_log("%s发动了【%s】。" % [format_player_state_log_name(player), skill_name])
	else:
		add_log("%s发动了【%s】，目标为%s。" % [format_player_state_log_name(player), skill_name, skill_target_text])
	# 技能表现上下文副本；目标线等客户端表现只读取已经确认的稳定目标字段，不能持有或改写规则历史原字典。
	var presentation_context: Dictionary = context.duplicate(true)
	skill_activated.emit(player_id, skill_name, presentation_context)
	# 实际发动时机；区别于主动按钮提交时的兼容skillAfter，触发技与选择恢复后的发动同样从本入口统一发布。
	var skill_instance: SkillDefinition = get_skill_instance(player_id, instance_key)
	# 实际发动的纯数据时机负载；包含原上下文、重复标记与当次唯一令牌。
	# skill_id 保持技能ID语义，instance_key 供按实例订阅方区分同名技能的多份实例。
	var actual_timing_data: Dictionary = {
		"skill_id":base_skill_id,
		"instance_key":instance_key,
		"context":context.duplicate(true),
		"actual_activation":true,
		"repeated_activation":bool(context.get("repeated_activation", false)),
		"activation_repeat_token":skill_instance.get_last_activation_repeat_token() if skill_instance != null else -1,
	}
	_emit_rule_timing("skillAfter", player_id, player_id, -1, actual_timing_data)


## 令指定技能按最近一次实际发动入口额外发动；角色代次与技能ID复核避免换将后的旧请求命中新实例。
func repeat_skill_activation(player_id: int, skill_id: String, activation_context: Dictionary, activation_repeat_token: int, character_generation: int = -1) -> bool:
	# 当前技能实例；必须仍属于原武将代次且处于可生效状态，重复发动不重新消耗主动按钮次数校验。
	var skill: SkillDefinition = get_skill_instance(player_id, skill_id)
	if skill == null or not skill.matches_character_generation(character_generation) or not skill.can_use_effect():
		return false
	return skill.repeat_activation(activation_context.duplicate(true), activation_repeat_token)


## 记录一件防具已经实际生效的表现事件；该入口只负责武将牌名称提示，不写入技能历史、不增加日志或修改装备状态。
func record_equipment_activation(player_id: int, equipment_definition_id: String, context: Dictionary = {}) -> void:
	if state == null or state.game_over or equipment_definition_id.is_empty():
		return
	# 防具持有者；死亡、离场或不存在的角色不产生过期界面提示。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return
	# 防具静态定义；仅防具槽类型允许进入本表现入口，避免其他装备误用同一提示。
	var equipment_metadata: Dictionary = GameDatabase.get_card(equipment_definition_id)
	if str(equipment_metadata.get("subtype", "")) != "armor":
		return
	# 当前名称模式下的防具名；缺失配置时回退稳定 ID，保证界面不会因内容异常空白。
	var equipment_name: String = GameSettings.resolve_card_name(equipment_metadata) if not equipment_metadata.is_empty() else equipment_definition_id
	# 只读表现上下文；调用者可补充判定或伤害来源信息，但不可借此改写权威装备或历史。
	var presentation_context: Dictionary = context.duplicate(true)
	equipment_activated.emit(player_id, equipment_name, presentation_context)


## 推导一次主动技能提交所属入口；显式 active_entries 优先，其次 active_entry，最后依据当前阶段回退 phaseUse。
func _resolve_active_entries(player_id: int, context: Dictionary) -> Array[String]:
	# 主动入口结果；去重后供技能元数据匹配，数组为空表示调用方未处于标准主动窗口。
	var result: Array[String] = []
	for entry_variant: Variant in context.get("active_entries", []) as Array:
		# 当前入口名称；只接受目录中的四种稳定值。
		var entry_name: String = str(entry_variant)
		if RuleTimingCatalog.has_active_entry(entry_name) and not result.has(entry_name):
			result.append(entry_name)
	# 单入口兼容字段；技能按钮和响应扩展可只传一个字符串。
	var single_entry: String = str(context.get("active_entry", ""))
	if RuleTimingCatalog.has_active_entry(single_entry) and not result.has(single_entry):
		result.append(single_entry)
	if result.is_empty() and state != null and state.current_player_id == player_id and state.current_phase == "play":
		result.append("phaseUse")
	return result


## 为全部已选武将创建并安装独立技能实例；武将脚本中的直接引用顺序决定安装与技能栏顺序。
## saved_installed_skill_ids_by_player 只在读档时传入：键为玩家ID、值为该玩家存档时**实际安装**的技能ID列表。
## 传入某玩家条目时只安装列表内的技能，使「已被失去的技能」在读档后不会复活；缺该玩家条目（旧存档或新开局）时按
## 武将固有技能 + 模式技能完整安装，与改动前的行为逐字节一致。
func _install_all_character_skills(saved_installed_skill_ids_by_player: Dictionary = {}) -> void:
	_skill_roster_service._install_all_character_skills(saved_installed_skill_ids_by_player)


## 卸载上一局或动态移除的全部技能；事件总线订阅必须在清空实例引用前释放。
func _uninstall_all_character_skills() -> void:
	_skill_roster_service._uninstall_all_character_skills()


## 仅重新安装指定玩家当前武将的技能；车轮战换将使用该入口，避免卸载并重建对手未变化的技能实例。
func _reinstall_character_skills_for_player(player: PlayerState) -> void:
	_skill_roster_service._reinstall_character_skills_for_player(player)


## 使指定角色失去一项技能：卸载其实例、释放时机订阅，并清掉“已获得/临时技能”记录。
## 这是「失去技能」效果的**唯一通用接口**，供后续任何“失去某个技能”“失去所有技能”的设计直接调用。
## 语义要点：只移除**此刻真实安装**的技能，不记录任何名单、不做后续拦截；因此之后通过机缘卡、军功、复原武将牌
## 或换将等来源再获得同一技能时照常安装与发动（“失去”是一次性事实，不是不可逆的状态）。
## 参数接受实例键或技能ID，两者语义不同且都必须保留：
##   传实例键（含“#”序号）→ 只移除那一份实例，同名技能的其他实例继续安装；
##   传技能ID → 移除该技能的**全部**实例（“这个技能没有了”），这是既有调用方（换将、复原武将牌）依赖的语义。
## 返回值：确实移除了实例或记录时为true；技能本来就不属于该角色时返回false，不写日志也不广播。
func remove_skill(player_id: int, skill_id: String, reason: String = "") -> bool:
	return _skill_roster_service.remove_skill(player_id, skill_id, reason)


## 使指定角色失去**当前拥有的全部技能**；只清算调用当刻真实存在的技能，不写名单、不做后续维护。
## 端口职责固定为：快照当前技能ID → 逐个调用 remove_skill → 清空轮回公开状态与记录牌名 → 广播状态。
## 逐个调用通用接口意味着每次单项移除都会各自广播一次，因此监听者看到的任一中间状态都是自洽的
## （已失去的技能消失、尚未移除的仍在），批量结束后的最后一次广播给出最终状态。
## 因此之后通过机缘卡、军功、复原武将牌等来源获得的新技能完全不受影响；重复调用在已无技能时直接返回false。
func remove_all_skills(player_id: int, reason: String = "") -> bool:
	return _skill_roster_service.remove_all_skills(player_id, reason)


## 为指定角色记录一个牌名；已存在时不重复记录并返回 false，供技能区分“首次记录”与“重复记录”。
## 记录按稳定牌ID保存并进入公开快照，因此展示名由名称模式在读取时解析，记录本身不受名称模式切换影响。
func record_card_name(player_id: int, definition_id: String) -> bool:
	# 目标角色；不存在时无处记录。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or definition_id.is_empty():
		return false
	# 已记录牌名保持幂等；重复重铸同一牌名不应产生第二条记录，也不重复广播状态。
	if player.recorded_card_names.has(definition_id):
		return false
	player.recorded_card_names.append(definition_id)
	# 记录日志使用当前名称模式下的显示名；牌名解析失败时回退为稳定ID，保证日志始终可读。
	var definition: Dictionary = GameDatabase.get_card(definition_id)
	var display_name: String = GameSettings.resolve_card_name(definition) if not definition.is_empty() else definition_id
	add_log("%s记录了牌名%s。" % [format_player_state_log_name(player), display_name])
	_emit_state()
	return true


## 移除指定角色已记录的一个牌名；不存在时返回 false，供【灵感】结算完毕与【看破】发动时调用。
## 记录是公开信息，因此移除后必须广播状态，使界面与对手AI的候选集合立即同步收缩。
func remove_recorded_card_name(player_id: int, definition_id: String) -> bool:
	# 目标角色；不存在时无记录可移除。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or definition_id.is_empty():
		return false
	# 未记录该牌名；保持静默失败，调用方据此判断条件是否成立。
	if not player.recorded_card_names.has(definition_id):
		return false
	player.recorded_card_names.erase(definition_id)
	# 移除日志与记录日志对称，便于回放与排查时还原记录的完整生命周期。
	var definition: Dictionary = GameDatabase.get_card(definition_id)
	var display_name: String = GameSettings.resolve_card_name(definition) if not definition.is_empty() else definition_id
	add_log("%s移除了记录的牌名%s。" % [format_player_state_log_name(player), display_name])
	_emit_state()
	return true


## 返回指定角色当前记录的牌名列表副本；技能、界面与AI只需读取，禁止直接改写权威数组。
func get_recorded_card_names(player_id: int) -> Array[String]:
	# 目标角色；不存在时返回空数组，避免调用方额外判空。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null:
		var empty_result: Array[String] = []
		return empty_result
	return player.recorded_card_names.duplicate()


## 为一个技能登记一条“已以此法使用过的牌名”；重复登记保持幂等并返回 false，供技能区分首次登记。
## 与 record_card_name 分开保存：容器键为技能实例键，因此不同技能可以各自维护互不干扰的牌名集合，
## 【解构】【灵感】【看破】共用的 recorded_card_names 语义不会被污染。
## 该事实进入公开快照（技能展示、对手AI与局域网观察者读取同一份数据），登记成功后才广播状态。
## 参数接受实例键或技能ID：内容脚本传技能ID时落在该技能的首实例上；
## 需要「同名技能的多份实例各自记录已用牌名」的技能应改传 get_instance_key()，否则多份实例共享同一集合。
func add_skill_used_card_name(player_id: int, skill_id: String, definition_id: String) -> bool:
	# 目标角色；不存在时无处登记。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or skill_id.is_empty() or definition_id.is_empty():
		return false
	# 记录键；优先取容器中真实存在的实例键，实例已卸载但记录仍在时回落到调用方传入的键。
	var usage_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if usage_key.is_empty():
		usage_key = skill_id
	# 当前技能已用牌名数组；按实例键懒建，未使用过的技能不占用快照空间。
	var used_names: Array = _get_skill_used_card_names_array(player, usage_key)
	if used_names.has(definition_id):
		return false
	used_names.append(definition_id)
	player.skill_used_card_names[usage_key] = used_names
	_emit_state()
	return true


## 返回指定技能已经以此法使用过的牌名列表副本；未登记、角色或技能无效时返回空数组。
## 参数接受实例键或技能ID，解析规则与 add_skill_used_card_name 完全一致，保证写入与读取落在同一条记录上。
func get_skill_used_card_names(player_id: int, skill_id: String) -> Array[String]:
	# 强类型返回结果；字典内部保存无类型数组以兼容存档往返，边界处统一转换为稳定类型。
	var result: Array[String] = []
	# 目标角色；不存在时返回空数组，避免调用方额外判空。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or skill_id.is_empty():
		return result
	# 读取键；与写入使用同一解析规则，避免同名技能的多份实例互相读到对方的记录。
	var usage_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if usage_key.is_empty():
		usage_key = skill_id
	for name_variant: Variant in _get_skill_used_card_names_array(player, usage_key):
		result.append(str(name_variant))
	return result


## 清空指定角色全部技能的“已以此法使用过的牌名”；供复原武将牌与换将边界调用。
## 与 recorded_card_names 一起清理，避免复原后仍有技能认为某个牌名已经用过。
func clear_skill_used_card_names(player_id: int) -> void:
	# 目标角色；不存在或本就为空时无需清理与广播。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or player.skill_used_card_names.is_empty():
		return
	player.skill_used_card_names.clear()
	_emit_state()


## 读取指定角色某技能的已用牌名权威数组；不存在时按技能ID建立空数组并写回字典，调用方可直接 append。
func _get_skill_used_card_names_array(player: PlayerState, skill_id: String) -> Array:
	if player.skill_used_card_names.has(skill_id):
		return player.skill_used_card_names[skill_id] as Array
	# 新登记的技能；先写回字典再返回，保证调用方的 append 直接作用于权威状态而不是临时数组。
	var created: Array = []
	player.skill_used_card_names[skill_id] = created
	return created


## 重置指定角色除排除项以外的全部技能；复原限定技、出牌阶段限次、每回合限次、觉醒技与轮回进度。
## 复用复原武将牌技能入口重建固有技能实例：新建实例天然归零各技能脚本自行保存的私有额度。
## 排除项必须保留原实例：重建会把它自身的限定技标记一并清零，导致限定技可无限发动。
## 局内获得技能的额度记录在 acquired_skills 中，不随实例重建复原，因此在此显式归零已用次数。
## 返回值：被重置的固有技能数量，供测试断言与AI估值复用；排除项不计入。
func reset_all_other_skills(player_id: int, exclude_skill_id: String = "") -> int:
	return _skill_roster_service.reset_all_other_skills(player_id, exclude_skill_id)


## 重置指定角色的全部技能，不保留任何排除项；【揭质】以自身为目标重复【逐虚】效果时通过该端口发动。
## 与 reset_all_other_skills 的唯一差异是不存在排除项：调用方技能自身的限定技、阶段额度与局内获得次数同样归零。
## reason 只写入技能变化时机数据与日志，不参与规则判定；为空时回退为端口名，保证日志始终可读。
## 返回值：被重置的固有技能数量，供测试断言与AI估值复用。
func reset_all_skills(player_id: int, reason: String = "") -> int:
	return _skill_roster_service.reset_all_skills(player_id, reason)


## 完成其他玩家同时选将、统一亮将、发4张起始手牌并由领袖开始首回合。
func _finish_character_selection() -> void:
	_pregame_service._finish_character_selection()


## 将未确认的自选座次身份即时投射到开局前牌桌；每名玩家最终确认时也复用本函数投射座次身份，只应用本次确认的武将。
func _apply_custom_assignment_preview() -> void:
	_pregame_service._apply_custom_assignment_preview()


## 完成全部开局前设置并由领袖开始首回合；普通开局和手气卡结束共用本唯一出口。
func _complete_pre_game_start() -> void:
	_pregame_service._complete_pre_game_start()


## 开局时机及其嵌套结算全部完成后，从模式对应的先手进入首回合。
func _begin_first_turn_after_game_start() -> void:
	_pregame_service._begin_first_turn_after_game_start()


## 返回过关斩将当前仍存活的全部敌方稳定ID；按座次顺序排列，供关卡奖励同步写入每名敌人。
func _get_alive_conquest_enemy_ids() -> Array[int]:
	return _conquest_encounter_service._get_alive_conquest_enemy_ids()


## 以本局锁定的“机缘选择”设置为过关斩将全体存活玩家发起一次机缘；返回是否成功进入机缘流程。
## 投票选择：全体玩家共享候选并投票，当选机缘人人获得；各自选择：每名玩家独立三选一。
## 单人局或仅剩一名存活玩家时两种设置行为一致，保持既有单人流程与存档回放不变。
func _begin_conquest_group_opportunity(resume_kind: String, resume_context: Dictionary) -> bool:
	return _conquest_encounter_service._begin_conquest_group_opportunity(resume_kind, resume_context)


## 处理房主点击 AI 武将牌；目标合法后生成一组新的随机候选并通过私有选将快照打开选将框。
func _select_ai_adjustment_target(action: PlayerAction) -> bool:
	return _pregame_service._select_ai_adjustment_target(action)


## 应用房主为当前 AI 选择的武将；技能尚未安装，因此只需重新初始化该玩家武将与基础体力。
func _set_ai_character(action: PlayerAction) -> bool:
	return _pregame_service._set_ai_character(action)


## 处理房主结束 AI 武将调整的动作；完成后立即进入统一开局与起始手牌流程。
func _finish_ai_character_adjustment_action(action: PlayerAction) -> bool:
	return _pregame_service._finish_ai_character_adjustment_action(action)


## 处理玩家使用一次手气卡；成功后旧手牌洗回牌堆并重新发放相同数量的起始手牌。
func _submit_mulligan_refresh(action: PlayerAction) -> bool:
	return _pregame_service._submit_mulligan_refresh(action)


## 处理玩家确认保留当前起始手牌；全部玩家完成后才进入领袖首回合。
func _submit_mulligan_finish(action: PlayerAction) -> bool:
	return _pregame_service._submit_mulligan_finish(action)


## 让全部内置 AI 按最终座次评估起始手牌；关闭 AI 手气卡时直接确认保留。
func _drive_ai_starting_hand_mulligan() -> void:
	_pregame_service._drive_ai_starting_hand_mulligan()


## 按斗地主模式固定座次身份表重排玩家数组，使地主固定一号位（五人局另固定三号位）。
## 本局随机源只决定“哪些玩家成为地主”，座次由身份表决定；本函数不改变任何玩家的身份，只改变其占用座次。
## 幂等：数组已经按身份表排列时结果不变，因此创建玩家与选将完成后重复调用都安全。
func _reorder_doudizhu_players_by_seat_identity() -> void:
	_pregame_service._reorder_doudizhu_players_by_seat_identity()


## 计算斗地主“地主固定一号位（五人局另占三号位）”重排后的座次顺序，返回“座次索引 → 玩家数组下标”。
## 与 _reorder_doudizhu_players_by_seat_identity 共用同一套贪心规则，供重排发生前的跨局去重预判复用。
func _resolve_doudizhu_seat_order(seat_identity_pool: Array[String]) -> Array[int]:
	return _pregame_service._resolve_doudizhu_seat_order(seat_identity_pool)


## 以领袖为数组首位旋转普通身份局玩家，保留稳定 player_id 供网络、回放和实体牌所有权使用。
func _reorder_players_from_leader() -> void:
	_pregame_service._reorder_players_from_leader()


## 生成过关斩将的交替座位默认名：偶数座位为红方“玩家K”，奇数座位为蓝方“[AI]敌人K”。
## K 为同阵营内的序号（从1开始）；未被真人占用的玩家座位显示“[AI]玩家K”。
func _make_conquest_seat_display_name(seat_index: int, is_human_player: bool) -> String:
	return _pregame_service._make_conquest_seat_display_name(seat_index, is_human_player)


## 让内置 AI 在当前选将阶段从自己的候选中确认首张；所有 AI 仍通过同一 select_character 校验入口。
func _drive_ai_character_selection() -> void:
	_pregame_service._drive_ai_character_selection()


## 根据牌堆配置创建实体牌、设置区域并洗牌。
func _create_and_shuffle_deck() -> void:
	_pregame_service._create_and_shuffle_deck()


## 安排一次相邻阶段切换；当前阶段先广播给界面，计时结束后仍匹配同一对局、角色和阶段才执行。
func _schedule_phase_transition(player_id: int, expected_phase: String, callback: Callable) -> void:
	if state == null or state.game_over or not callback.is_valid():
		return
	# 当前对局 ID；重新开局会更换该值，使旧计时任务即使恢复也不能进入新局阶段。
	var expected_match_id: String = state.match_id
	# 登记时即时复核上下文；迟到恢复若已不属于当前角色或阶段，不能先取消现有正确任务再留下一个必然失效的回调。
	var expected_turn: int = state.turn_number
	# 同角色连续行动时也必须验证回合序号，防止已失效的上一回合计时器穿透。
	var validity_guard: Callable = Callable(self, "_is_phase_transition_context_current").bind(expected_match_id, expected_turn, player_id, expected_phase)
	if not bool(validity_guard.call()):
		return
	_emit_state()
	# 校验后的阶段回调；节奏组件不持有规则状态，只在到期后把控制权交还给控制器。
	var guarded_callback: Callable = Callable(self, "_execute_scheduled_phase_transition").bind(expected_match_id, expected_turn, player_id, expected_phase, callback)
	if game_flow_transition_coordinator == null:
		guarded_callback.call()
		return
	# 转换语义键；同一对局、回合、角色、阶段与目标方法的重复恢复被视为同一意图，不会重置已经开始的等待时间。
	var transition_key: String = "%s:%d:%d:%s:%s" % [expected_match_id, expected_turn, player_id, expected_phase, callback.get_method()]
	game_flow_transition_coordinator.schedule_transition(transition_key, game_flow_interval_seconds, validity_guard, guarded_callback)


## 判断阶段转换上下文在当前权威状态中是否仍成立；协调器在登记与计时到期时复用同一纯查询守卫。
## 公开选择会把 `state.current_phase` 临时改写为 `choice`，因此“阶段名不等于期望阶段”并不必然代表推进失效：
## 只要这次改写来自一个恢复阶段正是期望阶段的待处理选择，本次推进的上下文就依然成立（见 `_is_phase_transition_hijacked_by_choice`）。
func _is_phase_transition_context_current(expected_match_id: String, expected_turn: int, player_id: int, expected_phase: String) -> bool:
	return state != null \
		and not state.game_over \
		and state.turn_number == expected_turn \
		and state.match_id == expected_match_id \
		and state.current_player_id == player_id \
		and (state.current_phase == expected_phase or _is_phase_transition_hijacked_by_choice(player_id, expected_phase))


## 判断一次待执行阶段转换是否只是被公开选择临时占用了阶段名。
##
## 询问期间控制器把阶段写成 `choice` 以便界面显示选择面板，回答后再由选择记录里的 `resume_phase` 恢复原阶段。
## 若转换到期时把这个临时阶段名当作“上下文已失效”而丢弃，回答之后阶段虽然被恢复成期望阶段，
## 却已经没有任何计时任务推动它，对局就会永久停在该阶段（表现为开局询问技能后无法继续）。
## 因此这里把「同一角色 + 阶段名被选择占用 + 该选择的恢复阶段正是本次期望阶段」识别为“暂时不可执行”，
## 由调用方改为重新登记同一条推进，等询问结束后照常到期执行。
func _is_phase_transition_hijacked_by_choice(player_id: int, expected_phase: String) -> bool:
	if state == null or state.current_player_id != player_id or state.current_phase != "choice":
		return false
	if not has_pending_card_choice():
		return false
	return str(_pending_card_choice.get("resume_phase", "")) == expected_phase


## 执行到期的阶段切换；任何终局、重开、角色变化或阶段变化都会让旧回调静默失效。
func _execute_scheduled_phase_transition(expected_match_id: String, expected_turn: int, player_id: int, expected_phase: String, callback: Callable) -> void:
	if not _is_phase_transition_context_current(expected_match_id, expected_turn, player_id, expected_phase):
		return
	# 阶段名被询问临时占用时既不能执行（执行结果会被回答时的阶段恢复覆盖而丢失，形成永久停顿），
	# 也不能丢弃（丢弃后没有任何任务会再次推动该阶段），只能重新登记同一条推进并继续等待。
	if _is_phase_transition_hijacked_by_choice(player_id, expected_phase):
		_schedule_phase_transition(player_id, expected_phase, callback)
		return
	if callback.is_valid():
		callback.call()


## 开始指定玩家的回合；回合开始前的机缘判定先于该角色的一切回合事实。
func _start_turn(player_id: int) -> void:
	if state.game_over:
		return
	# 已预约的过关斩将临时退出在干净回合边界优先生效；此时上一回合结算已完整结束，新回合尚未产生任何状态变化。
	if _try_capture_conquest_temporary_exit(player_id):
		return
	if _conquest_temporary_exit_requested and state.current_phase == "finish":
		# 结算续接仍在延后唤醒中；暂停进入新回合，待统一管线排空后重试同一边界。
		_pending_conquest_boundary_player_id = player_id
		_resume_settlement_pipeline()
		if _try_capture_conquest_temporary_exit(player_id):
			_pending_conquest_boundary_player_id = -1
			return
		_schedule_settlement_pipeline_resume()
		return
	# 上一回合残留的出牌选择；必须先从真实事件栈移除，新的阶段与 CardUseEvent 才能进入根事件。
	_cancel_active_play_choice("turn_changed")
	_started_phase_lifecycles.clear()
	_main_phase_play_conversions.clear()
	_active_converted_play_phase_context.clear()
	# 新回合玩家状态；死亡玩家会由调用方提前跳过，该角色在回合开始前机缘中死亡时同样不再开始回合。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive:
		return
	_ai_drive_token += 1
	_ai_actions_this_turn = 0
	_judgment_flow_token += 1
	_judgment_flow_in_progress = false
	_clear_pending_judgment_request()
	# 本回合是否开启新轮：仅普通回合可开新轮，额外回合即使落在一号位也不得递增 round_number 或再发 roundStart。
	# 轮锚点取座次数组中第一名存活且未离场的角色（一号位死亡时顺延），轮通知在回合的 phaseBefore 完成后发布。
	var starts_new_round: bool = _will_start_new_round(player_id)
	if starts_new_round:
		state.round_number += 1
	# 回合开始前机缘判定；此时上一回合已完整结束，本角色尚未产生任何回合事实。
	# 触发通过时本函数立即返回，由 continue_after_opportunity 在机缘全部结算后回调 _begin_turn_after_opportunity。
	# 阿哈时刻紧随机缘之后判定：两者共用同一条回合开始前事件链，机缘结算完毕后仍会回到该链继续判定阿哈时刻。
	_continue_turn_start_prelude(player_id, starts_new_round, true, true)


## 建立该角色的回合事实并推进回合开始游标；回合开始前的机缘已经结束或未触发后调用。
## starts_new_round 由回合开始前的轮边界判定给出，机缘结算期间的座次或存活变化不得改变本次轮递增结果。
func _begin_turn_after_opportunity(player_id: int, starts_new_round: bool) -> void:
	if state == null or state.game_over:
		return
	# 回合开始玩家状态；机缘效果可能已经令其死亡或离场，调用方负责在进入本入口前完成跳过。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive:
		return
	state.current_player_id = player_id
	state.turn_number += 1
	# 锁定“直到其下个回合结束”的手牌视为效果；本回合内新建立的效果不会被本次回合尾提前清理。
	_arm_hand_view_as_expiries_for_turn(player_id)
	# 回合开始恢复上下文；回合内容组件据此在轮开始、准备阶段之间保持稳定游标，且不重复递增轮数或回合数。
	var turn_start_context: Dictionary = {"stage":"round_start", "player_id":player_id, "starts_new_round":starts_new_round}
	_continue_turn_start(turn_start_context)


## 回合开始前的统一事件链：机缘选择判定 → 阿哈时刻判定 → 建立回合事实。
## 两个环节的先后顺序固定：机缘在前、阿哈时刻在后，与“阿哈时刻模仿机缘选择的触发时机”的需求口径一致。
## allow_opportunity 与 allow_ahha 用于区分“首次进入回合开始”与“某个环节结算后恢复”，避免同一环节被重复判定。
## 该链在任一步创建选择或演出后立即返回，由对应组件的恢复入口带着同一角色与本轮轮边界结论重新进入。
func _continue_turn_start_prelude(player_id: int, starts_new_round: bool, allow_opportunity: bool, allow_ahha: bool) -> void:
	if state == null or state.game_over:
		return
	# 待开始角色状态；前一个环节的效果可能已经令其死亡或离场，此时不再建立任何回合事实。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return
	# 回合开始前上下文；两个环节共用同一份可序列化描述，恢复时由控制器按原角色重新组装。
	var turn_start_context: Dictionary = {"stage":"round_start", "player_id":player_id, "starts_new_round":starts_new_round}
	if allow_opportunity and opportunity_system != null and opportunity_system.try_trigger_before_turn_start(turn_start_context, _turn_order.is_extra):
		return
	if allow_ahha and ahha_moment_system != null and ahha_moment_system.try_trigger_before_turn_start(turn_start_context, _turn_order.is_extra):
		return
	_begin_turn_after_opportunity(player_id, starts_new_round)


## 在阿哈时刻全部欢愉技依次演出结束后恢复回合开始；组件不保存Callable或调用控制器私有游标。
## 演出期间的伤害与结算可能已经改变该角色的存活状态与额外回合队列，因此恢复前必须重新校验。
func continue_after_ahha_moment(player_id: int, starts_new_round: bool) -> void:
	if state == null or state.game_over:
		return
	# 原定角色状态；演出效果可能已经令其死亡或离场，此时不再开始其回合。
	var pending_player: PlayerState = state.get_player(player_id)
	if pending_player == null or not pending_player.alive or pending_player.out_of_game:
		_start_queued_or_normal_turn(state.current_player_id)
		return
	# 演出期间获得的额外回合在回合开始前立即执行；全部完成后才建立原定角色的回合事实。
	if _resume_pending_turn_after_extra_turns(player_id, starts_new_round):
		return
	_begin_turn_after_opportunity(player_id, starts_new_round)


## 恢复由技能请求、已经完整结束的独立欢愉技演出；只把控制权交还发起技能。
## 与 continue_after_ahha_moment 的区别：本入口不推进回合开始游标，也不重新建立回合事实，
## 因为额外演出发生在回合开始窗口内部或回合进行中，回合归属并未改变。
func continue_after_standalone_joy_performance(context: Dictionary) -> void:
	# 发起技能归属角色与稳定技能ID；缺失时直接丢弃，避免把回调交给随机实例。
	var skill_owner_id: int = int(context.get("skill_owner_id", -1))
	var skill_id: String = str(context.get("skill_id", ""))
	if state == null or state.game_over or skill_owner_id < 0 or skill_id.is_empty():
		return
	# 当前运行时技能实例；优先按 instance_key 精确命中，换将或技能重装后武将代次不一致时安全跳过。
	var skill: SkillDefinition = _resolve_skill_instance_from_context(context)
	if skill == null or not skill.matches_character_generation(int(context.get("skill_character_generation", -1))):
		return
	# 完成上下文副本；技能只读取稳定值，不得通过本字典改写调用方的运行时对象。
	var stable_context: Dictionary = context.duplicate(true)
	skill.continue_joy_performance(stable_context)
	# 技能回调可能立即登记「然后」步骤或创建新选择；统一管线与停滞守卫会按既有顺序继续。
	_resume_settlement_pipeline()


## 令指定角色立即发动其指定欢愉技；独立于常规阿哈时刻队列，演出结束后回调发起技能。
## 内容文件只经本端口访问阿哈时刻组件，不直接持有组件引用。
func try_perform_single_joy_skill(player_id: int, skill_id: String, completion_context: Dictionary) -> bool:
	if ahha_moment_system == null:
		return false
	return ahha_moment_system.try_perform_single_joy_skill(player_id, skill_id, completion_context)


## 令指定角色按参演编号顺序依次发动其全部可执行欢愉技；独立于常规阿哈时刻队列，演出结束后回调发起技能。
## 内容文件只经本端口访问阿哈时刻组件，排序口径由组件统一维护，内容层不得自行拼装演出队列。
func try_perform_all_owned_joy_skills(player_id: int, completion_context: Dictionary) -> bool:
	if ahha_moment_system == null:
		return false
	return ahha_moment_system.try_perform_all_owned_joy_skills(player_id, completion_context)


## 令指定角色立即触发一次额外阿哈时刻；跳过触发概率与本轮额度，演出结束后回调发起技能。
func try_trigger_extra_moment(trigger_player_id: int, completion_context: Dictionary) -> bool:
	if ahha_moment_system == null:
		return false
	return ahha_moment_system.try_trigger_extra_moment(trigger_player_id, completion_context)


## 转发阿哈时刻开始事件。表现层只订阅该信号播放过场动画等本地演出，规则流程不做任何等待。
## performance_count 为本场参演欢愉技数量；source 取 AhhaMomentSystem 的公开来源常量，供表现层按来源分流。
func _on_ahha_moment_started(performance_count: int, source: String) -> void:
	ahha_moment_started.emit(performance_count, source)


## 判断指定角色的本次回合是否会开启新的一轮；额外回合不得开启新轮，也不得递增 round_number。
func _will_start_new_round(player_id: int) -> bool:
	if _turn_order.is_extra:
		return false
	# 轮锚点取座次数组中第一名存活且未离场的角色（一号位死亡时顺延）。
	for candidate_player: PlayerState in state.players:
		if candidate_player != null and candidate_player.alive and not candidate_player.out_of_game:
			return candidate_player.player_id == player_id
	return false


## 按稳定阶段游标发布回合开始与准备阶段时机；任一时机插入选择后先保存直接后续，恢复时不会越过或重复发布其他时机。
func _continue_turn_start(context: Dictionary) -> void:
	# 回合开始内容组件；每个时机的恢复位置由RuleStepSequence持有。
	var turn_service: RefCounted = TURN_START_SERVICE_SCRIPT.new(self)
	turn_service.resolve(context)


## 在第一个回合前窗口之前建立唯一父事件，并清空旧回合事实。
func _initialize_turn_context(context: Dictionary) -> void:
	# 本回合角色ID；初始化前已经由回合内容组件校验。
	var player_id: int = int(context.get("player_id", -1))
	# 当前角色；这里只清理回合级事实，不持有跨选择的实体引用。
	var player: PlayerState = state.get_player(player_id)
	# 当前回合运行时事件 ID；回合前窗口、轮开始与所有阶段时机共享该父事件。
	var turn_event_id: int = _record_runtime_event("phase", "turn", {"player_id":player_id, "turn_number":state.turn_number, "round_number":state.round_number})
	context["turn_event_id"] = turn_event_id
	_current_turn_event_id = turn_event_id
	# 全局回合用牌事实；每个新回合清空全部角色记录，供“本回合内其使用过某牌”的跨角色技能精确查询。
	_cards_used_this_turn_by_player.clear()
	player.skipped_phases.clear()
	player.card_use_history.clear()
	player.card_use_limit_exempt_history.clear()
	player.response_history.clear()
	player.damage_history.clear()
	player.skill_history.clear()
	player.ai_failed_card_target_ids.clear()
	_notify_card_definitions_turn_started(player_id)
	player.turn_history.append({"turn_number":state.turn_number, "round_number":state.round_number, "event_id":turn_event_id, "skipped_phases":[]})
	state.current_phase = "start"
	state.phase_index = 0


## 准备阶段主体也是可订阅窗口；准备阶段Begin、主体、End、After按同一协议等待。
func _run_preparation_phase_body(player_id: int) -> void:
	_run_phase_notification("phaseZhunbei", player_id, {"turn_number":state.turn_number}, Callable(self, "_continue_turn_after_preparation_phase").bind(player_id))


## 完成准备阶段主体并安排判定阶段；选择窗口恢复后可再次调用，已完成主体不会重复派发开始事件。
func _continue_turn_after_preparation_phase(player_id: int) -> void:
	if state == null or state.game_over or has_pending_card_choice() or state.current_player_id != player_id or state.current_phase != "start":
		return
	# 当前准备阶段生命周期键；仍存在时说明本次调用需要执行阶段主体，已被结束时机移除时只续接后续阶段。
	var lifecycle_key: String = "%d:%s" % [player_id, "phaseZhunbei"]
	# 当前回合玩家；准备阶段选择等待期间可能已经死亡或离场，继续前必须重新读取状态。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	if _started_phase_lifecycles.has(lifecycle_key):
		_finish_phase_lifecycle("phaseZhunbei", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_continue_turn_after_preparation_phase").bind(player_id))
		return
	if state.game_over:
		return
	if not player.alive or player.out_of_game:
		if player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	_schedule_phase_transition(player_id, "start", Callable(self, "_enter_judgment_phase").bind(player_id))


## 完成因背面朝上而跳过的完整回合；该回合没有回合开始与回合结束阶段，因此只推进回合轮转。
## 统一规则：翻面本质是跳过一整个回合，不伪造准备、判定、摸牌、出牌、弃牌或结束阶段，
## 也不执行任何“回合结束”收尾（手牌临时牌名到期、卡牌定义的回合结束清理），更不派发 phaseAfter；
## 只有真正进入六阶段的回合才存在回合结束，内容层因此可以放心用 phaseAfter / phaseJieshu 表达“本回合结束/你的回合结束”。
func _complete_skipped_turn(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id:
		return
	state.current_phase = "finish"
	state.phase_index = 5
	# 本回合主要阶段转换属于阶段流程产物；跳过回合同样不保留，避免残留影响该角色的下一个真实回合。
	_main_phase_play_conversions.erase(player_id)
	if int(_active_converted_play_phase_context.get("player_id", -1)) == player_id:
		_active_converted_play_phase_context.clear()
	# 直接进入回合轮转判定：跳过回合没有任何 phaseAfter 子内容，因此无需经过可暂停的阶段通知序列。
	_continue_after_phase_after(player_id)


## 进入当前角色的判定阶段；阶段主体可能被无懈、濒死或其他统一选择请求异步暂停。
func _enter_judgment_phase(player_id: int, change_completed: bool = false) -> void:
	# 当前回合玩家；阶段间隔期间死亡或离场时不再建立判定阶段。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	if _is_main_phase_converted_to_play(player_id, "judgment"):
		_start_converted_main_phase_as_play(player_id, "judgment", "draw")
		return
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":"start", "to_phase":"judgment"}, _current_turn_event_id, Callable(self, "_enter_judgment_phase").bind(player_id, true))
		return
	state.current_phase = "judgment"
	state.phase_index = 1
	_record_runtime_event("phaseJudgeStage", "phase", {"player_id":player_id}, {}, _current_turn_event_id)
	# 永久跳过判定阶段机缘；通过统一跳过入口派发Skipped时机并安排唯一的摸牌阶段后继。
	if has_acquired_opportunity_permanent_phase_skip(player_id, "judgment"):
		skip_current_main_phase(player_id, "judgment", "opportunity_permanent_skip")
		return
	if bool(player.skipped_phases.get("judgment", false)):
		_run_phase_notification("phaseJudgeSkipped", player_id, {"turn_number":state.turn_number}, Callable(self, "_continue_turn_after_judgment").bind(player_id))
		return
	_begin_phase_lifecycle("phaseJudge", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_process_judgment_area").bind(player_id), Callable(self, "_continue_turn_after_judgment").bind(player_id))


## 从判定阶段结束处继续当前回合；异步无懈与濒死选择完成后也统一回到该入口。
func _continue_turn_after_judgment(player_id: int) -> void:
	if state == null or state.game_over or has_pending_card_choice() or state.current_player_id != player_id or state.current_phase != "judgment":
		return
	# 当前回合玩家；判定伤害可能使其死亡，必须在摸牌前重新读取存活状态。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	if _started_phase_lifecycles.has("%d:phaseJudge" % player_id):
		_finish_phase_lifecycle("phaseJudge", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_continue_turn_after_judgment").bind(player_id))
		return
	_schedule_phase_transition(player_id, "judgment", Callable(self, "_enter_draw_phase").bind(player_id))


## 进入摸牌阶段并完成本阶段主体；结算结束后保留当前画面，再按游戏速度进入出牌阶段。
func _enter_draw_phase(player_id: int, change_completed: bool = false) -> void:
	# 当前回合玩家；判定与阶段间隔期间都可能死亡，摸牌前必须重新读取存活状态。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	if _is_main_phase_converted_to_play(player_id, "draw"):
		_start_converted_main_phase_as_play(player_id, "draw", "play")
		return
	# 前一实际阶段；普通流程为judgment，阶段转换流程可能保持为play，事件必须反映真实公开阶段。
	var previous_phase: String = state.current_phase
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":previous_phase, "to_phase":"draw"}, _current_turn_event_id, Callable(self, "_enter_draw_phase").bind(player_id, true))
		return
	state.current_phase = "draw"
	state.phase_index = 2
	# 本阶段基础摸牌数；2v2 一号位的首个回合（全场 turn_number==1）只摸 1 张，其余默认 2。
	var base_draw_count: int = _get_phase_draw_base_count(player_id)
	_record_runtime_event("phaseDraw", "phase", {"player_id":player_id, "base_draw_count":base_draw_count}, {}, _current_turn_event_id)
	if bool(player.skipped_phases.get("draw", false)):
		add_log("%s跳过摸牌阶段。" % format_player_state_log_name(player))
		_run_phase_notification("phaseDrawSkipped", player_id, {"turn_number":state.turn_number}, Callable(self, "_after_draw_phase").bind(player_id))
		return
	_begin_phase_lifecycle("phaseDraw", player_id, {"draw_count":base_draw_count, "turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_continue_turn_after_draw_phase_begin").bind(player_id), Callable(self, "_after_draw_phase").bind(player_id))


## 完成摸牌阶段主体与结束时机；Begin或摸牌触发中的选择恢复后均从此入口继续且只摸一次。
func _continue_turn_after_draw_phase_begin(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "draw":
		return
	# 摸牌阶段的数量窗口和主体共享同一服务，最终数量回读后只摸一次。
	var phase_service: RefCounted = PHASE_LIFECYCLE_SERVICE_SCRIPT.new(self)
	phase_service.draw_phase(player_id, Callable(self, "_after_draw_phase").bind(player_id))


## 摸牌阶段完整结束或跳过后安排唯一的出牌阶段后继。
func _after_draw_phase(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "draw":
		return
	# 当前角色；所有前置、摸牌和结束技能完成后复核，死亡不能继续获得出牌阶段。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	_schedule_phase_transition(player_id, "draw", Callable(self, "_enter_play_phase").bind(player_id))


## 标准、转换和额外出牌阶段共用主体入口；Begin完成后才建立操作请求。
func _resume_play_phase_body(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "play" or not _is_phase_lifecycle_body_active("phaseUse", player_id):
		return
	_begin_play_choice(player_id, true)
	_emit_state()
	if ai_coordinator.is_ai_controlled(player_id):
		_schedule_ai_action()


## 发布单个阶段通知并等待其子内容；调用方不再根据是否存在选牌猜测事件是否完成。
func _run_phase_notification(timing_name: String, player_id: int, event_data: Dictionary, on_completed: Callable) -> void:
	# 与主动切换共享对局、回合、行动者和阶段校验，避免普通跳过通知跨回合恢复。
	_change_phase_then(timing_name, player_id, player_id, player_id, event_data, _current_turn_event_id, on_completed)


## 把一个原主要阶段直接作为普通出牌阶段执行；结束后进入指定原阶段后继，不产生extra_phase标记或跳过时机。
func _start_converted_main_phase_as_play(player_id: int, original_phase: String, return_point: String, change_completed: bool = false) -> void:
	# 转换阶段角色；阶段交界死亡或离场时不再建立新的出牌窗口。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	# 前一实际阶段；连续转换会形成play到play的阶段切换，但仍会完整结束并重新开始独立phaseUse生命周期。
	var previous_phase: String = state.current_phase
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":previous_phase, "to_phase":"play", "transformed_from_phase":original_phase}, _current_turn_event_id, Callable(self, "_start_converted_main_phase_as_play").bind(player_id, original_phase, return_point, true))
		return
	state.current_phase = "play"
	state.phase_index = 3
	# 每个转换后的出牌阶段都是新的阶段，必须重新计算阶段限次与【杀】基础次数。
	player.slash_count = 0
	player.play_phase_card_use_history.clear()
	player.play_phase_card_use_limit_exempt_history.clear()
	# 转换得到的出牌阶段同样是新的阶段实例；唯一的阶段重置入口负责清空轮回节额度并颁发实例号。
	_note_play_phase_entered(player_id)
	_active_converted_play_phase_context = {"player_id":player_id, "original_phase":original_phase, "return_point":return_point}
	# 运行时事件明确记录阶段转换来源；extra_phase保持缺失，日志与监听者不会把它误认作额外阶段。
	var phase_event_data: Dictionary = {"player_id":player_id, "transformed_from_phase":original_phase}
	_record_runtime_event("phaseUse", "phase", phase_event_data, {}, _current_turn_event_id)
	_begin_phase_lifecycle("phaseUse", player_id, {"turn_number":state.turn_number, "transformed_from_phase":original_phase}, _current_turn_event_id, Callable(self, "_resume_play_phase_body").bind(player_id), Callable(self, "_end_play_phase").bind(player_id, false))


## 进入出牌阶段并创建统一 chooseToUse 请求；普通阶段与额外阶段分别维护独立次数历史。
func _enter_play_phase(player_id: int, change_completed: bool = false) -> void:
	# 当前回合玩家；流程间隔到期时再次校验，避免已离场角色获得可操作窗口。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		if player != null and player.out_of_game:
			_advance_after_current_player_out_of_game(player_id)
		else:
			_advance_after_current_player_death(player_id)
		return
	# 前一实际阶段；摸牌阶段被转换为出牌阶段时这里会形成play到play的独立阶段切换。
	var previous_phase: String = state.current_phase
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":previous_phase, "to_phase":"play"}, _current_turn_event_id, Callable(self, "_enter_play_phase").bind(player_id, true))
		return
	state.current_phase = "play"
	state.phase_index = 3
	# 普通出牌阶段拥有独立次数历史；本回合此前由其他流程记录的牌不会占用本阶段【杀】次数。
	player.slash_count = 0
	player.play_phase_card_use_history.clear()
	player.play_phase_card_use_limit_exempt_history.clear()
	# 普通出牌阶段是新的阶段实例；唯一的阶段重置入口负责清空轮回节额度并颁发实例号。
	_note_play_phase_entered(player_id)
	_record_runtime_event("phaseUse", "phase", {"player_id":player_id}, {}, _current_turn_event_id)
	if bool(player.skipped_phases.get("play", false)):
		add_log("%s跳过出牌阶段。" % format_player_state_log_name(player))
		_run_phase_notification("phaseUseSkipped", player_id, {"turn_number":state.turn_number}, Callable(self, "_end_play_phase").bind(player_id, false, true))
		return
	_begin_phase_lifecycle("phaseUse", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_resume_play_phase_body").bind(player_id), Callable(self, "_end_play_phase").bind(player_id, false))


## 在延迟选择完成后恢复被暂停的回合阶段；当前仅判定阶段允许在阶段主体中插入异步选择。
func _resume_interrupted_turn_flow() -> void:
	if state == null or state.game_over or has_pending_card_choice() or has_pending_judgment_request():
		return
	# 多步技能的表现间隔仍属于原规则结算；到期回调会显式恢复管线，期间不得提前推进阶段或下一回合。
	if game_flow_pacer != null and game_flow_pacer.has_pending_skill_interval():
		return
	# 已经登记阶段切换时当前阶段主体与后继均已确定；重复恢复会用同一业务键覆盖原任务，导致额外阶段被普通后继吞掉。
	if game_flow_pacer != null and game_flow_pacer.has_pending("phase_transition"):
		return
	# 当前回合玩家；异步救援结束后若其已经死亡，必须先转交回合，不能停留在失效的出牌阶段。
	var current_player: PlayerState = state.get_player(state.current_player_id)
	if current_player != null and (not current_player.alive or current_player.out_of_game):
		if current_player.out_of_game:
			_advance_after_current_player_out_of_game(current_player.player_id)
		else:
			_advance_after_current_player_death(current_player.player_id)
		return
	if state.current_phase == "discard":
		_continue_turn_after_discard_phase_begin(state.current_player_id)
		return
	if state.current_phase != "judgment":
		return
	# 当前回合玩家 ID；所有判定区剩余牌和后续摸牌、出牌都归属于该角色。
	var player_id: int = state.current_player_id
	_process_judgment_area(player_id)


## 登记一段需要等待当前嵌套选择与触发续列结束后继续的技能结算；重复上下文按队列顺序分别执行。
func defer_skill_settlement(skill_owner_id: int, skill_id: String, context: Dictionary) -> bool:
	# 当前登记技能；必须仍属于创建该后续步骤的同一武将代次。
	var skill: SkillDefinition = get_skill_instance(skill_owner_id, skill_id) if state != null and not state.game_over else null
	# 调用方保存的武将代次；缺失时使用当前实例代次兼容旧内容入口。
	var skill_character_generation: int = int(context.get("skill_character_generation", skill.get_bound_character_generation() if skill != null else -1))
	if state == null or state.game_over or skill_owner_id < 0 or skill_id.is_empty() or skill == null or not skill.matches_character_generation(skill_character_generation) or not skill.can_use_effect(bool(context.get("locked_skill_segment", false))):
		return false
	# 待保存上下文；深复制确保内容脚本后续改动原字典不会更改已排队步骤。
	var settlement_context: Dictionary = context.duplicate(true)
	# 当前续结算的语义键；持有者、技能、武将代次与排序JSON共同区分真实业务步骤。
	var settlement_key: String = _build_skill_settlement_key(skill_owner_id, skill_id, skill_character_generation, settlement_context)
	# 子步骤继承当前因果链访问记录；非continue_settlement中的独立登记从空记录开始。
	var settlement_visits: Dictionary = _active_skill_settlement_visits.duplicate(true) if not _active_skill_settlement_key.is_empty() else {}
	# 当前语义键在同一因果链中的新访问次数；独立的相同触发各自从1起算。
	var repeated_visit_count: int = int(settlement_visits.get(settlement_key, 0)) + 1
	settlement_visits[settlement_key] = repeated_visit_count
	# 当前新步骤所在因果链深度；子步骤在正在执行的父步骤基础上加1。
	var chain_step_count: int = _active_skill_settlement_chain_steps + 1 if not _active_skill_settlement_key.is_empty() else 1
	if repeated_visit_count > maxi(max_repeated_skill_settlement_steps, 1):
		_record_settlement_fault("skill_settlement_repeat_limit", {
			"skill_owner_id":skill_owner_id,
			"skill_id":skill_id,
			"skill_character_generation":skill_character_generation,
			"settlement_key":settlement_key,
			"repeat_count":repeated_visit_count,
			"chain_step_count":chain_step_count,
		})
		return false
	if chain_step_count > maxi(max_skill_settlement_chain_steps, 1):
		_record_settlement_fault("skill_settlement_chain_limit", {
			"skill_owner_id":skill_owner_id,
			"skill_id":skill_id,
			"skill_character_generation":skill_character_generation,
			"settlement_key":settlement_key,
			"repeat_count":repeated_visit_count,
			"chain_step_count":chain_step_count,
		})
		return false
	# 本条续结算的稳定编号；日志和回归可用它区分完全相同的独立触发。
	var settlement_id: int = _next_skill_settlement_id
	_next_skill_settlement_id += 1
	_deferred_skill_settlements.append({
		"settlement_id":settlement_id,
		"skill_owner_id":skill_owner_id,
		"skill_id":skill_id,
		"skill_character_generation":skill_character_generation,
		"context":settlement_context,
		"settlement_key":settlement_key,
		"settlement_visits":settlement_visits,
		"chain_step_count":chain_step_count,
		# 本条延后结算归属的独立额外出牌阶段实例号；-1表示登记时不处于独立额外出牌阶段。
		# 引入原因：子阶段屏障会挡住外层规则续接，若无法区分“属于当前子阶段自己的然后步骤”与“父序列遗留条目”，
		# 子阶段的延后结算将永远排在屏障之后而无法被消费，形成零进展活锁。
		"registered_play_phase_id":int(_active_independent_play_phase.get("phase_id", -1)),
	})
	# 同步入口忘记显式重驱时，唯一延后唤醒会补齐结算；已在管线内时当前while会自然取下一项。
	# 注意“已在管线内”并不保证当次循环一定能消费到本项：排空可能因为独立子阶段或待选请求提前返回，
	# 且管线入口会作废旧唤醒，因此活跃性由 _resume_settlement_pipeline() 末尾的待办复查统一兜底。
	if not _settlement_pipeline_running and not has_pending_card_choice():
		_schedule_settlement_pipeline_resume()
	return true


## 在没有活动选择时依次恢复技能结算；恢复函数再次创建选择时立即停下，下一次提交后继续同一队列。
## 每次只恢复一项并保留原登记顺序；返回true表示确实消费了一条记录，包括已失效的过期技能。
func _resume_deferred_skill_settlements(settlement_index: int = 0) -> bool:
	if state == null or state.game_over or has_pending_card_choice() or _deferred_skill_settlements.is_empty():
		return false
	# 当前结算项；先移出队列，技能需要再次等待时会显式登记新的后续上下文。
	# 当前最早登记的技能后续；同层技能的“然后”效果保持原有先到先结算规则。
	var settlement: Dictionary = _deferred_skill_settlements[settlement_index] as Dictionary
	_deferred_skill_settlements.remove_at(settlement_index)
	# 技能持有者与稳定ID；等待期间失去技能时安全跳过旧结算，不调用失效对象。
	var skill_owner_id: int = int(settlement.get("skill_owner_id", -1))
	# 当前技能实例；每局每名角色唯一，重新开局已清空整个结算队列。
	var skill: SkillDefinition = get_skill_instance(skill_owner_id, str(settlement.get("skill_id", "")))
	# 技能结算上下文；半锁定技后段可显式携带locked_skill_segment，普通异步技能在失效期间不再恢复。
	var settlement_context: Dictionary = (settlement.get("context", {}) as Dictionary).duplicate(true)
	if skill != null and skill.matches_character_generation(int(settlement.get("skill_character_generation", -1))) and skill.can_use_effect(bool(settlement_context.get("locked_skill_segment", false))):
		_active_skill_settlement_key = str(settlement.get("settlement_key", _build_skill_settlement_key(skill_owner_id, str(settlement.get("skill_id", "")), int(settlement.get("skill_character_generation", -1)), settlement_context)))
		# 旧队列记录的默认访问表；只把当前语义键记为首次访问，不使用字面键替代动态值。
		var default_settlement_visits: Dictionary = {}
		default_settlement_visits[_active_skill_settlement_key] = 1
		_active_skill_settlement_visits = (settlement.get("settlement_visits", default_settlement_visits) as Dictionary).duplicate(true)
		_active_skill_settlement_chain_steps = maxi(int(settlement.get("chain_step_count", 1)), 1)
		# 回调前的故障计数；若回调中的子步骤已因熔断被拒绝，不再将false重复记录为未识别上下文。
		var fault_count_before_callback: int = _settlement_fault_count
		# 技能是否识别并处理了该续结算上下文；false且未发生子步熔断表示内容约定错误。
		var handled: bool = bool(skill.continue_settlement(settlement_context))
		_active_skill_settlement_key = ""
		_active_skill_settlement_visits.clear()
		_active_skill_settlement_chain_steps = 0
		if not handled and _settlement_fault_count == fault_count_before_callback:
			_record_settlement_fault("skill_settlement_unhandled_context", {
				"settlement_id":int(settlement.get("settlement_id", -1)),
				"skill_owner_id":skill_owner_id,
				"skill_id":str(settlement.get("skill_id", "")),
				"skill_character_generation":int(settlement.get("skill_character_generation", -1)),
				"settlement_key":str(settlement.get("settlement_key", "")),
			})
	return true


## 构建技能续结算的稳定语义键；JSON默认排序字典键，不受调用方插入顺序影响。
func _build_skill_settlement_key(skill_owner_id: int, skill_id: String, skill_character_generation: int, context: Dictionary) -> String:
	# 上下文的标准JSON快照；续结算契约只允许基础值、数组与字典，因此可安全用于循环检测。
	var serialized_context: String = JSON.stringify(context)
	return "%d:%s:%d:%s" % [skill_owner_id, skill_id, skill_character_generation, serialized_context]


## 登记被嵌套选择中断的通用规则后半段；上下文必须只包含基础值、数组和字典。
func defer_after_settlement(continuation_type: String, context: Dictionary) -> void:
	# 模式边界的不可变依赖；规则栈排空不代表跨帧原生父牌及after队列已经归档。
	var boundary_context: Dictionary = context.duplicate(true)
	if event_scheduler != null:
		boundary_context["after_native_event_id"] = event_scheduler.get_current_branch_event_id()
	boundary_context["enclosing_play_phase_id"] = int(_active_independent_play_phase.get("phase_id", -1))
	# 当前合法续接；沿用统一类型与预算校验，仅把模式交接移到当前栈之后。
	var continuation_id: int = _defer_rule_continuation(continuation_type, boundary_context)
	if continuation_id >= 0:
		_rule_continuations.move_after_current(continuation_id)


## 建立受预算保护的规则后续，默认按子内容后进先出执行。
func _defer_rule_continuation(continuation_type: String, context: Dictionary) -> int:
	if not RULE_CONTINUATION_TYPES.has(continuation_type):
		_record_settlement_fault("unknown_rule_continuation_type", {"continuation_type":continuation_type})
		return -1
	# 当前续接语义键；类型与排序JSON共同区分父流程的具体恢复步骤。
	var continuation_key: String = _build_rule_continuation_key(continuation_type, context)
	# 子续接访问表；只有在正在恢复的父续接回调中登记时才继承。
	var continuation_visits: Dictionary = _active_rule_continuation_visits.duplicate(true) if not _active_rule_continuation_key.is_empty() else {}
	# 当前语义键在同一续接因果链中的新访问次数；独立续接从1起算。
	var repeated_visit_count: int = int(continuation_visits.get(continuation_key, 0)) + 1
	continuation_visits[continuation_key] = repeated_visit_count
	# 当前子续接的因果链步数；父回调外的独立登记为1。
	var chain_step_count: int = _active_rule_continuation_chain_steps + 1 if not _active_rule_continuation_key.is_empty() else 1
	if repeated_visit_count > maxi(max_repeated_rule_continuation_steps, 1):
		_record_settlement_fault("rule_continuation_repeat_limit", {
			"continuation_type":continuation_type,
			"continuation_key":continuation_key,
			"repeat_count":repeated_visit_count,
			"chain_step_count":chain_step_count,
		})
		return -1
	if chain_step_count > maxi(max_rule_continuation_chain_steps, 1):
		_record_settlement_fault("rule_continuation_chain_limit", {
			"continuation_type":continuation_type,
			"continuation_key":continuation_key,
			"repeat_count":repeated_visit_count,
			"chain_step_count":chain_step_count,
		})
		return -1
	# 续接调度元数据；RuleContinuationQueue只负责深复制保存，不解释其中任何计数。
	var scheduler_metadata: Dictionary = {
		"continuation_key":continuation_key,
		"continuation_visits":continuation_visits,
		"chain_step_count":chain_step_count,
	}
	# 新规则续接稳定ID；负数表示数据队列拒绝该记录。
	var continuation_id: int = _rule_continuations.push(continuation_type, context, scheduler_metadata)
	if continuation_id >= 0 and not _settlement_pipeline_running and not has_pending_card_choice():
		_schedule_settlement_pipeline_resume()
	return continuation_id


## 构建通用规则续接的稳定语义键；同类型同上下文在单条因果链中共享重复计数。
func _build_rule_continuation_key(continuation_type: String, context: Dictionary) -> String:
	# 续接上下文的标准JSON快照；契约禁止运行时对象，因此可直接用于语义键。
	var serialized_context: String = JSON.stringify(context)
	return "%s:%s" % [continuation_type, serialized_context]


## 为机缘效果登记嵌套选择后的稳定恢复点；上下文由机缘组件自身保存，通用栈只记录恢复类型。
func defer_opportunity_resolution() -> bool:
	# 新续接记录ID；负数表示队列拒绝异常上下文。
	var continuation_id: int = _defer_rule_continuation("opportunity_resolution", {})
	if continuation_id >= 0 and not has_pending_card_choice():
		_schedule_settlement_pipeline_resume()
	return continuation_id >= 0


## 为阿哈时刻登记嵌套结算后的稳定恢复点；上下文由阿哈时刻组件自身保存，通用栈只记录恢复类型。
func defer_ahha_moment_resolution() -> bool:
	# 新续接记录ID；负数表示队列拒绝异常上下文。
	var continuation_id: int = _defer_rule_continuation("ahha_moment_resolution", {})
	if continuation_id >= 0 and not has_pending_card_choice():
		_schedule_settlement_pipeline_resume()
	return continuation_id >= 0


## 转发欢愉技的演出结束回报；内容文件只调用技能基类入口，由基类经本方法回到阿哈时刻队列。
func finish_joy_skill_performance(player_id: int, skill_id: String) -> bool:
	if ahha_moment_system == null:
		return false
	return ahha_moment_system.finish_joy_skill_performance(player_id, skill_id)


## 在机缘即将执行可能产生嵌套选择的动作前预登记外层恢复点；返回ID供同步完成时撤销。
func begin_opportunity_resolution_guard() -> int:
	return _defer_rule_continuation("opportunity_resolution", {})


## 撤销同步完成且未产生屏障的机缘外层恢复点；只接受仍在续接栈中的稳定ID。
func cancel_opportunity_resolution_guard(continuation_id: int) -> bool:
	return _rule_continuations.remove(continuation_id)


## 供【杀】共享组件登记武器效果后的稳定恢复阶段；具体装备只声明阶段，不直接访问通用续接栈。
func defer_slash_continuation(resume_stage: String, context: Dictionary) -> bool:
	if resume_stage not in ["after_weapon_targeted", "after_weapon_dodged", "after_sha_damage"]:
		return false
	return _defer_rule_continuation("slash_flow", {"resume_stage":resume_stage, "rule_context":context.duplicate(true)}) >= 0


## 在嵌套技能与移动触发结束后恢复【杀】武器阶段；装备定义不保留共享组件对象引用。
func _continue_slash_flow_after_barrier(continuation_context: Dictionary) -> void:
	# 【杀】共享流程组件；使用当前效果调度器与状态重新构造，避免续接栈保存运行时对象。
	var slash_effect: SlashCardEffect = SlashCardEffect.new(effect_resolver)
	# 原武器阶段规则上下文；稳定UID与目标信息由共享组件恢复时重新校验。
	var rule_context: Dictionary = continuation_context.get("rule_context", {}) as Dictionary
	# 待恢复阶段；只接受公开登记入口允许的两个武器后续步骤。
	var resume_stage: String = str(continuation_context.get("resume_stage", ""))
	if resume_stage == "after_weapon_targeted":
		slash_effect.continue_after_weapon_targeted(rule_context)
	elif resume_stage == "after_weapon_dodged":
		slash_effect.continue_after_weapon_dodged(rule_context)
	elif resume_stage == "after_sha_damage":
		slash_effect.continue_after_sha_damage(rule_context)


## 只等待本序列内部新建的判定；judgeBefore技能自身必须先于等待它的外层判定恢复。
func _sequence_waits_for_child_judgment(sequence: RuleStepSequence) -> bool:
	for request_id: int in _pending_judgment_request.keys():
		if not sequence.enclosing_judgment_request_ids.has(request_id):
			return true
	return false


## 查询规则内容是否仍登记；技能可据此保留一次进行中的发动，不额外维护取消/恢复标志。
func is_rule_sequence_pending(sequence_id: int) -> bool:
	return _rule_sequences.has(sequence_id)


## 步骤式内容通过预登记续接持有父结算位置；具体技能只编写顺序步骤，不复制暂停与恢复分支。
func run_rule_sequence(steps: Array[Callable], context: Dictionary = {}) -> int:
	return _sequence_runtime.start(steps, context)


## 校验技能内容仍属于原武将实例；普通规则无skill_id时不附加技能有效性限制。
func _is_rule_sequence_owner_valid(sequence: RuleStepSequence) -> bool:
	# 可选技能身份；规则层伤害等序列无需绑定技能。
	var skill_id: String = str(sequence.context.get("skill_id", ""))
	if skill_id.is_empty():
		return true
	# 原技能实例；换将、卸载或失效后不得继续旧技能的剩余步骤。
	var skill: SkillDefinition = get_skill_instance(int(sequence.context.get("skill_owner_id", -1)), skill_id)
	return skill != null and skill.matches_character_generation(int(sequence.context.get("skill_character_generation", -1))) and skill.can_use_effect(bool(sequence.context.get("locked_skill_segment", false)))


## 定位本步骤创建的技能后续；不让父规则的下一步越过子技能的“然后”。
func _find_sequence_child_settlement(sequence: RuleStepSequence) -> int:
	# 待恢复技能下标；原有队列顺序不变，仅提前处理属于当前子步骤的记录。
	for settlement_index: int in range(_deferred_skill_settlements.size()):
		if int(_deferred_skill_settlements[settlement_index].get("settlement_id", -1)) >= sequence.skill_settlement_watermark:
			return settlement_index
	return -1


## 返回当前结算是否存在必须优先完成的选择或装备触发；父响应读取结果前必须等待该屏障清空。
func _has_nested_settlement_barrier() -> bool:
	return has_pending_card_choice() or not _queued_equipment_triggers.is_empty()


## 返回机缘等独立规则组件是否必须等待当前嵌套选择或装备触发完成；只读公开包装不暴露内部队列。
func has_nested_settlement_barrier() -> bool:
	return _has_nested_settlement_barrier()


## 恢复一条最内层通用规则后半段；每次只执行一项，让统一管线重新检查期间产生的新触发。
func _resume_next_rule_continuation() -> void:
	if state == null or state.game_over or has_pending_card_choice() or not _rule_continuations.has_pending():
		return
	# 当前最内层续接记录；记录已经从栈中移除，若再次中断会由对应处理函数登记新的后续步骤。
	var continuation: Dictionary = _rule_continuations.pop()
	# 续接稳定类型；控制器只识别通用规则阶段，不按具体卡牌或技能名称分支。
	var continuation_type: String = str(continuation.get("continuation_type", ""))
	# 续接可序列化上下文；处理函数获得深拷贝，不能修改栈内历史记录。
	var context: Dictionary = (continuation.get("context", {}) as Dictionary).duplicate(true)
	# 当前续接的调度元数据；旧记录缺失时从当前语义键首次访问开始。
	var scheduler_metadata: Dictionary = (continuation.get("scheduler_metadata", {}) as Dictionary).duplicate(true)
	_active_rule_continuation_key = str(scheduler_metadata.get("continuation_key", _build_rule_continuation_key(continuation_type, context)))
	# 旧续接默认访问表；动态语义键使用下标写入，子续接可正确继承。
	var default_continuation_visits: Dictionary = {}
	default_continuation_visits[_active_rule_continuation_key] = 1
	_active_rule_continuation_visits = (scheduler_metadata.get("continuation_visits", default_continuation_visits) as Dictionary).duplicate(true)
	_active_rule_continuation_chain_steps = maxi(int(scheduler_metadata.get("chain_step_count", 1)), 1)
	match continuation_type:
		"rule_sequence":
			_sequence_runtime.advance(int(context.get("sequence_id", -1)))
		"slash_flow":
			_continue_slash_flow_after_barrier(context)
		"current_player_death":
			if state.turn_number == int(context.get("turn_number", -1)):
				_advance_after_current_player_death(int(context.get("player_id", -1)), int(context.get("generation", -1)))
		"round_end_restore":
			# roundEnd 尚未派发时被延后的轮末边界：恢复后必须从 roundEnd 步骤重新进入。
			_begin_round_end_boundary(int(context.get("finished_player_id", -1)))
		"round_end_after_restore":
			# roundEnd 已经派发、限时离场恢复之后才出现的屏障：直接进入轮末机缘，不重复派发 roundEnd。
			_continue_round_end_after_restore(int(context.get("finished_player_id", -1)))
		"conquest_enemy_defeat":
			_finish_conquest_enemy_defeat(context)
		"conquest_enemy_replacement":
			_begin_conquest_enemy_replacement(context)
		"opportunity_resolution":
			if opportunity_system != null:
				opportunity_system.continue_after_barrier()
		"ahha_moment_resolution":
			if ahha_moment_system != null:
				ahha_moment_system.continue_after_barrier()
		"pre_game_start_complete":
			_begin_first_turn_after_game_start()
		_:
			_record_settlement_fault("unknown_rule_continuation_type", {"continuation_type":continuation_type})
	_active_rule_continuation_key = ""
	_active_rule_continuation_visits.clear()
	_active_rule_continuation_chain_steps = 0


## 按触发、装备、规则后半段、技能后续的固定优先级排空当前结算，最后才恢复阶段或父牌游标。
func _resume_settlement_pipeline() -> void:
	# 技能回调内重新请求结算时不得递归进入同一管线；唯一延后唤醒会在当前调用栈退出后重试。
	if _settlement_pipeline_running:
		_schedule_settlement_pipeline_resume()
		return
	# 直接安全出口比已登记的空闲帧任务更早进入时，立即使旧任务代次失效，避免它在测试重置或下一业务状态中空跑。
	if _settlement_resume_scheduled:
		_invalidate_scheduled_settlement_resume()
	_settlement_pipeline_running = true
	_run_settlement_pipeline_pass()
	# 规则子序列可能刚释放了content或材料事件令牌；同一外层出口将推进权交回原事件树。
	# EventScheduler自行检查暂停所有权与执行预算，不能靠某个响应分支额外drain才能继续父牌。
	if _sequence_runtime.executing.is_empty() and event_scheduler != null:
		event_scheduler.drain()
	# 父卡牌与规则内容完全排空后才重建常驻出牌窗口；所有响应路由共用这个完成出口。
	if _sequence_runtime.executing.is_empty() and not _has_current_play_phase_content() and not has_pending_card_choice():
		resume_play_phase_choice()
	_settlement_pipeline_running = false
	# 活跃性保证：本轮入口已经作废旧的唯一延后唤醒，而本次同步排空可能因为独立子阶段、待选请求或待判定
	# 门控提前返回且一项都没有消费。此时若队列仍有明确待办，就必须立刻重新登记唤醒；
	# 否则“管线内登记延后结算不自行登记唤醒”与“本轮入口作废旧唤醒”会叠加成永久滞留，
	# 表现为额外出牌阶段内技能“然后”步骤不结算、后续阶段无法推进。
	if _has_unresolved_settlement_work():
		_schedule_settlement_pipeline_resume()
	# 回合边界可能在本次管线入口之前被暂缓；只在最外层排空后重试，避免把中间阶段写成play_phase。
	if _sequence_runtime.executing.is_empty() and _pending_conquest_boundary_player_id >= 0 and _conquest_temporary_exit_requested:
		var boundary_player_id: int = _pending_conquest_boundary_player_id
		if _try_capture_conquest_temporary_exit(boundary_player_id):
			_pending_conquest_boundary_player_id = -1
		elif _conquest_temporary_exit_requested:
			_schedule_settlement_pipeline_resume()


## 判断统一结算管线是否仍有必须由延后唤醒补齐的待办；供活跃性保证决定是否重新登记唤醒。
##
## 待选请求与待判定各自拥有明确的“收到响应后重驱管线”入口，等待它们期间由响应路径负责恢复，
## 因此这两种阻塞存在时返回false，避免人类思考期间出现每帧空跑的唤醒。
## 其余队列（技能“然后”步骤、规则续接、装备排队触发、触发管理器的延后派发、开发者调试效果）都只能靠唤醒推进。
func _has_unresolved_settlement_work() -> bool:
	if state == null or state.game_over:
		return false
	if has_pending_card_choice() or has_pending_judgment_request():
		return false
	if not _deferred_skill_settlements.is_empty() or _rule_continuations.has_pending() or not _queued_equipment_triggers.is_empty():
		return true
	# 开发者调试效果只能在管线空闲边界消费，自身不会登记唤醒；
	# 若不计入待办，「入口作废旧唤醒 + 本轮零消费提前返回」就会让它永久滞留（同 :13012 记录的结构性风险）。
	if _get_developer_effects().has_pending():
		return true
	return trigger_manager != null and trigger_manager.has_deferred_dispatches()


## 执行一次有步数预算的结算排空；本函数只由防重入包装器调用，内部可按规则边界提前返回。
func _run_settlement_pipeline_pass() -> void:
	if state == null or state.game_over or not _sequence_runtime.executing.is_empty():
		return
	if has_pending_card_choice():
		return
	# 技能安排的可见结果停留仍是当前结算的一部分；回调完成后会重新调用本入口。
	if game_flow_pacer != null and game_flow_pacer.has_pending_skill_interval():
		return
	# 单次恢复保护计数；正常每轮都会移除至少一条队列记录，达到检查器上限时延后一帧继续而不推进父流程。
	var settlement_step_count: int = 0
	while state != null and not state.game_over and not has_pending_card_choice() and (game_flow_pacer == null or not game_flow_pacer.has_pending_skill_interval()) and settlement_step_count < max_settlement_steps_per_pass:
		settlement_step_count += 1
		# 子序列已经完成自身时机时先恢复它，再回到触发该序列的外层时机剩余处理器。
		if _sequence_runtime.try_resume():
			continue
		# 栈顶父内容等待独立阶段时，只让该阶段自己的输入或子序列驱动；不能排空外层时机。
		if _top_sequence_waits_for_child_phase():
			# 子阶段自己的技能“然后”步骤仍必须由子阶段驱动排空：外层规则续接继续被屏障挡住，
			# 但阶段归属等于当前活动独立阶段的延后条目必须在早退之前消费，否则它们永远排在屏障之后。
			# 只处理“归属等于当前阶段实例号”的条目，-1（父序列遗留）一律不动，因此不改变外层时机顺序。
			var phase_scoped_settlement_drains: int = 0
			while phase_scoped_settlement_drains < maxi(max_phase_scoped_settlement_drains_per_pass, 1):
				# 当前活动独立阶段实例号；空字典表示屏障来自额外弃牌阶段等其它子阶段。
				var active_phase_id: int = int(_active_independent_play_phase.get("phase_id", -1))
				if active_phase_id < 0:
					break
				# 待消费的阶段归属延后条目下标；没有匹配时结束排空。
				var phase_scoped_index: int = _find_phase_scoped_deferred_settlement_index(active_phase_id)
				if phase_scoped_index < 0:
					break
				if not _resume_deferred_skill_settlements(phase_scoped_index):
					break
				phase_scoped_settlement_drains += 1
			if phase_scoped_settlement_drains > 0:
				# 排空后 has_pending_play_interaction() 自然转假，此时必须按与正常出牌阶段完全相同的方式恢复出牌窗口；
				# 这里复用既有的“空闲出牌窗口重建”入口，不新增任何独立阶段专用推进或专用结算队列。
				resume_play_phase_choice()
			# 子阶段自己的AI/窗口驱动必须由这里补齐：本分支是本帧唯一会到达的统一出口，而外层延后条目在屏障期间
			# 已不再阻塞子阶段交互（见 `_has_blocking_deferred_skill_settlement`），若缺少这次补齐，
			# 独立额外出牌阶段会停在“有活动出牌窗口、但没有安排AI动作、也没有阶段切换任务”的状态而永久挂起。
			_ensure_ai_progress_after_resolution()
			# 达到排空上限后仍然残留阶段归属条目，说明某个内容在同阶段内不断重新登记同一步骤；
			# 记录一次可诊断的局部熔断，让这类异常不再表现为无法解释的随机卡死。
			if phase_scoped_settlement_drains >= maxi(max_phase_scoped_settlement_drains_per_pass, 1) and _has_phase_scoped_deferred_settlement(int(_active_independent_play_phase.get("phase_id", -1))):
				_record_settlement_fault("phase_scoped_settlement_drain_limit", {
					"active_independent_play_phase_id":int(_active_independent_play_phase.get("phase_id", -1)),
					"phase_scoped_deferred_settlement_count":_count_phase_scoped_deferred_settlements(int(_active_independent_play_phase.get("phase_id", -1))),
					"drain_count":phase_scoped_settlement_drains,
				})
			return
		# 同一规则时机尚未询问的技能必须先完成，不能让原操作的后半段越过触发顺序。
		_resume_deferred_rule_timing_dispatches()
		if has_pending_card_choice() or state.game_over:
			return
		# 尚有同一时机的其他技能时继续按座次询问；任何通用后半段都不能越过未完成的触发续列。
		if trigger_manager != null and trigger_manager.has_deferred_dispatches():
			if trigger_manager.has_pending_content():
				return
			continue
		# 响应完成后登记的装备触发属于响应子事件，优先于读取响应结果的父卡牌或濒死流程。
		if not _queued_equipment_triggers.is_empty():
			process_next_equipment_trigger()
			if has_pending_card_choice() or state.game_over:
				return
			continue
		# 通用规则续接使用统一后进先出栈，确保最内层被中断操作先恢复。
		if _rule_continuations.has_pending():
			# 当前最内层续接；过关斩将敌人退场与整层换将都是角色生命周期边界，必须让已经登记的技能“然后”步骤先结束。
			var next_rule_continuation: Dictionary = _rule_continuations.peek()
			# 触发续列刚在本轮完成时，仍须经过同一个子技能检查入口；不能直接弹出父序列跳过“然后”。
			if str(next_rule_continuation.get("continuation_type", "")) == "rule_sequence":
				if _sequence_runtime.try_resume():
					continue
				return
			# 开局续接同样等待技能后续，避免首回合越过游戏开始时的延后效果。
			if str(next_rule_continuation.get("continuation_type", "")) in ["conquest_enemy_defeat", "conquest_enemy_replacement", "pre_game_start_complete"]:
				if not _deferred_skill_settlements.is_empty():
					_resume_deferred_skill_settlements()
					continue
			# 原生父分支的材料回收、contentAfter和After仍可因预算让帧；只等待身份，不补发目标或提前完成内容。
			if event_scheduler != null and event_scheduler.is_event_pending(int((next_rule_continuation.get("context", {}) as Dictionary).get("after_native_event_id", -1))):
				return
			_resume_next_rule_continuation()
			continue
		# 技能自行声明的“然后”步骤保持登记顺序，每项之后重新检查触发、装备与通用规则续接。
		if not _deferred_skill_settlements.is_empty():
			_resume_deferred_skill_settlements()
			continue
		# 开发者调试效果排在整条优先级链的最后：只有当前结算完全空闲时才注入一项，
		# 因此它不会插进任何正在进行的时机窗口，也不会改变既有内容的结算顺序。
		# 一次只消费一条并 continue，使「弃牌」等会创建待办选择的效果能让管线在正确位置退出，
		# 且下一条效果必然等到该选择完成后才执行。
		if _get_developer_effects().has_pending():
			_get_developer_effects().resume_next()
			continue
		break
	# 达到单帧保护上限时仍有明确队列，下一帧只继续同一管线；未完成后续绝不交给阶段游标或父牌兼容入口。
	if settlement_step_count >= max_settlement_steps_per_pass and (not _queued_equipment_triggers.is_empty() or _rule_continuations.has_pending() or not _deferred_skill_settlements.is_empty() or _get_developer_effects().has_pending() or (trigger_manager != null and trigger_manager.has_deferred_dispatches())):
		_schedule_settlement_pipeline_resume()
		return
	if state != null and not state.game_over and not has_pending_card_choice() and not has_pending_judgment_request() and not _conquest_replacement_transition_active and (game_flow_pacer == null or not game_flow_pacer.has_pending_skill_interval()):
		if state == null or state.game_over or has_pending_card_choice() or has_pending_judgment_request():
			return
		_resume_interrupted_turn_flow()
		# 阶段恢复可能刚刚完成额外弃牌阶段并暴露新的技能“然后”步骤；延后一帧再次排空，避免后续额外出牌阶段被嵌套询问吞掉。
		if not has_pending_card_choice() and (not _queued_equipment_triggers.is_empty() or _rule_continuations.has_pending() or not _deferred_skill_settlements.is_empty() or _get_developer_effects().has_pending() or (trigger_manager != null and trigger_manager.has_deferred_dispatches())):
			_schedule_settlement_pipeline_resume()


## 派发一个标准阶段的 Before 与 Begin；任一时机取消或中立化时返回 false，由调用方决定跳过或终止阶段。
func _begin_phase_lifecycle(base_name: String, player_id: int, event_data: Dictionary, parent_event_id: int, on_started: Callable = Callable(), on_cancelled: Callable = Callable()) -> bool:
	# 生命周期内容服务；只返回同步开始状态，异步流程使用明确后继，不猜测当前公开阶段。
	var phase_service: RefCounted = PHASE_LIFECYCLE_SERVICE_SCRIPT.new(self)
	return phase_service.begin(base_name, player_id, event_data, parent_event_id, on_started, on_cancelled)


## 派发一个标准阶段的 End 与 After；目录没有对应后缀时自动跳过，不为引擎未定义的时机造名。
## 完成回调只在两个窗口全部子内容结束后调用，替代各阶段重复保存的结束游标。
## instance_scope：阶段实例范围，空串表示该角色唯一的普通同名阶段；技能插入的额外阶段必须传入自己的范围。
func _finish_phase_lifecycle(base_name: String, player_id: int, event_data: Dictionary, parent_event_id: int, on_completed: Callable = Callable(), instance_scope: String = "") -> void:
	# 阶段收尾服务；同名活动实例只允许一个ending序列。
	var phase_service: RefCounted = PHASE_LIFECYCLE_SERVICE_SCRIPT.new(self)
	phase_service.complete(base_name, player_id, event_data, parent_event_id, on_completed, instance_scope)


## 返回指定阶段生命周期是否仍等待主体执行；End或After选择恢复时返回false，防止重复摸牌、弃牌或写入阶段日志。
func _is_phase_lifecycle_body_active(base_name: String, player_id: int) -> bool:
	# 阶段生命周期键；不存在表示阶段未成功开始或已经完整结束。
	var lifecycle_key: String = "%d:%s" % [player_id, base_name]
	if not _started_phase_lifecycles.has(lifecycle_key):
		return false
	# 当前生命周期上下文；旧布尔状态按body处理，保证规则测试与迁移期状态兼容。
	var lifecycle_variant: Variant = _started_phase_lifecycles.get(lifecycle_key)
	if lifecycle_variant is Dictionary:
		return str((lifecycle_variant as Dictionary).get("status", "body")) == "body"
	return true


## 处理玩家判定区的全部延时锦囊；每次只展示并结算一张，完整判定结束后才继续下一张。
func _process_judgment_area(player_id: int) -> void:
	if _judgment_flow_in_progress or state == null or state.game_over or state.current_player_id != player_id or state.current_phase != "judgment":
		return
	_judgment_flow_token += 1
	# 本次判定流程令牌；换回合或重新开局会递增全局值，使已创建计时器只读退出。
	var flow_token: int = _judgment_flow_token
	_judgment_flow_in_progress = true
	_run_judgment_area_sequence(player_id, flow_token)


## 按“后来居上”的判定顺序推进延时锦囊展示、无懈、判定与结果停留；异步选择出现时保留剩余数组等待统一阶段恢复入口继续。
##
## 顺序口径：PlayerState.judgment_area 始终是**置入顺序**（card_movement_service 追加到数组尾，界面因此天然从左到右按置入先后显示），
## 而官方规则要求“进行其中**最后置入**其判定区里的那张延时类锦囊牌的结算”，即后进入判定区的牌先被判定。
## 因此本流程取数组**末项**：数组尾 = 最后置入 = 最先判定，与界面显示顺序互为逆序，两者不可混用。
func _run_judgment_area_sequence(player_id: int, flow_token: int) -> void:
	# 外层判定内容只有一个所有者；展示、无懈、判定与移牌均在同一父步骤等待。
	var resolution: RefCounted = preload("res://scripts/core/judgment_area_resolution_service.gd").new(self)
	resolution.begin(player_id, flow_token)


## 判断判定展示计时器是否仍属于当前回合；失效流程会自行退出且不能推进摸牌阶段。
func _is_judgment_flow_valid(player_id: int, flow_token: int) -> bool:
	return state != null and not state.game_over and flow_token == _judgment_flow_token and state.current_player_id == player_id and state.current_phase == "judgment"


## 结算一张已经进入处理区的延时锦囊；同步判定与异步无懈恢复共用该唯一入口。
func _resolve_delayed_judgment_card(player_id: int, delayed_card: CardInstance, negated: bool) -> void:
	if delayed_card == null or state == null or state.game_over or not state.processing_area.has(delayed_card):
		return
	# 判定玩家状态；无效或死亡角色不再应用跳过标记，原延时锦囊仍正常离开处理区。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive:
		discard_delayed_card(delayed_card)
		return
	# 当前延时锦囊源码；判定条件、伤害与传递规则全部由对应卡牌文件提供。
	var definition: CardDefinition = GameDatabase.get_card_definition(delayed_card.definition_id)
	if definition == null:
		discard_delayed_card(delayed_card)
		return
	definition.resolve_delayed_judgment(self, player_id, delayed_card, negated)


## 将完成判定且不再传递的延时锦囊移入弃牌堆；卡牌文件通过该公开端口结束自身判定流程。
func discard_delayed_card(card: CardInstance) -> void:
	if card == null:
		return
	# 回收内容；完整移牌窗口结束后才归还外层判定。
	var steps: Array[Callable] = [_move_delayed_card_step.bind(card.uid, -1)]
	run_rule_sequence(steps)


## 移动一张处理区延时牌；target_id为负时弃牌，否则传递到指定角色判定区。
func _move_delayed_card_step(sequence: RuleStepSequence, card_uid: int, target_id: int) -> void:
	# 原延时实体；已经被合法效果移动时安全跳过。
	var card: CardInstance = _find_processing_card(card_uid)
	if card == null:
		return
	# 移动服务；所有前后窗口仍挂在原判定内容下。
	var movement: CardMoveResolutionService = CardMoveResolutionService.new(self)
	if target_id < 0:
		# 单独回收历史；该置入弃牌堆不属于弃置手牌费用。
		var discard_event_id: int = _record_runtime_event("cardsDiscard", "card_move", {"card_uids":[card_uid], "from_zone":"processing", "reason":"delayed_judge"}, {}, _current_rule_parent_event_id())
		movement.begin(sequence, card_uid, "discard_pile", -1, "delayed_judge", discard_event_id)
	else:
		movement.begin(sequence, card_uid, "judgment", target_id, "add_judge", _current_rule_parent_event_id())


## 将一张可传递延时锦囊移动给下一名判定区中没有同定义牌的存活角色。
func pass_delayed_card(from_player_id: int, delayed_card: CardInstance) -> void:
	_pass_delayed_card(from_player_id, delayed_card)


## 记录指定玩家跳过当前回合的某阶段；延时锦囊与后续技能共用该稳定规则操作。
func mark_player_phase_skipped(player_id: int, phase_name: String) -> void:
	# 需要跳过阶段的玩家；不存在或已经离场时不写入任何状态。
	var player: PlayerState = state.get_player(player_id)
	if player != null and player.alive and not phase_name.is_empty():
		player.skipped_phases[phase_name] = true


## 将可传递延时锦囊移至下一名合法角色；全场无其他合法目标时回到原角色。
func _pass_delayed_card(from_player_id: int, delayed_card: CardInstance) -> void:
	if delayed_card == null:
		return
	# 延时锦囊定义 ID；同一角色判定区不能放置第二张同定义牌。
	var delayed_definition_id: String = delayed_card.definition_id
	# 玩家可见牌名；通用传递日志从卡牌元数据读取，不硬编码具体延时锦囊。
	var delayed_name: String = str(GameDatabase.get_card(delayed_definition_id).get("original_name", delayed_definition_id))
	# 当前候选玩家；从原角色下家开始循环寻找。
	var candidate: PlayerState = state.get_next_alive_player(from_player_id)
	# 已检查角色数量；最多遍历全部存活角色一次。
	var checked_count: int = 0
	# 存活角色总数；用于限制循环。
	var alive_count: int = state.get_alive_players().size()
	while candidate != null and checked_count < alive_count:
		# 候选判定区是否已有同定义延时锦囊；重复时继续检查下一名角色。
		var has_same_delayed_card: bool = false
		for existing_delayed_card: CardInstance in candidate.judgment_area:
			if existing_delayed_card.definition_id == delayed_definition_id:
				has_same_delayed_card = true
				break
		if not candidate.judgment_area_abolished and not has_same_delayed_card:
			_ensure_card_movement()
			# 传递窗口与父判定共享等待边界。
			var steps: Array[Callable] = [_move_delayed_card_step.bind(delayed_card.uid, candidate.player_id)]
			run_rule_sequence(steps)
			add_log("【%s】移动至%s的判定区。" % [delayed_name, format_player_state_log_name(candidate)])
			return
		candidate = state.get_next_alive_player(candidate.player_id)
		checked_count += 1
	# 所有角色均不是合法目标时，延时锦囊回到原角色判定区，而不是进入弃牌堆。
	var original_player: PlayerState = state.get_player(from_player_id)
	if original_player != null and original_player.alive and not original_player.judgment_area_abolished:
		_ensure_card_movement()
		# 回到本人也只传递一次，本阶段已处理集合禁止再次判定。
		var steps: Array[Callable] = [_move_delayed_card_step.bind(delayed_card.uid, original_player.player_id)]
		run_rule_sequence(steps)
		add_log("没有其他合法目标，【%s】回到%s的判定区。" % [delayed_name, format_player_state_log_name(original_player)])
	else:
		discard_delayed_card(delayed_card)


## 标记活动卡牌的当前目标已经完成并继续下一目标；没有活动上下文时兼容旧单目标调用并直接收尾。
func _complete_active_card_target(parent_card_uid: int) -> void:
	_card_use_resolution_service._complete_active_card_target(parent_card_uid)


## 返回当前使用牌保存的虚拟扩展存储副本；实体牌或已完成牌效返回空字典，调用方不得修改核心上下文。
func get_card_virtual_storage(card_uid: int) -> Dictionary:
	return _card_use_resolution_service.get_card_virtual_storage(card_uid)


## 开始一名目标的牌效生命周期；同时为【杀】派发 shaBefore 与 shaBegin，任一取消都会产生对应取消时机。
func _begin_card_target_lifecycle(card_uid: int, target_id: int, parent_event_id: int) -> bool:
	return _card_use_resolution_service._begin_card_target_lifecycle(card_uid, target_id, parent_event_id)


## 完成一名目标的牌效生命周期；异步和同步路径共用标记，确保 useCardToEnd、After 与 shaEnd、After 只派发一次。
func _finish_card_target_lifecycle(card_uid: int, target_id: int, parent_event_id: int) -> void:
	_card_use_resolution_service._finish_card_target_lifecycle(card_uid, target_id, parent_event_id)


## 等待前一窗口后派发下一窗口；只读规则数据与稳定ID，不保存实体卡牌引用。
func _emit_card_lifecycle_step(sequence: RuleStepSequence, timing_name: String) -> void:
	_card_use_resolution_service._emit_card_lifecycle_step(sequence, timing_name)


## 从无懈可击未抵消的当前目标重新进入效果；恢复键保证本次不会再次创建相同目标的无懈询问。
func _resume_active_card_target(parent_card_uid: int) -> void:
	_card_use_resolution_service._resume_active_card_target(parent_card_uid)


## 按配置 ID 返回玩家当前装备实体；可选装备触发使用实体 UID 防止等待期间替换装备后误发动。
func _get_equipment_card_by_definition(player_id: int, definition_id: String) -> CardInstance:
	return _card_use_resolution_service._get_equipment_card_by_definition(player_id, definition_id)


## 创建一张虚拟牌并使用；单材料转化继承材料花色点数，多材料转化按材料聚合花色与颜色。
## 可选规则覆写只表达技能的距离、次数或目标上限修正，材料真实花色与颜色由本入口强制写入并参与最终目标校验。
func execute_virtual_card_use(actor_id: int, virtual_card_definition_id: String, material_card_uids: Array[int], target_ids: Array[int], log_message: String, rule_overrides: Dictionary = {}, virtual_storage: Dictionary = {}) -> bool:
	return _card_use_resolution_service.execute_virtual_card_use(actor_id, virtual_card_definition_id, material_card_uids, target_ids, log_message, rule_overrides, virtual_storage)


## 使用一张没有实体材料的虚拟牌；用于以体力等非牌资源为费用的“视为使用”技能，virtual_storage可携带连续结算稳定标签。
func execute_cardless_virtual_card_use(actor_id: int, virtual_card_definition_id: String, target_ids: Array[int], log_message: String = "", rule_overrides: Dictionary = {}, virtual_storage: Dictionary = {}) -> bool:
	return _card_use_resolution_service.execute_cardless_virtual_card_use(actor_id, virtual_card_definition_id, target_ids, log_message, rule_overrides, virtual_storage)


## 把位于摸牌堆或弃牌堆的实体牌作为一次**真实用牌**结算。
##
## 【为什么必须新建】既有两条通路都不合格：
## ① `_equip_conquest_enemy_from_piles` 是私有函数（技能不可调用）且直接 `equip_from_processing`，
##    完全绕过 useCard 时机、次数上限与目标校验；
## ② 两个虚拟牌入口只接受「虚拟牌定义」，无法使用牌堆里已经存在的**实体牌**。
##
## 【执行顺序】与普通出牌同源：权威定位 → 区域校验 → 目标归一化 → 合法性复核 → 统一移牌进处理区 → 完整用牌管线。
## 因此 `useCard*` 时机、出牌阶段次数上限、距离与目标存活校验全部照常生效；
## 牌进入处理区后由卡牌自身的 `resolve` 决定最终去向（装备牌会调用 `equip_from_processing`）。
##
## 【限制】只接受**牌堆两个区域**中的牌：本端口的用途是「使用牌堆里的牌」，
## 手牌、装备区、判定区的牌各自有既有通路，混用会让「这张牌到底从哪来」变得不可追溯。
## 返回true表示请求已受理；处理区移动和原生用牌子树由父步骤等待，提交前再次复核原角色与目标。
func execute_pile_card_use(actor_id: int, card_uid: int, target_ids: Array[int], rule_overrides: Dictionary = {}, virtual_storage: Dictionary = {}) -> bool:
	return _card_use_resolution_service.execute_pile_card_use(actor_id, card_uid, target_ids, rule_overrides, virtual_storage)


## 随机使用摸牌堆中的一张装备牌；没有装备牌时返回 false 且不消耗随机数。
##
## 【随机源】候选下标必须经 `pick_random_candidate_index` 取得并写入 `random_history`，
## 否则回放与联机对局无法复现同一张被使用的牌（本项目禁止在规则层直接调用 `randi()`）。
## 【目标】装备牌的目标模式固定为 `self`，因此目标数组恒为使用者本人。
func use_random_equipment_card_from_draw_pile(player_id: int, reason: String = "use_random_pile_equipment") -> bool:
	return _card_use_resolution_service.use_random_equipment_card_from_draw_pile(player_id, reason)


## 按 UID 查找玩家可作为转化材料的当前拥有牌；支持普通手牌、木牛“粮”与已装备牌。
func _find_owned_virtual_material(player_id: int, card_uid: int) -> CardInstance:
	return _card_use_resolution_service._find_owned_virtual_material(player_id, card_uid)


## 执行已通过合法性校验的出牌动作。
## presentation_faces 为“有实体材料的转化牌”逐张材料的展示牌面数据；空数组表示绘制逻辑牌本身（真实牌与无材料视为使用）。
func _execute_card_use(actor_id: int, card: CardInstance, target_ids: Array[int], material_card_uids: Array[int] = [], virtual_proxy: bool = false, requested_target_ids: Array[int] = [], virtual_storage: Dictionary = {}, presentation_faces: Array[Dictionary] = [], materials_already_moved: bool = false) -> void:
	_card_use_resolution_service._execute_card_use(actor_id, card, target_ids, material_card_uids, virtual_proxy, requested_target_ids, virtual_storage, presentation_faces, materials_already_moved)


## 在牌进入处理区并完成声明后派发 useCardBefore 与 useCardBegin；取消会保留材料收尾但跳过后续牌效。
func _card_use_step_begin_lifecycle(event: GameEvent, _scheduler: EventScheduler) -> void:
	_card_use_resolution_service._card_use_step_begin_lifecycle(event, _scheduler)


## 执行一个真实使用牌时机并把触发器修改写回 CardUseEvent 的共享可序列化上下文。
func _execute_card_use_timing_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	_card_use_resolution_service._execute_card_use_timing_event(event, _scheduler)


## 派发使用牌修改窗口并保留原对象；结果步骤等待同一时机的全部触发器结束。
## 等待窗口必须在派发前登记：同步技能在派发过程中就会写入修改参数，只有此时窗口已可
## 从当前序列查到，这些写入才能同步落到事件数据，而不被随后的结果提交用派发前快照覆盖。
func _dispatch_card_rule_timing(sequence: RuleStepSequence, rule_event: RuleEvent) -> void:
	_card_use_resolution_service._dispatch_card_rule_timing(sequence, rule_event)


## 提交异步修改窗口的最终结果；只修改仍存在的用牌上下文与运行时事件。
func _apply_card_rule_timing(sequence: RuleStepSequence, card_uid: int, target_id: int, event_id: int) -> void:
	_card_use_resolution_service._apply_card_rule_timing(sequence, card_uid, target_id, event_id)


## 执行牌效主体；新建规则序列会先于下一个父内容步骤完成。
func _resolve_card_content_sequence(sequence: RuleStepSequence, event: GameEvent) -> void:
	_card_use_resolution_service._resolve_card_content_sequence(sequence, event)


## 子牌效序列完成后提交content结果、目标生命周期及父事件暂停释放。
func _finish_card_content_sequence(sequence: RuleStepSequence, event: GameEvent) -> void:
	_card_use_resolution_service._finish_card_content_sequence(sequence, event)


## 所有牌效、目标After及其子技能都完成后释放content子事件。
func _release_card_content_sequence(_sequence: RuleStepSequence, pause_token_id: int) -> void:
	_card_use_resolution_service._release_card_content_sequence(_sequence, pause_token_id)


## 在全部目标内容和 contentAfter 完成后派发 useCardEnd 与 useCardAfter；被取消的整牌改派 useCardCancelled。
func _card_use_step_finish_lifecycle(event: GameEvent, _scheduler: EventScheduler) -> void:
	_card_use_resolution_service._card_use_step_finish_lifecycle(event, _scheduler)


## 返回当前使用牌是否对指定目标具有 directHit；响应与无懈查询只读该标记，不修改事件游标。
func is_card_target_direct_hit(card_uid: int, target_id: int) -> bool:
	return _card_use_resolution_service.is_card_target_direct_hit(card_uid, target_id)


## 返回指定响应者是否被父使用牌的直击集合禁止响应；父牌UID缺失时保持普通响应规则。
func is_response_blocked_by_direct_hit(responder_id: int, context: Dictionary) -> bool:
	return _card_use_resolution_service.is_response_blocked_by_direct_hit(responder_id, context)


## 执行铁索连环等允许重铸的牌：弃置该牌并摸一张牌。
func _execute_recast(actor_id: int, card_uid: int) -> bool:
	# 重铸玩家状态；必须处于自己的出牌阶段。
	var actor: PlayerState = state.get_player(actor_id)
	if state.current_phase != "play" or actor == null:
		return _reject("当前不能重铸。")
	# 被重铸手牌；不存在时拒绝。
	var card: CardInstance = actor.find_hand_card(card_uid)
	if card == null:
		return _reject("重铸牌不在手牌中。")
	# 卡牌定义；只有 recast 标记为 true 的牌可重铸。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	if not bool(definition.get("recast", false)):
		return _reject("该卡牌不能重铸。")
	recast_hand_card(actor_id, card_uid)
	return true


## 令指定角色重铸一张普通手牌；技能可重铸任意手牌，卡牌自身主动重铸仍由 _execute_recast 预先检查 recast 元数据。
func recast_hand_card(player_id: int, card_uid: int) -> RefCounted:
	# 单张重铸包装；显式构造类型化数组，避免无类型字面量在类型化参数上产生隐式转换。
	var card_uids: Array[int] = [card_uid]
	return _recast_hand_cards_common(player_id, card_uids, true)


## 令指定角色一次重铸多张普通手牌：先把全部牌置入弃牌堆，再按实际重铸张数一次性补摸等量的牌。
## 与逐张调用 recast_hand_card 的差别有两点：补摸是一次等量完成；日志只写一条“重铸了N张牌”。
## 返回实际完成重铸的张数；无效角色或不在手牌中的项被跳过，全部无效时返回0。技能据此判断“本次重铸是否真的发生”。
func recast_hand_cards(player_id: int, card_uids: Array[int]) -> RefCounted:
	return _recast_hand_cards_common(player_id, card_uids, false)


## 重铸的统一实现；single_card_log 为 true 时保持单张重铸既有的日志文本、返回值与补摸语义逐字不变。
## 参数 card_uids 允许重复：同一实体在第一次移动后已不再是手牌，重复项自然被跳过，不会重复补摸。
func _recast_hand_cards_common(player_id: int, card_uids: Array[int], single_card_log: bool) -> RefCounted:
	# 独立重铸内容；实际移牌和统一补摸由同一服务持有，不保留手工恢复类型。
	var resolution: RefCounted = preload("res://scripts/core/recast_resolution_service.gd").new(self)
	resolution.begin(player_id, card_uids, single_card_log)
	return resolution


## 结束出牌阶段；超过手牌上限时由当前角色自主选择足量手牌弃置。
func _end_play_phase(player_id: int, complete_use_phase: bool = true, hide_controls_during_transition: bool = false) -> void:
	if state.current_player_id != player_id or state.current_phase != "play":
		_reject("当前不能结束出牌阶段。")
		return
	_ai_drive_token += 1
	if complete_use_phase and _started_phase_lifecycles.has("%d:phaseUse" % player_id):
		_finish_phase_lifecycle("phaseUse", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_end_play_phase").bind(player_id, false, hide_controls_during_transition))
		return
	# 跳过阶段不应在流程延时内继续以 play 快照呈现，否则本地手牌与结束回合按钮会短暂闪现。
	var transition_phase: String = "play"
	if hide_controls_during_transition:
		state.current_phase = "play_skipped"
		transition_phase = "play_skipped"
	# 等待中的额外出牌阶段；当前阶段必须先完整结束，再重新建立独立的 phaseUse 生命周期与出牌请求。
	var pending_extra_play_phases: int = int(_extra_play_phase_counts.get(player_id, 0))
	if pending_extra_play_phases > 0:
		_consume_extra_play_phase(player_id)
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_start_extra_play_phase").bind(player_id))
		return
	# 独立出牌阶段没有额外阶段排队时直接恢复原回合；不能进入阶段角色自己的弃牌或结束阶段。
	if int(_active_independent_play_phase.get("player_id", -1)) == player_id and _active_extra_play_phase_context.is_empty():
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_complete_active_independent_play_phase"))
		return
	# 当前出牌阶段的稳定后继；额外阶段优先使用自身上下文，转换后的主要阶段使用原阶段队列后继。
	var return_point: String = ""
	if int(_active_extra_play_phase_context.get("player_id", -1)) == player_id:
		return_point = str(_active_extra_play_phase_context.get("return_point", ""))
	elif int(_active_converted_play_phase_context.get("player_id", -1)) == player_id:
		return_point = str(_active_converted_play_phase_context.get("return_point", ""))
	_active_extra_play_phase_context.clear()
	_active_converted_play_phase_context.clear()
	_extra_play_phase_returns_to_finish.erase(player_id)
	# 判定阶段转换出的出牌阶段结束后进入原摸牌阶段槽位；该槽位若同样被转换，会再次建立普通出牌阶段。
	if return_point == "draw":
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_enter_draw_phase").bind(player_id))
		return
	# 摸牌阶段转换出的出牌阶段结束后进入原正常出牌阶段；连续play到play仍是两个独立普通阶段。
	if return_point == "play":
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_enter_play_phase").bind(player_id))
		return
	# 弃牌阶段内获得的额外出牌阶段执行完毕后直接进入结束阶段，不重复弃牌。
	if return_point == "finish":
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_enter_finish_phase").bind(player_id))
		return
	# 回合结束时插入的额外出牌阶段完成后直接完成已经派发过phaseEnd的回合尾部，不重复结束阶段时机。
	if return_point == "turn_complete":
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_complete_finish_turn").bind(player_id))
		return
	# 独立阶段内追加的额外出牌阶段全部结束后恢复创建它的原回合，不进入阶段角色的普通弃牌阶段。
	if return_point == "independent_complete":
		_schedule_phase_transition(player_id, transition_phase, Callable(self, "_complete_active_independent_play_phase"))
		return
	_schedule_phase_transition(player_id, transition_phase, Callable(self, "_enter_discard_phase").bind(player_id))


## 进入弃牌阶段并在需要时创建强制选牌请求；无需弃牌时仍保留一个阶段间隔再进入结束阶段。
func _enter_discard_phase(player_id: int, change_completed: bool = false) -> void:
	if _is_main_phase_converted_to_play(player_id, "discard"):
		_start_converted_main_phase_as_play(player_id, "discard", "finish")
		return
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":"play", "to_phase":"discard"}, _current_turn_event_id, Callable(self, "_enter_discard_phase").bind(player_id, true))
		return
	state.current_phase = "discard"
	state.phase_index = 4
	_record_runtime_event("phaseDiscard", "phase", {"player_id":player_id})
	# 永久跳过弃牌阶段机缘；通过统一跳过入口派发Skipped时机并安排唯一的结束阶段后继。
	if has_acquired_opportunity_permanent_phase_skip(player_id, "discard"):
		skip_current_main_phase(player_id, "discard", "opportunity_permanent_skip")
		return
	# 提前标记跳过时不创建阶段实例，等 Skipped 子内容全部完成后才交接。
	var player: PlayerState = state.get_player(player_id)
	if player != null and bool(player.skipped_phases.get("discard", false)):
		_run_phase_notification("phaseDiscardSkipped", player_id, {"turn_number":state.turn_number}, Callable(self, "_finish_turn").bind(player_id))
		return
	_begin_phase_lifecycle("phaseDiscard", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_continue_turn_after_discard_phase_begin").bind(player_id), Callable(self, "_finish_turn").bind(player_id))


## 完成弃牌阶段主体；Begin选择或阶段结束时机恢复后均从此入口安全续接，不会重复创建强制弃牌请求。
func _continue_turn_after_discard_phase_begin(player_id: int) -> void:
	if state == null or state.game_over or has_pending_card_choice() or state.current_player_id != player_id or state.current_phase != "discard":
		return
	# 当前弃牌阶段生命周期键；只有仍处于Begin之后的活动生命周期才执行手牌上限计算。
	var lifecycle_key: String = "%d:%s" % [player_id, "phaseDiscard"]
	if not _started_phase_lifecycles.has(lifecycle_key):
		_finish_turn(player_id)
		return
	# End或After选择恢复时阶段主体已经完成，只需让_finish_turn继续生命周期游标并安排后继。
	if not _is_phase_lifecycle_body_active("phaseDiscard", player_id):
		_finish_turn(player_id)
		return
	# 当前玩家状态；弃牌候选只来自其手牌区。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive:
		_advance_after_current_player_death(player_id)
		return
	# 阶段主体已扣除不计入上限的牌并等待数量修正，不能在此覆盖修改结果。
	var discard_count: int = PHASE_LIFECYCLE_SERVICE_SCRIPT.discard_count_for(_started_phase_lifecycles, player)
	if discard_count > 0:
		# 自身手牌候选；选择者就是牌的所有者，因此全部展示正面。
		var candidates: Array[Dictionary] = _build_player_zone_candidates(player_id, player_id, true, false, false)
		# 弃牌阶段恢复上下文；延迟提交后按 UID 弃置并完成回合。
		var context: Dictionary = {"kind":"discard_phase", "player_id":player_id, "discard_count":discard_count}
		# 选择结果；AI 也先获得同一请求，再从合法动作中提交指定数量的牌。
		var selected_uids: Array[int] = request_card_choice(player_id, "弃牌阶段", "请选择%d张手牌弃置" % discard_count, candidates, discard_count, discard_count, false, context)
		if has_pending_card_choice():
			return
		_continue_discard_phase_choice(context, selected_uids)
		return
	_finish_turn(player_id)


## 为当前回合角色开始一个独立的额外出牌阶段；阶段次数、【杀】次数与技能阶段计数都从新阶段重新计算。
func _start_extra_play_phase(player_id: int, change_completed: bool = false) -> void:
	# 额外阶段角色；角色在阶段交界死亡时不再继续行动，统一交给死亡后的回合转交入口。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive:
		_advance_after_current_player_death(player_id)
		return
	# 来源阶段；普通出牌阶段追加时为play，弃牌阶段插入时为discard。
	var previous_phase: String = state.current_phase
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":previous_phase, "to_phase":"play", "extra_phase":true}, _current_turn_event_id, Callable(self, "_start_extra_play_phase").bind(player_id, true))
		return
	state.current_phase = "play"
	state.phase_index = 3
	# 【杀】的基础限制按出牌阶段计算；额外出牌阶段必须恢复为0，不能沿用本回合前一阶段的次数。
	player.slash_count = 0
	# 阶段限次牌使用历史；额外阶段必须从空历史开始，回合级【酒】与完整用牌记录仍保留在 card_use_history。
	player.play_phase_card_use_history.clear()
	player.play_phase_card_use_limit_exempt_history.clear()
	# 排队额外出牌阶段是新的阶段实例；唯一的阶段重置入口负责清空轮回节额度并颁发实例号。
	_note_play_phase_entered(player_id)
	_record_runtime_event("phaseUse", "phase", {"player_id":player_id, "extra_phase":true}, {}, _current_turn_event_id)
	_begin_phase_lifecycle("phaseUse", player_id, {"turn_number":state.turn_number, "extra_phase":true}, _current_turn_event_id, Callable(self, "_resume_play_phase_body").bind(player_id), Callable(self, "_end_play_phase").bind(player_id, false))


## 恢复玩家提交的弃牌阶段选择；全部 UID 校验成功后结束当前回合。
func _continue_discard_phase_choice(context: Dictionary, selected_uids: Array[int]) -> void:
	# 弃牌角色 ID；必须与创建请求时的当前回合角色一致。
	var player_id: int = int(context.get("player_id", -1))
	# 弃牌角色状态；用于记录永久语义日志。
	var player: PlayerState = state.get_player(player_id)
	if player == null:
		return
	# 原回合与武将身份；弃牌After插入回合或换将后不能结束错误的阶段。
	var turn_number: int = state.turn_number
	# 原角色代次；提交后后续只属于此角色。
	var generation: int = player.character_generation
	run_rule_sequence([
		func(sequence: RuleStepSequence) -> void: sequence.effect_result = begin_discard_cards(player_id, selected_uids, ["hand"], player_id, "discard_phase"),
		func(_sequence: RuleStepSequence) -> void:
			# 恢复后的角色；阶段收尾需要同一回合仍在弃牌阶段。
			var current_player: PlayerState = state.get_player(player_id)
			if current_player == null or current_player.character_generation != generation or state.turn_number != turn_number or state.current_player_id != player_id or state.current_phase != "discard":
				return
			add_log("%s在弃牌阶段完成弃置。" % format_player_log_name(player_id))
			_finish_turn(player_id),
	])



## 完成当前阶段后安排进入结束阶段；所有来源共用该入口，避免同步连跑多个阶段。
func _finish_turn(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id:
		return
	# 弃牌阶段先完整完成End与After；任一完成时机产生选择时保留生命周期游标等待恢复。
	if state.current_phase == "discard" and _started_phase_lifecycles.has("%d:phaseDiscard" % player_id):
		_finish_phase_lifecycle("phaseDiscard", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_finish_turn").bind(player_id))
		return
	var pending_extra_play_phases: int = int(_extra_play_phase_counts.get(player_id, 0))
	if state.current_phase == "discard" and pending_extra_play_phases > 0:
		_consume_extra_play_phase(player_id)
		_schedule_phase_transition(player_id, state.current_phase, Callable(self, "_start_extra_play_phase").bind(player_id))
		return
	_schedule_phase_transition(player_id, state.current_phase, Callable(self, "_enter_finish_phase").bind(player_id))


## 进入结束阶段并派发完整结束时机；异步技能选择完成后从唯一尾部入口继续。
func _enter_finish_phase(player_id: int, change_completed: bool = false) -> void:
	# 进入函数前的阶段；只有实际进入过弃牌阶段才派发其 End 与 After，翻面跳回合不会伪造弃牌结束。
	var previous_phase: String = state.current_phase
	if previous_phase == "discard" and _started_phase_lifecycles.has("%d:phaseDiscard" % player_id):
		_finish_phase_lifecycle("phaseDiscard", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_enter_finish_phase").bind(player_id))
		return
	if not change_completed:
		_change_phase_then("phaseChange", player_id, player_id, player_id, {"from_phase":previous_phase, "to_phase":"finish"}, _current_turn_event_id, Callable(self, "_enter_finish_phase").bind(player_id, true))
		return
	state.current_phase = "finish"
	state.phase_index = 5
	_record_runtime_event("phaseJieshu", "phase", {"player_id":player_id})
	_begin_phase_lifecycle("phaseJieshu", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_run_finish_phase_body").bind(player_id), Callable(self, "_run_finish_phase_tail").bind(player_id))


## 结束阶段主体窗口完全结束后才派发End与After。
func _run_finish_phase_body(player_id: int) -> void:
	_run_phase_notification("phaseJieshu", player_id, {"turn_number":state.turn_number}, Callable(self, "_finish_phase_lifecycle").bind("phaseJieshu", player_id, {"turn_number":state.turn_number}, _current_turn_event_id, Callable(self, "_run_finish_phase_tail").bind(player_id)))


## 完整结束阶段之后才发布回合结束窗口；旧兼容事件也各占一个等待步骤。
func _run_finish_phase_tail(player_id: int) -> void:
	_record_runtime_event("phaseEnd", "phase", {"player_id":player_id})
	_run_phase_notification("phaseEnd", player_id, {"turn_number":state.turn_number}, Callable(self, "_run_phase_notification").bind("phase_finish", player_id, {}, Callable(self, "_finish_phase_triggers_completed").bind(player_id)))


## 独立插入阶段仍使用其正式完成接口；普通窗口无需额外恢复标记。
func _finish_phase_triggers_completed(player_id: int) -> void:
	_continue_after_finish_phase_triggers(player_id)


## 在phaseEnd技能全部恢复后选择额外出牌阶段或正常回合尾部；phaseEnd只派发一次。
func _continue_after_finish_phase_triggers(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id or has_pending_card_choice():
		return
	# 回合结束时登记的额外出牌阶段先执行；其活动上下文会在结束后直接调用_complete_finish_turn。
	if int(_extra_play_phase_counts.get(player_id, 0)) > 0:
		_consume_extra_play_phase(player_id)
		_schedule_phase_transition(player_id, state.current_phase, Callable(self, "_start_extra_play_phase").bind(player_id))
		return
	_complete_finish_turn(player_id)


## 完成已经派发过 phaseEnd 的回合尾部；结束阶段异步技能恢复时只进入本函数，避免重复触发结束时机。
func _complete_finish_turn(player_id: int) -> void:
	# 回合尾部可能从额外出牌阶段返回；恢复结束阶段展示语义，后续节奏守卫才能稳定进入下一回合。
	state.current_phase = "finish"
	state.phase_index = 5
	# 本回合主要阶段转换在结束阶段后失效；下一回合即使属于同一角色也必须重新由技能建立。
	_main_phase_play_conversions.erase(player_id)
	if int(_active_converted_play_phase_context.get("player_id", -1)) == player_id:
		_active_converted_play_phase_context.clear()
	# 清理在本回合开始时已经锁定到期的手牌视为效果；本入口只服务真正进入六阶段的回合，翻面跳过的回合不经过这里。
	_expire_hand_view_as_effects_for_turn(player_id)
	# 通知全部卡牌定义清理其回合持续状态；控制器不识别具体卡牌变量。
	_notify_card_definitions_turn_ended(player_id, false)
	# 回合操控到期：被操控者的本回合到此结束，登记必须自动清除（不依赖任何调用方显式撤销）。
	# 匹配条件为“登记时的回合角色 + 回合号”同时成立，因此无关角色的回合结束不会误清除别的登记；
	# 翻面被跳过的回合不派发 phaseAfter，其登记改由下一个真实回合结束清除（跳过回合不存在回合结束语义）。
	_clear_turn_input_delegation(player_id, player_id, state.turn_number)
	# 回合域「不可响应」到期：登记时记下的是「登记时所在回合的角色 + 回合号」，
	# 因此只有登记回合真正结束才清除，翻面被跳过的回合不经过本入口，其登记由下一个真实回合结束清除。
	clear_response_blocked_for_turn(player_id, state.turn_number)
	# 回合域手牌上限加成到期；「±N直到回合结束」的窗口随本回合结束关闭。
	# 必须逐个角色清零：加成可能登记在**非当前回合角色**身上（例如在别人回合里触发的缺陷效果）。
	for bonus_player: PlayerState in state.players:
		if bonus_player != null and bonus_player.turn_hand_limit_bonus != 0:
			clear_turn_hand_limit_bonus(bonus_player.player_id, "turn_end")
	_record_runtime_event("phaseAfter", "phase", {"player_id":player_id})
	_run_phase_notification("phaseAfter", player_id, {"turn_number":state.turn_number}, Callable(self, "_continue_after_phase_after").bind(player_id))


## 在 phaseAfter 的全部技能与异步结果结束后计算轮末边界并安排下一回合；该入口不会重复发布回合结束时机。
func _continue_after_phase_after(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id:
		return
	_check_game_over()
	if state.game_over:
		return
	# 本轮首名在场座次；一号位死亡或离场时顺延，用于判断普通轮转是否已经回到轮锚点。
	var round_anchor_player: PlayerState = null
	for candidate_player: PlayerState in state.players:
		if candidate_player != null and candidate_player.alive and not candidate_player.out_of_game:
			round_anchor_player = candidate_player
			break
	# 当前正常下家；交换座位后直接读取新数组顺序，因此机缘换位会立即改变下一回合角色。
	var normal_next_player: PlayerState = state.get_next_alive_player(player_id)
	# 普通轮末边界；额外回合不会重复触发轮末机缘保底。
	var is_round_boundary: bool = not _turn_order.is_extra and round_anchor_player != null and normal_next_player != null and normal_next_player.player_id == round_anchor_player.player_id
	if is_round_boundary:
		# 轮末边界统一交给步骤序列：roundEnd 时机 → “直到本轮结束”恢复 → 轮末机缘。
		# 该分支原有的嵌套结算屏障延后语义保持不变，只是延后恢复后从 roundEnd 步骤重新进入。
		if _has_nested_settlement_barrier():
			_defer_rule_continuation("round_end_restore", {"finished_player_id":player_id})
			return
		_begin_round_end_boundary(player_id)
		return
	_schedule_phase_transition(player_id, "finish", Callable(self, "_start_queued_or_normal_turn").bind(player_id))


## 进入真实轮末边界：先派发 roundEnd 时机，再恢复“直到本轮结束”的离场角色，最后进入轮末机缘。
## 三个步骤共享同一条可暂停序列，因此 roundEnd 处理者创建选择时，后续恢复与机缘都会等待其结算完成且只执行一次。
func _begin_round_end_boundary(finished_player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != finished_player_id:
		return
	var steps: Array[Callable] = [_emit_round_end_timing, _restore_round_limited_players, _complete_round_end_boundary]
	run_rule_sequence(steps, {"finished_player_id":finished_player_id})


## 轮末第一步：派发 roundEnd 标准时机；事件数据固定携带结束轮数与结束回合角色，供内容层独立使用。
## 此时 state.round_number 尚未递增（递增发生在下一回合的 _start_turn），因此该值就是刚刚结束的那一轮。
func _emit_round_end_timing(sequence: RuleStepSequence) -> void:
	# 本次轮末的结束角色；等待期间一旦换人结束回合，旧序列不再继续派发。
	var finished_player_id: int = int(sequence.context.get("finished_player_id", -1))
	if state == null or state.game_over or state.current_player_id != finished_player_id:
		sequence.finish()
		return
	sequence.wait_for_timing(emit_sequence_timing(sequence, "roundEnd", finished_player_id, finished_player_id, finished_player_id, {
		"round_number":state.round_number,
		"finished_player_id":finished_player_id,
		"turn_number":state.turn_number,
	}))


## 轮末第二步：恢复全部“直到本轮结束”的限时离场角色；恢复过程若产生嵌套结算屏障则改用轮末后恢复类型续接。
func _restore_round_limited_players(sequence: RuleStepSequence) -> void:
	# 本次轮末的结束角色；与第一步保持同一守卫，避免过期序列改动座次。
	var finished_player_id: int = int(sequence.context.get("finished_player_id", -1))
	if state == null or state.game_over or state.current_player_id != finished_player_id:
		sequence.finish()
		return
	# “直到本轮结束”的角色在轮末机缘和下一轮下家计算之前返回，确保恢复后的完整座次参与后续模式规则。
	_restore_round_limited_out_of_game_players(state.round_number + 1)
	if _has_nested_settlement_barrier():
		_defer_rule_continuation("round_end_after_restore", {"finished_player_id":finished_player_id})
		sequence.finish()
		return


## 轮末第三步：离场角色全部恢复后触发轮末机缘，并按恢复后的座次安排下一回合。
func _complete_round_end_boundary(sequence: RuleStepSequence) -> void:
	_continue_round_end_after_restore(int(sequence.context.get("finished_player_id", -1)))


## 轮末限时离场角色全部返回后触发轮末机缘与轮末阿哈时刻补触发，并按恢复后的座次进入下一轮。
## 两个环节的先后顺序与回合开始前完全一致：机缘在前、阿哈时刻在后，因此同一套触发口径在两处保持同构。
## 本入口也是“轮末机缘结算完毕”的恢复出口（continue_after_opportunity 的 round_end 分支会回到这里）：
## 此时机缘的轮次额度已被占用，因此第二次进入只会继续尝试阿哈时刻保底，不会重复触发机缘。
func _continue_round_end_after_restore(finished_player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != finished_player_id:
		return
	if opportunity_system != null and opportunity_system.try_trigger_at_round_end(finished_player_id):
		return
	# 整轮所有普通回合开始前的检定都没有通过时，本轮阿哈时刻额度在轮末兜底使用；
	# 该分支与机缘同样是「每轮必定触发一次」的保底，演出结束后经 continue_after_round_end_ahha_moment 回到本流程。
	if ahha_moment_system != null and ahha_moment_system.try_trigger_at_round_end(finished_player_id):
		return
	_schedule_phase_transition(finished_player_id, "finish", Callable(self, "_start_queued_or_normal_turn").bind(finished_player_id))


## 在轮末补触发的阿哈时刻全部演出结束后恢复轮末流程；与机缘轮末恢复使用同一收尾动作。
## 只接受仍停在轮末结束阶段的原回合角色：演出期间的换人、终局或阶段推进都会让本回调过期并被丢弃。
func continue_after_round_end_ahha_moment(finished_player_id: int) -> void:
	if state == null or state.game_over:
		return
	if state.current_player_id != finished_player_id or state.current_phase != "finish":
		return
	_schedule_phase_transition(finished_player_id, "finish", Callable(self, "_start_queued_or_normal_turn").bind(finished_player_id))


## 在回合结束后优先执行额外回合，并在全部额外回合完成后恢复原本的正常下家。
func _start_queued_or_normal_turn(finished_player_id: int) -> void:
	# 先提交队列状态，再进入可能同步触发下一回合的流程。
	var transition: Dictionary = _turn_order.advance(state, finished_player_id)
	if transition.is_empty():
		return
	if transition.has("starts_new_round"):
		_continue_turn_start_prelude(int(transition.player_id), bool(transition.starts_new_round), false, true)
	else:
		_start_turn(int(transition.player_id))


## 机缘前奏只在有效额外回合真正接管时暂停；无可用名额时由调用方直接建立原回合。
func _resume_pending_turn_after_extra_turns(pending_player_id: int, starts_new_round: bool) -> bool:
	# -1 表示无需等待，不为失效名额留下恢复点。
	var extra_id: int = _turn_order.interrupt_prelude(state, pending_player_id, starts_new_round)
	if extra_id < 0:
		return false
	_start_turn(extra_id)
	return true


## 在机缘全体选择与逆时针效果全部完成后恢复原有权威流程；组件不保存Callable或调用控制器私有游标。
func continue_after_opportunity(resume_kind: String, context: Dictionary) -> void:
	if state == null or state.game_over:
		return
	if resume_kind == "before_turn_start":
		# 回合开始前机缘的原定角色；该角色的回合事实尚未建立，此处才真正开始其回合。
		var pending_player_id: int = int(context.get("player_id", -1))
		if pending_player_id < 0:
			return
		# 机缘效果可能已经令该角色死亡或离场；此时不再开始其回合，直接按上一名角色的正常下家继续。
		var pending_player: PlayerState = state.get_player(pending_player_id)
		if pending_player == null or not pending_player.alive or pending_player.out_of_game:
			_start_queued_or_normal_turn(state.current_player_id)
			return
		# 机缘期间获得的额外回合在回合开始前立即执行；全部完成后才建立原定角色的回合事实。
		var starts_new_round: bool = bool(context.get("starts_new_round", false))
		if _resume_pending_turn_after_extra_turns(pending_player_id, starts_new_round):
			return
		# 机缘已经结算完毕，同一条回合开始前事件链继续判定阿哈时刻；此处不得重复判定机缘。
		_continue_turn_start_prelude(pending_player_id, starts_new_round, false, true)
		return
	if resume_kind == "round_end":
		# 完成轮末机缘的原回合角色；必须仍是当前结束阶段角色，旧流程恢复请求才有效。
		var finished_player_id: int = int(context.get("finished_player_id", -1))
		if state.current_player_id == finished_player_id and state.current_phase == "finish":
			# 轮末机缘已经结算完毕，继续判定轮末阿哈时刻保底，保持“机缘在前、阿哈时刻在后”的同一顺序。
			# 机缘已在轮末占用自己的轮次额度，因此该入口只会尝试阿哈时刻，不会重复触发机缘。
			_continue_round_end_after_restore(finished_player_id)
		return
	if resume_kind == "conquest_initial_opportunity":
		# 开局机缘完成后才建立玩家的第一回合，保证玩家固定先手且不会在选择期间提前推进AI。
		var first_player_id: int = int(context.get("first_player_id", -1))
		if first_player_id >= 0:
			_start_turn(first_player_id)
		return
	if resume_kind == "conquest_enemy_replacement":
		# 敌方新武将入场后的机缘结算完成：玩家回合继续，敌方回合则直接结束并交给玩家。
		_finish_conquest_replacement_turn(context)


## 返回当前对局模式是否挂载机缘组件；界面据此显示永久机缘历史，不依赖当前是否正在触发选择流程。
func is_opportunity_enabled_for_current_match() -> bool:
	return state != null and (opportunity_enabled_mode_ids.has(state.match_mode) or opportunity_manual_mode_ids.has(state.match_mode))


## 当前回合角色在事件结算中死亡后转交回合；不触发正常结束阶段，但会清除只持续到本回合的酒加值。
func _advance_after_current_player_death(dead_player_id: int, interrupted_character_generation: int = -1) -> void:
	if state == null or state.game_over or state.current_player_id != dead_player_id or state.current_phase == "dead":
		return
	# 独立额外出牌阶段的角色死亡只中断该阶段；真实原回合会在恢复后继续自身尾部或死亡转交。
	if int(_active_independent_play_phase.get("player_id", -1)) == dead_player_id:
		_complete_active_independent_play_phase(true)
		return
	_ai_drive_token += 1
	# 已打开的出牌窗口属于死亡角色，必须在转交前取消，避免旧请求恢复后重新驱动已结束的回合。
	_cancel_active_play_choice("current_player_death")
	_main_phase_play_conversions.erase(dead_player_id)
	_extra_play_phase_counts.erase(dead_player_id)
	_extra_play_phase_return_points.erase(dead_player_id)
	_extra_play_phase_returns_to_finish.erase(dead_player_id)
	if int(_active_extra_play_phase_context.get("player_id", -1)) == dead_player_id:
		_active_extra_play_phase_context.clear()
	if int(_active_converted_play_phase_context.get("player_id", -1)) == dead_player_id:
		_active_converted_play_phase_context.clear()
	# 中断时机在阶段状态切换前派发，保证“直到本回合结束”的离场效果仍可识别正确回合号。
	# 被中断回合所属武将代次；换将模式可显式传入旧代次，普通死亡则读取当前死亡角色代次。
	var phase_over_character_generation: int = interrupted_character_generation
	if phase_over_character_generation < 0:
		# 当前死亡角色；普通模式没有先换将，因此其最新代次就是被中断回合所属代次。
		var dead_player: PlayerState = state.get_player(dead_player_id)
		phase_over_character_generation = dead_player.character_generation if dead_player != null else -1
	_run_phase_notification("phaseOver", dead_player_id, {"reason":"current_player_death", "turn_number":state.turn_number, "player_character_generation":phase_over_character_generation, "source_character_generation":phase_over_character_generation, "target_character_generation":phase_over_character_generation}, Callable(self, "_finish_death_turn_handoff").bind(dead_player_id))


## phaseOver及其子内容完成后提交中断状态，再按额外回合规则转交。
func _finish_death_turn_handoff(dead_player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != dead_player_id or state.current_phase == "dead":
		return
	_notify_card_definitions_turn_ended(dead_player_id, true)
	# 死亡中断标志防止响应、阶段回调和动作收尾重复安排下一回合。
	state.current_phase = "dead"
	state.phase_index = -1
	# 死亡回合仍需遵守已经排队的额外回合与额外回合链恢复顺序。
	_schedule_phase_transition(dead_player_id, "dead", Callable(self, "_start_queued_or_normal_turn").bind(dead_player_id))


## 当前回合角色移出游戏后立即中断本回合；不执行弃牌或结束阶段，但保留phaseOver供持续到回合结束的效果清理。
func _advance_after_current_player_out_of_game(player_id: int) -> void:
	if state == null or state.game_over or state.current_player_id != player_id or state.current_phase == "removed":
		return
	# 独立额外出牌阶段的角色离场只结束当前插入阶段，不按其座次推进正常回合。
	if int(_active_independent_play_phase.get("player_id", -1)) == player_id:
		_complete_active_independent_play_phase(true)
		return
	_ai_drive_token += 1
	_cancel_active_play_choice("current_player_removed")
	_main_phase_play_conversions.erase(player_id)
	_extra_play_phase_counts.erase(player_id)
	_extra_play_phase_return_points.erase(player_id)
	_extra_play_phase_returns_to_finish.erase(player_id)
	if int(_active_extra_play_phase_context.get("player_id", -1)) == player_id:
		_active_extra_play_phase_context.clear()
	if int(_active_converted_play_phase_context.get("player_id", -1)) == player_id:
		_active_converted_play_phase_context.clear()
	# 回合中断时机先于阶段状态切换；离场技能可以在该时机恢复角色，但本回合仍按规则结束。
	_emit_rule_timing("phaseOver", player_id, player_id, player_id, {"reason":"current_player_removed", "turn_number":state.turn_number}, _current_turn_event_id)
	_notify_card_definitions_turn_ended(player_id, true)
	state.current_phase = "removed"
	state.phase_index = -1
	_schedule_phase_transition(player_id, "removed", Callable(self, "_start_queued_or_normal_turn").bind(player_id))


## 依次请求所有存活角色使用卡牌源码声明的濒死救援牌；已询问名单保证异步取消后不会重复询问同一角色。
## 救援只遍历一轮座次；同一响应者成功救援后若目标仍未达到1点体力，则立即继续询问该响应者，取消后再进入下一名。
func _resolve_dying(target_id: int, killer_id: int, rescue_start_override: int = -1, already_asked_rescuer_ids: Array[int] = []) -> void:
	# 濒死角色状态；可能需要多张桃才能将体力回复至1。
	var target: PlayerState = state.get_player(target_id)
	if target == null or not target.alive:
		# 先前伤害窗口已经使目标失效时，仍由明确出口完成原伤害，不依靠无选择状态猜测。
		return
	# 已经恢复正体力的角色不再建立救援请求；若旧流程仍在队列中则统一完成脱离濒死结算。
	if target.hp > 0:
		if target.dying or state.dying_queue.has(target_id):
			_finish_dying_rescue(target_id)
		return
	# 同一武将的濒死由已有内容唯一持有；子伤害只更新体力，不能抢建第二轮求桃。
	for sequence: RuleStepSequence in _rule_sequences.values():
		if not sequence.finished and str(sequence.context.get("sequence_kind", "")) in ["dying_start", "rescue"] and int(sequence.context.get("target_id", -1)) == target_id and int(sequence.context.get("target_character_generation", -1)) == target.character_generation:
			return
	# 是否首次进入本次濒死流程；连续出桃与取消后的座次推进都复用同一流程，不重复创建回放事件。
	var is_new_dying_flow: bool = not state.dying_queue.has(target_id)
	if is_new_dying_flow:
		# 首次濒死使用独立阶段游标；任一时机创建选择后先结束该技能完整顺序效果，再回来登记求桃流程。
		# 游标由通用RuleStepSequence持有，不再写入专用濒死恢复数组。
		_continue_dying_start({"target_id":target_id, "killer_id":killer_id, "event_data":{"hp":target.hp, "required_recover":1 - target.hp}})
		return
	# 单轮救援由步骤服务保存座次与已消费牌，响应后的子结算完成后再检查体力。
	var rescue_service: RefCounted = DYING_RESOLUTION_SERVICE_SCRIPT.new(self)
	rescue_service.rescue(target_id, killer_id, rescue_start_override, already_asked_rescuer_ids)


## 从dyingBefore开始按稳定游标建立一次新濒死流程；嵌套选择期间不提前创建求桃请求或死亡结算。
func _continue_dying_start(context: Dictionary) -> void:
	if state == null or state.game_over:
		return
	# 开始内容服务；原窗口结果与恢复位置由规则序列持有。
	var dying_service: RefCounted = DYING_RESOLUTION_SERVICE_SCRIPT.new(self)
	dying_service.begin(context)


## 恢复濒死救援响应；成功使用桃或酒后重新检查目标体力并继续同一救援轮。
func _continue_dying_choice(context: Dictionary, selected_uids: Array[int]) -> void:
	# 响应对应的救援内容；重开或终局后原序列不存在时丢弃迟到输入。
	var sequence: RuleStepSequence = _rule_sequences.get(int(context.get("rescue_sequence_id", -1))) as RuleStepSequence
	if sequence == null:
		return
	sequence.context["selected_uids"] = selected_uids.duplicate()
	sequence.context["response_context"] = context.duplicate(true)
	sequence.context["material_uids"] = _resolved_equipment_material_uids.duplicate()
	sequence.context["response_skill_id"] = _resolved_response_skill_id


## 返回当前响应者在指定濒死关系下可使用的全部救援响应模式与显示名。
func _get_dying_response_options(responder_id: int, dying_player_id: int) -> Array[Dictionary]:
	# 救援选项结果；按卡牌数据库稳定扫描顺序去重响应模式。
	var result: Array[Dictionary] = []
	# 已登记模式集合；多个卡牌定义提供同一模式时只创建一个响应类别。
	var registered_patterns: Dictionary = {}
	for definition_variant: Variant in GameDatabase.card_definitions.values():
		# 当前卡牌源码；只读取纯查询钩子，不保存对局状态。
		var definition: CardDefinition = definition_variant as CardDefinition
		if definition == null:
			continue
		# 当前关系下的救援响应模式；空字符串表示本牌不能参与本次救援。
		var response_pattern: String = definition.get_dying_response_pattern(responder_id, dying_player_id)
		if response_pattern.is_empty() or registered_patterns.has(response_pattern):
			continue
		registered_patterns[response_pattern] = true
		var metadata: Dictionary = definition.get_metadata()
		result.append({"pattern":response_pattern, "name":str(metadata.get("original_name", definition.get_id()))})
	return result


## 把已消费的救援实体交回其卡牌源码；控制器不判断具体响应模式或牌名。
func _apply_dying_response_card(responder_id: int, dying_player_id: int, card: CardInstance) -> bool:
	if card == null:
		return false
	# 救援牌源码；不存在或拒绝当前角色关系时不修改体力。
	var definition: CardDefinition = GameDatabase.get_card_definition(card.definition_id)
	# 救援效果是否成功；只有实际回复已经由卡牌源码确认后才生成公开身份行为。
	var response_applied: bool = definition != null and definition.resolve_dying_response(self, responder_id, dying_player_id, card)
	if response_applied:
		# 濒死窗口中的【桃】属于“使用”而非普通打出，必须进入本回合用牌事实供回合结束技能查询。
		_record_card_used_this_turn(responder_id, card.definition_id)
		# 救援目标行为；【桃】沿用自身正向 target_result，【酒】因目标为本人会被身份模型自动忽略。
		ai_coordinator.observe_public_behavior(state.to_dict(-1, true), responder_id, definition.get_ai_profile(), [dying_player_id], local_human_player_id)
		# 濒死救援公开行为同步给远端客户端；网络只承载救援目标与只读 AI 配置，不含任何手牌内容。
		_broadcast_identity_behavior(responder_id, definition.get_ai_profile(), [dying_player_id])
	return response_applied


## 记录一名角色在当前全局回合中使用过一张逻辑牌；同名牌重复使用只保留一次存在性事实。
func _record_card_used_this_turn(player_id: int, definition_id: String) -> void:
	if player_id < 0 or definition_id.is_empty():
		return
	# 当前角色用牌集合；字典键保存逻辑定义ID，值只表达本回合已经发生过该事实。
	var used_cards: Dictionary = (_cards_used_this_turn_by_player.get(player_id, {}) as Dictionary).duplicate(true)
	used_cards[definition_id] = true
	_cards_used_this_turn_by_player[player_id] = used_cards


## 返回指定角色在当前全局回合中是否使用过某逻辑牌；供回合结束触发技能只读查询。
func has_used_card_this_turn(player_id: int, definition_id: String) -> bool:
	return bool((_cards_used_this_turn_by_player.get(player_id, {}) as Dictionary).get(definition_id, false))


## 返回指定角色在当前全局回合是否使用过某个逻辑牌族；普通、火与雷【杀】等共享组按统一配置合并判断。
func has_used_card_group_this_turn(player_id: int, card_group: String) -> bool:
	if player_id < 0 or card_group.is_empty():
		return false
	# 当前角色已使用的逻辑牌集合；字典只保存存在性事实，不依赖当前行动角色或出牌阶段。
	var used_cards: Dictionary = _cards_used_this_turn_by_player.get(player_id, {}) as Dictionary
	for definition_id_variant: Variant in used_cards.keys():
		# 已使用卡牌定义；未知旧ID按自身ID回退，避免存档兼容数据错误命中其他牌族。
		var definition_id: String = str(definition_id_variant)
		var definition: Dictionary = GameDatabase.get_card(definition_id)
		var used_card_group: String = str(definition.get("play_limit_group", definition_id))
		if used_card_group == card_group:
			return true
	return false


## 在角色体力恢复至1点或以上时统一结算求桃流程；状态、事件与日志在同一入口完成，父级卡牌或阶段随后才能继续。
func _finish_dying_rescue(target_id: int) -> void:
	if state == null or state.game_over:
		return
	# 完成内容服务；先清理本次濒死事实，再依次等待After、旧通知和伤害收尾。
	var dying_service: RefCounted = DYING_RESOLUTION_SERVICE_SCRIPT.new(self)
	dying_service.finish(target_id)


## 返回从指定玩家开始的存活角色行动顺序；用于濒死救援等必须按当前行动顺序处理的公共结算。
func _get_alive_players_in_action_order(start_player_id: int) -> Array[PlayerState]:
	# 行动顺序结果；最多包含每名存活角色一次，不会因环形座次重复加入。
	var result: Array[PlayerState] = []
	if state == null or state.players.is_empty():
		return result
	# 起始座次数组索引；无效玩家 ID 回退到一号位，保证异常状态仍可稳定完成结算。
	var start_index: int = 0
	for player_index: int in range(state.players.size()):
		if state.players[player_index].player_id == start_player_id:
			start_index = player_index
			break
	for seat_offset: int in range(state.players.size()):
		# 当前环形座次索引；从指定玩家开始依次越过数组末尾回到一号位。
		var player: PlayerState = state.players[(start_index + seat_offset) % state.players.size()]
		if player.alive:
			result.append(player)
	return result


## 执行死亡、身份公开、区域清理、奖惩和胜负检查。
func _resolve_death(victim_id: int, killer_id: int) -> void:
	# 死亡内容服务；所有前后时机都由原序列持有恢复位置。
	var death_service: RefCounted = preload("res://scripts/core/death_resolution_service.gd").new(self)
	death_service.begin(victim_id, killer_id)


## 为真实死亡或模式中的武将击败累计击杀；无来源伤害与自杀不归入任何角色的击杀数。
func _record_match_kill(killer_id: int, victim_id: int) -> void:
	if state == null or killer_id < 0 or killer_id == victim_id:
		return
	# 击杀来源角色；仅存在于本局状态中的角色可以获得结算统计，已死亡不影响其历史统计保留。
	var killer: PlayerState = state.get_player(killer_id)
	if killer != null:
		killer.total_kill_count += 1


## 返回一次击杀的最终死亡奖惩类型；先取身份规则的基础结论，再依次交给击杀者的技能实例复核改写。
## killer_id为伤害来源（无来源伤害为负值），victim_id为本次阵亡角色，mode_id为空时读取当前对局模式。
## 返回值语义与 IdentityRules.get_death_reward 一致，并额外接受技能声明的扩展类型（例如 draw_four）；
## 具体摸牌与弃牌仍由死亡结算组件统一执行，技能不得自行移动牌。
func resolve_death_reward(killer_id: int, victim_id: int, mode_id: String = "") -> String:
	if state == null:
		return ""
	# 阵亡角色权威状态；对象不存在时不产生任何奖惩。
	var victim: PlayerState = state.get_player(victim_id)
	if victim == null:
		return ""
	# 击杀来源角色；无来源伤害沿用身份规则的空奖惩结论。
	var killer: PlayerState = state.get_player(killer_id)
	# 本次模式ID；空值回退当前模式，避免每个调用方重复读取对局状态。
	var resolved_mode: String = mode_id if not mode_id.is_empty() else str(state.match_mode)
	# 身份规则基础奖惩；技能只能在该结论之上做整体覆盖。
	var reward: String = identity_rules.get_death_reward(killer, victim, resolved_mode)
	if killer == null:
		return reward
	# 阵亡者可序列化快照；字段均为规则层已掌握的稳定事实，不得转交AI评分或写入界面。
	var victim_snapshot: Dictionary = {
		"player_id":victim.player_id,
		"character_id":victim.character_id,
		"identity":victim.identity,
		"alive":victim.alive,
	}
	# 击杀者全部技能实例；按武将声明顺序逐项复核，后声明的技能可以覆盖先前结论。
	var killer_skills: Dictionary = skill_instances_by_player.get(killer.player_id, {}) as Dictionary
	for skill_variant: Variant in killer_skills.values():
		# 当前技能实例；空实例不参与改写。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill == null:
			continue
		# 技能改写结果；空字符串表示保留当前结论。
		var overridden_reward: String = skill.modify_death_reward(victim_snapshot, reward)
		if not overridden_reward.is_empty():
			reward = overridden_reward
	return reward


## 在单名敌人的死亡与父级目标尾部全部完成后恢复原流程；若死者正处于自己的回合，则按普通死亡中断转交下名存活角色。
func _finish_conquest_enemy_defeat(context: Dictionary) -> void:
	_conquest_encounter_service._finish_conquest_enemy_defeat(context)


## 在旧角色死亡、弃牌移动和伤害来源尾部全部结束后冻结旧回合，并等待表现层完成弃牌动画。
func _begin_conquest_enemy_replacement(context: Dictionary) -> void:
	_conquest_encounter_service._begin_conquest_enemy_replacement(context)


## 在弃牌表现等待结束后为整组敌方创建下一层武将；此时旧伤害事件已经排空，新技能不会接收上一层角色的受伤时机。
func _complete_conquest_enemy_replacement(context: Dictionary) -> void:
	_conquest_encounter_service._complete_conquest_enemy_replacement(context)


## 取消敌方换将表现等待并清除过渡状态；重开、异常终局和无候选武将均通过本入口清理。
func _cancel_conquest_replacement_opportunity_preview() -> void:
	_conquest_encounter_service._cancel_conquest_replacement_opportunity_preview()


## 弃置过关斩将敌方当前区域内的全部牌；手牌、装备、判定区与木牛“粮”均属于“区域内所有牌”。
## 补充：玩家复活现与敌方换将共同复用该入口，因此参数允许传入过关斩将中的任一角色。
func _discard_all_conquest_player_cards(player: PlayerState) -> void:
	_conquest_encounter_service._discard_all_conquest_player_cards(player)


## 重新安装过关斩将获得技能机缘；武将切换会卸载旧运行时实例，因此所有历史技能机缘需按服务快照恢复。
## 返回本层新增的技能机缘ID，供调用方把同一奖励同步给其他在场敌人。
func _restore_conquest_enemy_skills(enemy: PlayerState) -> Array[String]:
	return _conquest_encounter_service._restore_conquest_enemy_skills(enemy)


## 把本层新获得的过关斩将机缘写入全体敌方永久历史；右键武将详情据此按实际获取顺序显示对应品质与原文。
## 关卡机缘是“每个敌人都会获得”的全局奖励：本层全部敌人阵亡并进入下一层时，历史同步追加到每名敌人身上，
## 因此摸牌阶段、【杀】次数与伤害加成等运行时汇总在多人局对全部敌人一致生效；每层每项机缘只记录一次。
func _record_conquest_enemy_opportunities(opportunity_ids: Array[String]) -> void:
	_conquest_encounter_service._record_conquest_enemy_opportunities(opportunity_ids)


## 从牌堆或弃牌堆随机取出至多四张不同装备子类别的牌并直接装备给刚入场敌方；空类别不会以其他类别替代。
func _equip_conquest_enemy_from_piles(enemy_player_id: int) -> void:
	_conquest_encounter_service._equip_conquest_enemy_from_piles(enemy_player_id)


## 在敌方换将后的玩家机缘全部结算后恢复对局；玩家回合维持原阶段，敌方回合立即以死亡中断语义交给玩家。
func _finish_conquest_replacement_turn(context: Dictionary) -> void:
	_conquest_encounter_service._finish_conquest_replacement_turn(context)


## 判断当前对局是否支持过关斩将临时退出存档；仅离线进行中的单人过关斩将可以预约，局域网、多人局与终局一律拒绝。
func supports_conquest_temporary_exit() -> bool:
	return _conquest_checkpoint_service.supports_conquest_temporary_exit()


## 返回玩家是否已经预约临时退出；界面按钮据此在“临时退出”和“取消临时退出”之间切换。
func is_conquest_temporary_exit_requested() -> bool:
	return _conquest_checkpoint_service.is_conquest_temporary_exit_requested()


## 预约过关斩将临时退出。若此刻正处于空闲的出牌询问（没有任何进行中的结算），立即存档退出；
## 否则保持预约，在当前操作结算完成后的最近一个空闲点（出牌询问重建或回合边界）自动生效。
## 返回是否成功预约；重复预约保持已预约状态并同样返回true。
func request_conquest_temporary_exit() -> bool:
	return _conquest_checkpoint_service.request_conquest_temporary_exit()


## 取消尚未生效的临时退出预约；存档尚未写出，本局继续正常进行。返回是否实际取消了一次预约。
func cancel_conquest_temporary_exit() -> bool:
	return _conquest_checkpoint_service.cancel_conquest_temporary_exit()


## 在回合边界尝试执行已预约的临时退出；条件满足时构建完整存档并发出信号交给界面层保存退出。
## 返回true表示本回合不再开始，界面层会在收到信号后写入存档文件并返回主菜单。
## 额外回合链的进度已随存档保存，因此边界捕获不再区分普通回合与额外回合；
## 换将过渡、处理区残留或任何未排空的结算都表示边界不干净，此时保持预约等待下一个空闲点。
func _try_capture_conquest_temporary_exit(next_turn_player_id: int) -> bool:
	return _conquest_checkpoint_service._try_capture_conquest_temporary_exit(next_turn_player_id)


## 在出牌阶段空闲询问点尝试执行已预约的临时退出；每次操作结算完成后重建出牌询问前与玩家直接
## 请求时都会调用。常驻 chooseToUse 不属于结算流程：捕获前以系统响应关闭旧窗口，恢复时按当前
## 合法动作重新创建等价询问，因此存档不需要序列化任何选择请求或事件对象。
func _try_capture_conquest_temporary_exit_at_play_idle() -> bool:
	return _conquest_checkpoint_service._try_capture_conquest_temporary_exit_at_play_idle()


## 构建当前空闲点的完整过关斩将存档字典；所有字段均可被 var_to_str 序列化，不包含节点或回调引用。
## resume_kind 为 turn_start 表示捕获于回合边界（acting_player_id 是尚未开始的下一回合角色），
## 为 play_phase 表示捕获于出牌阶段空闲询问（acting_player_id 是回合进行中的当前角色）。
## 两类捕获点都满足“没有任何进行中的结算”，因此不需要保存事件栈或选择请求；
## 回合与阶段游标（额外回合链、额外出牌阶段、阶段生命周期、本回合用牌记录）统一进入 turn_flow。
func _build_conquest_save_data(resume_kind: String, acting_player_id: int) -> Dictionary:
	return _conquest_checkpoint_service._build_conquest_save_data(resume_kind, acting_player_id)


## 校验一份过关斩将存档能否在当前环境恢复；返回空字符串表示可以恢复，否则返回玩家可读的拒绝原因。
## 深层内容校验覆盖角色与全部实体牌的定义存在性，防止内容更新后的旧存档把无效ID注入运行时。
func get_conquest_resume_validation_error(save_data: Dictionary) -> String:
	return _conquest_checkpoint_service.get_conquest_resume_validation_error(save_data)


## 从存档字典恢复并继续一局过关斩将；成功后直接从存档记录的下一回合角色开始行动。
## 初始化顺序与 start_match 保持一致并复用同一组运行时重建入口，但跳过选将、起始手牌与手气卡流程。
func resume_conquest_match(save_data: Dictionary) -> bool:
	return _conquest_checkpoint_service.resume_conquest_match(save_data)


## 为一名恢复角色补装存档记录的获得技能与临时技能实例；固有技能已由统一安装入口创建，不会重复订阅。
## 本入口不改写 acquired_skills 或 temporary_skills 记录，存档中的剩余次数与到期轮数保持原值。
func _reinstall_saved_runtime_skills(player: PlayerState) -> void:
	_conquest_checkpoint_service._reinstall_saved_runtime_skills(player)


## 从存档回填全部回合与阶段游标；额外回合链与额外出牌阶段的进度借此跨会话保留。
## 玩家ID键的字典统一经过整数键转换，防御外部工具以字符串键改写存档。
func _restore_conquest_turn_flow_state(turn_flow: Dictionary) -> void:
	_conquest_checkpoint_service._restore_conquest_turn_flow_state(turn_flow)


## 检查身份胜负条件并结束对局。
func _check_game_over() -> void:
	if state == null or state.game_over:
		return
	# 身份规则判定的获胜方；空字符串表示继续。
	var winner: String = identity_rules.evaluate_winner(state)
	if winner.is_empty():
		return
	# 已确认清层的敌人死亡先完成父牌再换将；中间没有存活敌人是合法边界，不是红方终局。
	if winner == "red_team" and str(state.match_mode) == IdentityRules.MODE_CONQUEST and _rule_continuations.has_type("conquest_enemy_replacement"):
		return
	_commit_game_over(winner, "identity_result", "对局结束，获胜方：%s。" % _winner_text(winner), true)


## 双牌堆耗尽沿用独立的平局原因和身份可见性。
func _end_match_as_draw(reason: String) -> void:
	_commit_game_over("draw", reason, "摸牌堆与弃牌堆均为空，对局以平局结束。", false)


## 所有终局先关闭可重入入口，再清理规则、选择和事件树，最后广播唯一终局快照。
func _commit_game_over(winner: String, reason: String, message: String, reveal_identities: bool) -> void:
	if state == null or state.game_over:
		return
	state.winner = winner
	state.end_reason = reason
	state.game_over = true
	state.current_phase = "game_over"
	_ai_drive_token += 1
	_ai_choice_submit_failures.clear()
	_invalidate_scheduled_settlement_resume()
	if game_flow_transition_coordinator != null:
		game_flow_transition_coordinator.cancel_pending("game_over")
	if trigger_manager != null:
		trigger_manager.abort_dispatches("game_over")
	_pending_card_choice.clear()
	_pending_negation_choices.clear()
	_deferred_skill_settlements.clear()
	_queued_equipment_triggers.clear()
	_rule_continuations.reset()
	_get_developer_effects().reset()
	_rule_sequences.clear()
	_clear_pending_judgment_request()
	_turn_order.reset()
	_started_phase_lifecycles.clear()
	_active_independent_play_phase.clear()
	_active_extra_draw_phase.clear()
	_active_extra_discard_phase.clear()
	state.public_card_choice_display.clear()
	state.simultaneous_response_display.clear()
	if reveal_identities:
		for player: PlayerState in state.players:
			player.identity_revealed = true
	_record_runtime_event("GameEndEvent", "game_end", {"reason":reason}, {"winner":winner})
	event_scheduler.abort_all("game_over:%s" % reason)
	_card_use_contexts.clear()
	add_log(message)
	_emit_state()
	match_finished.emit(winner)
	# 终局后不再允许用旧令牌重新取得座位。
	_invalidate_lan_seat_reservations()


## 将闪电移至下一角色时、装备效果与其他规则共用的弃牌移动基础操作。
## related_event_id 为-2时沿用当前规则事件；显式传入父事件可把 cardsDiscard 关联到对应结算。
## counts_as_discard_action 声明本次移牌是否构成一次“弃置牌”动作。
## 重铸等规则只是把牌置入弃牌堆：必须传 false，否则会多写一条“弃置了”日志并派发 cardsDiscardedBatchAfter，
## 使该牌被误判为“弃置”并错误触发【泛音】等“当你弃置牌时”类效果。
func _move_to_discard(card: CardInstance, related_event_id: int = -2, counts_as_discard_action: bool = true) -> CardMoveResolutionService:
	# 来源区域强类型快照；条件表达式数组不会自动保留Array[String]的元素类型。
	var source_zones: Array[String] = []
	if card != null:
		source_zones.append(card.zone)
	return _begin_single_discard(card.uid if card != null else -1, card.owner_id if card != null else -1, source_zones, -2, "discard", related_event_id, counts_as_discard_action)


## 独立单张弃牌边界；来源不预移除，实际提交后才记录成功日志与批次。
func _begin_single_discard(card_uid: int, source_owner_id: int, source_zones: Array[String], discard_source_id: int = -2, reason: String = "discard", related_event_id: int = -2, counts_as_discard_action: bool = true, trigger_loss_effects: bool = true) -> CardMoveResolutionService:
	# 当前源位置；单次请求锁定真实原实体和区域。
	var location: Dictionary = _find_card_location_by_uid(card_uid)
	# 本步骤内只读源实体；不把引用放入异步上下文。
	var card: CardInstance = location.get("card") as CardInstance
	# 初次声明有效性；提交前还会重新校验区域、代次及弃置保护。
	var enabled: bool = card != null and int(location.get("owner_id", -1)) == source_owner_id and source_zones.has(str(location.get("zone", "")))
	if enabled and discard_source_id >= -1:
		enabled = can_discard_player_card(discard_source_id, source_owner_id, card, str(location.get("zone", "")), str(location.get("slot", "")))
	# 弃牌关联父身份；默认沿用当前规则调用，不在等待后借用其他父事件。
	var discard_parent_event_id: int = _current_rule_parent_event_id() if related_event_id == -2 else related_event_id
	# cardsDiscard稳定记录；无效实体请求不伪造一次弃牌历史。
	var discard_event_id: int = _record_runtime_event("cardsDiscard", "card_move", {"card_uids":[card_uid], "from_zone":str(location.get("zone", "")), "reason":reason}, {}, discard_parent_event_id) if enabled else discard_parent_event_id
	# 原声明牌名；真实提交成功才记录，不因清理临时视为而丢失原费用文案。
	var log_message: String = "%s弃置了%s。" % [format_player_log_name(source_owner_id), format_card_log_name(card)] if enabled and counts_as_discard_action and source_owner_id >= 0 and str(location.get("zone", "")) in ["hand", "equipment", "judgment", "wooden_ox"] else ""
	return begin_card_move(card_uid, "discard_pile", -1, reason, {"enabled":enabled, "event_id":discard_event_id, "source_player_id":source_owner_id, "allowed_source_zones":source_zones, "discard_source_id":discard_source_id, "counts_as_discard_action":counts_as_discard_action, "trigger_loss_effects":trigger_loss_effects, "on_committed":_log_successful_card_operation.bind(log_message)})


## 确保统一移牌服务绑定当前 GameState；规则测试替换状态对象时自动重建，避免跨状态持有牌引用。
func _ensure_card_movement() -> void:
	if state != null and (card_movement == null or card_movement.state != state):
		card_movement = CardMovementService.new(state)
	_bind_card_movement_service()


## 绑定当前移牌服务的唯一完成通知；重复确保服务时不会重复连接同一控制器回调。
func _bind_card_movement_service() -> void:
	if card_movement == null:
		return
	if not card_movement.card_moved.is_connected(_on_card_moved):
		card_movement.card_moved.connect(_on_card_moved)


## 接收权威移牌增量并只转发需要逐牌表现的获得、摸牌与弃牌；处理区声明由独立 CardPresentationEvent 表达。
func _on_card_moved(move_data: Dictionary, card_data: Dictionary) -> void:
	# 目标区域；当前表现层只消费进入手牌或弃牌堆的真实移动，装备和判定区继续由状态视图呈现。
	var target_zone: String = str(move_data.get("to_zone", ""))
	if target_zone != "discard_pile":
		# 实体进入新的规则生命周期；释放上一轮弃牌增量的待消费与已消费所有权，但不为 processing/equipment/judgment 创建额外动画。
		card_animation_ownership_reset_requested.emit(int(card_data.get("uid", -1)))
	if target_zone not in ["hand", "discard_pile"]:
		return
	_emit_card_transfer(
		card_data,
		int(move_data.get("source_player_id", -1)),
		str(move_data.get("from_zone", "")),
		int(move_data.get("target_player_id", -1)),
		target_zone
	)


## 发出一次只读区域移动表现；规则状态在信号发出前已经完成权威移动。
func _emit_card_transfer(card_data: Dictionary, source_player_id: int, source_zone: String, target_player_id: int, target_zone: String) -> void:
	if card_data.is_empty():
		return
	# 瞬时表现牌面副本；批次编号只附加给真正从牌堆进入本次 draw() 目标手牌的实体，不改变权威实体或卡牌历史。
	var presentation_card_data: Dictionary = card_data.duplicate(true)
	if not _active_draw_presentation_batch.is_empty() and source_zone == "draw_pile" and target_zone == "hand" and target_player_id == int(_active_draw_presentation_batch.get("player_id", -1)):
		presentation_card_data[DRAW_PRESENTATION_BATCH_ID_KEY] = int(_active_draw_presentation_batch.get("batch_id", -1))
	card_transfer_requested.emit(presentation_card_data, source_player_id, source_zone, target_player_id, target_zone)


## 在卡牌全部目标与异步选择结束后记录唯一 contentAfter；装备、判定区和弃牌目的都从同一入口完成生命周期。
func _complete_card_use_context(card_uid: int, destination: String) -> void:
	if not _card_use_contexts.has(card_uid):
		return
	# 当前卡牌生命周期上下文；只保存稳定 ID 与基础字符串，可安全跨选择暂停保留。
	var card_use_context: Dictionary = _card_use_contexts[card_uid] as Dictionary
	# 原生父牌独占contentAfter和最终回收；响应恢复入口只提交主体的完成事实。
	card_use_context["destination"] = destination
	card_use_context["content_complete"] = true
	_card_use_contexts[card_uid] = card_use_context


## 按 UID 收尾一张仍在处理区的原始效果牌；暂停选择恢复后统一调用。
func _finalize_processing_card(card_uid: int) -> void:
	_complete_card_use_context(card_uid, "discard")


## 弃牌堆洗回摸牌堆；处理区与玩家区域不参与洗牌。
func _reshuffle_discard_pile() -> void:
	if state.discard_pile.is_empty():
		return
	# 洗牌前仍留在摸牌堆的实体；观看牌堆顶需要补足候选时，这些牌必须继续保持在新洗入牌堆之上且顺序不变。
	var existing_draw_pile: Array[CardInstance] = []
	existing_draw_pile.assign(state.draw_pile)
	state.draw_pile = state.discard_pile
	state.discard_pile = []
	for card: CardInstance in state.draw_pile:
		card.zone = "draw_pile"
		card.owner_id = -1
		# 弃牌展示用的临时视为记录只属于上一轮公共区可见性；洗回牌堆后必须恢复为未展示状态。
		card.clear_hand_view_as_presentation()
		card.known_to.clear()
		card.shown = false
		card.private_owner_id = -1
	_shuffle_array(state.draw_pile)
	# 原摸牌堆从数组前端到末端的相对顺序保持不变；数组末端仍是实际牌堆顶。
	for existing_card: CardInstance in existing_draw_pile:
		state.draw_pile.append(existing_card)
	_record_runtime_event("washCard", "card_move", {"card_count":state.draw_pile.size()}, {"to_zone":"draw_pile"})
	add_log("弃牌堆已重新洗入摸牌堆。")


## 判断一个牌名能否用于运行时造牌；返回空字符串表示可用，否则返回玩家可读的拒绝原因。
## 校验口径固定为「非空 → 去首尾空白后长度 1..MINT_CARD_NAME_MAX_LENGTH → 不含禁止字符 → 不与任何已有牌名重复」。
## 本入口是**唯一**的牌名合法性判据：界面只做即时提示，最终仍由造牌端口复核，两者必须调用同一函数。
func is_card_name_available(card_name: String) -> bool:
	return get_card_name_rejection_reason(card_name).is_empty()


## 返回牌名不可用的具体原因；可用时返回空字符串。界面直接显示该文本，因此措辞必须面向玩家。
func get_card_name_rejection_reason(card_name: String) -> String:
	# 去首尾空白后的牌名；存档与日志里不保留首尾空白，因此校验也必须按去空白后的结果进行。
	var normalized_name: String = card_name.strip_edges()
	if normalized_name.is_empty():
		return "牌名不能为空。"
	if normalized_name.length() > MINT_CARD_NAME_MAX_LENGTH:
		return "牌名最多%d个字。" % MINT_CARD_NAME_MAX_LENGTH
	for forbidden_character: String in MINT_CARD_NAME_FORBIDDEN_CHARACTERS:
		if normalized_name.contains(forbidden_character):
			return "牌名不能包含换行、制表符或“|”。"
	# 静态定义重名；走数据库双名索引，与信息框的【牌名】解析口径完全一致。
	if GameDatabase.is_card_display_name_taken(normalized_name):
		return "已有同名卡牌。"
	# 本局已造出的牌重名；这些牌刻意不写进任何数据库容器，因此必须在这里单独比对。
	if collect_minted_card_names().has(normalized_name):
		return "已有同名卡牌。"
	return ""


## 收集本局已经造出来的牌名；按固定遍历顺序扫描全部区域，保证结果可复现。
## 遍历顺序固定为：摸牌堆 → 弃牌堆 → 处理区 → 按 player_id 升序的玩家（手牌 → 装备区 → 判定区 → 木牛流马）。
## 只收集 custom_display_name 非空的实体；正式牌堆里的牌牌名由定义决定，不参与本列表。
func collect_minted_card_names() -> Array[String]:
	# 已造牌名结果；保持首次出现的顺序，调用方按成员判定使用。
	var names: Array[String] = []
	if state == null:
		return names
	for card: CardInstance in state.draw_pile:
		_append_minted_card_name(names, card)
	for card: CardInstance in state.discard_pile:
		_append_minted_card_name(names, card)
	# 处理区是全局唯一区域（不挂在玩家上）；它同样可能持有造出来的牌，因此必须一起扫描。
	for card: CardInstance in state.processing_area:
		_append_minted_card_name(names, card)
	# 玩家顺序固定为 player_id 升序；state.players 的座次顺序可能与 ID 顺序不同，因此必须显式排序。
	var sorted_player_ids: Array[int] = []
	for player: PlayerState in state.players:
		sorted_player_ids.append(player.player_id)
	sorted_player_ids.sort()
	for player_id: int in sorted_player_ids:
		# 当前玩家；座次表在扫描过程中不变，此处只做只读遍历。
		var player: PlayerState = state.get_player(player_id)
		if player == null:
			continue
		for card: CardInstance in player.hand:
			_append_minted_card_name(names, card)
		for slot: String in PlayerState.EQUIPMENT_SLOT_ORDER:
			_append_minted_card_name(names, player.equipment.get(slot) as CardInstance)
		for card: CardInstance in player.judgment_area:
			_append_minted_card_name(names, card)
		for card: CardInstance in player.wooden_ox_storage:
			_append_minted_card_name(names, card)
	return names


## 把一个实体的自定义牌名追加进结果；非造牌实体（自定义牌名为空）与重复项直接跳过。
func _append_minted_card_name(names: Array[String], card: CardInstance) -> void:
	if card == null:
		return
	# 附属材料不在标准区域根数组中，仍占用各自原造牌名，不能在视为期间开放重名创造。
	for material: CardInstance in card.persistent_materials:
		_append_minted_card_name(names, material)
	# 当前实体自带的自定义牌名；空字符串表示这张牌不是造出来的。
	var custom_display_name: String = str(card.persistent_view_as.get("custom_display_name", card.get_display_name_override()))
	if custom_display_name.is_empty() or names.has(custom_display_name):
		return
	names.append(custom_display_name)


## 返回本局造牌时**全部已被占用**的牌名（静态定义双名 ∪ 本局已造出的牌名），按字典序排列。
##
## 【用途】造牌界面需要在玩家输入过程中即时提示重名；它只能拿到只读快照，最终唯一性仍由造牌端口复核。
## 【口径】静态部分走 `GameDatabase.get_all_card_display_names()`（与 `is_card_display_name_taken` 同源），
## 本局部分走 `collect_minted_card_names()`（与 `get_card_name_rejection_reason` 同源），因此界面提示
## 与权威拒绝**不可能出现两套标准**——界面认为可用而权威拒绝，或反之，都是不可接受的体验。
func collect_taken_card_display_names() -> Array[String]:
	# 结果牌名；静态名在前、本局造出的名在后，最后统一排序，保证顺序与调用时机无关。
	var names: Array[String] = []
	for static_name: String in GameDatabase.get_all_card_display_names():
		names.append(static_name)
	for minted_name: String in collect_minted_card_names():
		if not names.has(minted_name):
			names.append(minted_name)
	names.sort()
	return names


## 校验注入窗口的控制项；返回空字符串表示通过，否则返回玩家可读的拒绝原因。
##
## 【格式】`yinlang|compose|<时机键>|<效果键>`，共 4 段。
## 【为什么必须在这里再校验一次池归属】自由控制项请求跳过了 `control_ids` 白名单，
## 如果只校验前缀，客户端就能提交任意字符串作为效果键；技能会走到「未实现」分支而静默什么都不做，
## 表现为「点了确定但技能没生效」，且没有任何报错，属于最难排查的一类问题。
func _validate_yinlang_compose_control_id(control_id: String) -> String:
	if not control_id.begins_with(YINLANG_COMPOSE_CONTROL_PREFIX):
		return "组合选择格式无效。"
	# 分段结果；时机键与效果键各占一段，牌名分隔符已被禁止，因此不存在歧义。
	var segments: PackedStringArray = control_id.split(YINLANG_CONTROL_SEPARATOR)
	if segments.size() != 4:
		return "组合选择格式无效。"
	# 时机键与效果键；必须分别属于时机池与本次声明的类别池。
	var timing_key: String = segments[2]
	var effect_key: String = segments[3]
	if not ZhuruComposePools.is_valid_timing_key(timing_key):
		return "选择的时机无效。"
	# 本次请求声明的类别池；由创建请求的技能写入，客户端无法改写。
	var pool_kind: String = str((_pending_card_choice.get("context", {}) as Dictionary).get("pool_kind", ""))
	if not ZhuruComposePools.is_valid_effect_key(pool_kind, effect_key):
		return "选择的效果无效。"
	return ""


## 校验以太窗口的控制项；返回空字符串表示通过，否则返回玩家可读的拒绝原因。
##
## 【格式】`yinlang|mint|<牌名>|<花色>|<点数>|<被复制牌定义ID>`，共 6 段（前两段是固定前缀）。
## 【点数】点数以十进制文本传输，界面与协议都使用 1..13；非法数字必须在这里拒绝，
## 因为 `int()` 对 "abc" 会返回 0 而不报错，直接放行会造出一张点数为 0 的牌。
func _validate_yinlang_mint_control_id(control_id: String) -> String:
	if not control_id.begins_with(YINLANG_MINT_CONTROL_PREFIX):
		return "造牌选择格式无效。"
	# 分段结果；牌名禁止包含分隔符，因此分段数量恒等于字段数。
	var segments: PackedStringArray = control_id.split(YINLANG_CONTROL_SEPARATOR)
	if segments.size() != YINLANG_MINT_CONTROL_FIELD_COUNT:
		return "造牌选择格式无效。"
	# 牌名、花色、点数文本与被复制牌定义ID。
	var custom_name: String = segments[2]
	var suit: String = segments[3]
	var rank_text: String = segments[4]
	var definition_id: String = segments[5]
	# 牌名走与造牌端口完全相同的判据；重名、空名、超长与禁止字符都在这里一次性拒绝。
	var name_error: String = get_card_name_rejection_reason(custom_name)
	if not name_error.is_empty():
		return name_error
	if not CardInstance.is_valid_suit(suit):
		return "花色无效。"
	if not rank_text.is_valid_int():
		return "点数无效。"
	# 点数数值；必须在 1..13 之内。
	var rank: int = int(rank_text)
	if not CardInstance.is_valid_rank(rank):
		return "点数无效。"
	# 被复制牌定义；不存在时不能造出一张没有牌效的牌。
	if GameDatabase.get_card(definition_id).is_empty():
		return "被复制的牌不存在。"
	return ""


## 运行时造牌：按一张已有卡牌的定义创建新实体牌，赋予自定义牌名与铸造来源，并直接放进目标玩家手牌。
##
## 【返回值】成功返回新牌的 UID（正整数）；任何一步校验失败返回 -1，且**状态零变化**。
## 之所以把全部校验放在创建实体之前：造牌失败必须是可重试的空操作，否则会白白消耗 UID 并可能污染牌名集合。
##
## 【参数】player_id 是获得这张牌的角色；source_definition_id 是被复制的卡牌定义（新牌的牌效、类别、
## 目标模式、响应模式、AI 画像全部继承它）；custom_name 是玩家指定的新牌名；suit / rank 由玩家指定，
## **不继承**被复制牌；minted_skill_id 是创造这张牌的技能稳定 ID，供“找出由某技能创造的牌”类效果使用。
##
## 【牌名与规则身份分离】新牌在展示与牌名查询层面是 custom_name，在效果结算层面完全等同于被复制牌。
## 因此复制【杀】得到的牌**仍然计入【杀】的使用次数与相关技能判定**；这是刻意的设计选择，
## 详细取舍见 .trellis/tasks/10-19-runtime-card-creation/design.md 的 D1。
func mint_card_for_player(player_id: int, source_definition_id: String, custom_name: String, suit: String, rank: int, minted_skill_id: String = "") -> CardMoveResolutionService:
	if state == null or state.game_over:
		return CardMoveResolutionService.failed(self)
	# 被复制的卡牌定义；缺失时无法确定牌效与类别，直接拒绝。
	if GameDatabase.get_card(source_definition_id).is_empty():
		return CardMoveResolutionService.failed(self)
	# 目标玩家；造出的牌直接进入其手牌，因此该角色必须存在且仍在游戏中。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return CardMoveResolutionService.failed(self)
	# 牌名合法性；与界面提示共用同一判据，权威侧再复核一次。
	if not is_card_name_available(custom_name):
		return CardMoveResolutionService.failed(self)
	# 花色与点数；复用 CardInstance 的静态校验，保证与视为牌面复制使用同一套取值范围。
	if not CardInstance.is_valid_suit(suit) or not CardInstance.is_valid_rank(rank):
		return CardMoveResolutionService.failed(self)
	# 去首尾空白后的牌名；写入实体的是规范化结果，避免同一牌名因空白差异绕过重名检查。
	var normalized_name: String = custom_name.strip_edges()
	# 新实体牌；definition_id 直接等于被复制牌，因此存档与回放不需要任何额外持久化。
	var minted_card: CardInstance = CardInstance.new(source_definition_id, suit, rank)
	minted_card.custom_display_name = normalized_name
	minted_card.minted_skill_id = minted_skill_id
	# 独立获得结果；提交前再次核对名字，嵌套造牌抢先占用后原请求安全失败。
	var movement: CardMoveResolutionService = CardMoveResolutionService.new(self)
	movement.resolve_new(minted_card, player_id, MINT_CARD_REASON, {"visible_to":[player_id], "commit_validation":Callable(self, "is_card_name_available").bind(normalized_name), "on_committed":Callable(self, "_record_minted_card").bind(player_id)})
	return movement


## 实体实际入手后记录造牌事实；获得前置取消不写日志或成功历史。
func _record_minted_card(result: Dictionary, player_id: int) -> void:
	# 刚提交的实体牌面快照；After中它可继续被合法移走，不改写造牌事实。
	var card_data: Dictionary = result.get("card_data", {}) as Dictionary
	_record_runtime_event("mintCard", "card_mint", {"player_id":player_id, "card_uid":int(result.card_uid), "definition_id":str(card_data.get("definition_id", "")), "custom_display_name":str(card_data.get("custom_display_name", "")), "minted_skill_id":str(card_data.get("minted_skill_id", ""))}, {"to_zone":"hand"})
	add_log("%s创造了名为【%s】的牌。" % [format_player_log_name(player_id), str(card_data.get("custom_display_name", ""))])


## 返回弃牌堆中全部由指定技能创造的牌 UID；从堆顶向下扫描，越晚进入弃牌堆的越靠前。
## 用 minted_skill_id 而不是牌名识别：造出的牌牌名由玩家自由指定，牌名不是可靠标识，铸造来源才是。
func get_discard_pile_card_uids_by_skill(skill_id: String) -> Array[int]:
	return _collect_pile_card_uids_by_skill(state.discard_pile if state != null else [], skill_id)


## 返回摸牌堆中全部由指定技能创造的牌 UID；扫描口径与弃牌堆版本完全一致。
func get_draw_pile_card_uids_by_skill(skill_id: String) -> Array[int]:
	return _collect_pile_card_uids_by_skill(state.draw_pile if state != null else [], skill_id)


## 从指定牌堆中收集铸造来源等于 skill_id 的牌 UID；数组末尾为堆顶，因此倒序扫描即“从堆顶向下”。
func _collect_pile_card_uids_by_skill(pile: Array, skill_id: String) -> Array[int]:
	# 命中的实体 UID；保持从堆顶向下的顺序，调用方按该顺序取第一张。
	var result: Array[int] = []
	if skill_id.is_empty():
		return result
	for index: int in range(pile.size() - 1, -1, -1):
		# 当前实体；异常空项安全跳过，不打断整轮扫描。
		var card: CardInstance = pile[index] as CardInstance
		if card == null or card.minted_skill_id != skill_id:
			continue
		result.append(card.uid)
	return result


## 令指定角色获得一张由指定技能创造的牌：先在摸牌堆里找，找不到再到弃牌堆里找；都没有则返回 false 且零副作用。
## 之所以先摸牌堆：牌堆里的牌尚未被任何人看到，入手不会泄露“谁在什么时候弃过它”这类信息。
## 返回独立获得结果；调用后下一规则步骤再读取success，pending不能当作未找到。
func gain_top_minted_card_from_draw_or_discard(player_id: int, skill_id: String, reason: String = "mint_source_gain") -> CardMoveResolutionService:
	# 候选UID；固定按摸牌堆、弃牌堆的堆顶优先顺序锁定一张，不重试被取消的候选。
	var candidate_uids: Array[int] = get_draw_pile_card_uids_by_skill(skill_id)
	candidate_uids.append_array(get_discard_pile_card_uids_by_skill(skill_id))
	if candidate_uids.is_empty():
		return CardMoveResolutionService.failed(self)
	return gain_card_to_hand_by_uid(player_id, candidate_uids[0], reason, false, {}, Callable(self, "_matches_minted_source").bind(candidate_uids[0], skill_id))


## 提交前核对铸造来源；不能在等待期间用另一张同名牌或改写来源绕过原检索约束。
func _matches_minted_source(card_uid: int, skill_id: String) -> bool:
	# 原候选实体；实际区域、原角色代次和接收者合法性由通用移动服务统一验证。
	var card: CardInstance = (_find_card_location_by_uid(card_uid) as Dictionary).get("card") as CardInstance
	return card != null and card.minted_skill_id == skill_id


## 把弃牌堆中的一张牌洗回摸牌堆的随机位次；不在弃牌堆时返回 false 且零副作用。
##
## 【为什么位次要记账】整堆洗牌 `_reshuffle_discard_pile()` 的位次由 `_shuffle_array` 内部消耗权威随机源；
## 本端口只移动一张牌，若不把位次写进随机历史，回放与联机对局无法复原同一牌序。
func shuffle_discard_card_into_draw_pile(card_uid: int) -> bool:
	if state == null or state.game_over:
		return false
	# 目标实体；必须确实位于弃牌堆，否则本端口无事可做。
	var target_card: CardInstance = _find_card_location_by_uid(card_uid).get("card") as CardInstance
	if target_card == null or target_card.zone != "discard_pile":
		return false
	# 目标位次；与 DRAW_PILE_POSITION_* 同为 1 基（1 表示牌堆顶），上限为当前张数加一即“落到最底”。
	# 空牌堆时上下限同为 1，取值仍然合法，因此不需要为“洗回时牌堆为空”单独分支。
	var position: int = _rng.randi_range(DRAW_PILE_POSITION_TOP, maxi(state.draw_pile.size(), DRAW_PILE_POSITION_TOP))
	# 随机历史；位次与牌 UID 一起记录，回放据此复现同一牌序。
	state.random_history.append({
		"kind":MINT_CARD_SHUFFLE_HISTORY_KIND,
		"card_uid":card_uid,
		"position":position,
	})
	# 与整堆洗牌同口径的可见性清理：洗回牌堆的牌恢复为无人知晓。
	target_card.known_to.clear()
	target_card.shown = false
	target_card.private_owner_id = -1
	target_card.clear_hand_view_as_presentation()
	card_movement.move_card(target_card, "draw_pile", -1, SECRET_PILE_PLACEMENT_REASON, state.current_event_id, "@%d" % position)
	_record_runtime_event("washCard", "card_move", {"card_uid":card_uid, "position":position}, {"to_zone":"draw_pile"})
	add_log("一张牌被洗入了摸牌堆。")
	_emit_state()
	return true


## 校验并追加一个使用牌候选动作。
## target_ids 保留客户端/AI 提交形态（群体牌为空数组）；normalized_target_ids 供 UI 预览暗置与联机只读预览使用。
func _append_if_legal(result: Array[Dictionary], player_id: int, card: CardInstance, requested_targets: Array[int]) -> void:
	# 自动展开后的目标；全体牌使用空请求数组即可，展开结果写入独立字段避免破坏“空数组表示群体提交”语义。
	var normalized_targets: Array[int] = card_rules.normalize_targets(player_id, card, requested_targets)
	if card_rules.validate_use(player_id, card, normalized_targets).is_empty():
		result.append({
			"action_type": "use_card",
			"actor_id": player_id,
			"card_uid": card.uid,
			"target_ids": requested_targets.duplicate(),
			"normalized_target_ids": normalized_targets.duplicate(),
			"card_definition_id": card.definition_id,
		})


## 校验并追加一条由卡牌源码生成的复杂目标动作；卡牌文件不需要复制标准动作字典结构。
func append_card_action_if_legal(result: Array[Dictionary], player_id: int, card: CardInstance, requested_targets: Array[int]) -> void:
	_append_if_legal(result, player_id, card, requested_targets)


## 在任意动作、技能或选择结算出口统一恢复AI流程；普通行动与子选择只能由本函数分流到各自调度器。
## 调用方必须位于规则效果已经应用完成的安全点；本函数不执行技能、牌效或阶段推进，只补齐缺失的异步驱动任务。
func _ensure_ai_progress_after_resolution() -> void:
	if is_gameplay_paused() or state == null or state.game_over or ai_coordinator == null or _conquest_replacement_transition_active:
		return
	if not _pending_card_choice.is_empty():
		# 当前普通选择请求；只有请求所属角色由AI控制时才补调度，人类与网络请求保持等待输入。
		var request_id: int = int(_pending_card_choice.get("request_id", -1))
		var chooser_id: int = int(_pending_card_choice.get("chooser_id", -1))
		if ai_coordinator.is_ai_controlled(chooser_id):
			_schedule_ai_card_choice_response(request_id, chooser_id)
		return
	# 同时无懈请求拥有各自的独立计时器；普通AI驱动不能在公共响应轮尚未结束时插入新动作。
	if not _pending_negation_choices.is_empty():
		return
	if state.current_phase != "play" or not ai_coordinator.is_ai_controlled(state.current_player_id):
		return
	# 同步主动技能可能已经完成旧chooseToUse但未创建下一请求；统一在安全出口补齐唯一正式出牌窗口。
	# 流程间隔等待中不得补开出牌请求，否则多步技能恢复后会出现无快照的孤儿 chooseToUse 并卡住手牌。
	if not _has_active_play_choice() and not has_pending_play_interaction():
		_begin_play_choice(state.current_player_id)
	if _has_active_play_choice() and not has_pending_play_interaction():
		_schedule_ai_action()


## 安排下一次 AI 操作；令牌保证阶段变化后旧计时器不会执行。
func _schedule_ai_action() -> void:
	if is_gameplay_paused() or state == null or state.game_over or state.current_phase != "play" or not ai_coordinator.is_ai_controlled(state.current_player_id) or has_pending_play_interaction() or not _has_active_play_choice():
		return
	if _scheduled_ai_drive_token == _ai_drive_token:
		return
	# 本次异步任务令牌；与全局令牌不一致时回调直接失效。
	var token: int = _ai_drive_token
	_scheduled_ai_drive_token = token
	_schedule_ai_response(_resolve_ai_play.bind(token, _play_choice_request_id), true)


## 出牌、普通选择和并行响应共享暂停语义。使用节点方法连接，场景释放后 Godot 自动断开信号。
func _schedule_ai_response(callback: Callable, require_visible_frame: bool = false) -> void:
	# 普通出牌至少保留一个可观察的窗口；负值表示响应只需遵守既有延迟。
	var opened_frame: int = Engine.get_process_frames() if require_visible_frame else -1
	get_tree().create_timer(_get_effective_ai_response_delay_seconds(), false).timeout.connect(_on_ai_response_due.bind(callback, opened_frame), CONNECT_ONE_SHOT)


## 长帧或极短延迟可能使计时器当帧到期。只在这种情况下让出一帧，避免新窗口在发布帧内被自动消费。
func _on_ai_response_due(callback: Callable, opened_frame: int) -> void:
	if not is_inside_tree() or not callback.is_valid():
		return
	if opened_frame == Engine.get_process_frames():
		# 同帧可能先后创建多个请求。独立的一次性计时器避免不同绑定参数被信号视为重复连接。
		get_tree().create_timer(0.0, false).timeout.connect(callback, CONNECT_ONE_SHOT)
	else:
		callback.call()


## 等待展示延迟后请求 AI 动作，并再次进入统一 submit_action 入口。
func _resolve_ai_play(token: int, request_id: int) -> void:
	if _scheduled_ai_drive_token == token:
		_scheduled_ai_drive_token = -1
	if is_gameplay_paused() or token != _ai_drive_token or state == null or state.game_over or state.current_phase != "play":
		return
	# 额外阶段、技能询问或响应可能替换同一行动者的窗口。旧计时器不代替新请求作决定。
	if request_id != _play_choice_request_id or not _has_active_play_choice() or has_pending_play_interaction():
		_ensure_ai_progress_after_resolution()
		return
	# 当前 AI 玩家 ID；阶段等待期间可能已发生变化，因此在延迟后读取。
	var player_id: int = state.current_player_id
	if not ai_coordinator.is_ai_controlled(player_id):
		return
	# 当前全部合法候选；核心在决策前完成枚举，AI 无权绕过合法性。
	var legal_actions: Array[Dictionary] = get_legal_actions(player_id)
	# 动态技能条件可能在请求建立后改变；先刷新过期候选，避免【传冲】等合法技能动作提交到缺少对应按钮的旧请求。
	if _refresh_stale_ai_play_choice(player_id, legal_actions):
		if state == null or state.game_over or has_pending_play_interaction() or not _has_active_play_choice():
			_ensure_ai_progress_after_resolution()
			return
		# 刷新后的合法动作；请求建立时机可能调整状态，因此不得沿用刷新前数组。
		legal_actions = get_legal_actions(player_id)
	_ai_actions_this_turn += 1
	if _ai_actions_this_turn > max_ai_actions_per_turn:
		_submit_ai_action(PlayerAction.new("end_play", player_id))
		return
	# AI 可读取的权威完整快照；包含所有身份与手牌，但策略只能返回标准动作字典。
	var full_snapshot: Dictionary = state.to_dict(player_id, true)
	_append_limited_skill_usage_to_snapshot(full_snapshot)
	# 策略返回的动作数据；随后恢复为标准 PlayerAction 并再次校验。
	# 额外传入本回合该角色的手牌消耗倾向值：它由角色身上的持续效果声明，
	# 只影响本次评分（数值越大越愿意把手牌打出去），不进入快照、不改变任何合法动作集合。
	var action_data: Dictionary = ai_coordinator.request_action(player_id, full_snapshot, legal_actions, get_ai_hand_pressure(player_id))
	# AI动作可能因延迟期间的状态变化被权威入口拒绝；失败后仍须回到统一续接出口，最终受每阶段动作上限约束。
	if not _submit_ai_action(PlayerAction.from_dict(action_data)):
		_ensure_ai_progress_after_resolution()


## 接收全局 AI 响应时间设置；仅更新后续新建的计时器，已开始等待的任务保持原时长以避免补间中途跳变。
func _on_ai_response_delay_changed(delay_seconds: float) -> void:
	ai_action_delay_seconds = clampf(delay_seconds, GameSettings.MIN_AI_RESPONSE_DELAY_SECONDS, GameSettings.MAX_AI_RESPONSE_DELAY_SECONDS)


## 接收全局游戏速度设置；只影响之后安排的阶段切换和自动响应，已经开始的等待不会中途重置。
func _on_game_speed_changed(interval_seconds: float) -> void:
	game_flow_interval_seconds = clampf(interval_seconds, GameSettings.MIN_GAME_SPEED_INTERVAL_SECONDS, GameSettings.MAX_GAME_SPEED_INTERVAL_SECONDS)


## 返回自动行动与响应的实际等待秒数；游戏速度是全局下限，AI 独立设置可以进一步放慢决策展示。
func _get_effective_ai_response_delay_seconds() -> float:
	return maxf(ai_action_delay_seconds, game_flow_interval_seconds)


## 通过 Fisher-Yates 算法使用对局随机源原地洗牌，适用于任意 Array 类型。
func _shuffle_array(array: Array) -> void:
	for index: int in range(array.size() - 1, 0, -1):
		# 与当前位置交换的随机索引；范围包含0与当前索引。
		var swap_index: int = _rng.randi_range(0, index)
		# 临时保存当前位置元素；Variant 允许该函数复用到牌、身份与字符串数组。
		var temporary: Variant = array[index]
		array[index] = array[swap_index]
		array[swap_index] = temporary


## 将可序列化数组逐项转换为整数 UID 或玩家 ID；返回新数组，调用方后续修改不会影响网络动作负载。
func _int_array(values: Array) -> Array[int]:
	# 整数结果；保留输入顺序与重复项，具体规则入口负责判断是否允许重复。
	var result: Array[int] = []
	for value_variant: Variant in values:
		result.append(int(value_variant))
	return result


## 合并两组整数集合并保持首次出现顺序；适用于排除目标、直击目标等只允许追加且不应重复的共享规则字段。
func _merge_unique_int_arrays(first_values: Array, second_values: Array) -> Array[int]:
	# 合并结果；先保留规则事件显式输出顺序，再补入同步辅助接口新增但事件副本尚未包含的成员。
	var result: Array[int] = []
	for value_variant: Variant in first_values:
		# 当前整数成员；网络与回放恢复后的弱类型数值统一转换后再去重。
		var first_value: int = int(value_variant)
		if not result.has(first_value):
			result.append(first_value)
	for value_variant: Variant in second_values:
		# 当前实时成员；已由规则事件输出的值保持原位置，不重复追加。
		var second_value: int = int(value_variant)
		if not result.has(second_value):
			result.append(second_value)
	return result


## 将可序列化数组逐项转换为字符串列表；响应模式恢复保持原顺序并去除空值。
func _string_array(values: Array) -> Array[String]:
	# 字符串结果；重复模式由创建请求时的规则入口负责去重。
	var result: Array[String] = []
	for value_variant: Variant in values:
		# 当前字符串；空值不构成合法响应模式。
		var value: String = str(value_variant)
		if not value.is_empty():
			result.append(value)
	return result


## 处理网络网关交付的行为字典；网络与本地动作共用完全相同的校验入口。
func _on_network_command_received(command_data: Dictionary) -> void:
	_replication_service._on_network_command_received(command_data)


## 把网络 ChoiceResponse 转换为兼容动作入口；事件运行时仍会再次校验事件、玩家、数量和候选。
func _on_network_choice_response_received(response_data: Dictionary) -> void:
	_replication_service._on_network_choice_response_received(response_data)


## 局域网客户端接收房主定向快照；快照只驱动表现和无状态预览，不创建本地规则服务或随机源。
func _on_network_snapshot_received(snapshot_data: Dictionary) -> void:
	_replication_service._on_network_snapshot_received(snapshot_data)


## 局域网客户端接收只属于自己的兼容 UI 选择请求；其他玩家请求不会由网关定向到本连接。
func _on_network_choice_request_received(request_data: Dictionary) -> void:
	_replication_service._on_network_choice_request_received(request_data)


## 局域网客户端分发房主发送的只读表现事件；事件白名单确保网络数据只能触发既有 UI 信号。
func _on_network_game_event_received(event_type: String, event_payload: Dictionary) -> void:
	_replication_service._on_network_game_event_received(event_type, event_payload)


## 构建公开目标行为的广播载荷；只含房主已算好的只读身份观察配置与实际目标，不含任何隐藏状态。
func build_identity_behavior_payload(actor_id: int, ai_profile: Dictionary, target_ids: Array[int]) -> Dictionary:
	return _replication_service.build_identity_behavior_payload(actor_id, ai_profile, target_ids)


## 构建公开响应牌行为的广播载荷；上下文只保留身份模型读取的三个公开键，避免整段结算上下文进入网络。
func build_identity_response_payload(responder_id: int, card_definition_id: String, trick_id: String, response_context: Dictionary) -> Dictionary:
	return _replication_service.build_identity_response_payload(responder_id, card_definition_id, trick_id, response_context)


## 房主把一次公开目标行为广播给全部远端客户端；离线与 REMOTE 模式安全返回，本地观察不受影响。
func _broadcast_identity_behavior(actor_id: int, ai_profile: Dictionary, target_ids: Array[int]) -> void:
	_replication_service._broadcast_identity_behavior(actor_id, ai_profile, target_ids)


## 房主把一次公开响应牌行为广播给全部远端客户端；网络层只承载公开结算方向，不下发任何身份推断结果。
func _broadcast_identity_response(responder_id: int, card_definition_id: String, trick_id: String, response_context: Dictionary) -> void:
	_replication_service._broadcast_identity_response(responder_id, card_definition_id, trick_id, response_context)


## 清理客户端远端快照；离开房间或房主断开时调用，避免返回主菜单后仍用旧对局数据判断交互。
func clear_remote_network_state() -> void:
	_replication_service.clear_remote_network_state()


## 房主在正式开局广播或重连补发时主动重发当前状态；不推进阶段、不增加动作序号。
func replicate_current_state() -> void:
	_replication_service.replicate_current_state()


## 房主把兼容选择请求只发送给对应远端真人；本地房主和 AI 继续消费原有信号或调度器。
func _replicate_choice_request_to_remote_player(choice_data: Dictionary) -> void:
	_replication_service._replicate_choice_request_to_remote_player(choice_data)


## 对局中远端玩家掉线后标记离线托管并注册基础 AI；当前选将、选择窗口或出牌阶段均从现有统一调度入口继续。
func _on_lan_match_peer_disconnected(player_id: int, display_name: String) -> void:
	_replication_service._on_lan_match_peer_disconnected(player_id, display_name)


## 对局中远端玩家携令牌重连成功后恢复真人控制；网关已重绑连接映射，这里负责解除离线托管并补发私有数据。
## 解除托管复用统一托管入口：注销基础 AI、递增动作序号、向重连客户端重发裁剪快照并重发仍在等待的选择请求。
func _on_lan_match_peer_reconnected(player_id: int, display_name: String) -> void:
	_replication_service._on_lan_match_peer_reconnected(player_id, display_name)


## 使网关中全部断线座位预约失效；对局结束与重开新局时调用，旧对局的重连令牌不再能恢复座位。
## 重开新局时掉线玩家已不在真人映射内，其规则座位由 AI 正常补位，不存在可交还的托管状态。
func _invalidate_lan_seat_reservations() -> void:
	_replication_service._invalidate_lan_seat_reservations()


## 客户端根据房主下发的完整合法动作集合生成普通卡牌预览；该结果只控制 UI，不能替代房主最终校验。
func _get_remote_card_use_preview(player_id: int, card_uid: int, selected_target_ids: Array[int]) -> Dictionary:
	return _replication_service._get_remote_card_use_preview(player_id, card_uid, selected_target_ids)


## 客户端根据房主合法动作集合生成装备主动预览；当前实现通用支持“材料为动作牌”和“装备为动作牌”两类元数据。
func _get_remote_equipment_action_preview(player_id: int, equipment_uid: int, payload: Dictionary, selected_target_ids: Array[int]) -> Dictionary:
	return _replication_service._get_remote_equipment_action_preview(player_id, equipment_uid, payload, selected_target_ids)


## 将一条规则日志广播给全部局域网客户端；日志文本属于公开语义，不包含节点或可执行对象。
func _replicate_log_event(message: String) -> void:
	_replication_service._replicate_log_event(message)


## 广播公开牌面表现；发送前移除“哪些玩家曾私下知晓此牌”等不影响画面的内部可见性元数据。
func _replicate_card_presentation_event(presentation_data: Dictionary) -> void:
	_replication_service._replicate_card_presentation_event(presentation_data)


## 广播技能发动与卡牌使用、打出的语音表现；负载只含已公开数据，不泄露手牌归属、身份或随机种子。
func _replicate_voice_presentation_event(presentation_data: Dictionary) -> void:
	_replication_service._replicate_voice_presentation_event(presentation_data)


## 按观察者裁剪牌区移动表现；非当事人看到摸牌或私有手牌转移时只收到 UID 和统一牌背语义。
func _replicate_card_transfer_event(card_data: Dictionary, source_player_id: int, source_zone: String, target_player_id: int, target_zone: String) -> void:
	_replication_service._replicate_card_transfer_event(card_data, source_player_id, source_zone, target_player_id, target_zone)


## 广播摸牌表现批次开始；该事件只包含批次与目标玩家 ID，不包含牌面。
func _replicate_draw_batch_started_event(batch_id: int, player_id: int) -> void:
	_replication_service._replicate_draw_batch_started_event(batch_id, player_id)


## 广播摸牌表现批次完成；客户端据此统一播放已经按观察者裁剪的批次卡牌。
func _replicate_draw_batch_finished_event(batch_id: int, player_id: int) -> void:
	_replication_service._replicate_draw_batch_finished_event(batch_id, player_id)


## 广播牌面动画所有权重置信号；只含公开稳定 UID，不携带规则状态。
func _replicate_card_animation_reset_event(card_uid: int) -> void:
	_replication_service._replicate_card_animation_reset_event(card_uid)


## 广播已经实际发动的技能提示；上下文必须保持可序列化，只供目标线与中央提示消费。
func _replicate_skill_activated_event(player_id: int, skill_name: String, context: Dictionary) -> void:
	_replication_service._replicate_skill_activated_event(player_id, skill_name, context)


## 广播技能目标指示器请求；只发送来源与目标稳定ID，客户端自行解析座位锚点与绘制样式。
## 规则只在本机权威端推进，因此技能改写目标时客户端不会重跑同一段代码，必须依赖本广播才能看到同一指向。
func _replicate_skill_target_indicated_event(source_player_id: int, target_player_ids: Array[int]) -> void:
	_replication_service._replicate_skill_target_indicated_event(source_player_id, target_player_ids)


## 广播已经实际生效的装备提示；不发送装备运行时实例或触发订阅。
func _replicate_equipment_activated_event(player_id: int, equipment_name: String, context: Dictionary) -> void:
	_replication_service._replicate_equipment_activated_event(player_id, equipment_name, context)


## 广播公共选牌展示变化；五谷丰登等固定牌位对全部观察者可见，私有候选仍走定向选择请求。
func _replicate_public_card_choice_display_event(display_data: Dictionary) -> void:
	_replication_service._replicate_public_card_choice_display_event(display_data)


## 广播终局结果；客户端只更新表现和后续按钮，不在本地重复执行奖惩或胜负判定。
func _replicate_match_finished_event(winner: String) -> void:
	_replication_service._replicate_match_finished_event(winner)


## 广播阿哈时刻演出开始；客户端据此播放同一次过场动画并自行决定是否暂停本机表现。
## 与其它 _replicate_* 一致，只在本机是房主且对局活跃时发送，离线与客户端模式零副作用。
## 不做去重：单次性由 AhhaMomentSystem 的本轮额度保证，重复广播本身就是“重播”语义。
## 只广播表现，不含暂停指令：客户端是“因为自己收到表现事件而自行暂停”，不是被远端命令暂停。
func _replicate_ahha_moment_started_event(performance_count: int, source: String) -> void:
	_replication_service._replicate_ahha_moment_started_event(performance_count, source)


## 返回当前规则调用可关联的父事件 ID；无有效摘要时回退到长期对局根事件。
func _current_rule_parent_event_id() -> int:
	if state != null and state.current_event_id >= 0:
		return state.current_event_id
	return _runtime_root_event_id


## 创建并发送统一牌面表现事件；表现只携带序列化数据，不暂停规则或持有 CardInstance 引用。
func _request_card_presentation(card: CardInstance, actor_id: int, target_ids: Array[int], event_name: String, event_id: int, owns_discard_transfer: bool, indicator_stages: Array[Dictionary] = []) -> void:
	if card == null:
		return
	_emit_card_presentation(card.to_dict(), actor_id, target_ids, event_name, event_id, owns_discard_transfer, indicator_stages)


## 按已经序列化的牌面数据发送表现事件；有实体材料的转化牌用它逐张呈现材料牌面与逻辑牌标签。
## 与 _request_card_presentation 共用同一序号与事件结构，因此客户端去重、回放顺序与网络重发语义完全一致。
## 牌面数据必须与 CardInstance.to_dict() 同形（由 ConvertedCardPresentation 保证），否则界面读不到必要字段。
func _emit_card_presentation(card_data: Dictionary, actor_id: int, target_ids: Array[int], event_name: String, event_id: int, owns_discard_transfer: bool, indicator_stages: Array[Dictionary] = []) -> void:
	if card_data.is_empty():
		return
	_card_presentation_sequence += 1
	# 表现事件；递增编号、规则父事件和弃牌所有权共同决定客户端去重与回放顺序。
	var presentation: CardPresentationEvent = CardPresentationEvent.new(
		_card_presentation_sequence,
		event_id,
		event_name,
		card_data,
		actor_id,
		target_ids,
		owns_discard_transfer,
		indicator_stages
	)
	card_presentation_requested.emit(presentation.to_dict())


## 令指定角色成为「主演」；技能侧的唯一入口，由主演服务保证“场上至多一名主演”。
## 本端口只转发，不解释主演的玩法含义；成为主演后公开文本通道会立即广播新快照，
## 因此全部观察者（其他玩家界面与AI快照）都能在同一帧看到主演角标的变化。
## 返回值：主演服务缺失或目标角色不存在、已死亡、已离场时返回false，且不改变任何主演状态。
func set_starring_role(player_id: int) -> bool:
	return starring_role_service != null and starring_role_service.set_starring(player_id)


## 返回当前「主演」的稳定玩家ID；场上没有主演或主演服务缺失时返回-1。
## 该查询对所有内容与AI都只读且无副作用，不刷新快照。
func get_starring_role_player_id() -> int:
	return starring_role_service.get_starring_player_id() if starring_role_service != null else -1


## 判断指定角色当前是否为「主演」；纯查询端口，供技能条件与AI评估共用同一口径。
func is_starring_role(player_id: int) -> bool:
	return starring_role_service != null and starring_role_service.is_starring(player_id)


## 建立「被操控者的本回合由操控者执行」的权威登记。
## 该端口只表达“谁提供输入”，不改变回合归属、不推进阶段、不解释任何具体牌或技能的含义；
## 调用方（例如延时锦囊判定为梅花时的牌效）负责决定何时登记，本机制不认识「主演」等任何内容概念。
## 前置条件（任一不满足即返回false且**不产生任何副作用**）：
## ① 两名角色均存在、存活且未移出游戏；② 不允许自己操控自己（禁止自环）；
## ③ 被操控者必须是当前回合角色（本回合才有“由别人代打”的语义）；
## ④ 操控者本人当前不得正在被他人操控（禁止链式操控）。
## 幂等与顶替：重复登记同一对返回true且不产生第二条事实；同一被操控者换一名操控者时按“唯一操控者”口径顶替。
## 输入来源：离线且操控者是本机真人时注销被操控者的基础AI并由真人代打，否则保持该座位由基础AI提供输入；
## 局域网下额外向网络网关下发代理授权，无法建立授权通道时按 TURN_INPUT_DELEGATE_LAN_REASON 显式降级。
## 返回值：登记成功（含幂等重复登记）为true；前置条件失败为false。
func begin_turn_input_delegation(controlled_player_id: int, controller_player_id: int) -> bool:
	return _input_delegation_service.begin_turn_input_delegation(controlled_player_id, controller_player_id)


## 撤销操控登记；controlled_player_id 小于0表示清除全场全部登记。
## 撤销与「第一视角归还」「代理授权回收」在同一处完成，避免出现“登记已清、视角或授权仍停在别人身上”的悬空状态。
## 返回值：至少清除了一条有效登记时为true；无可清除内容时为false。
func end_turn_input_delegation(controlled_player_id: int = -1) -> bool:
	return _input_delegation_service.end_turn_input_delegation(controlled_player_id)


## 返回被操控者的操控者稳定ID；无登记、角色无效或对局不存在时返回 -1。纯查询，不写任何状态。
func get_turn_input_delegate_id(controlled_player_id: int) -> int:
	return _input_delegation_service.get_turn_input_delegate_id(controlled_player_id)


## 判断指定角色当前是否正被他人操控。纯查询端口，供技能条件、界面表现与AI评估共用同一口径。
func is_turn_input_delegated(controlled_player_id: int) -> bool:
	return _input_delegation_service.is_turn_input_delegated(controlled_player_id)


## 返回指定 actor 当前是否被规则锁定操作（正被他人操控，本人不得提交）。纯查询，不写状态。
## 本判定**不复用** PlayerState.auto_managed：后者的语义是“基础AI代打”并会注册AI策略，
## 与本机制的“真人代打”语义不可混用，否则会出现真人与AI争抢同一 actor 的提交。
func _is_turn_input_locked(actor_id: int) -> bool:
	return _input_delegation_service._is_turn_input_locked(actor_id)


## 返回本次提交的调用方是否为该 actor 的**合法输入提供者**；用于输入锁定，允许代理而拒绝本人。
## 作用域严格限定于局域网客户端会话：只有客户端存在“本机绑定身份 vs 本机当前操作对象”的分歧，
## 因此本判定只负责拦住“已把视角切给被操控者、却又用被操控者自己的身份上行”的越权提交。
## 局域网房主与离线会话由既有的网关 peer 复核与本地座次判定负责，本函数一律返回 true 以保持既有行为不变
## （离线界面、AI、技能续接都可能替其它座位提交选择，额外收紧会破坏这些正式路径）。
## submitter_player_id 为动作提供者；小于0时按本机协议身份解析（界面与内部AI路径的标准写法）。
func _is_authorized_turn_input_caller(actor_id: int, submitter_player_id: int = -1) -> bool:
	return _input_delegation_service._is_authorized_turn_input_caller(actor_id, submitter_player_id)


## 解析「谁有权提供该角色的操作」；无代理时返回该角色本人。
## 该函数是三处权限判定（正式回合动作提交、可作答人类判定、局域网房主授权复核）的**唯一代理解析入口**，
## 任何新增的权限判定都必须走它，禁止各写一份内联判断，否则会出现“能取到动作却提交被拒”或反向缺陷。
## 返回值：合法提交者的稳定 player_id；角色无效或无登记时返回 actor_id 本身。
func _resolve_turn_input_submitter(actor_id: int) -> int:
	return _input_delegation_service._resolve_turn_input_submitter(actor_id)


## 绑定局域网客户端的协议身份；由开局绑定入口调用，之后不再随界面视角变化。
## 房主与离线不调用它（其协议身份就是本地座次），因此本地授权复核仍按 local_human_player_id 判定。
func _bind_lan_bound_player_id(player_id: int) -> void:
	_input_delegation_service._bind_lan_bound_player_id(player_id)


## 返回本连接在协议与授权语义上代表的稳定玩家 ID。
## 离线与局域网房主返回 local_human_player_id：这两者的协议身份与本地座次恒等，允许“控制所有角色”改写它。
## 局域网客户端返回开局绑定值 _lan_bound_player_id：该值不随代理视角变化，是上行归属与代理授权的唯一依据。
## 方向性说明：代理提交授权、上行归属与可作答判定必须用本函数；界面呈现与动作构造用 local_human_player_id，
## 后者在局域网操控期间会被代理快照改写为被操控者，二者不可互换（互换即产生越权或界面错人）。
func _bound_local_player_id() -> int:
	return _input_delegation_service._bound_local_player_id()


## 清除指定被操控者的操控登记，并在需要时归还第一视角与回收代理授权。
## turn_player_id 与 turn_number 用于跨回合安全匹配：只有“登记时所在的那个回合角色 + 回合号”同时成立才到期，
## 因此无关角色的回合结束不会误清除别的登记（与【万死】等既有时机的双重匹配口径一致）。
## 传 TURN_INPUT_DELEGATE_NONE 表示无条件清除（显式撤销路径使用）。
## 返回值：确实清除了登记时为true。
func _clear_turn_input_delegation(controlled_player_id: int, turn_player_id: int = TURN_INPUT_DELEGATE_NONE, turn_number: int = TURN_INPUT_DELEGATE_NONE) -> bool:
	return _input_delegation_service._clear_turn_input_delegation(controlled_player_id, turn_player_id, turn_number)


## 按当前权威登记表整体重建网络网关的代理授权表。
## 授权表只有这一个写点：登记写入与登记清除各调用一次，禁止其他位置直接改网关授权，
## 否则会出现“登记已撤销但仍能代理提交”的越权缺陷（对应设计风险 RK6）。
func _rebuild_lan_proxy_authorizations() -> void:
	_input_delegation_service._rebuild_lan_proxy_authorizations()


## 判断当前会话是否属于「有房主权威的局域网对局」；离线程与联机客户端都不做代理授权下发。
func _is_lan_authority_session() -> bool:
	return _input_delegation_service._is_lan_authority_session()


## 返回本次网络动作是否由「actor 的合法输入提供者」所对应的 peer 发出；房主侧代理提交的第二道防线。
## 第一道防线在网关封包入口（peer 是否被登记为任何 actor 的代理，防止伪造封包越权）；
## 本函数把“发送者身份”与“该 actor 的合法提交者”对齐，因此它同时承担两件事：
## ① 代理授权正确性；② **回合操控的输入锁定**——被操控者的操作只能由操控者提供，被操控者本人以自己身份上行会被拒绝。
## 安全要点：本判定**只在发送者仍是有效远端真人时**才生效。命令回流信号可能在同一帧内进一步触发房主本机的
## 后续动作（例如房主收到客人提交后立即自行重开新局），此时网关的“当前发送者”仍停留在此前那个 peer 上；
## 若不校验 peer 有效性，那些房主本机动作会被误判成该远端 peer 的越权提交并整体拒绝（表现为重开后房主选将卡死）。
## 返回值：离线、房主本机提交、发送者已不是有效远端真人，或发送者确为该 actor 的合法提交者时为true。
func _is_lan_proxy_submission_authorized(action: PlayerAction) -> bool:
	return _input_delegation_service._is_lan_proxy_submission_authorized(action)


## 写入一名角色某个技能的动态显示描述；供技能把运行时进度反映到资料里显示的效果正文。
## 数据落在 PlayerState.dynamic_skill_descriptions 并随观察者快照下发，因此悬停武将资料、右键武将详情与技能按钮
## 三处显示同源；技能不得直接改 GameDatabase 的静态元数据，静态原文始终是“初始值”。
## description 传空字符串表示清除覆盖，界面回退静态元数据描述（技能复原时据此回到完整原文）。
## 描述文本可以使用成对的删除线标记（与 SkillDescriptionView 的解析标记同一对常量）把已经失效的原文片段划掉。
## 返回值：目标角色存在且技能ID非空时返回true；清除一个本就不存在的覆盖同样返回true（幂等）。
## 参数接受实例键或技能ID：内容脚本传技能ID时写入该技能的首实例；
## 需要「同名技能的多份实例各自显示不同正文」的技能（组合技能）应改传 get_instance_key()，界面按实例键精确读取。
func set_skill_display_description(player_id: int, skill_id: String, description: String) -> bool:
	# 目标角色；无效角色或空技能ID不能建立无法清理的公开状态。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or skill_id.is_empty():
		return false
	# 覆盖记录键；优先取容器中真实存在的实例键，实例尚未安装时回落到调用方传入的键，保证写入不会丢失。
	var description_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if description_key.is_empty():
		description_key = skill_id
	if description.is_empty():
		player.dynamic_skill_descriptions.erase(description_key)
	else:
		player.dynamic_skill_descriptions[description_key] = description
	refresh_public_state_snapshot()
	return true


## 写入一项武将牌左上角公开文本；相同来源ID会原位更新，多个来源由控制器按排序值稳定合成。
## view_kind 为空时表示纯文本角标，行为与既有实现完全一致；非空时表示该条目由表现层渲染为可点击按钮。
## 按钮条目不参与 character_corner_text 文本合成，因此不会改变该字符串被AI评估与既有测试断言的取值集合。
## 该参数只在状态层与快照间中性透传，控制器不解释其含义，具体打开哪种只读界面由表现层按映射决定。
func set_character_corner_text_entry(player_id: int, entry_id: String, display_text: String, order: int = 0, view_kind: String = "") -> bool:
	# 目标角色；无效角色或空来源ID不能建立无法清理的公开状态。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or entry_id.is_empty():
		return false
	if display_text.is_empty():
		return remove_character_corner_text_entry(player_id, entry_id)
	player.character_corner_text_entries[entry_id] = {"text":display_text, "order":order, "view_kind":view_kind}
	_refresh_character_corner_text(player)
	refresh_public_state_snapshot()
	return true


## 移除指定来源的武将牌左上角公开文本；其他技能条目继续保留并重新合成。
func remove_character_corner_text_entry(player_id: int, entry_id: String) -> bool:
	# 目标角色；不存在的条目保持幂等失败，不影响当前合成文本。
	var player: PlayerState = state.get_player(player_id) if state != null else null
	if player == null or entry_id.is_empty() or not player.character_corner_text_entries.has(entry_id):
		return false
	player.character_corner_text_entries.erase(entry_id)
	_refresh_character_corner_text(player)
	refresh_public_state_snapshot()
	return true


## 按排序值与来源ID合成武将牌左上角文本；相同显示文本只渲染一次，但各来源仍可独立移除。
func _refresh_character_corner_text(player: PlayerState) -> void:
	if player == null:
		return
	# 待排序条目；每项保存稳定来源ID、显示文本与整数顺序。
	var ordered_entries: Array[Dictionary] = []
	for entry_id_variant: Variant in player.character_corner_text_entries.keys():
		# 当前来源ID；字符串次序作为相同order时的稳定次级排序。
		var entry_id: String = str(entry_id_variant)
		# 当前条目数据；异常旧格式安全回退为空文本并在后续跳过。
		var entry_data: Dictionary = player.character_corner_text_entries.get(entry_id_variant, {}) as Dictionary
		# 当前显示文本；空文本不占用武将牌提示区域。
		var display_text: String = str(entry_data.get("text", ""))
		if display_text.is_empty():
			continue
		# 按钮条目只供表现层渲染可点击控件，不进入文本合成；旧存档条目没有view_kind字段，取默认空值走原路径。
		if not str(entry_data.get("view_kind", "")).is_empty():
			continue
		# 当前排序记录；插入排序避免依赖闭包或运行时对象进入状态层。
		var sortable_entry: Dictionary = {"entry_id":entry_id, "text":display_text, "order":int(entry_data.get("order", 0))}
		# 当前插入位置；order较小的条目优先显示，相同order按来源ID字典序排列。
		var insertion_index: int = ordered_entries.size()
		for existing_index: int in range(ordered_entries.size()):
			# 已存在排序记录；仅用于比较稳定基础字段。
			var existing_entry: Dictionary = ordered_entries[existing_index]
			if int(sortable_entry.get("order", 0)) < int(existing_entry.get("order", 0)) or (int(sortable_entry.get("order", 0)) == int(existing_entry.get("order", 0)) and entry_id < str(existing_entry.get("entry_id", ""))):
				insertion_index = existing_index
				break
		ordered_entries.insert(insertion_index, sortable_entry)
	# 已显示文本集合；多个同名持续效果共享一行提示，任一来源移除不会误删仍存在的其他来源。
	var displayed_texts: Dictionary = {}
	# 最终文本行；换行交给现有左上角提示组件直接渲染。
	var text_lines: Array[String] = []
	for entry: Dictionary in ordered_entries:
		# 当前合成文本；重复名称不再追加第二行。
		var text_line: String = str(entry.get("text", ""))
		if displayed_texts.has(text_line):
			continue
		displayed_texts[text_line] = true
		text_lines.append(text_line)
	player.character_corner_text = "\n".join(text_lines)


## 立即发布当前权威状态快照；内容脚本在公开持续状态于规则时机内结束时调用，不能借此修改任何规则数据。
func refresh_public_state_snapshot() -> void:
	_emit_state()


## 写入一条迁移期规则事件记录并同步 GameState；所有记录默认挂在当前对局根事件下。
func _record_runtime_event(event_name: String, event_type: String, context: Dictionary = {}, result: Dictionary = {}, parent_id: int = -2) -> int:
	if event_scheduler == null:
		return -1
	# 实际父事件 ID；-2 表示使用根事件，-1 明确表示独立根级事件。
	var resolved_parent_id: int = _runtime_root_event_id if parent_id == -2 else parent_id
	var event_id: int = event_scheduler.record_event(event_name, event_type, context, resolved_parent_id, result)
	if state != null:
		state.current_event_id = event_id
		_append_runtime_history_record()
	return event_id


## 创建并派发一条标准规则时机；player/source/target 分别用于四角色触发关系，数据只允许基础可序列化值。
func emit_rule_timing(event_name: String, player_id: int = -1, source_id: int = -1, target_id: int = -1, event_data: Dictionary = {}, parent_id: int = -2) -> RuleEvent:
	return _emit_rule_timing(event_name, player_id, source_id, target_id, event_data, parent_id)


## 步骤内容的时机入口；派发前登记原事件所有权，触发预算耗尽后可直接让出当前帧。
## 下一步骤读取sequence.waiting_event的最终data；不要在本次调用后同步消费窗口结果。
func emit_sequence_timing(sequence: RuleStepSequence, event_name: String, player_id: int = -1, source_id: int = -1, target_id: int = -1, event_data: Dictionary = {}, parent_id: int = -2) -> RuleEvent:
	# 步骤拥有的原事件；不在玩法data中混入恢复标志。
	var event: RuleEvent = RuleEvent.new(event_name, source_id, target_id, event_data, player_id)
	event.step_owned = true
	sequence.wait_for_timing(event)
	return _dispatch_rule_event(event, parent_id)


## 控制器内部标准时机入口；公共内容端口与核心流程共用同一派发、排序和历史记录实现。
func _emit_rule_timing(event_name: String, player_id: int = -1, source_id: int = -1, target_id: int = -1, event_data: Dictionary = {}, parent_id: int = -2) -> RuleEvent:
	# 当前规则事件；构造函数深复制上下文，避免触发完成后仍被调用方修改。
	var event: RuleEvent = RuleEvent.new(event_name, source_id, target_id, event_data, player_id)
	return _dispatch_rule_event(event, parent_id)


## 统一派发同步规则事件；普通总线后按四角色、firstDo、优先级和座次执行新触发器，最终写入事件历史。
func _dispatch_rule_event(event: RuleEvent, parent_id: int = -2) -> RuleEvent:
	if event == null:
		return null
	# 实际父事件；-2沿用当前事件栈，显式-1允许创建独立迁移记录。
	var resolved_parent_id: int = _current_rule_parent_event_id() if parent_id == -2 else parent_id
	event.event_id = state.current_event_id if state != null else -1
	event.parent_id = resolved_parent_id
	_dispatch_timing_service_event(event)
	_record_runtime_event(event.name, "trigger", {"player_id":event.player_id, "source_id":event.source_id, "target_id":event.target_id, "data":event.data.duplicate(true)}, event.to_dict(), resolved_parent_id)
	return event


## 以可暂停模式派发一条规则时机；所有入口包括 CardUseEvent 子事件都共用此封装，确保同一时机的技能按座次依次询问。
func _dispatch_timing_service_event(event: RuleEvent) -> void:
	if event == null:
		return
	_ensure_timing_service()
	# 派发前已有的请求 ID；只有回调新建的选择才会暂停当前触发续列，嵌套时机结束后恢复外层快照。
	var previous_initial_choice_request_id: int = _rule_timing_initial_choice_request_id
	# 外层派发状态；嵌套时机返回后必须恢复，避免把后续非时机选择误识别为等待触发的技能。
	var previous_dispatching_state: bool = _is_dispatching_rule_timing
	# 派发前已存在的触发续列数；嵌套调用只同步排空自己新建的分片，不越过旧外层选择续列。
	var deferred_dispatch_count_before: int = trigger_manager.get_deferred_dispatch_count() if trigger_manager != null else 0
	_rule_timing_initial_choice_request_id = int(_pending_card_choice.get("request_id", -1))
	_is_dispatching_rule_timing = true
	_active_rule_timing_events.append(event)
	timing_service.dispatch(event)
	# 纯同步父牌效还不能在返回后跨帧保留调用栈；因此无选择的新分片必须在父逻辑继续前受控排空。
	# 已创建真实选择时依然保留续列，由选择提交后的统一结算管线恢复。
	var synchronous_resume_slice_count: int = 0
	while not event.step_owned and trigger_manager != null and not has_pending_card_choice() and not trigger_manager.has_pending_content() and (trigger_manager.is_dispatch_deferred(event) or trigger_manager.get_deferred_dispatch_count() > deferred_dispatch_count_before):
		if synchronous_resume_slice_count >= maxi(max_settlement_steps_per_pass, 1):
			# 超限时终止的当前触发子树事件数；清空后父规则可按取消结果继续安全收尾。
			var aborted_dispatch_count: int = trigger_manager.abort_all_deferred_dispatches("trigger_dispatch_slice_limit")
			if not event.is_terminal():
				event.cancel("trigger_dispatch_slice_limit")
			_record_settlement_fault("trigger_dispatch_slice_limit", {
				"event_name":event.name,
				"resume_slice_count":synchronous_resume_slice_count,
				"aborted_dispatch_count":aborted_dispatch_count,
			})
			break
		synchronous_resume_slice_count += 1
		timing_service.resume_next_deferred_dispatch()
	_active_rule_timing_events.erase(event)
	_is_dispatching_rule_timing = previous_dispatching_state
	_rule_timing_initial_choice_request_id = previous_initial_choice_request_id


## 确保时机服务始终绑定当前状态、总线和重新开局后新建的 TriggerManager；测试替换 GameState 时也无需手工重建。
func _ensure_timing_service() -> void:
	if trigger_manager == null:
		trigger_manager = TriggerManager.new()
	_configure_rule_dispatch_guards()
	if timing_service == null:
		timing_service = RuleTimingService.new(event_bus, trigger_manager, state)
	else:
		timing_service.configure(event_bus, trigger_manager, state)
	timing_service.set_trigger_pause_condition(Callable(self, "_should_pause_rule_timing_dispatch"))


## 把检查器中的分片与递归上限同步给当前普通总线和有序触发器；重建或测试替换实例后也可重复调用。
func _configure_rule_dispatch_guards() -> void:
	if event_bus != null:
		event_bus.max_nested_dispatch_depth = max_rule_timing_dispatch_depth
		if not event_bus.dispatch_faulted.is_connected(_on_rule_dispatch_faulted):
			event_bus.dispatch_faulted.connect(_on_rule_dispatch_faulted)
	if trigger_manager != null:
		trigger_manager.content_wait_condition = Callable(self, "_rule_event_waits_for_native_children")
		if not trigger_manager.handler_started.is_connected(_on_trigger_handler_started):
			trigger_manager.handler_started.connect(_on_trigger_handler_started)
		if not trigger_manager.handler_finished.is_connected(_on_trigger_handler_finished):
			trigger_manager.handler_finished.connect(_on_trigger_handler_finished)
		trigger_manager.max_handlers_per_slice = max_trigger_handlers_per_slice
		trigger_manager.max_nested_dispatch_depth = max_rule_timing_dispatch_depth
		if not trigger_manager.dispatch_faulted.is_connected(_on_rule_dispatch_faulted):
			trigger_manager.dispatch_faulted.connect(_on_rule_dispatch_faulted)


## 接收普通总线或有序触发器的局部熔断；统一转成结算故障，不再触发任何规则时机。
func _on_rule_dispatch_faulted(dispatch_fault: Dictionary) -> void:
	# 派发层故障副本；嵌套字典保留原始reason、事件名与深度便于诊断。
	var stable_dispatch_fault: Dictionary = dispatch_fault.duplicate(true)
	_record_settlement_fault("rule_timing_dispatch_fault", {"dispatch_fault":stable_dispatch_fault})


## 判断当前有序触发是否应在本技能询问后暂停；派发前已存在的响应或选牌不会被误识别为新询问。
func _should_pause_rule_timing_dispatch() -> bool:
	if not _is_dispatching_rule_timing or _pending_card_choice.is_empty():
		return false
	return int(_pending_card_choice.get("request_id", -1)) != _rule_timing_initial_choice_request_id


## 在一个选择完整恢复且没有后续选择时继续询问同一时机的剩余技能；续列可再次创建选择并保持原座次顺序。
func _resume_deferred_rule_timing_dispatches() -> void:
	if timing_service == null or has_pending_card_choice() or state == null or state.game_over:
		return
	# 续列回调同样可能新建下一条技能询问；复用派发标记以让 TriggerManager 再次安全暂停。
	var previous_initial_choice_request_id: int = _rule_timing_initial_choice_request_id
	var previous_dispatching_state: bool = _is_dispatching_rule_timing
	_rule_timing_initial_choice_request_id = -1
	_is_dispatching_rule_timing = true
	# 每次只恢复最内层一条续列；管线会在两条续列之间优先检查该技能新建的判定或其他子流程。
	timing_service.resume_next_deferred_dispatch()
	_is_dispatching_rule_timing = previous_dispatching_state
	_rule_timing_initial_choice_request_id = previous_initial_choice_request_id


## 把一条运行时历史增量追加到 GameState；相同 sequence 已存在时不会重复写入。
## 当前实现由调度器共享追加最新不可变记录，调用方不再取得或复制整条字典。
func _append_runtime_history_record() -> void:
	if state == null or event_scheduler == null:
		return
	# 历史条目写入后保持不可变；状态层只拥有独立数组结构，与调度器共享字典可消除长局回放的第二份深拷贝。
	event_scheduler.append_latest_history_reference_to(state.event_history)


## 运行时事件开始回调；只把摘要 ID 和历史写入权威状态，不暴露 GameEvent 可变引用。
func _on_runtime_event_started(event_data: Dictionary) -> void:
	if state == null:
		return
	state.current_event_id = int(event_data.get("event_id", -1))
	_append_runtime_history_record()


## 运行时事件完成回调；父事件 ID 成为当前摘要，根级完成后回到对局根事件。
func _on_runtime_event_finished(event_data: Dictionary) -> void:
	if state == null:
		return
	state.current_event_id = int(event_data.get("parent_id", _runtime_root_event_id))
	if state.current_event_id < 0:
		state.current_event_id = _runtime_root_event_id
	_append_runtime_history_record()
	if str(event_data.get("name", "")) == "CardUseEvent":
		_schedule_settlement_pipeline_resume()


## 记录事件运行时的无等待死循环熔断；故障事件已经被调度器中断，本入口只同步历史并向玩家给出长期可诊断日志。
func _on_runtime_event_faulted(fault_data: Dictionary) -> void:
	if state == null:
		return
	_append_runtime_history_record()
	# 故障事件名称与步骤；日志不包含Callable或内部对象，联机客户端可沿既有日志复制通道看到相同保护结果。
	var event_name: String = str(fault_data.get("event_name", "unknown"))
	# 故障步骤下标；-1仅用于防御异常旧摘要，正常熔断始终提供实际步骤。
	var event_step: int = int(fault_data.get("step", -1))
	add_log("【流程保护】事件%s的步骤%d发生无等待循环，已中断该事件并继续父流程。" % [event_name, event_step])


## 运行时选择请求回调；保存完整权威摘要，GameState.to_dict 后续可按观察者继续裁剪候选。
func _on_runtime_choice_requested(request_data: Dictionary) -> void:
	if state == null:
		return
	state.current_choice_request = request_data.duplicate(true)
	state.current_event_id = int(request_data.get("event_id", state.current_event_id))
	_append_runtime_history_record()
	if network_gateway != null and network_gateway.mode == NetworkGateway.Mode.REMOTE:
		# 联网请求对象；从运行时快照恢复基础字段后交给网关发送，传输端不获得 Callable。
		var request: ChoiceRequest = ChoiceRequest.from_dict(request_data)
		network_gateway.send_choice_request(request)


## 运行时选择完成回调；只清除匹配的当前请求，避免新请求被旧响应回调误删。
func _on_runtime_choice_resolved(request_data: Dictionary, _response_data: Dictionary) -> void:
	if state == null:
		return
	if int(state.current_choice_request.get("request_id", -1)) == int(request_data.get("request_id", -2)):
		state.current_choice_request.clear()
	_append_runtime_history_record()


## 为机缘选择队列同步当前操作者；只处理离线全角色控制归属，不生成或广播完整对局快照。
func prepare_opportunity_chooser(player_id: int) -> void:
	_prepare_offline_controlled_view(player_id)


## 公开刷新当前状态快照；独立规则组件完成自身可序列化状态更新后通过本入口通知UI与网络。
func refresh_state_snapshot() -> void:
	_emit_state()


## 向现有观察者快照补充每名角色已经发动的限定技ID与当前实际安装的技能ID；
## 运行时技能对象仍留在权威控制器内，不进入网络或UI，快照里只出现稳定ID字符串。
func _append_limited_skill_usage_to_snapshot(snapshot: Dictionary) -> void:
	for player_variant: Variant in snapshot.get("players", []) as Array:
		# 当前玩家快照；已发动限定技是公开事实，所有观察者读取相同稳定ID数组。
		var player_snapshot: Dictionary = player_variant as Dictionary
		# 当前玩家ID；无效占位玩家获得空数组，不尝试读取运行时技能表。
		var player_id: int = int(player_snapshot.get("player_id", -1))
		player_snapshot["used_limited_skill_ids"] = get_used_limited_skill_ids(player_id) if player_id >= 0 else []
		# 已消耗固有额度的全部技能**实例键**；额外包含觉醒技，供技能按钮把觉醒技也显示为“已释放”变淡状态。
		# 与 used_limited_skill_ids 分开维护：【光覆】等复原入口只处理普通限定技，不能因界面需要而改变其候选集合。
		player_snapshot["used_intrinsic_use_skill_ids"] = get_used_limited_skill_ids(player_id, true) if player_id >= 0 else []
		# 当前实际安装的技能**实例键**；界面据此判断“这个技能现在是否还在这名角色身上”，并逐份渲染同名技能。
		# 失去技能（如【留白】）会卸载实例，因此该列表随之收缩，悬停资料与右键详情不需要任何名单就能同步收敛；
		# 反过来，之后新获得的技能会立刻出现在列表里，界面无需额外判定即可显示。
		# 输出实例键而非技能ID：首实例键即技能ID（旧读取方与旧回放不受影响），序号实例键额外保留同名技能的多份实例。
		# 需要技能ID语义的读取方走 SkillDefinition.collect_snapshot_skill_ids / snapshot_has_skill，两者都会先还原再比较。
		player_snapshot["installed_skill_ids"] = get_installed_skill_keys(player_id) if player_id >= 0 else []


## 发出面向本地玩家的状态快照，并让网络网关保留公共同步入口。
## 本入口同时是「远端提交上下文」的边界：一旦进入状态广播，后续任何动作都属于本机界面产生的动作，
## 不能继续继承上一个远端客人的 peer 身份（否则房主在收到客人提交后立即重开新局时，自己的选将会被误判成越权）。
func _emit_state() -> void:
	if state == null:
		return
	if network_gateway != null:
		network_gateway.clear_current_incoming_peer()
	_prepare_offline_controlled_view()
	# 正常运行时历史由事件信号逐条增量同步；只有计数失配才执行全量校准，避免长对局每次界面刷新都复制完整回放。
	if event_scheduler != null and state.event_history.size() != event_scheduler.get_event_history_count():
		state.event_history = event_scheduler.get_event_history_reference_copy()
	# 本地界面快照；仅公开本地玩家手牌和自身身份。
	var local_snapshot: Dictionary = state.to_dict(local_human_player_id, false)
	_append_limited_skill_usage_to_snapshot(local_snapshot)
	# 本地手气卡私有状态；只包含本人的剩余张数与按钮权限。
	local_snapshot["starting_hand_mulligan"] = starting_hand_mulligan.to_dict(local_human_player_id) if state.current_phase == "starting_hand_mulligan" and starting_hand_mulligan != null else {}
	# 本地待办请求清单；并行无懈会让本人同时拥有多条请求，界面据此对账而不是依赖单槽位请求编号。
	local_snapshot["local_pending_choice_request_ids"] = _get_pending_choice_request_ids(local_human_player_id)
	state_changed.emit(local_snapshot)
	# 本地选将类私有快照；初次选将与房主调整 AI 共用同一选将面板协议。
	var local_selection_snapshot: Dictionary = _get_character_selection_snapshot(local_human_player_id)
	if not local_selection_snapshot.is_empty():
		character_selection_changed.emit(local_selection_snapshot)
	if network_gateway != null and network_gateway.is_lan_host() and network_gateway.is_lan_match_active():
		for peer_id_variant: Variant in network_gateway.get_remote_player_assignments().keys():
			# 当前远端 peer 与其稳定玩家 ID；每人单独生成私有快照，禁止广播同一观察者数据。
			var peer_id: int = int(peer_id_variant)
			# 当前远端观察者稳定玩家 ID；无效映射不生成快照，避免错误公开私有数据。
			var viewer_id: int = int(network_gateway.get_remote_player_assignments().get(peer_id, -1))
			if viewer_id < 0:
				continue
			# 当前实际操作的 actor；先决定视角，再发送唯一一份快照，避免中间视角清空活动窗口。
			var delegated_view_target_id: int = _resolve_delegated_operator_id(viewer_id)
			# 观察者裁剪快照；随机种子属于权威端私有信息，联网下不发送给任何客户端。
			var remote_snapshot: Dictionary = state.to_dict(viewer_id, false)
			_append_limited_skill_usage_to_snapshot(remote_snapshot)
			remote_snapshot.erase("random_seed")
			# 该观察者被授权代提交的 actor 列表；操控者据此才能以被操控者的 actor 上行。
			# 未获授权的观察者得到空数组，其快照与改动前逐字节等价（不存在新增信息泄漏面）。
			var controlled_actor_ids: Array[int] = _get_controlled_actor_ids_for_controller(viewer_id)
			remote_snapshot[SNAPSHOT_CONTROLLED_ACTOR_IDS_KEY] = controlled_actor_ids.duplicate()
			# 本地合法动作；只发送给实际行动玩家，用于客户端无状态预览，最终提交仍由房主重新校验。
			remote_snapshot["local_legal_actions"] = get_legal_actions(viewer_id) if state.current_phase == "play" and state.current_player_id == viewer_id else []
			# 选将私有快照；候选仅进入对应观察者的定向状态包，其他玩家只能看到公开确认状态。
			remote_snapshot["character_selection"] = _get_character_selection_snapshot(viewer_id)
			# 手气卡私有快照；每名远端玩家只接收自己的剩余张数和确认状态。
			remote_snapshot["starting_hand_mulligan"] = starting_hand_mulligan.to_dict(viewer_id) if state.current_phase == "starting_hand_mulligan" and starting_hand_mulligan != null else {}
			# 观察者本人的待办请求清单；并行无懈的多条私有请求无法由单槽位 current_choice_request 表达，
			# 缺少本字段时客户端会在随后的任一快照把仍在等待的无懈窗口误清并永久停在询问阶段。
			# 操控者的清单包含其被授权 actor 的待办，否则代打期间被操控者的响应窗口不会出现在操控者界面上。
			remote_snapshot["local_pending_choice_request_ids"] = _get_pending_choice_request_ids_for_controller(viewer_id)
			if not controlled_actor_ids.has(delegated_view_target_id):
				network_gateway.send_snapshot_to_peer(remote_snapshot, peer_id)
			# 代操控权重快照：以被操控者为观察者裁剪后定向发给其操控者，使操控者能看到被操控者的完整手牌与技能栏。
			# 只发给操控者本人，且列表为空时不生成任何额外封包（授权缺失即逐字节回退到改动前行为）。
			# 代操控视角目标（操控者同时操作本体与被操控者）：目标由唯一解析入口给出，在 {操控者, 被操控者} 内跟随当前待办请求。
			# 目标是操控者本人时**不下发**代理快照——上面那份普通快照已经表达了同一视角（观察者即操控者），
			# 若仍下发以被操控者为观察者的快照，客户端 local_human_player_id 会被改写回被操控者，
			# 使 chooser_id == 操控者 的响应窗口（例如被操控者用【杀】指向操控者时的【闪】）在界面上被静默丢弃。
			# 授权列表 turn_input_controlled_actor_ids 已在上面照常下发，因此操控者以被操控者 actor 代提交的权限不受影响。
			for controlled_actor_id: int in controlled_actor_ids:
				if controlled_actor_id != delegated_view_target_id:
					continue
				var delegated_snapshot: Dictionary = state.to_dict(controlled_actor_id, false)
				_append_limited_skill_usage_to_snapshot(delegated_snapshot)
				delegated_snapshot.erase("random_seed")
				delegated_snapshot[SNAPSHOT_DELEGATED_VIEWER_ID_KEY] = controlled_actor_id
				# 每份网络快照都携带连接的完整授权；客户端按包替换授权集合，不能依赖上一份包残留。
				delegated_snapshot[SNAPSHOT_CONTROLLED_ACTOR_IDS_KEY] = controlled_actor_ids.duplicate()
				# 被操控者视角下的合法动作与待办；操控者替他打牌与作答都依赖这两项。
				delegated_snapshot["local_legal_actions"] = get_legal_actions(controlled_actor_id) if state.current_phase == "play" and state.current_player_id == controlled_actor_id else []
				delegated_snapshot["local_pending_choice_request_ids"] = _get_pending_choice_request_ids_for_controller(viewer_id)
				network_gateway.send_snapshot_to_peer(delegated_snapshot, peer_id)


## 清除与指定角色相关的全部操控登记；死者的两种角色都要覆盖。
## ①该角色作为被操控者：撤销其本回合登记；②该角色作为操控者：撤销以其为操控者的全部登记（操控回落为本人）。
## 返回值：确实清除了至少一条登记时为true。
func _clear_turn_input_delegation_for_player(player_id: int) -> bool:
	if state == null or player_id < 0:
		return false
	var controlled_actor_ids: Array[int] = _get_controlled_actor_ids_for_controller(player_id)
	controlled_actor_ids.append(player_id)
	var cleared_any: bool = false
	for controlled_actor_id: int in controlled_actor_ids:
		if _clear_turn_input_delegation(controlled_actor_id):
			cleared_any = true
	return cleared_any


## 返回指定操控者当前被授权代提交的 actor 列表；无授权时返回空数组。纯查询，不写状态。
func _get_controlled_actor_ids_for_controller(controller_player_id: int) -> Array[int]:
	var result: Array[int] = []
	if state == null or controller_player_id < 0:
		return result
	for player: PlayerState in state.players:
		if player != null and player.turn_input_delegate_id == controller_player_id:
			result.append(player.player_id)
	return result


## 返回指定观察者应收到的待办选择请求清单；操控者的清单额外并入其被授权 actor 的待办。
## 合并后操控者界面才能同时处理自己的响应与被操控者的响应，避免代打期间被操控者的窗口悬停。
func _get_pending_choice_request_ids_for_controller(controller_player_id: int) -> Array[int]:
	var result: Array[int] = _get_pending_choice_request_ids(controller_player_id)
	for controlled_actor_id: int in _get_controlled_actor_ids_for_controller(controller_player_id):
		for request_id: int in _get_pending_choice_request_ids(controlled_actor_id):
			if not result.has(request_id):
				result.append(request_id)
	return result


## 在离线“控制所有角色”模式中选择当前需要操作的角色，并把唯一第一视角切换到该稳定玩家ID。
## 选将、车轮战抓将与手气卡属于开局配置阶段，始终保持原真人与内置AI控制，不参与动态接管。
## 补充（回合操控补全）：本函数同时是**回合操控接管**的唯一落点；两种接管模式共用同一个“谁最需要输入”的提示解析，
## 因此新增任何“需要某人作答”的请求类型时只需扩展 `_resolve_pending_operator_hint()` 一处，不会出现两条链路漂移。
func _prepare_offline_controlled_view(explicit_player_id: int = -1) -> bool:
	# 房主本机沿用同一发布入口，但只切换视角，不复用离线全角色控制的 AI 注册副作用。
	if network_gateway != null and network_gateway.is_lan_host():
		return _prepare_lan_host_controlled_view(explicit_player_id)
	if state == null or network_gateway == null or network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		return false
	if state.current_phase in ["character_selection", "wheel_duel_selection", "starting_hand_mulligan", "ai_character_adjustment", "game_start"]:
		return false
	# 当前最需要玩家输入的角色提示；两种接管模式共用同一排序，禁止各自内联判断（否则必然出现“能取到动作却看不到窗口”的分歧）。
	var requested_operator_id: int = _resolve_pending_operator_hint(explicit_player_id)
	# 回合操控优先：登记是规则事实，其优先级高于“控制所有角色”这一本地设置。
	# 因此本机是当前回合角色的操控者时，第一视角无条件落在被操控者身上，即使该设置关闭也生效。
	# 修正（操控者同时操作本体与被操控者）：“无条件落在被操控者身上”只在**没有属于操控者本人的待办请求**时成立；
	# 一旦当前最需要输入的角色就是操控者本人（例如被操控者用【杀】指向操控者、要求操控者出【闪】），
	# 第一视角必须交还给操控者，否则该响应窗口既无真人输入也无AI输入，被操控者的回合会永久悬停。
	var delegated_viewer_id: int = _resolve_delegated_viewer_id(requested_operator_id)
	if delegated_viewer_id >= 0:
		# 接管前先记住本机真人；重复接管时不覆盖已保存值，保证整个操控期间归位目标稳定。
		if not _offline_delegated_view_active:
			_offline_delegated_viewer_id = local_human_player_id
			_offline_delegated_view_active = true
		return _set_offline_manual_control_player(delegated_viewer_id)
	if not _control_all_characters_enabled:
		return false
	# 目标第一视角玩家ID；直接使用上面已经解析好的提示，保证与回合操控分支的优先级完全同源。
	var target_player_id: int = requested_operator_id
	var target_player: PlayerState = state.get_player(target_player_id)
	if target_player == null or not target_player.alive or target_player.out_of_game:
		return false
	return _set_offline_manual_control_player(target_player_id)


## 按同一操作者解析结果切换房主界面；协议身份保持开局绑定值，撤销登记后自动归位。
## 返回是否改变视角，供选择发布入口在窗口出现前先发送正确的手牌与待办快照。
func _prepare_lan_host_controlled_view(explicit_player_id: int = -1) -> bool:
	if state == null or not _is_lan_authority_session():
		return false
	# 房主连接的稳定身份；不随当前展示的角色改变。
	var host_player_id: int = _bound_local_player_id()
	# 当前真正需要输入的角色；无操控登记时回到房主本人。
	var target_player_id: int = _resolve_delegated_operator_id(host_player_id, explicit_player_id)
	if target_player_id < 0:
		target_player_id = host_player_id
	if local_human_player_id == target_player_id:
		return false
	local_human_player_id = target_player_id
	return true


## 返回当前“最需要玩家输入”的角色 player_id 提示；无任何待办时回落到当前回合角色。纯查询，不写状态。
## 优先级与既有“控制所有角色”链路逐条一致（本条链是本项目唯一的操作者排序实现，新增请求类型只在此处扩展）：
## ① 显式请求者（响应窗口与技能续接在发布请求时显式传入）；
## ② 机缘选择者（并行投票没有单一选择者时回退首名待投玩家，控制全部角色仍可在一个本地界面依次代管所有票）；
## ③ 普通待办选牌 `_pending_card_choice` 的选择者；
## ④ 并行无懈 `_pending_negation_choices` 的首个选择者；
## ⑤ 当前回合角色。
## 关键：本函数只回答“谁最需要输入”，**不判断该角色是否由本机操作**；归属过滤由调用方完成，
## 因此回合操控分支可以复用它来在 {操控者, 被操控者} 之间二选一，而不需要第二份排序。
func _resolve_pending_operator_hint(explicit_player_id: int = -1) -> int:
	if state == null:
		return -1
	# 目标第一视角玩家ID；显式选择请求优先，避免响应者与当前回合角色不同时界面仍停留在旧角色。
	var target_player_id: int = explicit_player_id
	if target_player_id < 0 and str(state.opportunity_state.get("stage", "")) == "choosing":
		# 当前机缘选择者；并行投票没有单一选择者时回退首名待投玩家，控制全部角色仍可在一个本地界面依次代管所有票。
		target_player_id = int(state.opportunity_state.get("current_chooser_id", -1))
		if target_player_id < 0:
			# 当前并行待投集合；首项由机缘组件按参与顺序维护，选择后会自动切到下一项。
			var pending_opportunity_actor_ids: Array = state.opportunity_state.get("pending_chooser_ids", []) as Array
			if not pending_opportunity_actor_ids.is_empty():
				target_player_id = int(pending_opportunity_actor_ids[0])
	if target_player_id < 0 and not _pending_card_choice.is_empty():
		target_player_id = int(_pending_card_choice.get("chooser_id", -1))
	if target_player_id < 0 and not _pending_negation_choices.is_empty():
		for request_variant: Variant in _pending_negation_choices.values():
			var request_data: Dictionary = request_variant as Dictionary
			target_player_id = int(request_data.get("chooser_id", -1))
			if target_player_id >= 0:
				break
	if target_player_id < 0:
		target_player_id = state.current_player_id
	return target_player_id


## 返回指定角色当前是否可以作为第一视角目标（存在、存活且未离场）。纯查询，不写状态。
## 死亡或离场的角色不能成为第一视角：其登记由清理路径移除，本判定只做安全兜底。
func _is_viewable_actor(player_id: int) -> bool:
	if state == null or player_id < 0:
		return false
	var player: PlayerState = state.get_player(player_id)
	return player != null and player.alive and not player.out_of_game


## 返回指定角色当前是否“由本机真人代打”（其操控者就是本机真人）。纯查询，不写状态。
## 必要性：操控期间本机真人会把自己的第一视角在操控者与被操控者之间来回切换，
## 任何“切走的角色就交还基础AI”的既有逻辑都必须先用本判定排除仍由本机真人负责的角色，
## 否则会出现真人与基础AI同时向同一 actor 提交（表现为被操控者的回合被AI抢走）。
## 识别“本机真人是谁”必须用从不被接管改写的影子值 `_offline_human_identity_id`，
## 不能直接读 `local_human_player_id`——后者在接管期间就是被操控者，会让判定恒为假。
func _is_delegated_to_local_human(player_id: int) -> bool:
	if state == null or player_id < 0:
		return false
	var delegate_id: int = get_turn_input_delegate_id(player_id)
	if delegate_id == TURN_INPUT_DELEGATE_NONE:
		return false
	var local_human_identity: int = _offline_human_identity_id if _offline_human_identity_id >= 0 else _bound_local_player_id()
	return delegate_id == local_human_identity


## 返回指定操控者在“同时操作自己与被操控者”语义下**当前真正需要提供输入**的角色 player_id；无需代理视角时返回 -1。
## 语义来源（需求原文）：操控者是同时操控自己原来的角色和被操控角色的，可以参考设置中的“控制所有角色”。
## 因此操控期间的操作目标是一个**两人集合 {操控者, 被操控者}**，本函数按当前待办请求在这两人之间二选一：
## ① 当前最需要输入的角色就是操控者本人且其可显示 → 返回操控者（被操控者打向操控者时的响应窗口靠这一条交还视角）；
## ② 当前最需要输入的角色是某个被操控者且其可显示 → 返回该被操控者（并行无懈等场景下可能同时存在多条待办）；
## ③ 其余情形（无待办、或待办落在集合外的第三人身上）→ 返回首个可显示的被操控者，即本回合的归属者。
## 集合外的第三人**不得**成为代理视角目标：它的输入由自己的基础AI提供，交给操控者会同时抢走被操控者的操作入口。
## 本函数是离线第一视角与局域网定向代理快照的**唯一操作者解析入口**，两条通道必须共用它，禁止各自内联判断。
func _resolve_delegated_operator_id(controller_player_id: int, explicit_player_id: int = -1) -> int:
	if state == null or controller_player_id < 0:
		return -1
	# 该操控者当前被授权代提交的全部 actor；为空表示它没有任何操控登记，本机制完全不介入。
	var controlled_actor_ids: Array[int] = _get_controlled_actor_ids_for_controller(controller_player_id)
	if controlled_actor_ids.is_empty():
		return -1
	# 当前最需要输入的角色提示；排序由唯一实现给出，本函数只做归属过滤。
	var requested_operator_id: int = _resolve_pending_operator_hint(explicit_player_id)
	# 并行无懈的首条全局待办可能属于第三人；在本连接的双角色集合内重新找首条，避免漏掉本体响应。
	if explicit_player_id < 0 and _pending_card_choice.is_empty():
		for choice_variant: Variant in _pending_negation_choices.values():
			# 当前候选请求的选择者；只接受本操控者本人或其被授权 actor。
			var chooser_id: int = int((choice_variant as Dictionary).get("chooser_id", -1))
			if chooser_id == controller_player_id or controlled_actor_ids.has(chooser_id):
				requested_operator_id = chooser_id
				break
	if requested_operator_id == controller_player_id and _is_viewable_actor(controller_player_id):
		return controller_player_id
	if controlled_actor_ids.has(requested_operator_id) and _is_viewable_actor(requested_operator_id):
		return requested_operator_id
	# 回落到本回合归属者；登记前置条件保证被操控者必然是当前回合角色，正常情况下首项即它。
	for controlled_actor_id: int in controlled_actor_ids:
		if _is_viewable_actor(controlled_actor_id):
			return controlled_actor_id
	return -1


## 同一 LAN 真人代打两个 actor 时仅显示当前操作者的无懈窗口；其余请求仍保留在权威并行表中。
## AI 请求和普通独立连接保持原发布规则，前一窗口放弃后由统一重发入口显示下一条。
func _is_delegated_choice_current_operator(choice_data: Dictionary) -> bool:
	if not _is_lan_authority_session() or not _pending_negation_choices.has(int(choice_data.get("request_id", -1))):
		return true
	# 请求归属 actor；代理只改变输入提供者，不改变响应牌的使用者。
	var chooser_id: int = int(choice_data.get("chooser_id", -1))
	if ai_coordinator != null and ai_coordinator.is_ai_controlled(chooser_id):
		return true
	# 实际提交者；没有操控登记的真人继续独立并行作答。
	var submitter_id: int = _resolve_turn_input_submitter(chooser_id)
	return _get_controlled_actor_ids_for_controller(submitter_id).is_empty() or _resolve_delegated_operator_id(submitter_id) == chooser_id


## 返回离线对局中“因回合操控登记而必须接管”的角色 player_id；无需接管时返回 -1。纯查询，不写状态。
## 判定条件三者同时成立：当前回合角色正被他人操控、操控者就是本机真人、且接管目标当前仍然可显示。
## 该函数是离线第一视角归属的**唯一代理解析入口**，`_prepare_offline_controlled_view` 只调用它，不重复判定。
## 关键：识别“本机真人是谁”必须用 _offline_delegated_view_active 判别，因为接管本身已经改写了 local_human_player_id；
## 直接拿它比较会把接管后的被操控者误判成操控者，使接管从第二帧起失效并导致界面卡在被操控者视角。
## explicit_player_id 是当前最需要输入的角色提示，由调用方经 `_resolve_pending_operator_hint()` 给出；
## 本函数把它转交 `_resolve_delegated_operator_id()`，使操控者本人也能成为接管目标（操控者同时操作本体与被操控者）。
func _resolve_delegated_viewer_id(explicit_player_id: int = -1) -> int:
	if state == null or network_gateway == null or network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		return -1
	# 当前回合角色；被操控者必然是它（登记前置条件保证），因此只需查询它一条。
	var controlled_player_id: int = state.current_player_id
	if controlled_player_id < 0:
		return -1
	var delegate_id: int = get_turn_input_delegate_id(controlled_player_id)
	if delegate_id == TURN_INPUT_DELEGATE_NONE:
		return -1
	# 本机真人的协议身份：未接管时读取当前本地座次，已接管时沿用接管前的操控者ID，
	# 保证同一登记在整个回合内稳定解析出同一视角（重复调用 _emit_state 不会让视角漂移）。
	var local_human_identity: int = _offline_human_identity_id if _offline_human_identity_id >= 0 else _bound_local_player_id()
	# 只有本机真人担任操控者时才接管第一视角；操控者是AI时该座位仍由基础AI推进，界面不应跟着换人。
	if delegate_id != local_human_identity:
		return -1
	# 接管目标在 {操控者, 被操控者} 内由待办请求决定；两者都不可显示时返回 -1（死亡或离场后由清理路径移除登记）。
	return _resolve_delegated_operator_id(local_human_identity, explicit_player_id)


## 切换全角色控制当前接管者；上一名非主角色恢复基础AI，新目标停止AI并成为本地第一视角。
## 例外（回合操控）：仍由本机真人代打的角色**不交还基础AI**。操控期间本机真人会在操控者与被操控者之间来回切换第一视角
## （被操控者打向操控者时视角要跳回操控者作答），若每次切走都把被操控者交还给基础AI，
## 就会出现真人与基础AI同时向同一 actor 提交，表现为被操控者的回合被AI抢走。
func _set_offline_manual_control_player(target_player_id: int) -> bool:
	if state == null or target_player_id < 0:
		return false
	# 切换前第一视角；返回值只表达界面是否需要立即重发快照。
	var previous_viewer_id: int = local_human_player_id
	if _offline_manually_controlled_player_id >= 0 and _offline_manually_controlled_player_id != _primary_offline_human_player_id and _offline_manually_controlled_player_id != target_player_id:
		if not _is_delegated_to_local_human(_offline_manually_controlled_player_id):
			ai_coordinator.register_basic_ai(_offline_manually_controlled_player_id)
	_offline_manually_controlled_player_id = -1
	if target_player_id != _primary_offline_human_player_id:
		ai_coordinator.unregister_ai(target_player_id)
		_offline_manually_controlled_player_id = target_player_id
	local_human_player_id = target_player_id
	# 本机真人身份影子值：只在“谁在操作本机”真的改变时同步（主真人与全角色控制切换），
	# 回合操控接管的调用不改变它，否则接管第一帧之后就无法再识别谁是操控者。
	if not _offline_delegated_view_active and network_gateway != null and network_gateway.mode == NetworkGateway.Mode.OFFLINE:
		_offline_human_identity_id = target_player_id
	return previous_viewer_id != local_human_player_id


## 响应设置中的实时全角色控制开关；关闭后立即恢复原真人视角，开启后接管当前规则操作者。
func _on_control_all_characters_changed(enabled: bool) -> void:
	if network_gateway == null or network_gateway.mode != NetworkGateway.Mode.OFFLINE or _primary_offline_human_player_id < 0:
		_control_all_characters_enabled = false
		return
	_control_all_characters_enabled = enabled
	if state == null:
		return
	state.match_options["control_all_characters_enabled"] = _control_all_characters_enabled
	if not enabled:
		if _offline_manually_controlled_player_id >= 0 and _offline_manually_controlled_player_id != _primary_offline_human_player_id:
			ai_coordinator.register_basic_ai(_offline_manually_controlled_player_id)
		_offline_manually_controlled_player_id = -1
		local_human_player_id = _primary_offline_human_player_id
		# 废弃接管期间创建的旧AI等待任务；关闭后必须使用新令牌重新安排当前选择或出牌动作。
		_ai_drive_token += 1
		_scheduled_ai_drive_token = -1
		_scheduled_ai_choice_request_id = -1
		# 同时无懈窗口的AI计时器不经过统一AI进度入口（该入口对无懈非空直接返回）；关闭接管时必须逐请求重启，
		# 并把属于恢复后主真人的窗口重新发给界面，否则整轮无懈询问会永久悬停。
		_redrive_pending_negation_ai_tasks()
		_republish_manual_player_choice(local_human_player_id)
		_emit_state()
		_ensure_ai_progress_after_resolution()
		return
	# 开启方向必须无条件刷新快照：视角切换与开关标志写入两种变化各自都需要广播，旧的反向条件恰好漏掉视角已切换的一侧。
	_emit_state()
	# 切换后的第一视角可能正有待办选择；立即重发窗口，避免玩家接管后面对空白操作区。
	_republish_manual_player_choice(local_human_player_id)


## 返回面向指定观察者的选将类私有快照；普通选将与房主 AI 调整阶段互斥。
func _get_character_selection_snapshot(viewer_id: int) -> Dictionary:
	if state == null:
		return {}
	if state.current_phase == "wheel_duel_selection" and wheel_duel_selection != null:
		return wheel_duel_selection.to_dict(viewer_id)
	if state.current_phase == "character_selection" and character_selection != null:
		# 基础选将私有快照；候选、首次身份和最终名额全部仍由服务独立裁剪。
		var selection_snapshot: Dictionary = character_selection.to_dict(viewer_id)
		# 是否存在任意真人已提交的座次身份预览；没有预览时必须继续显示首任领袖公开武将。
		var has_active_custom_assignment_preview: bool = false
		if character_selection.custom_assignment_enabled and (character_selection.phase == CharacterSelectionService.PHASE_LEADER or character_selection.phase == CharacterSelectionService.PHASE_CUSTOM):
			for player: PlayerState in state.players:
				if character_selection.has_custom_assignment_preview(player.player_id):
					has_active_custom_assignment_preview = true
					break
		# 当前预览领袖；预览应用后 state.players 的一号位就是当前领袖，空武将表示真人尚未最终选将。
		var preview_leader: PlayerState = state.players[0] if not state.players.is_empty() else null
		# 当前领袖是否已经确认最终武将；确认后立即公开其当前牌面，即使本轮没有额外座次身份预览也不回退到首任领袖旧武将。
		var preview_leader_has_confirmed_character: bool = preview_leader != null and not character_selection.get_selection(preview_leader.player_id).is_empty()
		# 是否已经进入自选投射状态；首任领袖提交后即使没有保留中的预览字典，也必须以当前一号位覆盖旧领袖快照。
		var uses_projected_custom_leader: bool = character_selection.phase == CharacterSelectionService.PHASE_CUSTOM or has_active_custom_assignment_preview or preview_leader_has_confirmed_character
		if uses_projected_custom_leader and preview_leader != null and preview_leader.identity == character_selection.get_first_seat_identity():
			selection_snapshot["leader_player_id"] = preview_leader.player_id
			selection_snapshot["leader_character_id"] = preview_leader.character_id
		return selection_snapshot
	if state.current_phase == "ai_character_adjustment" and ai_character_adjustment != null:
		# AI 调整选将快照；补充当前目标显示名只用于标题，不扩大服务对玩家状态的依赖。
		var adjustment_snapshot: Dictionary = ai_character_adjustment.to_selection_dict(viewer_id)
		if not adjustment_snapshot.is_empty():
			var target_player: PlayerState = state.get_player(int(adjustment_snapshot.get("target_player_id", -1)))
			adjustment_snapshot["target_display_name"] = target_player.display_name if target_player != null else "AI角色"
		return adjustment_snapshot
	return {}


## 拒绝动作并返回 false，统一错误信号与调用结果。
func _reject(message: String) -> bool:
	_last_action_rejection_message = message
	action_rejected.emit(message)
	return false


## 查找指定身份玩家；标准身份局中领袖查询只会返回一人。
## 返回当前角色在摸牌阶段的基础摸牌数；2v2与车轮战保留首回合惩罚，过关斩将敌方在此基础上叠加关卡摸牌增强。
func _get_phase_draw_base_count(player_id: int) -> int:
	if state == null:
		return 2
	var match_mode: String = identity_rules.normalize_mode(str(state.match_mode))
	var result: int = 2
	if (match_mode == IdentityRules.MODE_TEAM2V2 or match_mode == IdentityRules.MODE_WHEEL_DUEL) and state.turn_number == 1 and not state.players.is_empty() and state.players[0].player_id == player_id:
		# 仅2v2与车轮战的一号位全场首个回合生效；过关斩将玩家首回合保持常规摸2张。
		result = 1
	# 摸牌阶段加成机缘统一从角色历史汇总；过关斩将敌方与普通机缘角色不再维护两套数值来源。
	result += get_acquired_opportunity_effect_total(player_id, "draw_phase_bonus")
	return result


func _find_player_by_identity(identity: String) -> PlayerState:
	for player: PlayerState in state.players:
		if player.identity == identity:
			return player
	return null


## 判断玩家当前牌源或装备是否能提供指定响应模式；不依赖任何具体卡牌定义 ID。
func _player_has_response_pattern(player: PlayerState, response_pattern: String) -> bool:
	if player == null or response_pattern.is_empty():
		return false
	for card: CardInstance in player.get_playable_cards():
		if _get_provided_response_pattern(GameDatabase.get_card(card.definition_id)) == response_pattern:
			return true
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备定义；装备响应入口自行判断是否支持指定模式。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null and equipment_definition.can_offer_equipment_response(self, player.player_id, [response_pattern]):
			return true
	return false


## 通知当前玩家全部装备：持有者刚刚使用或打出了一张实体牌。
func _notify_equipment_card_consumed(owner_id: int, used_card: CardInstance, was_hand_card: bool) -> void:
	if used_card == null:
		return
	# 装备持有者；不存在或死亡角色不触发装备效果。
	var owner: PlayerState = state.get_player(owner_id)
	if owner == null or not owner.alive:
		return
	# 当前装备快照；装备源码可依据牌色、来源区域和回合归属决定是否排队。
	var equipment_cards: Array = owner.equipment.values().duplicate()
	for equipment_variant: Variant in equipment_cards:
		# 当前装备实体；定义缺失时安全跳过。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null:
			equipment_definition.on_owner_card_consumed(self, owner_id, used_card, was_hand_card)


## 通知全部自动发现的卡牌定义：指定玩家开始新回合；卡牌文件自行重置专属状态。
func _notify_card_definitions_turn_started(player_id: int) -> void:
	for definition_variant: Variant in GameDatabase.card_definitions.values():
		# 当前静态卡牌定义；回合钩子不得在对象中保存对局状态。
		var definition: CardDefinition = definition_variant as CardDefinition
		if definition != null:
			definition.on_turn_started(self, player_id)


## 通知全部自动发现的卡牌定义：指定玩家回合结束或中断；卡牌文件自行清理持续状态。
func _notify_card_definitions_turn_ended(player_id: int, interrupted: bool) -> void:
	for definition_variant: Variant in GameDatabase.card_definitions.values():
		# 当前静态卡牌定义；interrupted 只描述回合终止方式，不改变调用顺序。
		var definition: CardDefinition = definition_variant as CardDefinition
		if definition != null:
			definition.on_turn_ended(self, player_id, interrupted)


## 将一条装备延后触发加入先进先出队列；上下文必须只包含可序列化字段。
func queue_equipment_trigger(owner_id: int, equipment_uid: int, equipment_definition_id: String, context: Dictionary) -> void:
	if equipment_uid < 0 or equipment_definition_id.is_empty():
		return
	# 队列条目；装备 UID 防止等待期间换装后误发动同名新装备。
	var trigger_data: Dictionary = context.duplicate(true)
	trigger_data["owner_id"] = owner_id
	trigger_data["equipment_uid"] = equipment_uid
	trigger_data["equipment_definition_id"] = equipment_definition_id
	_queued_equipment_triggers.append(trigger_data)


## 在没有其他活动选择时依次启动装备延后触发；具体条件、询问和效果全部由装备文件实现。
func process_next_equipment_trigger() -> void:
	while state != null and not state.game_over and not has_pending_card_choice() and not _queued_equipment_triggers.is_empty():
		# 当前待处理触发；按实体牌实际使用或打出的顺序先进先出。
		var trigger_data: Dictionary = _queued_equipment_triggers.pop_front() as Dictionary
		# 装备持有者；等待期间死亡时本条触发失效。
		var owner_id: int = int(trigger_data.get("owner_id", -1))
		var owner: PlayerState = state.get_player(owner_id)
		if owner == null or not owner.alive:
			continue
		# 创建触发的装备实体；必须仍位于持有者任意装备槽且 UID 完全一致。
		var equipment_card: CardInstance
		for equipment_variant: Variant in owner.equipment.values():
			var candidate: CardInstance = equipment_variant as CardInstance
			if candidate.uid == int(trigger_data.get("equipment_uid", -1)):
				equipment_card = candidate
				break
		if equipment_card == null or equipment_card.definition_id != str(trigger_data.get("equipment_definition_id", "")):
			continue
		# 装备源码定义；返回后若创建了选择，请求会阻止 while 继续取下一条。
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition != null:
			equipment_definition.begin_queued_equipment_trigger(self, owner_id, trigger_data)

## 基础无懈可击策略；根据身份关系和锦囊收益方向决定是否自动响应。
func _should_auto_negate(responder: PlayerState, source_id: int, target_id: int, trick_id: String, currently_negated: bool) -> bool:
	return _negation_round_service._should_auto_negate(responder, source_id, target_id, trick_id, currently_negated)


## 返回两个身份的简化阵营关系，供基础自动响应使用。
func _identity_attitude(from_identity: String, to_identity: String) -> int:
	# 本局模式；斗地主与 2v2 按同身份为友、异身份为敌的简化态度。
	var match_mode: String = identity_rules.normalize_mode(str(state.match_mode) if state != null else IdentityRules.MODE_IDENTITY)
	if match_mode == IdentityRules.MODE_DOUDIZHU or match_mode == IdentityRules.MODE_TEAM2V2 or match_mode == IdentityRules.MODE_WHEEL_DUEL:
		if from_identity == to_identity and not from_identity.is_empty():
			return 1
		if match_mode == IdentityRules.MODE_DOUDIZHU:
			if from_identity == "landlord" and to_identity == "landlord":
				return 1
			if from_identity == "peasant" and to_identity == "peasant":
				return 1
		if match_mode == IdentityRules.MODE_TEAM2V2:
			if from_identity == "blue" and to_identity == "blue":
				return 1
			if from_identity == "red" and to_identity == "red":
				return 1
		return -1
	if from_identity == "renegade":
		return -1
	if from_identity == to_identity:
		return 1
	if from_identity in ["leader", "loyalist"] and to_identity in ["leader", "loyalist"]:
		return 1
	return -1


## 返回卡牌规则提示使用的武将名；武将尚未公开或配置缺失时才回退玩家显示名。
func _player_character_name(player: PlayerState) -> String:
	if player == null:
		return "未知武将"
	# 当前稳定武将 ID；空值表示尚未完成选将，不能显示“未知武将”覆盖仍有意义的玩家名。
	var character_id: String = player.character_id
	if character_id.is_empty():
		return player.display_name
	# 当前配置武将名；数据仓库统一保证中文显示名，异常配置仍使用玩家名保持提示可定位。
	var character_name: String = GameDatabase.resolve_character_name(character_id)
	return character_name if not character_name.is_empty() else player.display_name


## 将伤害属性 ID 转换为日志文本。
func _nature_text(nature: String) -> String:
	return {"normal":"普通", "fire":"火焰", "thunder":"雷电"}.get(nature, nature)


## 将身份 ID 转换为界面与日志文本。
func _identity_text(identity: String) -> String:
	return {
		"leader":"领袖",
		"loyalist":"忠臣",
		"rebel":"反贼",
		"renegade":"内奸",
		"landlord":"地主",
		"peasant":"农民",
		"blue":"蓝方",
		"red":"红方",
	}.get(identity, identity)


## 将获胜方 ID 转换为界面与日志文本。
func _winner_text(winner: String) -> String:
	return {
		"leader_and_loyalists":"领袖与忠臣",
		"rebels":"反贼",
		"renegade":"内奸",
		"landlords":"地主",
		"peasants":"农民",
		"blue_team":"蓝方",
		"red_team":"红方",
		# 胜者为王：只有一名存活者时胜出，使用独立获胜 ID，避免与身份局内奸阵营混淆。
		"last_survivor":"最后的胜者",
	}.get(winner, winner)


## 阶段切换通知完成后才修改公开阶段；选择期间发生跳过、死亡或换回合时旧切换不再生效。
func _change_phase_then(timing_name: String, player_id: int, source_id: int, target_id: int, event_data: Dictionary, parent_event_id: int, on_completed: Callable) -> void:
	# 切换起点身份；只允许原对局、原回合、原公开阶段继续，避免异步技能已经推进后重复推进。
	var transition_context: Dictionary = {"match_id":state.match_id, "turn_number":state.turn_number, "phase":state.current_phase, "player_id":state.current_player_id}
	# 显式两步；phaseChange是状态改变前的通知，实际入口在全部子内容结束后重新校验。
	var steps: Array[Callable] = [
		func(sequence: RuleStepSequence) -> void: emit_sequence_timing(sequence, timing_name, player_id, source_id, target_id, event_data, parent_event_id),
		func(sequence: RuleStepSequence) -> void:
			if state != null and not state.game_over and state.match_id == str(sequence.context.match_id) and state.turn_number == int(sequence.context.turn_number) and state.current_player_id == int(sequence.context.player_id) and state.current_phase == str(sequence.context.phase) and on_completed.is_valid():
				on_completed.call(),
	]
	run_rule_sequence(steps, transition_context)


## 子阶段按创建身份归属，不以当前公开phase或是否存在选牌猜测完成状态。
func _sequence_waits_for_child_phase(sequence: RuleStepSequence) -> bool:
	return (not _active_independent_play_phase.is_empty() and int(_active_independent_play_phase.get("phase_id", -1)) != sequence.enclosing_play_phase_id) or (not _active_extra_discard_phase.is_empty() and int(_active_extra_discard_phase.get("phase_id", -1)) != sequence.enclosing_discard_phase_id) or (not _active_extra_draw_phase.is_empty() and int(_active_extra_draw_phase.get("phase_id", -1)) != sequence.enclosing_extra_draw_phase_id)


## 只检查最内层父内容；子阶段中新建的规则序列已记录外层阶段身份，仍能正常推进。
func _top_sequence_waits_for_child_phase() -> bool:
	# 仅读取栈顶身份，不复制完整续接上下文与诊断访问表。
	var sequence: RuleStepSequence = _rule_sequences.get(_rule_continuations.top_sequence_id()) as RuleStepSequence
	return sequence != null and _sequence_waits_for_child_phase(sequence)


## 返回是否存在归属指定独立额外出牌阶段实例的延后结算条目；纯查询，不修改任何队列。
##
## 语义：条目在 defer_skill_settlement 时记录登记瞬间活动的独立阶段实例号，
## 因此 phase_id 相等即表示“该然后步骤属于这个子阶段自己”，与父序列遗留的 -1 条目严格区分。
## 传入 -1 或负数时始终返回 false：父序列遗留条目不属于任何子阶段，只能由外层时机正常排空。
func _has_phase_scoped_deferred_settlement(phase_id: int) -> bool:
	return _find_phase_scoped_deferred_settlement_index(phase_id) >= 0


## 返回首个归属指定独立额外出牌阶段实例的延后结算条目下标；无匹配时返回 -1。
##
## 纯查询：不弹出、不修改队列顺序，调用方仍通过既有 _resume_deferred_skill_settlements(index) 消费。
## 只返回第一个匹配项是为了保持原登记顺序，并与既有“每次只恢复一项”的排空契约一致。
func _find_phase_scoped_deferred_settlement_index(phase_id: int) -> int:
	if phase_id < 0:
		return -1
	for settlement_index: int in range(_deferred_skill_settlements.size()):
		if int(_deferred_skill_settlements[settlement_index].get("registered_play_phase_id", -1)) == phase_id:
			return settlement_index
	return -1


## 统计归属指定独立额外出牌阶段实例的延后结算条目数量；仅用于诊断输出与故障详情，不修改队列。
func _count_phase_scoped_deferred_settlements(phase_id: int) -> int:
	if phase_id < 0:
		return 0
	# 命中计数；逐项按键读取，缺字段的旧记录按 -1 处理，因此永远不会被计入任何真实阶段。
	var matched_count: int = 0
	for settlement: Dictionary in _deferred_skill_settlements:
		if int(settlement.get("registered_play_phase_id", -1)) == phase_id:
			matched_count += 1
	return matched_count


## 去除已归档子身份，返回仍未完成的原生内容；after未结束也必须继续等待。
func _native_events_pending(event_ids: Array[int]) -> bool:
	# 当前子身份下标；逆序删除已归档项，保留仍在执行完整after的事件。
	for index: int in range(event_ids.size() - 1, -1, -1):
		if event_scheduler == null or not event_scheduler.is_event_pending(event_ids[index]):
			event_ids.remove_at(index)
	return not event_ids.is_empty()


## 有序触发器通过原窗口查询子内容；不按当前栈顶猜测祖先是否完成。
func _rule_event_waits_for_native_children(event: RuleEvent) -> bool:
	if event == null:
		return false
	return _native_events_pending(event.pending_native_event_ids) or _rule_sequences_pending(event.pending_rule_sequence_ids)


## 规则子内容只按自身身份判断完成；父序列最后一步已运行也不能提前释放对子内容的等待。
func _rule_sequences_pending(sequence_ids: Array[int]) -> bool:
	# 已结束子序列的下标；只依赖活动内容索引，不依据当前是否存在人类选择猜测完成。
	for index: int in range(sequence_ids.size() - 1, -1, -1):
		if not _rule_sequences.has(sequence_ids[index]):
			sequence_ids.remove_at(index)
	return not sequence_ids.is_empty()


## 初次和恢复后的处理器都显式进入原窗口；普通总线的外层窗口仍由派发包装持有。
func _on_trigger_handler_started(event: RuleEvent) -> void:
	_active_rule_timing_events.append(event)


## 从最近一层匹配窗口返回；重开清理栈后旧回调安全退出。
func _on_trigger_handler_finished(event: RuleEvent) -> void:
	# 当前回调对应层级；同一窗口外层派发包装仍可保留。
	var index: int = _active_rule_timing_events.rfind(event)
	if index >= 0:
		_active_rule_timing_events.remove_at(index)
