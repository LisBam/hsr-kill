extends RefCounted

## 单个 arrangeTrigger 窗口只拥有本次待选项、固定座次和已执行身份。跨窗口等待由 TriggerManager 统一管理。

## 关联时机保留原对象，后续技能与恢复读取同一份修改后的上下文。
var event: RuleEvent

## 起点到各座的距离从零递增。未绑座位的规则回调排在最后一座之后、lastDo 之前。
var _seat_ranks: Dictionary = {}

## 已打开的分组。首组为0，普通组为相对座次加1，尾组位于最后一个普通组之后。
var _current_group: int = 0

## 本窗口按执行顺序排列的剩余登记。条件不成立的同级项在整级无人可用前仍然保留。
var pending: Array[Dictionary] = []

## 已执行的技能实例和持有者组合。获得同一技能不能重复触发，原本独立的订阅仍各自处理。
var _done: Dictionary = {}

## 排序请求仅在本窗口保存答案，不会在回放或子窗口中复用旧选择。
var decision: Dictionary = {}

## 本次同级筛选的下一个位置。仅预算耗尽时保留，询问、技能变动和执行回调前归零。
var scan_index: int = 0

## 本轮筛选的可见技能，按登记顺序记录每一实例的第一个合法入口。分片时不重复检查已扫描项。
var available: Dictionary = {}


## 固定一圈环形座次。不依赖哈希表的遍历顺序，也不读取可变的当前回合。
func _init(window_event: RuleEvent, start_player_id: int, seats: Array[int]) -> void:
	event = window_event
	# 起点不存在时保持桌面原顺序，空桌时仅按登记与优先级处理全局项。
	var start: int = maxi(seats.find(start_player_id), 0)
	for offset: int in range(seats.size()):
		_seat_ranks[seats[(start + offset) % seats.size()]] = offset


## 比较顺序对应 firstDo、逐座普通组和 lastDo。首尾跨座按优先级，普通组在每一座内比较优先级。
func precedes(left: Dictionary, right: Dictionary) -> bool:
	if left.group != right.group:
		return left.group < right.group
	if left.priority != right.priority:
		return left.priority > right.priority
	if left.seat != right.seat:
		return left.seat < right.seat
	return left.registration_id < right.registration_id


## 窗口拥有排序字段的副本。运行时新获得的技能只可加入尚未走过的座位，不得抢回已结束的首组。
func add(entry: Dictionary, acquired: bool = false) -> void:
	# 同一订阅可同时属于不同窗口，座次必须按各自的起点计算。
	var item: Dictionary = entry.duplicate()
	item.seat = int(_seat_ranks.get(item.owner_player_id, _seat_ranks.size()))
	item.group = 0 if item.first_do else (_seat_ranks.size() + 2 if item.last_do else item.seat + 1)
	item.identity = "%d/%s" % [item.owner_player_id, item.skill_key]
	if acquired:
		if item.group < _current_group or _done.has(item.identity):
			return
		for existing: Dictionary in pending:
			if existing.registration_id == item.registration_id:
				return
		pending.insert(pending.bsearch_custom(item, precedes), item)
		reset_scan()
	else:
		pending.append(item)


## 进入待处理分组。仅当整组没有可用技能时才前进，跨优先级或跨座不回溯。
func enter_group() -> void:
	_current_group = int(pending[0].group)


## 先移出 todo 再调用技能，避免回调内移除并重获同一技能再次进入本窗口。
func consume(item: Dictionary) -> void:
	pending.erase(item)
	if not str(item.skill_key).is_empty():
		_done[item.identity] = true
	decision = {}
	reset_scan()


## 当前段是否仍有候选需要检查。只查看下一项，避免每次处理一个静默订阅都遍历完整同级段。
func has_more_in_tier() -> bool:
	return scan_index < pending.size() and pending[scan_index].group == _current_group and pending[scan_index].priority == pending[0].priority


## 条件只在同一次筛选内有效。保留上一轮玩家的决定，供新筛选核对登记代次。
func reset_scan() -> void:
	scan_index = 0
	available = {}
