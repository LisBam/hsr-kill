extends "res://tests/card_single_sequence_test.gd"

## 以实际播放入口区分无素材、加载失败、成功和已抑制。短静音流避免依赖特定声卡和本地素材包。
class LocalCatalog:
	extends AudioCatalog

	## 可用技能候选；空池模拟完全没有录制，broken 模拟解析到文件但无法解码。
	var pool: Array[String] = []

	## 只记录真正访问的备用牌名，能发现双播或错误使用材料名称。
	var cards: Array[String] = []

	func resolve_skill_voice_pool(_skill_id: String, _character_id: String) -> Array[String]:
		return pool

	func resolve_card_voice_paths(card_id: String, _system: String, _gender: String = "") -> Array[String]:
		cards.append(card_id)
		return ["card"]

	func load_stream(path: String) -> AudioStream:
		if path == "broken":
			return null
		# 固定短流用于验证播放组件的起播与重复抑制。
		var stream := AudioStreamWAV.new()
		stream.data = PackedByteArray([0, 0, 0, 0])
		return stream


## 当前用例的公开请求，按发出顺序存放。
var _voices: Array[Dictionary] = []

## 公开提示的技能名，不包含任何私有材料。
var _shows: Array[String] = []


func _run() -> void:
	await GameDatabase.wait_until_ready()
	_test_installed_audio()
	_test_manual()
	_test_leader_voice()
	_test_effect_order()
	await _test_conversion()
	_test_local_fallback()
	_controller.free()
	if not _failed:
		print("SKILL_AUDIO_TIMING_PASS manual direct silent effect conversion fallback replay_guard")
	get_tree().quit(1 if _failed else 0)


## 遍历项目中已经投放的技能配音，校验真实定义、角色后缀、数量上限与引擎解码。
## 仅回归环境扫描源目录，运行时仍使用 AudioCatalog 的精确资源探测。
func _test_installed_audio() -> void:
	# 实际可被声明命中的音频总数，不计算导入文件。
	var count: int = 0
	# 音源映射回技能元数据，别名同样按本机解析规则验证。
	var sources: Dictionary = {}
	for key: String in GameDatabase.skill_scripts:
		# 每个技能自己的条数或复用的配音基名。
		var audio: Variant = GameDatabase.get_skill(key).get("audio")
		_check(not (audio is int or audio is float), "fixed skill voice count " + key)
		sources[str(audio) if audio is String else key] = audio
	for entry: String in DirAccess.get_files_at(AudioCatalog.SKILL_AUDIO_DIR):
		if not AudioCatalog.AUDIO_EXTENSIONS.has(entry.get_extension()):
			continue
		# 取最长匹配前缀，避免技能 ID 或角色 ID 自身带下划线时截错。
		var base: String = entry.get_basename()
		# 资源所属的音源，可能是技能 ID 或完整别名。
		var source: String = ""
		for key: String in sources:
			if key.length() > source.length() and (base == key or base.begins_with(key + "_")):
				source = key
		_check(not source.is_empty(), "unregistered skill audio " + entry)
		if source.is_empty():
			continue
		# 剥去可选的末尾序号后保留完整的武将 ID。
		var character_id: String = base.trim_prefix(source).trim_prefix("_")
		if character_id.get_slice("_", character_id.get_slice_count("_") - 1).is_valid_int():
			character_id = character_id.left(character_id.rfind("_")) if character_id.contains("_") else ""
		# 每个文件使用独立目录，释放流缓存后再检查下一条。
		var catalog := AudioCatalog.new()
		# 正式目录中的四级候选列表。
		var pool: Array[String] = catalog.resolve_skill_voice_pool(source, character_id)
		# 当前实际路径必须可以进入对应的技能池并加载到有效音频流。
		var path: String = AudioCatalog.SKILL_AUDIO_DIR.path_join(entry)
		_check(pool.has(path), "unreachable audio " + entry)
		# 单次解码检查不需要创建播放器。
		var stream: AudioStream = catalog.load_stream(path)
		_check(stream != null and stream.get_length() > 0, "cannot decode skill audio " + entry)
		count += 1
	_check(count > 0, "no installed skill audio")
	print("SKILL_AUDIO_ASSETS count=", count)


## 每个用例使用独立的控制器，两个信号分别记录提示和声音。
func _mount_voice(skill: SkillDefinition) -> void:
	_reset_controller()
	_voices.clear()
	_shows.clear()
	skill.bind(_controller, 0)
	_controller.skill_instances_by_player[0] = {skill.get_id():skill}
	_controller.voice_presentation_requested.connect(func(data: Dictionary) -> void: _voices.append(data))
	_controller.skill_activated.connect(func(_player: int, label: String, _data: Dictionary) -> void: _shows.append(label))


## 同一事件内多次真实发动必须独立，单次显式表现不得重复提交。
func _test_manual() -> void:
	# 指定音源别名，验证音频和规则身份可以不同。
	var skill := SkillDefinition.new({"id":"probe", "name":"测试", "audio":"anda"})
	_mount_voice(skill)
	# 当前角色的正式技能记录，保持引用观察增量。
	var history: Array = _controller.state.get_player(0).skill_history
	# 单独播放后仍可补交规则和提示。
	var ticket: Dictionary = skill.play_skill_audio()
	_check(_voices.size() == 1 and _voices[0].audio_source == "anda" and _shows.is_empty() and history.is_empty(), "pure voice changed rules")
	# 模拟选择服务复制上下文后与旧步骤同时提交。
	var copied_ticket: Dictionary = ticket.duplicate(true)
	skill.announce_activation({}, ticket)
	skill.announce_activation({}, copied_ticket)
	skill.announce_activation({}, ticket)
	_check(_voices.size() == 1 and _shows.size() == 1 and history.size() == 1, "explicit voice duplicated at commit")
	ticket = skill.log_skill([1])
	_check(history.size() == 1 and _shows.size() == 2 and _voices.size() == 2, "log consumed history or was suppressed")
	skill.announce_activation({}, ticket)
	skill.announce_activation()
	_check(history.size() == 3 and _voices.size() == 3 and _shows.size() == 3 and _voices[1].activation_id != _voices[2].activation_id, "independent actions collapsed")
	_check(_controller._replication_service._accept_voice(_voices[1]) and not _controller._replication_service._accept_voice(_voices[1]) and not _controller._replication_service._accept_voice(_voices[0]), "stale packet accepted")
	for flag: String in ["direct", "silent", "popup"]:
		skill = SkillDefinition.new({"id":"probe", "audio":true, flag:flag != "popup"})
		_mount_voice(skill)
		skill.announce_activation()
		_check(_voices.is_empty() and _shows.is_empty() and _controller.state.get_player(0).skill_history.size() == 1, "automatic popup ignored " + flag)
		skill.log_skill_and_commit()
		_check(_voices.size() == 1 and _shows.size() == 1, "manual popup suppressed " + flag)


## 领袖技可以由其他角色发动，角色提示随发动者，专属音源仍需命中。
func _test_leader_voice() -> void:
	for key: String in ["xinji", "zhenqi"]:
		# 真实定义归零号角色，模拟一号角色负责确认和支付。
		var skill: SkillDefinition = GameDatabase.create_skill(key)
		_mount_voice(skill)
		# 角色取自持有者，支付者没有这一技能的专属录音。
		var speaker: String = "baie" if key == "xinji" else "bronya"
		_controller.state.get_player(0).character_id = speaker
		_controller.state.get_player(1).character_id = "xier"
		skill.log_skill_and_commit({}, 1)
		_check(_voices.size() == 1 and _voices[0].player_id == 1 and _controller.state.get_player(1).skill_history.size() == 1, "leader actor mismatch " + key)
		if not _voices.is_empty():
			_check(_voices[0].owner_player_id == 0 and _voices[0].character_id == speaker and _voices[0].audio_source == key, "leader speaker mismatch " + key)
			_check(not AudioService._catalog.resolve_skill_voice_pool(_voices[0].audio_source, _voices[0].character_id).is_empty(), "leader voice missing " + key)
	# 同一个技能有两套专属语音，自动提交和显式公开均不允许从代为发动者取音。
	var shared: SkillDefinition = GameDatabase.create_skill("hupo")
	_mount_voice(shared)
	_controller.state.get_player(0).character_id = "xing_cunhu"
	_controller.state.get_player(1).character_id = "qiong_cunhu"
	shared.announce_activation_for_player(1)
	_controller.state.get_player(0).character_id = "qiong_cunhu"
	_controller.state.get_player(1).character_id = "xing_cunhu"
	shared.log_skill_and_commit({}, 1)
	_check(_voices.size() == 2 and _voices[0].character_id == "xing_cunhu" and _voices[1].character_id == "qiong_cunhu", "holder voice did not follow character change")


## 观察真实技能加标记之前的瞬间，避免只核对最终音频总数。
func _test_effect_order() -> void:
	# 复用实际火种技能，手牌充足以隔离摸牌动作。
	var skill: SkillDefinition = GameDatabase.create_skill("fuhuo")
	_mount_voice(skill)
	_controller.player_mark_service = PlayerMarkService.new(_controller.state)
	for _index: int in range(5):
		_add_single_card()
	# 起播时的火种数；重复同项不会再次发动。
	var counts: Array[int] = []
	_controller.voice_presentation_requested.connect(func(_data: Dictionary) -> void: counts.append(int(skill.call("_get_fire_seed_count"))))
	skill.call("_on_use_card", RuleEvent.new("useCard", 0))
	skill.call("_on_use_card", RuleEvent.new("useCard", 0))
	_check(counts == [0] and int(skill.call("_get_fire_seed_count")) == 1, "voice did not precede effect")


## 正式声明先于失牌等待。支付、恢复和规则提交均不得再发送第二条语音。
func _test_conversion() -> void:
	# 使用真实技能配置，通过通用虚拟牌接口隔离材料和逻辑牌。
	var skill: SkillDefinition = GameDatabase.create_skill("anda")
	_mount_voice(skill)
	# 实体闪作为材料，语音必须使用逻辑酒。
	var card := _add_single_card()
	# 权威声明只在合法用牌时公开。
	var ticket := skill.view_as_declaration([])
	_controller.trigger_manager.subscribe("loseBefore", self, _pause_window)
	_check(_voices.is_empty() and _controller.execute_virtual_card_use(0, "jiu", [card.uid], [], "", {"ignore_phase_limit":true}, {}, ticket), "conversion rejected")
	_check(_controller.has_pending_card_choice() and card.zone == "hand" and _voices.size() == 1 and _voices[0].fallback_card.card_definition_id == "jiu", "declaration not visible before loss")
	if _controller.has_pending_card_choice():
		_submit_choice()
	await _settle_single()
	skill.announce_activation({}, ticket)
	_check(_voices.size() == 1 and _shows.size() == 1 and _controller.state.get_player(0).skill_history.size() == 1, "resumed conversion duplicated voice")
	_check_clean("voice conversion")


## 单次请求在缺素材时才回退，重复保护、主动静音及独立技能均不应触发回退。
func _test_local_fallback() -> void:
	# 独立素材目录，测试结束立即恢复原目录。
	var catalog := LocalCatalog.new()
	# 自动加载的正式目录，避免污染后续用例。
	var original: AudioCatalog = AudioService._catalog
	AudioService._catalog = catalog
	# 一条公开的转化请求，所有分支共用同一份负载。
	var request := {"kind":"skill", "skill_id":"test", "fallback_card":{"kind":"card", "card_definition_id":"jiu"}}
	AudioService.play_voice_presentation(request)
	catalog.pool.assign(["broken"])
	AudioService.play_voice_presentation(request)
	_check(catalog.cards == ["jiu", "jiu"], "missing or undecodable voice did not use card")
	catalog.pool.assign(["good"])
	AudioService.play_voice_presentation(request)
	AudioService.play_voice_presentation(request)
	_check(AudioService._voice_player._started_msec.has("good") and catalog.cards.size() == 2, "success or repeat suppression caused fallback")
	# 单文件连点仍需两次真正起播，普通事件的防重不应因其他技能被全局关闭。
	var active_before := AudioService._voice_player.get_active_voice_count()
	request["repeat_audio"] = true
	AudioService.play_voice_presentation(request)
	AudioService.play_voice_presentation(request)
	request.erase("repeat_audio")
	AudioService.play_voice_presentation(request)
	_check(AudioService._voice_player.get_active_voice_count() == active_before + 2, "multi-step voice repeat policy")
	catalog.pool.clear()
	AudioService.play_voice_presentation({"kind":"skill", "skill_id":"test"})
	AudioService.set_audio_muted(true)
	AudioService.play_voice_presentation(request)
	AudioService.set_audio_muted(false)
	_check(catalog.cards.size() == 2, "standalone or muted skill played card")
	AudioService._voice_player.stop_all()
	AudioService._catalog = original
