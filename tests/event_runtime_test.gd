extends Node

## 事件运行时无头回归。验证事件树、暂停选择、触发排序、修正管线、虚拟牌和统一移牌的稳定契约。

## 本次测试的事件调度器；作为节点加入场景树，信号和生命周期与正式控制器一致。
var _scheduler: EventScheduler

## 事件实际执行顺序；每个步骤追加稳定文本，用于断言父子与 after 的先后关系。
var _execution_order: Array[String] = []

## 子事件额外网络暂停 token；选择响应完成后该 token 仍应阻塞事件恢复。
var _network_pause_token: int = -1

## 当前选择请求；测试使用其稳定请求 ID 构造正确和错误响应。
var _choice_request: ChoiceRequest

## 测试根事件；子事件结果应在父事件第二步执行前写回该对象。
var _root_event: GameEvent

## 测试子事件；用于查询最终状态和确认选择后恢复了第二步骤。
var _child_event: GameEvent


## 依次执行全部独立断言；任意失败立即以非0退出码结束无头测试。
func _ready() -> void:
	if not _test_event_tree_and_pause():
		return
	if not _test_after_result_isolation():
		return
	if not _test_waiting_parent_ownership():
		return
	if not _test_abort_choice_scope():
		return
	if not _test_composite_choice_request():
		return
	if not _test_held_root_accepts_children():
		return
	if not _test_terminal_states():
		return
	if not _test_trigger_order():
		return
	if not _test_trigger_seat_windows():
		return
	if not _test_trigger_choice_generation():
		return
	if not _test_trigger_filter_budget():
		return
	if not _test_cancel_superseded_trigger_dispatch():
		return
	if not _test_nested_trigger_resume_order():
		return
	if not _test_trigger_dispatch_budget_and_recursion_guard():
		return
	if not _test_rule_event_bus_recursion_guard():
		return
	if not _test_rule_continuation_stack():
		return
	if not _test_modifier_pipeline():
		return
	if not _test_card_movement_and_virtual_card():
		return
	if not await _test_cooperative_drain_and_runaway_guard():
		return
	print("EVENT_RUNTIME_PASS order=%s history=%d" % [_execution_order, _scheduler.get_event_history().size()])
	get_tree().quit(0)


## 验证选牌与选目标可以写入同一 ChoiceResponse，并支持组合映射、备份恢复与序列化重建。
func _test_composite_choice_request() -> bool:
	# 组合选择请求；模拟“选择一张牌并选择该牌允许的一名目标”的主动技能。
	var request: ChoiceRequest = ChoiceRequest.new(90, 0, "card_target", "请选择一张牌和一名目标")
	request.request_id = 12
	request.card_ids = [101, 102]
	request.target_ids = [1, 2]
	request.min_card_count = 1
	request.max_card_count = 1
	request.min_target_count = 1
	request.max_target_count = 1
	request.base_context = {"kind":"skill_choice", "target_ids_by_card_id":{"101":[2], "102":[1, 2]}}
	request.active_context = request.base_context.duplicate(true)
	# 合法组合；卡牌101只能指定目标2。
	var valid_response: ChoiceResponse = ChoiceResponse.new(12, 90, 0, true)
	valid_response.card_ids = [101]
	valid_response.target_ids = [2]
	if not request.validate_response(valid_response).is_empty():
		return _fail("composite_valid_rejected")
	# 非法组合；卡牌与目标分别属于候选，但组合映射不允许101指定目标1。
	var invalid_response: ChoiceResponse = ChoiceResponse.new(12, 90, 0, true)
	invalid_response.card_ids = [101]
	invalid_response.target_ids = [1]
	if request.validate_response(invalid_response).is_empty():
		return _fail("composite_invalid_accepted")
	# 技能备份上下文；临时切换映射后恢复基础选择，已选牌和目标必须同时清空。
	request.selected_card_ids = [101]
	request.selected_target_ids = [2]
	request.backup_context("test_backup", {"definition_id":"sha"}, {"target_ids_by_card_id":{"101":[1]}}, {"cards":[1, 1], "targets":[1, 1]})
	request.restore_context()
	if request.active_context != request.base_context or not request.selected_card_ids.is_empty() or not request.selected_target_ids.is_empty():
		return _fail("composite_restore=%s" % request.to_dict())
	# 网络重建；四个独立数量范围和目标候选必须完整保留。
	var restored_request: ChoiceRequest = ChoiceRequest.from_dict(request.to_dict())
	if restored_request.choice_type != "card_target" or restored_request.card_ids != [101, 102] or restored_request.target_ids != [1, 2] or restored_request.min_card_count != 1 or restored_request.max_target_count != 1:
		return _fail("composite_roundtrip=%s" % restored_request.to_dict())
	return true


## 验证长期根事件只保持生命周期而不暂停子树；新增子事件必须可以立即执行并回到根等待状态。
func _test_held_root_accepts_children() -> bool:
	# 独立调度器；避免长期根事件影响本文件其他终止态与选择用例。
	var held_scheduler: EventScheduler = EventScheduler.new()
	add_child(held_scheduler)
	# 子事件执行次数；默认0，真实进入调度栈后必须严格增加到1。
	var child_execution_count: Array[int] = [0]
	# 长期根事件；空内容用于模拟正式对局的 RootGameEvent。
	var held_root: GameEvent = held_scheduler.create_event("HeldRoot", "root")
	if not held_scheduler.begin_root(held_root.event_id, true):
		return _fail("held_root_begin")
	# 根事件下的真实子事件；内容通过引用数组记录执行结果，不依赖事件摘要伪造完成。
	var child: GameEvent = held_scheduler.create_child(held_root.event_id, "HeldChild", "rule", [func(_event: GameEvent, _runtime: EventScheduler) -> void: child_execution_count[0] += 1])
	held_scheduler.drain()
	# 子事件快照；必须完成并最终化，根事件仍保持开放且没有任何生命周期暂停 token。
	var child_snapshot: Dictionary = held_scheduler.get_event_snapshot(child.event_id)
	# 根事件快照；子树结束后回到 waiting_children，等待下一条阶段或卡牌事件。
	var root_snapshot: Dictionary = held_scheduler.get_event_snapshot(held_root.event_id)
	if child_execution_count[0] != 1 or str(child_snapshot.get("status", "")) != "finished" or not bool(child_snapshot.get("finalized", false)):
		return _fail("held_root_child=%s/%s" % [child_execution_count, child_snapshot])
	if str(root_snapshot.get("status", "")) != "waiting_children" or not bool(root_snapshot.get("held_open", false)) or held_scheduler.pause_registry.has_active():
		return _fail("held_root_state=%s" % root_snapshot)
	held_scheduler.abort_all("test_complete")
	held_scheduler.queue_free()
	return true


## 验证子事件阻塞、选择请求、旧响应拒绝、多 token 暂停、结果回传和 after 队列。
func _test_event_tree_and_pause() -> bool:
	_scheduler = EventScheduler.new()
	_scheduler.name = "EventScheduler"
	add_child(_scheduler)
	_root_event = _scheduler.create_event("Root", "root", [Callable(self, "_root_step_zero"), Callable(self, "_root_step_one")])
	if not _scheduler.start(_root_event.event_id):
		return _fail("scheduler_start")
	if _execution_order != ["root0", "child0"]:
		return _fail("pause_order=%s" % [_execution_order])
	var pending_requests: Array[Dictionary] = _scheduler.get_pending_choice_requests()
	if pending_requests.size() != 1 or _scheduler.pause_registry.get_active_tokens().size() != 2:
		return _fail("pause_tokens requests=%d tokens=%d" % [pending_requests.size(), _scheduler.pause_registry.get_active_tokens().size()])
	# 错误响应者；必须被拒绝且不能改变事件步骤或释放任意暂停 token。
	var invalid_response: ChoiceResponse = ChoiceResponse.new(_choice_request.request_id, _choice_request.event_id, 9, true)
	invalid_response.card_ids = [101]
	if _scheduler.submit_choice(invalid_response):
		return _fail("invalid_response_accepted")
	# 正确选择响应；只释放 choice token，独立 network token 仍保持事件暂停。
	var response: ChoiceResponse = ChoiceResponse.new(_choice_request.request_id, _choice_request.event_id, 0, true)
	response.card_ids = [101]
	response.source = "ai"
	if not _scheduler.submit_choice(response) or _execution_order != ["root0", "child0"]:
		return _fail("choice_resumed_other_channel order=%s" % [_execution_order])
	if not _scheduler.resume(_network_pause_token, "network_ready"):
		return _fail("network_resume")
	if _execution_order != ["root0", "child0", "child1", "root1", "after0"]:
		return _fail("final_order=%s" % [_execution_order])
	if not _root_event.finalized or not _child_event.finalized or _root_event.status != GameEvent.Status.FINISHED:
		return _fail("event_finalization root=%s child=%s" % [_root_event.to_dict(), _child_event.to_dict()])
	# 同一请求已经从活动索引移除，迟到结果不能再次恢复或覆盖父事件结果。
	if _scheduler.submit_choice(response):
		return _fail("stale_response_accepted")
	return true


## 内容令牌允许直属子事件运行，但不可借另一个父事件的 ID 偷跑其内容或 after。
func _test_waiting_parent_ownership() -> bool:
	# 两棵树共用同一调度器，分别记录内容令牌前、释放后、第二棵树启动后的真实执行轨迹。
	var order: Array[String] = []
	# 先暂停第一棵树的父主体，确保下次推进走内容级放行路径。
	var waiting: GameEvent = _scheduler.create_event("waiting_parent", "rule", [func(_event: GameEvent, _runtime: EventScheduler) -> void: order.append("body")])
	# 另一父事件及其子树必须在被显式启动之前保持原状。
	var other: GameEvent = _scheduler.create_event("other_parent")
	# 故意在暂停中的父事件插入异树 ID，调度器应丢弃这一引用且不改变原有归属。
	var foreign: GameEvent = _scheduler.create_child(other.event_id, "foreign", "rule", [func(_event: GameEvent, _runtime: EventScheduler) -> void: order.append("foreign")])
	waiting.insert(foreign.event_id)
	_scheduler.create_child(waiting.event_id, "owned", "rule", [func(_event: GameEvent, _runtime: EventScheduler) -> void: order.append("owned")])
	_scheduler.create_child(waiting.event_id, "cleanup", "rule", [func(_event: GameEvent, _runtime: EventScheduler) -> void: order.append("cleanup")], {}, "after")
	# 只有内容级等待可以放行合法子树，令牌不能被子事件间接释放。
	var token: int = _scheduler.pause_registry.acquire("content", waiting.event_id, "wait_self", false)
	if not _scheduler.start(waiting.event_id) or order != ["owned"] or foreign.finalized or waiting.status != GameEvent.Status.PAUSED:
		return _fail("waiting_parent_leaked_child=%s" % [order])
	if not _scheduler.resume(token) or order != ["owned", "body", "cleanup"] or not waiting.finalized:
		return _fail("waiting_parent_resume=%s" % [order])
	if not _scheduler.start(other.event_id) or order != ["owned", "body", "cleanup", "foreign"] or _scheduler.get_live_event_count() != 0:
		return _fail("foreign_child_ownership=%s" % [order])
	return true


## 等待排序期间技能会卸载并重获，旧选择只能匹配同一登记。实例键与协议字段同名也必须可用。
func _test_trigger_choice_generation() -> bool:
	# 选项上限由判定时可用的技能集合决定，前后两次询问都应有两个候选。
	var manager: TriggerManager = TriggerManager.new()
	# 持有者对象区分同名技能的两次订阅。
	var previous: RefCounted = RefCounted.new()
	# 询问顺序和实际技能执行顺序共用日志，以捕获重复发问和错误消费。
	var order: Array[String] = []
	# 每次询问只保存本次响应槽，测试主动提交后再恢复。
	var requests: Array[Dictionary] = []
	# 模拟持有者异步选择，直到提交前持续阻塞。
	var choose: Callable = func(options: Array[Dictionary], decision: Dictionary) -> void:
		order.append("choose%d" % options.size())
		requests.append(decision)
	# 待答复的请求数量就是本测试唯一的暂停来源。
	var waiting: Callable = func() -> bool: return not requests.is_empty()
	manager.subscribe("replace", self, func(_event: RuleEvent) -> void: order.append("base"), 0, 0, "global", false, false, Callable(), "base", "甲", choose)
	manager.subscribe("replace", previous, func(_event: RuleEvent) -> void: order.append("old"), 0, 0, "global", false, false, Callable(), "selected", "乙", choose)
	# 两个窗口均需使用同一个原始事件，重获技能后不能复用先前的登记身份。
	var event: RuleEvent = RuleEvent.new("replace")
	manager.dispatch(event, 0, [0], waiting)
	if order != ["choose2"] or requests.size() != 1:
		return _fail("missing_trigger_order=%s" % [order])
	manager.unsubscribe_owner(previous)
	manager.subscribe("replace", self, func(_event: RuleEvent) -> void: order.append("new"), 0, 0, "global", false, false, Callable(), "selected", "乙", choose)
	requests[0]["selected"] = "selected"
	requests.clear()
	manager.resume_next_deferred(waiting)
	if order != ["choose2", "choose2"] or requests.size() != 1:
		return _fail("replaced_trigger_identity=%s" % [order])
	requests[0]["selected"] = "selected"
	requests.clear()
	manager.resume_next_deferred(waiting)
	if order != ["choose2", "choose2", "new", "base"] or manager.has_deferred_dispatches() or event.status != RuleEvent.Status.FINISHED:
		return _fail("trigger_order_key_collision=%s" % [order])
	return true


## 同级不可用项也占检查预算。分片恢复从原位置继续，最后一个可用技能不可被越过或重复执行。
func _test_trigger_filter_budget() -> bool:
	# 每片两项，可使五次条件检查跨三片完成。
	var manager: TriggerManager = TriggerManager.new()
	manager.max_handlers_per_slice = 2
	# 检查顺序以订阅序号表示，执行回调另记 99。
	var checks: Array[int] = []
	for index: int in range(5):
		# 第五个可见技能可执行，前四项均应保留至本级重筛。
		var condition: Callable = func(_event: RuleEvent) -> bool:
			checks.append(index)
			return index == 4
		manager.subscribe("filter", self, func(_event: RuleEvent) -> void: checks.append(99), 0, 0, "global", false, false, condition)
	# 原事件最终必须结束，不可残留扫描记录。
	var event: RuleEvent = RuleEvent.new("filter")
	manager.dispatch(event, 0, [0])
	if checks != [0, 1] or manager.get_deferred_dispatch_count() != 1:
		return _fail("filter_first_slice=%s" % [checks])
	manager.resume_next_deferred()
	if checks != [0, 1, 2, 3] or manager.get_deferred_dispatch_count() != 1:
		return _fail("filter_second_slice=%s" % [checks])
	manager.resume_next_deferred()
	if checks != [0, 1, 2, 3, 4, 99, 0]:
		return _fail("filter_rescan=%s" % [checks])
	manager.resume_next_deferred()
	manager.resume_next_deferred()
	if checks != [0, 1, 2, 3, 4, 99, 0, 1, 2, 3] or manager.has_deferred_dispatches() or event.status != RuleEvent.Status.FINISHED:
		return _fail("filter_completion=%s" % [checks])
	return true


## 先完成全部 next，再逐个处理 after 和其子树。收尾不能抹掉主体结果，取消不能发布未生效的结果。
func _test_after_result_isolation() -> bool:
	# 根事件只在所有普通子事件结束后提交内容结果，after 队列需晚于这一提交。
	var order: Array[String] = []
	# 主体通过非空普通子结果读取最近一次明确输出。
	var root: GameEvent = _scheduler.create_event("owned", "root", [func(event: GameEvent, _runtime: EventScheduler) -> void:
		order.append("body:%s" % str(event.result.get("value", -1)))
		event.result = {"value":11}
		event.finish()
	])
	_scheduler.create_child(root.event_id, "first", "content", [func(event: GameEvent, _runtime: EventScheduler) -> void:
		order.append("first")
		event.result = {"value":7}
	])
	_scheduler.create_child(root.event_id, "empty", "content", [func(_event: GameEvent, _runtime: EventScheduler) -> void: order.append("empty")])
	_scheduler.create_child(root.event_id, "cancel", "content", [func(event: GameEvent, _runtime: EventScheduler) -> void:
		order.append("cancel")
		event.result = {"value":9}
		event.cancel()
	])
	_scheduler.create_child(root.event_id, "cleanup", "content", [func(event: GameEvent, runtime: EventScheduler) -> void:
		order.append("after1")
		event.result = {"value":13}
		runtime.create_child(event.event_id, "nested", "content", [func(_child: GameEvent, _nested: EventScheduler) -> void: order.append("nested")])
	], {}, "after")
	_scheduler.create_child(root.event_id, "cleanup2", "content", [func(_event: GameEvent, _runtime: EventScheduler) -> void: order.append("after2")], {}, "after")
	# 非法队列不能降级到普通子事件抢占正文。
	var invalid: GameEvent = _scheduler.create_child(root.event_id, "invalid", "content", [], {}, "unknown")
	if not invalid.finalized or invalid.status != GameEvent.Status.ABORTED:
		return _fail("invalid_parent_queue")
	if not _scheduler.start(root.event_id) or not root.finalized or root.result != {"value":11}:
		return _fail("after_overwrote_parent=%s" % [root.to_dict()])
	if order != ["first", "empty", "cancel", "body:7", "after1", "nested", "after2"]:
		return _fail("after_nested_order=%s" % [order])
	return true


## 验证无解选择的中断只终止所属子事件、释放自己的暂停令牌，并允许父事件继续完成。
func _test_abort_choice_scope() -> bool:
	# 独立调度器；该用例会主动中断选择，不与正常响应测试共享历史或事件栈。
	var abort_scheduler: EventScheduler = EventScheduler.new()
	add_child(abort_scheduler)
	# 执行顺序记录；中断后子事件第二步不得执行，父事件第二步必须继续。
	var execution_order: Array[String] = []
	# 选择请求引用容器；子事件创建请求后供测试主体读取真实全局请求ID。
	var request_holder: Array = [null]
	# 子事件引用容器；中断完成后用于确认其终态严格为aborted。
	var child_holder: Array = [null]
	# 测试根事件；第一步创建选择子事件，第二步证明父流程没有被扩大中断。
	var root_event: GameEvent = abort_scheduler.create_event("AbortRoot", "root", [
		func(event: GameEvent, runtime: EventScheduler) -> void:
			execution_order.append("root0")
			child_holder[0] = runtime.create_child(event.event_id, "AbortChoiceChild", "choice", [
				func(child_event: GameEvent, child_runtime: EventScheduler) -> void:
					execution_order.append("child0")
					# 强制单牌请求；保持等待直到测试主体调用abort_choice最终保护入口。
					var request: ChoiceRequest = ChoiceRequest.new(child_event.event_id, 0, "card", "请选择一张测试牌")
					request.card_ids = [201]
					request.min_count = 1
					request.max_count = 1
					request.forced = true
					request.can_cancel = false
					request_holder[0] = child_runtime.request_choice(request),
				func(_child_event: GameEvent, _child_runtime: EventScheduler) -> void:
					execution_order.append("child1"),
			]),
		func(event: GameEvent, _runtime: EventScheduler) -> void:
			execution_order.append("root1")
			event.finish(),
	])
	if not abort_scheduler.start(root_event.event_id) or execution_order != ["root0", "child0"]:
		return _fail("abort_choice_start order=%s" % [execution_order])
	# 当前真实请求；必须已经登记并持有唯一choice暂停令牌。
	var pending_request: ChoiceRequest = request_holder[0] as ChoiceRequest
	if pending_request == null or abort_scheduler.pause_registry.get_active_tokens().size() != 1:
		return _fail("abort_choice_pending")
	if not abort_scheduler.abort_choice(pending_request.request_id, "test_unresolvable"):
		return _fail("abort_choice_rejected")
	# 已中断子事件；父根应继续第二步并正常完成，调度器不再保留任何请求或暂停。
	var aborted_child: GameEvent = child_holder[0] as GameEvent
	if execution_order != ["root0", "child0", "root1"] or aborted_child == null or aborted_child.status != GameEvent.Status.ABORTED or root_event.status != GameEvent.Status.FINISHED or not root_event.finalized or abort_scheduler.pause_registry.has_active() or not abort_scheduler.get_pending_choice_requests().is_empty():
		return _fail("abort_choice_scope order=%s child=%s root=%s" % [execution_order, aborted_child.to_dict() if aborted_child != null else {}, root_event.to_dict()])
	# 迟到响应；请求索引已清除，不能恢复中断事件或再次推进父流程。
	var stale_response: ChoiceResponse = ChoiceResponse.new(pending_request.request_id, pending_request.event_id, 0, true)
	stale_response.card_ids = [201]
	if abort_scheduler.submit_choice(stale_response):
		return _fail("abort_choice_stale_response")
	abort_scheduler.queue_free()
	return true


## 根事件第一步；创建普通子事件和主体结束后执行的 after 事件。
func _root_step_zero(event: GameEvent, scheduler: EventScheduler) -> void:
	_execution_order.append("root0")
	_child_event = scheduler.create_child(event.event_id, "Child", "choice", [Callable(self, "_child_step_zero"), Callable(self, "_child_step_one")])
	scheduler.create_child(event.event_id, "After", "card_move", [Callable(self, "_after_step")], {}, "after")


## 根事件第二步；子事件结果必须已经复制到父事件，随后正常结束主体。
func _root_step_one(event: GameEvent, _scheduler_instance: EventScheduler) -> void:
	_execution_order.append("root1")
	if int(event.result.get("value", -1)) != 7:
		_fail("child_result_not_propagated=%s" % event.result)
	event.finish()


## 子事件第一步；同时创建网络暂停和选择暂停，验证两个通道必须分别释放。
func _child_step_zero(event: GameEvent, scheduler: EventScheduler) -> void:
	_execution_order.append("child0")
	_network_pause_token = scheduler.pause("network", "remote_wait", event.event_id)
	_choice_request = ChoiceRequest.new(event.event_id, 0, "card", "请选择一张测试牌")
	_choice_request.card_ids = [101]
	_choice_request.min_count = 1
	_choice_request.max_count = 1
	_choice_request.forced = true
	_choice_request.can_cancel = false
	scheduler.request_choice(_choice_request)


## 子事件恢复步骤；写入结构化结果并正常结束，父事件随后才能继续。
func _child_step_one(event: GameEvent, _scheduler_instance: EventScheduler) -> void:
	_execution_order.append("child1")
	event.result = {"value":7}
	event.finish()


## after 事件内容；只有根事件主体 finish 后才能执行。
func _after_step(event: GameEvent, _scheduler_instance: EventScheduler) -> void:
	_execution_order.append("after0")
	event.finish()


## 验证 finish、cancel 和 neutralize 三态互不混淆，且中立化可在最终化前解除。
func _test_terminal_states() -> bool:
	var finished_event: GameEvent = GameEvent.new("Finish")
	finished_event.finish("normal")
	var cancelled_event: GameEvent = GameEvent.new("Cancel")
	cancelled_event.cancel("rule_cancel")
	var neutralized_event: GameEvent = GameEvent.new("Neutralize")
	neutralized_event.neutralize("wuxie")
	if finished_event.status != GameEvent.Status.FINISHED or cancelled_event.status != GameEvent.Status.CANCELLED or neutralized_event.status != GameEvent.Status.NEUTRALIZED:
		return _fail("terminal_states")
	if not neutralized_event.unneutralize() or neutralized_event.status != GameEvent.Status.RUNNING:
		return _fail("unneutralize")
	return true


## 验证 firstDo、普通优先级、座次和 lastDo 的稳定触发顺序。
func _test_trigger_order() -> bool:
	var manager: TriggerManager = TriggerManager.new()
	var owner: RefCounted = RefCounted.new()
	var order: Array[String] = []
	manager.subscribe("damage", owner, func(_event: RuleEvent) -> void: order.append("normal-seat1"), 5, 1)
	manager.subscribe("damage", owner, func(_event: RuleEvent) -> void: order.append("normal-seat0"), 5, 0)
	manager.subscribe("damage", owner, func(_event: RuleEvent) -> void: order.append("first"), -10, 2, "global", true)
	manager.subscribe("damage", owner, func(_event: RuleEvent) -> void: order.append("last"), 100, 0, "global", false, true)
	manager.dispatch(RuleEvent.new("damage"), 1, [0, 1, 2])
	if order != ["first", "normal-seat1", "normal-seat0", "last"]:
		return _fail("trigger_order=%s" % [order])
	return true


## 普通技能按座次处理。同级中暂时不满足的候选，在其他技能改变条件后可重新进入。
func _test_trigger_seat_windows() -> bool:
	# 1号死亡仍占用原有座位，死亡清理技能能否发动由技能本身判定。
	var state: GameState = GameState.new()
	for seat_id: int in range(3):
		state.players.append(PlayerState.new(seat_id, str(seat_id)))
	state.players[1].alive = false
	# 正式时机入口，无回合时以来源作为第一座。
	var manager: TriggerManager = TriggerManager.new()
	# 记录每个中间窗口，不依赖终态数值。
	var order: Array[String] = []
	# 窗口冻结环形座次，切换行动人不能改变暂停恢复时还未处理的座次。
	var timing: RuleTimingService = RuleTimingService.new(null, manager, state)
	# 共享暂停状态，只模拟一次选择。
	var paused: Array[bool] = [false]
	timing.set_trigger_pause_condition(func() -> bool: return paused[0])
	# 同座先行技能开启条件，更高优先级的候选一旦错过不得回溯。
	var enabled: Callable = func(window: RuleEvent) -> bool: return bool(window.data.get("enabled", false))
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("seat0"), 100, 0)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("expired"), 50, 1, "global", false, false, enabled)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("same"), 0, 1, "global", false, false, enabled)
	manager.subscribe("timing", self, func(window: RuleEvent) -> void:
		order.append("enable")
		window.data["enabled"] = true
		paused[0] = true
	, 0, 1)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("later"), -10, 1, "global", false, false, enabled)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("seat2"), 10, 2)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("first0"), 10, 0, "global", true)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("first1"), 0, 1, "global", true)
	manager.subscribe("timing", self, func(_event: RuleEvent) -> void: order.append("last"), 500, 1, "global", false, true)
	# 主要角色为0，来源为1，无当前回合时必须从1开始。
	var event: RuleEvent = timing.emit("timing", 0, 1, 2)
	if order != ["first0", "first1", "enable"] or not manager.is_dispatch_deferred(event):
		return _fail("seat_window_pause=%s" % [order])
	paused[0] = false
	state.current_player_id = 0
	timing.resume_deferred_dispatches()
	if order != ["first0", "first1", "enable", "same", "later", "seat2", "seat0", "last"] or not event.is_terminal() or manager.has_deferred_dispatches():
		return _fail("seat_window_resume=%s" % [order])
	return true


## 验证流程边界可以终止已暂停的旧时机，使剩余处理器不会在新阶段中恢复执行。
func _test_cancel_superseded_trigger_dispatch() -> bool:
	# 独立触发器管理器；本用例只验证事件失效边界，不依赖对局控制器状态。
	var manager: TriggerManager = TriggerManager.new()
	# 是否暂停当前派发；首个处理器执行后模拟可选技能建立等待窗口。
	var paused: Array[bool] = [false]
	# 实际执行顺序；被取消的第二处理器不得写入本数组。
	var order: Array[String] = []
	manager.subscribe("phaseJudgeBegin", self, func(_event: RuleEvent) -> void:
		order.append("xianzou")
		paused[0] = true
	)
	manager.subscribe("phaseJudgeBegin", self, func(_event: RuleEvent) -> void: order.append("feiyang"))
	# 判定阶段开始事件；player_id为0，用于验证角色范围不会误取消其他角色的同名时机。
	var phase_event: RuleEvent = RuleEvent.new("phaseJudgeBegin", 0, 0, {}, 0)
	manager.dispatch(phase_event, 0, [0], func() -> bool: return paused[0])
	if order != ["xianzou"] or not manager.has_deferred_dispatches():
		return _fail("superseded_trigger_not_paused=%s" % [order])
	if manager.cancel_matching_dispatches("phaseJudgeBegin", 0, "phase_skipped") != 1 or phase_event.termination_reason != "phase_skipped":
		return _fail("superseded_trigger_not_cancelled")
	paused[0] = false
	manager.resume_deferred(func() -> bool: return paused[0])
	if order != ["xianzou"] or manager.has_deferred_dispatches():
		return _fail("superseded_trigger_resumed=%s" % [order])
	# 同步活动事件管理器；用于覆盖无需选择、直接在Begin回调内跳过阶段的锁定效果路径。
	var active_manager: TriggerManager = TriggerManager.new()
	# 同步活动事件执行顺序；首个回调终止事件后第二处理器不得执行。
	var active_order: Array[String] = []
	# 核心边界返回的取消数量；同一活动事件必须只计数一次。
	var active_cancelled_count: Array[int] = [0]
	active_manager.subscribe("phaseDrawBegin", self, func(_event: RuleEvent) -> void:
		active_order.append("skip")
		active_cancelled_count[0] = active_manager.cancel_matching_dispatches("phaseDrawBegin", 0, "phase_skipped")
	)
	active_manager.subscribe("phaseDrawBegin", self, func(_event: RuleEvent) -> void: active_order.append("stale"))
	# 同步摸牌阶段开始事件；不创建暂停请求，完全依赖活动派发栈完成失效。
	var active_phase_event: RuleEvent = RuleEvent.new("phaseDrawBegin", 0, 0, {}, 0)
	active_manager.dispatch(active_phase_event, 0, [0])
	if active_order != ["skip"] or active_cancelled_count[0] != 1 or active_phase_event.termination_reason != "phase_skipped":
		return _fail("active_superseded_trigger=%s count=%d" % [active_order, active_cancelled_count[0]])
	# 夹具匿名回调捕获了管理器自身；订阅结束时主动卸载，打断RefCounted到Callable再回到自身的环。
	active_manager.unsubscribe_owner(self)
	return true


## 验证回调内部暂停的嵌套时机会先恢复内层剩余触发，再回到外层后续处理器。
func _test_nested_trigger_resume_order() -> bool:
	# 独立触发器管理器；同一实例同时保存外层与内层暂停续列。
	var manager: TriggerManager = TriggerManager.new()
	# 订阅所有者；全部回调使用同一生命周期对象，避免测试结束前被自动清理。
	var owner: RefCounted = RefCounted.new()
	# 实际执行顺序；内层后半段必须严格位于外层后半段之前。
	var order: Array[String] = []
	# 模拟选择暂停状态；数组引用允许匿名回调与测试主体共享可变布尔值。
	var paused: Array[bool] = [false]
	manager.subscribe("inner", owner, func(_event: RuleEvent) -> void:
		order.append("inner0")
		paused[0] = true
	)
	manager.subscribe("inner", owner, func(_event: RuleEvent) -> void: order.append("inner1"))
	manager.subscribe("outer", owner, func(_event: RuleEvent) -> void:
		order.append("outer0")
		manager.dispatch(RuleEvent.new("inner"), -1, [], func() -> bool: return paused[0])
	)
	manager.subscribe("outer", owner, func(_event: RuleEvent) -> void: order.append("outer1"))
	manager.dispatch(RuleEvent.new("outer"), -1, [], func() -> bool: return paused[0])
	if order != ["outer0", "inner0"] or not manager.has_deferred_dispatches():
		return _fail("nested_trigger_pause=%s" % [order])
	paused[0] = false
	manager.resume_deferred(func() -> bool: return paused[0])
	if order != ["outer0", "inner0", "inner1", "outer1"] or manager.has_deferred_dispatches():
		return _fail("nested_trigger_resume=%s" % [order])
	# 嵌套测试的回调捕获manager；释放订阅使夹具对象在本用例结束时可被引用计数回收。
	manager.unsubscribe_owner(owner)
	return true


## 验证大量同一时机技能会按稳定索引分片续接，且同事件重入与新事件递归只局部熔断而不会卡住调用栈。
func _test_trigger_dispatch_budget_and_recursion_guard() -> bool:
	# 分片触发器管理器；每次只允许执行2个处理器，使5个技能稳定跨越3次恢复。
	var budgeted_manager: TriggerManager = TriggerManager.new()
	budgeted_manager.max_handlers_per_slice = 2
	# 分片订阅所有者；在全部续列完成前保持有效。
	var budgeted_owner: RefCounted = RefCounted.new()
	# 实际处理顺序；分片只允许停顿，不得重复、跳过或重排处理器。
	var budgeted_order: Array[String] = []
	budgeted_manager.subscribe("large_timing", budgeted_owner, func(_event: RuleEvent) -> void: budgeted_order.append("skill0"))
	budgeted_manager.subscribe("large_timing", budgeted_owner, func(_event: RuleEvent) -> void: budgeted_order.append("skill1"))
	budgeted_manager.subscribe("large_timing", budgeted_owner, func(_event: RuleEvent) -> void: budgeted_order.append("skill2"))
	budgeted_manager.subscribe("large_timing", budgeted_owner, func(_event: RuleEvent) -> void: budgeted_order.append("skill3"))
	budgeted_manager.subscribe("large_timing", budgeted_owner, func(_event: RuleEvent) -> void: budgeted_order.append("skill4"))
	# 待分片派发事件；最后一条续列排空时应进入finished终态。
	var budgeted_event: RuleEvent = RuleEvent.new("large_timing")
	budgeted_manager.dispatch(budgeted_event, -1, [])
	if budgeted_order != ["skill0", "skill1"] or budgeted_manager.get_deferred_dispatch_count() != 1:
		return _fail("trigger_budget_first_slice order=%s deferred=%d" % [budgeted_order, budgeted_manager.get_deferred_dispatch_count()])
	budgeted_manager.resume_next_deferred()
	if budgeted_order != ["skill0", "skill1", "skill2", "skill3"] or budgeted_manager.get_deferred_dispatch_count() != 1:
		return _fail("trigger_budget_second_slice order=%s deferred=%d" % [budgeted_order, budgeted_manager.get_deferred_dispatch_count()])
	budgeted_manager.resume_next_deferred()
	if budgeted_order != ["skill0", "skill1", "skill2", "skill3", "skill4"] or budgeted_manager.has_deferred_dispatches() or budgeted_event.status != RuleEvent.Status.FINISHED:
		return _fail("trigger_budget_completion order=%s event=%s" % [budgeted_order, budgeted_event.to_dict()])

	# 同对象重入管理器；回调尝试再次派发原RuleEvent，必须在第一次回调内立即熔断。
	var reentrant_manager: TriggerManager = TriggerManager.new()
	# 同对象重入订阅所有者；该引用保证回调不被生命周期过滤。
	var reentrant_owner: RefCounted = RefCounted.new()
	# 同对象回调执行次数；正确熔断后固定为1。
	var reentrant_count: Array[int] = [0]
	# 被重复派发的同一规则事件；熔断后终止原派发的其余处理器。
	var reentrant_event: RuleEvent = RuleEvent.new("reentrant_timing")
	reentrant_manager.subscribe("reentrant_timing", reentrant_owner, func(event: RuleEvent) -> void:
		reentrant_count[0] += 1
		reentrant_manager.dispatch(event, -1, [])
	)
	reentrant_manager.dispatch(reentrant_event, -1, [])
	if reentrant_count[0] != 1 or reentrant_event.termination_reason != "trigger_reentrant_event" or str(reentrant_manager.get_last_fault().get("reason", "")) != "trigger_reentrant_event":
		return _fail("trigger_reentrant_guard count=%d event=%s fault=%s" % [reentrant_count[0], reentrant_event.to_dict(), reentrant_manager.get_last_fault()])
	# 重入订阅只服务这一断言；及时解除回调对管理器的闭环引用，不把预期故障变成退出泄漏。
	reentrant_manager.unsubscribe_owner(reentrant_owner)

	# 新事件递归管理器；深度3使异常技能在创建第4层前稳定中止。
	var recursive_manager: TriggerManager = TriggerManager.new()
	recursive_manager.max_nested_dispatch_depth = 3
	# 递归订阅所有者；在深度测试全过程保持有效。
	var recursive_owner: RefCounted = RefCounted.new()
	# 真正进入回调的层数；超限事件在回调之前取消，因此固定为3。
	var recursive_count: Array[int] = [0]
	recursive_manager.subscribe("recursive_timing", recursive_owner, func(_event: RuleEvent) -> void:
		recursive_count[0] += 1
		recursive_manager.dispatch(RuleEvent.new("recursive_timing"), -1, [])
	)
	recursive_manager.dispatch(RuleEvent.new("recursive_timing"), -1, [])
	if recursive_count[0] != 3 or str(recursive_manager.get_last_fault().get("reason", "")) != "trigger_recursion_limit" or recursive_manager.get_fault_count() != 1:
		return _fail("trigger_recursion_guard count=%d fault=%s" % [recursive_count[0], recursive_manager.get_last_fault()])
	# 递归模拟回调持有管理器；测试结束后解除订阅，正常内容技能则由uninstall承担同一职责。
	recursive_manager.unsubscribe_owner(recursive_owner)
	return true


## 验证迁移期普通RuleEventBus也会拒绝同一事件对象重入，避免旧订阅在进入TriggerManager之前就卡死主线程。
func _test_rule_event_bus_recursion_guard() -> bool:
	# 独立普通事件总线；作为Node加入树中与正式控制器生命周期一致。
	var event_bus: RuleEventBus = RuleEventBus.new()
	add_child(event_bus)
	# 普通总线回调执行次数；同对象重入只允许外层回调执行1次。
	var callback_count: Array[int] = [0]
	# 被重入的普通规则事件；终止原因应明确区分于有序触发器的对应保护。
	var event: RuleEvent = RuleEvent.new("legacy_reentrant")
	event_bus.subscribe("legacy_reentrant", self, func(received_event: RuleEvent) -> void:
		callback_count[0] += 1
		event_bus.dispatch(received_event)
	)
	event_bus.dispatch(event)
	if callback_count[0] != 1 or event.termination_reason != "rule_bus_reentrant_event" or str(event_bus.get_last_fault().get("reason", "")) != "rule_bus_reentrant_event":
		event_bus.queue_free()
		return _fail("rule_bus_reentrant_guard count=%d event=%s fault=%s" % [callback_count[0], event.to_dict(), event_bus.get_last_fault()])
	event_bus.queue_free()
	return true


## 验证通用规则续接按最内层优先恢复，且登记与读取都不会泄露可修改的上下文引用。
func _test_rule_continuation_stack() -> bool:
	# 独立续接栈；本用例只验证纯数据组件，不依赖控制器或场景树生命周期。
	var continuation_queue: RuleContinuationQueue = RuleContinuationQueue.new()
	# 外层登记上下文；压栈后修改原字典不能污染队列快照。
	var outer_context: Dictionary = {"step":"outer", "values":[1]}
	if continuation_queue.push("outer", outer_context) < 0:
		return _fail("continuation_push_outer")
	outer_context["step"] = "mutated"
	if continuation_queue.push("inner", {"step":"inner"}) < 0 or continuation_queue.size() != 2:
		return _fail("continuation_push_inner=%s" % [continuation_queue.to_array()])
	# 最内层续接；必须先弹出inner，证明嵌套响应不会被外层阶段越过。
	var inner_continuation: Dictionary = continuation_queue.pop()
	# 外层续接；登记快照必须仍保留outer，而不是调用方后续写入的mutated。
	var outer_continuation: Dictionary = continuation_queue.pop()
	if str(inner_continuation.get("continuation_type", "")) != "inner" or str((inner_continuation.get("context", {}) as Dictionary).get("step", "")) != "inner":
		return _fail("continuation_inner=%s" % [inner_continuation])
	if str(outer_continuation.get("continuation_type", "")) != "outer" or str((outer_continuation.get("context", {}) as Dictionary).get("step", "")) != "outer" or continuation_queue.has_pending():
		return _fail("continuation_outer=%s" % [outer_continuation])
	return true


## 验证纯修正器按优先级链式接收前一项结果，且不触发任何 RuleEvent。
func _test_modifier_pipeline() -> bool:
	var pipeline: RuleModifierPipeline = RuleModifierPipeline.new()
	var owner: RefCounted = RefCounted.new()
	pipeline.register("distance", owner, func(value: Variant, _context: Dictionary) -> Variant: return int(value) + 2, 10)
	pipeline.register("distance", owner, func(value: Variant, _context: Dictionary) -> Variant: return int(value) * 3, 0)
	if int(pipeline.apply("distance", 1)) != 9:
		return _fail("modifier_pipeline")
	return true


## 验证实体牌区域变化、知识状态、移动历史与虚拟牌材料 UID 分离。
func _test_card_movement_and_virtual_card() -> bool:
	var game_state: GameState = GameState.new()
	game_state.players.append(PlayerState.new(0, "测试玩家"))
	var card: CardInstance = CardInstance.new("sha", "spade", 7)
	game_state.draw_pile.append(card)
	var movement: CardMovementService = CardMovementService.new(game_state)
	if movement.move_card(card, "hand", 0, "draw", 1, "", [0]) == null:
		return _fail("move_to_hand")
	if movement.move_card(card, "processing", -1, "use", 2) == null:
		return _fail("move_to_processing")
	if movement.move_card(card, "discard_pile", -1, "discard", 2) == null:
		return _fail("move_to_discard")
	if game_state.card_move_history.size() != 3 or not game_state.discard_pile.has(card) or not card.shown or not card.known_to.has(0):
		return _fail("move_history=%s card=%s" % [game_state.card_move_history, card.to_dict()])
	# 重复弃牌请求的信号计数；同区域同持有者移动被拒绝后不应再通知任何表现层订阅者。
	var redundant_move_signal_count: Array[int] = [0]
	movement.card_moved.connect(func(_move_data: Dictionary, _card_data: Dictionary) -> void: redundant_move_signal_count[0] += 1)
	# 重复 discard_pile -> discard_pile 请求；它不能改变历史、区域或动画增量数量。
	if movement.move_card(card, "discard_pile", -1, "duplicate_discard", 2) != null or game_state.card_move_history.size() != 3 or redundant_move_signal_count[0] != 0:
		return _fail("duplicate_discard_move history=%d signals=%d" % [game_state.card_move_history.size(), redundant_move_signal_count[0]])
	var virtual_card: VirtualCard = VirtualCard.new("sha", "none", 0, "fire")
	virtual_card.virtual_id = 1
	virtual_card.add_material(card.uid)
	virtual_card.add_material(card.uid)
	if virtual_card.material_card_uids != [card.uid]:
		return _fail("virtual_materials=%s" % [virtual_card.material_card_uids])
	var wuxie_state: WuxieChainState = WuxieChainState.new(10)
	wuxie_state.add_response(0, {"card_uid":card.uid})
	wuxie_state.add_response(1, {"card_uid":card.uid + 1})
	if wuxie_state.state != 1 or wuxie_state.is_neutralized():
		return _fail("wuxie_state=%s" % wuxie_state.to_dict())
	return true


## 验证大事件树达到单次预算后会主动让出主线程，并且无子事件、无暂停地永久redo会被局部熔断而不是卡死整个进程。
func _test_cooperative_drain_and_runaway_guard() -> bool:
	# 分帧调度器；4步预算让测试稳定跨帧，合法循环上限100确保10次有限redo不会触发熔断。
	var cooperative_scheduler: EventScheduler = EventScheduler.new()
	cooperative_scheduler.max_operations_per_drain = 4
	cooperative_scheduler.max_repeated_step_executions = 100
	add_child(cooperative_scheduler)
	# 有限循环执行次数；数组引用允许匿名事件步骤在每次redo时累加同一计数。
	var finite_execution_count: Array[int] = [0]
	# 有限循环事件；前9次停留在步骤0，第10次正常结束，用于区分分帧让步和错误中断。
	var finite_event: GameEvent = cooperative_scheduler.create_event("FiniteRedo", "test", [func(event: GameEvent, _runtime: EventScheduler) -> void:
		finite_execution_count[0] += 1
		if finite_execution_count[0] < 10:
			event.redo()
		else:
			event.finish()
	])
	if not cooperative_scheduler.start(finite_event.event_id):
		cooperative_scheduler.queue_free()
		return _fail("cooperative_start")
	# 首次同步调用只允许消费4步；剩余内容必须登记空闲帧续跑，证明主线程已经获得明确让步点。
	if finite_execution_count[0] != 4 or finite_event.finalized or not cooperative_scheduler.has_pending_drain_continuation():
		cooperative_scheduler.queue_free()
		return _fail("cooperative_first_pass count=%d finalized=%s pending=%s" % [finite_execution_count[0], finite_event.finalized, cooperative_scheduler.has_pending_drain_continuation()])
	# 分帧完成等待上限；8帧远高于本事件所需的3轮排空，避免测试依赖单一call_deferred调度细节。
	for _finite_wait_frame: int in range(8):
		if finite_event.finalized:
			break
		await get_tree().process_frame
	if finite_execution_count[0] != 10 or not finite_event.finalized or finite_event.status != GameEvent.Status.FINISHED or not cooperative_scheduler.get_last_fault().is_empty():
		cooperative_scheduler.queue_free()
		return _fail("cooperative_completion count=%d event=%s fault=%s" % [finite_execution_count[0], finite_event.to_dict(), cooperative_scheduler.get_last_fault()])
	cooperative_scheduler.queue_free()

	# 失控调度器；6次上限配合4步预算保证第二个空闲帧内即可熔断，测试不会制造真实无限循环。
	var runaway_scheduler: EventScheduler = EventScheduler.new()
	runaway_scheduler.max_operations_per_drain = 4
	runaway_scheduler.max_repeated_step_executions = 6
	add_child(runaway_scheduler)
	# 失控事件执行次数；步骤永远redo且没有子事件或暂停，必须由运行时保护中断。
	var runaway_execution_count: Array[int] = [0]
	# 失控事件；模拟扩展脚本忘记推进上下文或创建等待点的框架级卡死形态。
	var runaway_event: GameEvent = runaway_scheduler.create_event("RunawayRedo", "test", [func(event: GameEvent, _runtime: EventScheduler) -> void:
		runaway_execution_count[0] += 1
		event.redo()
	])
	if not runaway_scheduler.start(runaway_event.event_id):
		runaway_scheduler.queue_free()
		return _fail("runaway_start")
	for _runaway_wait_frame: int in range(8):
		if runaway_event.finalized:
			break
		await get_tree().process_frame
	# 熔断只结束当前事件；最终摘要必须明确aborted/runaway_step，并且执行次数保持有限。
	var runaway_fault: Dictionary = runaway_scheduler.get_last_fault()
	if not runaway_event.finalized or runaway_event.status != GameEvent.Status.ABORTED or runaway_event.termination_reason != "runaway_step" or str(runaway_fault.get("reason", "")) != "runaway_step" or runaway_execution_count[0] > 8:
		runaway_scheduler.queue_free()
		return _fail("runaway_guard count=%d event=%s fault=%s" % [runaway_execution_count[0], runaway_event.to_dict(), runaway_fault])
	runaway_scheduler.queue_free()
	return true


## 输出失败原因并结束场景；返回 false 便于调用方立即停止后续断言。
func _fail(reason: String) -> bool:
	printerr("EVENT_RUNTIME_FAIL %s" % reason)
	get_tree().quit(1)
	return false
