class_name TriggerManager
extends RefCounted

## 事件化触发器管理器。它只收集、排序和执行触发器，不负责创建卡牌、修改体力或移动实体牌。

## 触发派发局部熔断信号；数据只含稳定事件字段与计数，不对外泄漏回调或所有者引用。
signal dispatch_faulted(fault_data: Dictionary)

## 单个处理器进入/退出的内容边界；宿主据此识别选择恢复后新建子事件的窗口归属。
signal handler_started(event: RuleEvent)
signal handler_finished(event: RuleEvent)

## 高级触发器允许的角色关系；无效字符串会在注册阶段被拒绝，避免静默变成全局触发。
const VALID_ROLES: Array[String] = ["player", "source", "target", "global"]

## 每个规则时机各自持有原始座次、候选和已完成集合，嵌套内容不能共享可变游标。
const TriggerWindow = preload("res://scripts/core/trigger_window.gd")

## 每个同步分片最多检查的有序触发器数；默认64在常规技能数量下保持同步，大型扩展时通过续列让出流程控制权。
var max_handlers_per_slice: int = 64

## 同一调用栈允许的嵌套规则时机深度；默认32允许正常伤害与响应嵌套，超限时只取消新的内层事件。
var max_nested_dispatch_depth: int = 32

## 可选内容等待查询，接收原RuleEvent；只查询子内容是否结束，不创建或驱动玩法。
var content_wait_condition: Callable

## 触发器注册序号；同优先级、同座次时按注册顺序稳定执行。
var _next_registration_id: int = 1

## 以稳定事件名为键的触发器数组；数组内容通过 arrange 按角色座次重新排序。
var _handlers: Dictionary = {}

## 当前仍有效的订阅身份集合；排序快照可保留次序，但失去技能或卸载后不能再执行旧注册项。
var _active_registration_ids: Dictionary = {}

## 因可选技能询问、嵌套子时机或单分片预算而暂停的有序触发续列；每项保存原事件与尚未处理的窗口。
## 数组尾部是最内层时机，确保嵌套触发完成后再恢复外层座次询问。
var _deferred_dispatches: Array[Dictionary] = []

## 当前同步调用栈内正在派发的规则事件；用于流程边界立即终止尚未返回的旧时机，不承担事件排序或玩法状态职责。
var _active_windows: Array[TriggerWindow] = []

## 当前有序触发派发的同步嵌套深度；最外层为1，全部返回后必须回到0。
var _dispatch_depth: int = 0

## 最近一次触发器局部熔断摘要；空字典表示当前实例尚未发生派发故障。
var _last_fault: Dictionary = {}

## 当前管理器累计触发器故障数；仅用于测试、日志与停滞诊断，不参与技能判定。
var _fault_count: int = 0


## 注册一个触发器。role 可取 player、source、target、global；first_do/last_do 控制分组顺序。
## skill_key 标识动态安装的技能实例。无实例键的底层订阅保持固定快照，不在派发期间追加入队。
## order_choice 只在同座、同级且存在多个可排序技能时调用，排序结果通过窗口私有 decision 交回。
func subscribe(event_name: String, owner: Object, callback: Callable, priority: int = 0, owner_player_id: int = -1, role: String = "global", first_do: bool = false, last_do: bool = false, condition: Callable = Callable(), skill_key: String = "", label: String = "", order_choice: Callable = Callable()) -> int:
	if event_name.is_empty() or not callback.is_valid() or not VALID_ROLES.has(role):
		return -1
	# 当前触发器记录；不保存事件或控制器引用，只保存可解绑 owner 和行为回调。
	var entry: Dictionary = {
		"registration_id": _next_registration_id,
		"owner": owner,
		"callback": callback,
		"priority": priority,
		"owner_player_id": owner_player_id,
		"role": role,
		"first_do": first_do,
		"last_do": last_do,
		"condition": condition,
		"skill_key": skill_key,
		"label": label,
		"order_choice": order_choice,
	}
	_next_registration_id += 1
	if not _handlers.has(event_name):
		_handlers[event_name] = []
	(_handlers[event_name] as Array).append(entry)
	_active_registration_ids[int(entry["registration_id"])] = true
	if not skill_key.is_empty():
		for window: TriggerWindow in _active_windows:
			_add_acquired_skill(window, event_name, entry)
		for deferred: Dictionary in _deferred_dispatches:
			_add_acquired_skill(deferred.window, event_name, entry)
	return int(entry["registration_id"])


## 技能安装可补入当前与外层尚未结束的同名窗口，已关闭的座次和已发动的实例不会再次执行。
func _add_acquired_skill(window: TriggerWindow, event_name: String, entry: Dictionary) -> void:
	if window.event.name == event_name and not window.event.is_terminal():
		window.add(entry, true)


## 注销一个所有者的全部触发器；角色、技能或场景卸载都必须调用该方法。
func unsubscribe_owner(owner: Object) -> void:
	# 分片中途卸载的订阅可能已在当前候选内，恢复前须重新检查其余同级项。
	for window: TriggerWindow in _active_windows:
		window.reset_scan()
	for deferred: Dictionary in _deferred_dispatches:
		deferred.window.reset_scan()
	for event_name_variant: Variant in _handlers.keys():
		# 当前事件名；过滤掉属于待卸载 owner 的处理器。
		var event_name: String = str(event_name_variant)
		var retained: Array = []
		for entry_variant: Variant in _handlers[event_name] as Array:
			# 当前触发器记录；无效 owner 也不再继续保留，防止长期累积。
			var entry: Dictionary = entry_variant as Dictionary
			if entry.get("owner") == owner or not is_instance_valid(entry.get("owner") as Object):
				_active_registration_ids.erase(int(entry.get("registration_id", -1)))
				continue
			retained.append(entry)
		_handlers[event_name] = retained


## 排序预览只返回当前有效项；正式派发保留暂不满足条件的同级技能，在每个处理器后重新筛选。
func arrange(event_name: String, start_player_id: int, seat_order: Array[int], event: RuleEvent = null) -> Array[Dictionary]:
	# 使用与派发相同的窗口排序，不暴露注册表的可变字典。
	var window: TriggerWindow = _open_window(event_name, start_player_id, seat_order, event)
	# 预览时过滤无效订阅，保留调用者原有的只读查询语义。
	var filtered: Array[Dictionary] = []
	for entry: Dictionary in window.pending:
		if _eligible(entry, event):
			filtered.append(entry)
	return filtered


## 只在开启时固定座次与订阅身份，动态条件在活动栈内求值，防止条件重入绕开递归保护。
func _open_window(event_name: String, start_player_id: int, seat_order: Array[int], event: RuleEvent) -> TriggerWindow:
	# 每个时机有独立待处理组，外层的已处理部分不参与子时机排序。
	var window: TriggerWindow = TriggerWindow.new(event, start_player_id, seat_order)
	for entry: Dictionary in _handlers.get(event_name, []):
		window.add(entry)
	window.pending.sort_custom(window.precedes)
	return window


## 回调、持有者和订阅身份都必须存活。条件的目标被释放时视为失效，不能把它当成未注册条件。
func _eligible(entry: Dictionary, event: RuleEvent) -> bool:
	if not _active_registration_ids.has(entry.registration_id) or not is_instance_valid(entry.owner) or not (entry.callback as Callable).is_valid():
		return false
	if event == null:
		return true
	if not _matches_role(entry, event):
		return false
	# 同一技能执行后允许尚未触发的条件由假变真或由真变假。
	var condition: Callable = entry.condition
	return condition.is_null() or (condition.is_valid() and bool(condition.call(event)))


## 执行已经排列的触发器；每个回调前重新检查 condition，支持前一项修改事件后停止后续触发。
func dispatch(event: RuleEvent, start_player_id: int, seat_order: Array[int], pause_condition: Callable = Callable()) -> RuleEvent:
	if event == null:
		return null
	if event.is_terminal():
		return event
	_execute_arranged_slice(_open_window(event.name, start_player_id, seat_order, event), pause_condition)
	return event


## 在活动事件栈内执行一个排序分片；初次派发与选择后续接共用同一重入边界。
func _execute_arranged_slice(window: TriggerWindow, pause_condition: Callable) -> bool:
	# 首次进入与暂停恢复持有完全相同的事件对象和座次快照。
	var event: RuleEvent = window.event
	# 恢复回调也可能重新派发同一事件对象；这与初次回调重入使用相同局部熔断。
	if _active_windows.any(func(active: TriggerWindow) -> bool: return active.event == event) or is_dispatch_deferred(event):
		event.cancel("trigger_reentrant_event")
		_record_dispatch_fault("trigger_reentrant_event", event)
		return false
	# 分片恢复时仍可创建新内层时机；每次进入都必须受同一深度上限约束。
	if _dispatch_depth >= maxi(max_nested_dispatch_depth, 1):
		event.cancel("trigger_recursion_limit")
		_record_dispatch_fault("trigger_recursion_limit", event)
		return false
	_dispatch_depth += 1
	_active_windows.append(window)
	# 本分片是否仍有未完成续列；离开活动栈后由调用方决定是否终结事件。
	var deferred_again: bool = _dispatch_arranged(window, pause_condition)
	_active_windows.erase(window)
	_dispatch_depth = maxi(_dispatch_depth - 1, 0)
	return deferred_again


## 查询尚在派发或等候子内容的指定窗口。提前预约的阶段标记不等于实际进入了跳过通知。
func has_open_dispatch(event_name: String, player_id: int) -> bool:
	for window: TriggerWindow in _active_windows:
		if window.event.name == event_name and window.event.player_id == player_id:
			return true
	for entry: Dictionary in _deferred_dispatches:
		# 暂停期间仍以实际派发的事件为准，恢复后由派发器统一退栈。
		var pending_event: RuleEvent = entry.event as RuleEvent
		if pending_event.name == event_name and pending_event.player_id == player_id:
			return true
	return false


## 取消所有符合名称与角色的活动或暂停派发；用于阶段跳过等流程边界使旧时机立即失效，返回实际终止的唯一事件数量。
func cancel_matching_dispatches(event_name: String, player_id: int = -1, reason: String = "cancelled") -> int:
	# 已取消事件集合；同一事件会同时短暂存在于活动栈和暂停续列时，只统计并取消一次。
	var cancelled_events: Array[RuleEvent] = []
	for window: TriggerWindow in _active_windows:
		# 内外层可同时处于同名时机，必须逐个复核持有者。
		var active_event: RuleEvent = window.event
		if active_event == null or active_event.is_terminal() or active_event.name != event_name:
			continue
		if player_id >= 0 and active_event.player_id != player_id:
			continue
		active_event.cancel(reason)
		cancelled_events.append(active_event)
	for deferred_dispatch: Dictionary in _deferred_dispatches:
		# 暂停续列持有的原事件；事件终止后恢复器会安全丢弃其剩余处理器，不再创建过期选择。
		var deferred_event: RuleEvent = deferred_dispatch.get("event") as RuleEvent
		if deferred_event == null or deferred_event.is_terminal() or cancelled_events.has(deferred_event) or deferred_event.name != event_name:
			continue
		if player_id >= 0 and deferred_event.player_id != player_id:
			continue
		deferred_event.cancel(reason)
		cancelled_events.append(deferred_event)
	return cancelled_events.size()


## 遍历首组、每座普通组和尾组。一个优先级段只有在全部不可用后才关闭，低优先级不回溯已关闭段。
func _dispatch_arranged(window: TriggerWindow, pause_condition: Callable) -> bool:
	# 选择、嵌套和分片共享原事件，子内容未结束时不提前筛掉候选。
	var event: RuleEvent = window.event
	if content_wait_condition.is_valid() and bool(content_wait_condition.call(event)):
		return _store_deferred_dispatch(window, _deferred_dispatches.size(), "content")
	# 每次消费有效项或检查无效项都计入同一个分片预算，至少允许一次检查。
	var budget: int = maxi(max_handlers_per_slice, 1)
	while not window.pending.is_empty() and not event.is_terminal():
		if budget <= 0:
			return _store_deferred_dispatch(window, _deferred_dispatches.size(), "budget")
		window.enter_group()
		# 本次回调或排序询问可能产生新的内层窗口，外层恢复点必须排在它们下方。
		var previous_depth: int = _deferred_dispatches.size()
		# 同一段每次最多发出一次排序询问或消费一项，恢复时重新校验未消费候选。
		var entry: Dictionary = _select_next(window)
		budget -= 1
		if event.is_terminal():
			return false
		if not entry.is_empty():
			window.consume(entry)
			handler_started.emit(event)
			if not event.is_terminal() and _active_registration_ids.has(entry.registration_id) and (entry.callback as Callable).is_valid():
				entry.callback.call(event)
			handler_finished.emit(event)
		if event.is_terminal():
			return false
		if pause_condition.is_valid() and bool(pause_condition.call()):
			return _store_deferred_dispatch(window, previous_depth, "choice")
		if content_wait_condition.is_valid() and bool(content_wait_condition.call(event)):
			return _store_deferred_dispatch(window, previous_depth, "content")
		if _deferred_dispatches.size() > previous_depth:
			return _store_deferred_dispatch(window, previous_depth, "nested")
	return false


## 静默项和首尾组自动执行。多个可见技能只询问本座最高可用优先级，返回前再次核对候选身份。
func _select_next(window: TriggerWindow) -> Dictionary:
	# 每次仅检查一个登记，首尾组和静默项无需累积其他可见技能即可执行。
	var item: Dictionary = window.pending[window.scan_index]
	window.scan_index += 1
	if _eligible(item, window.event):
		if item.first_do or item.last_do or str(item.label).is_empty() or not (item.order_choice as Callable).is_valid():
			return item
		if not window.available.has(item.skill_key):
			window.available[item.skill_key] = item
	if window.has_more_in_tier():
		return {}
	# 同级全部检查完后才封闭无效段或选取一个技能，后续执行和等待恢复均须重新筛选。
	var available: Dictionary = window.available
	# 当前段仅在无人可用时整体移除，低优先级不回溯已经越过的候选。
	var count: int = window.scan_index
	window.reset_scan()
	if available.is_empty():
		window.pending = window.pending.slice(count)
		window.decision = {}
		return {}
	# 字典按当前段的登记顺序插入，唯一可用技能不必再询问。
	var first: Dictionary = available.values()[0]
	if available.size() == 1:
		return first
	if not window.decision.is_empty():
		# 过期选择不能命中新订阅，若旧候选已失效则重新询问剩余合法集合。
		var selected: String = str(window.decision.get("selected", ""))
		if selected.is_empty():
			return first
		if available.has(selected) and window.decision.registrations.get(selected, -1) == available[selected].registration_id:
			return available[selected]
	# 技能键与响应字段分开存储，确保名为 selected 或 registrations 的实例也有独立身份。
	window.decision = {"registrations":{}}
	# 选项只有稳定键与名称，未公开的登记 ID、脚本和角色对象留在权威端。
	var options: Array[Dictionary] = []
	for key: String in available:
		window.decision.registrations[key] = available[key].registration_id
		options.append({"id":key, "label":available[key].label})
	handler_started.emit(window.event)
	first.order_choice.call(options, window.decision)
	handler_finished.emit(window.event)
	return {}


## 外层恢复点保留同一个窗口，已消费项已从待办列表移除，嵌套时机仍先恢复内层。
func _store_deferred_dispatch(window: TriggerWindow, insertion_index: int, pause_reason: String) -> bool:
	window.event.data["_trigger_dispatch_deferred"] = true
	# 嵌套窗口在栈顶，所有者始终指向创建它的那一次时机。
	var deferred_entry: Dictionary = {"event":window.event, "window":window, "pause_reason":pause_reason}
	_deferred_dispatches.insert(clampi(insertion_index, 0, _deferred_dispatches.size()), deferred_entry)
	return true


## 最内层先恢复。两种入口共用相同的候选复核、预算和终态清理，遇到再次等待即交还控制权。
func resume_deferred(pause_condition: Callable = Callable()) -> bool:
	while not _deferred_dispatches.is_empty():
		if resume_next_deferred(pause_condition):
			return true
	return false


## 只推进一段，供结算管线在各段之间重新检查子结算。返回 true 表示本段仍需等待。
func resume_next_deferred(pause_condition: Callable = Callable()) -> bool:
	if _deferred_dispatches.is_empty():
		return false
	# 当前最内层续列；数组尾部始终对应最近因选择暂停的直接子时机。
	var deferred_dispatch: Dictionary = _deferred_dispatches.pop_back() as Dictionary
	# 原规则事件；终止或失效事件无需恢复，直接视为本条续列完成。
	var event: RuleEvent = deferred_dispatch.get("event") as RuleEvent
	if event == null:
		return false
	if event.is_terminal():
		event.data.erase("_trigger_dispatch_deferred")
		return false
	# 已有新选择时不能执行任何处理器；把原续列放回栈顶等待下一次恢复。
	if (pause_condition.is_valid() and bool(pause_condition.call())) or (content_wait_condition.is_valid() and bool(content_wait_condition.call(event))):
		_deferred_dispatches.append(deferred_dispatch)
		return true
	if _execute_arranged_slice(deferred_dispatch.window, pause_condition):
		return true
	event.data.erase("_trigger_dispatch_deferred")
	if not event.is_terminal():
		event.finish()
	return false


## 返回是否存在尚未完成的有序触发续列；流程诊断只读取布尔值，不取得事件或回调引用。
func has_deferred_dispatches() -> bool:
	return not _deferred_dispatches.is_empty()


## 当前续列是否仍等待原生子内容；宿主据此把执行权交回原生调度器而不反复重试同一窗口。
func has_pending_content() -> bool:
	if not content_wait_condition.is_valid():
		return false
	# 当前延后记录；按原窗口的子内容身份查询，不推测全局空闲状态。
	for entry: Dictionary in _deferred_dispatches:
		if bool(content_wait_condition.call(entry.event as RuleEvent)):
			return true
	return false


## 返回尚未完成的触发续列数量；只读诊断不暴露事件或回调引用。
func get_deferred_dispatch_count() -> int:
	return _deferred_dispatches.size()


## 返回最近一次触发派发故障的深拷贝；调试工具修改返回值不会影响真实运行时。
func get_last_fault() -> Dictionary:
	return _last_fault.duplicate(true)


## 返回当前触发器累计熔断次数；用于长局诊断区分新故障与历史记录。
func get_fault_count() -> int:
	return _fault_count


## 终止并清理全部尚未完成的触发续列；只用于同步时机超过总分片上限的局部灾难恢复。
func abort_all_deferred_dispatches(reason: String = "trigger_dispatch_aborted") -> int:
	# 被终止的唯一规则事件列表；同一事件可以在外层与嵌套记录中出现，只计数一次。
	var aborted_events: Array[RuleEvent] = []
	for deferred_dispatch: Dictionary in _deferred_dispatches:
		# 当前续列持有的原事件；已终止或已记录对象不重复修改。
		var event: RuleEvent = deferred_dispatch.get("event") as RuleEvent
		if event == null or aborted_events.has(event):
			continue
		if not event.is_terminal():
			event.cancel(reason)
		event.data.erase("_trigger_dispatch_deferred")
		aborted_events.append(event)
	_deferred_dispatches.clear()
	return aborted_events.size()


## 返回指定规则事件是否仍等待同一时机后续技能；RuleTimingService 据此延后终结事件状态。
func is_dispatch_deferred(event: RuleEvent) -> bool:
	if event == null:
		return false
	for deferred_dispatch: Dictionary in _deferred_dispatches:
		if deferred_dispatch.get("event") == event:
			return true
	return false


## 判断一条触发器记录是否符合当前事件的 player/source/target/global 关系；非全局触发必须绑定有效玩家 ID。
func _matches_role(entry: Dictionary, event: RuleEvent) -> bool:
	# 当前注册角色；注册入口已校验，异常历史数据按不匹配处理。
	var role: String = str(entry.get("role", ""))
	if role == "global":
		return true
	# 技能或装备所属玩家 ID；非全局角色没有有效持有者时不能触发。
	var owner_player_id: int = int(entry.get("owner_player_id", -1))
	if owner_player_id < 0:
		return false
	if role == "player":
		return owner_player_id == event.player_id
	if role == "source":
		return owner_player_id == event.source_id
	if role == "target":
		return owner_player_id == event.target_id
	return false


## 记录一次局部派发熔断；详情可序列化，控制器可安全写入日志与停滞诊断。
func _record_dispatch_fault(reason: String, event: RuleEvent) -> void:
	_fault_count += 1
	_last_fault = {
		"reason":reason,
		"event_name":event.name if event != null else "",
		"player_id":event.player_id if event != null else -1,
		"source_id":event.source_id if event != null else -1,
		"target_id":event.target_id if event != null else -1,
		"dispatch_depth":_dispatch_depth,
		"deferred_dispatch_count":_deferred_dispatches.size(),
		"fault_count":_fault_count,
	}
	dispatch_faulted.emit(_last_fault.duplicate(true))


## 终局连同步回调也要失效，防止回调返回后又登记续列。普通切片超限只清理等待项。
func abort_dispatches(reason: String) -> void:
	for window: TriggerWindow in _active_windows:
		if not window.event.is_terminal():
			window.event.cancel(reason)
	abort_all_deferred_dispatches(reason)
