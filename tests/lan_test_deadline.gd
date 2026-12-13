extends Timer

## 双进程 ENet 回归的计时边界。房主等待引擎启动，客户端从首次连接开始计时。
## 首次连接后不得因大厅重发、踢出、重连或同房重开延长协议时限。

## 房主等待第一个 ENet 对端的上限，沿用踢出重连测试的 30 秒冷启动预算。
const CLIENT_STARTUP_SECONDS: float = 30.0

## 本阶段开始的进程单调毫秒数，仅用于输出独立耗时，跨进程不比较时钟原点。
var _started_ms: int = 0

## 房主在首次 peer_connected 前处于等待阶段，客户端从不等待派生进程。
var _waiting_for_peer: bool = false


## 测试场景持有唯一计时节点，失败仍由各场景输出原有诊断并非零退出。
func arm(scene: Node, is_client: bool, protocol_seconds: float, on_timeout: Callable) -> void:
	scene.add_child(self)
	one_shot = true
	_started_ms = Time.get_ticks_msec()
	_waiting_for_peer = not is_client
	timeout.connect(_report_timeout)
	timeout.connect(on_timeout)
	if _waiting_for_peer:
		scene.multiplayer.peer_connected.connect(_begin_protocol.bind(protocol_seconds), CONNECT_ONE_SHOT)
		start(CLIENT_STARTUP_SECONDS)
	else:
		start(protocol_seconds)


## 只在首个底层对端连上时切换预算。登记、选择、快照和重连全部计入原场景协议限时。
func _begin_protocol(_peer_id: int, protocol_seconds: float) -> void:
	_waiting_for_peer = false
	print("LAN_TEST_PEER_READY startup_ms=%d protocol_seconds=%s" % [Time.get_ticks_msec() - _started_ms, protocol_seconds])
	_started_ms = Time.get_ticks_msec()
	start(protocol_seconds)


## 输出超时所在阶段，方便区分未启动的客户端与握手后的协议停滞。
func _report_timeout() -> void:
	printerr("LAN_TEST_TIMEOUT stage=%s elapsed_ms=%d" % ["startup" if _waiting_for_peer else "protocol", Time.get_ticks_msec() - _started_ms])
