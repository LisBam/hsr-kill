extends RefCounted

## 战斗语音请求、去重和角色身份解析，不持有音频节点。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 只把已经公开的身份与素材策略交给播放器。显式音频相当于 trySkillAudio(..., true)。
## 转化牌将备用牌音嵌在同一次请求中，各客户端独立判断是否缺素材，不额外广播播放事件。
func request_skill_voice(player_id: int, skill_id: String, metadata: Dictionary, activation_id: int, owner_player_id: int, fallback_card: Dictionary = {}) -> bool:
	if _host.state == null or _host.state.game_over or skill_id.is_empty():
		return false
	# 音频配置支持开关、正整数条数及其他技能的资源名。没有配置时仍按自身 ID 寻找普通技能语音。
	var audio: Variant = metadata.get("audio", true)
	if not audio or (bool(metadata.get("global_skill", false)) and not bool(metadata.get("forceaudio", false))):
		return false
	# 发动者负责日志与提示。持有者在请求瞬间提供音色，换将、网络延迟和回放都不再重新查人。
	var presentation_data: Dictionary = {
		"kind":_host.VOICE_KIND_SKILL, "player_id":player_id, "skill_id":skill_id,
		"owner_player_id":owner_player_id, "character_id":_resolve_player_character_id(owner_player_id), "activation_id":activation_id,
		"audio_source":str(audio) if audio is String else skill_id,
	}
	# 只传递多段确认的播放策略。旧版正整数配置等同开启，数量由接收端资源目录决定。
	if metadata.get("repeat_audio", false):
		presentation_data["repeat_audio"] = true
	if not fallback_card.is_empty():
		presentation_data["fallback_card"] = fallback_card.duplicate(true)
	_publish(presentation_data)
	return true


## 冻结发动者此刻的武将，避免换将或代发动时按语音持有者取错立绘。纯画面类别由音频端忽略。
func request_skill_cut_in(player_id: int, skill_id: String, skill_name: String) -> void:
	if _host.state == null or _host.state.game_over or skill_id.is_empty() or skill_name.is_empty():
		return
	# 只发送公开角色 ID，空值表示座位无武将，不能用本机视角兜底。
	var character_id: String = _resolve_player_character_id(player_id)
	if not character_id.is_empty():
		_publish({"kind":"skill_cut_in", "player_id":player_id, "character_id":character_id, "skill_id":skill_id, "skill_name":skill_name})


## 同一局的表现序号随可靠通道发送。规则、资源路径与播放结果不进入网络协议。
func _publish(data: Dictionary) -> void:
	data["match_id"] = _host.state.match_id
	data["sequence"] = _host._voice_presentation_sequence
	_host._voice_presentation_sequence += 1
	_host.voice_presentation_requested.emit(data)


## 请求播放一次卡牌使用或打出语音。
## 本端口由核心统一出口调用（使用声明、响应消耗、技能转化响应），卡牌源码也可显式调用以自定义时机。
## 同一张牌的“使用”与“打出”共用同一份音效，仅动作模式字段不同。
func request_card_voice(player_id: int, card_definition_id: String, play_mode: String) -> void:
	if _host.state == null or _host.state.game_over or card_definition_id.is_empty():
		return
	# 牌名、性别与使用方式在正式出牌时取值，独立技能语音不能带上其他牌的回退。
	var presentation_data: Dictionary = card_payload(player_id, card_definition_id, play_mode)
	if presentation_data.is_empty():
		return
	# 去重键；卡牌以当前规则事件与动作模式为令牌，同一张牌的使用与打出各自只请求一次。
	var dedup_key: String = "%s|%d|%s|%d|%s" % [_host.VOICE_KIND_CARD, player_id, card_definition_id, _host.state.current_event_id, play_mode]
	if _is_duplicate_voice_request(dedup_key):
		return
	_publish(presentation_data)


## 生成只读的卡牌语音参数，不分配序号或占用去重键。转化技可把它作为同一请求的备用音源。
func card_payload(player_id: int, card_definition_id: String, play_mode: String) -> Dictionary:
	# 只使用公开定义，不能向客户端传递手牌材料。
	var card_definition: Dictionary = GameDatabase.get_card(card_definition_id)
	if card_definition.is_empty():
		return {}
	# 两套牌名；音频层按当前卡名模式优先取用，缺失时回退另一体系。
	var card_names: Dictionary = {
		"custom": str(card_definition.get("custom_name", "")),
		"original": str(card_definition.get("original_name", "")),
	}
	# 使用者性别；音频层据此优先选用 male/female 子目录中的专属配音，未选将或未知性别时跳过该层。
	var gender: String = _host.get_player_gender(player_id)
	# 只读表现负载；不包含手牌归属、身份或随机种子等任何隐藏信息。
	return {
		"kind": _host.VOICE_KIND_CARD,
		"player_id": player_id,
		"card_definition_id": card_definition_id,
		"card_names": card_names,
		"gender": gender,
		"play_mode": play_mode,
	}


## 请求播放一次全局效果音。
## 本端口与技能、卡牌语音共用同一条表现链路：单机本地播放，局域网由房主广播给全部客户端。
## 效果音不区分角色与性别，负载因此只含效果标识本身，随联机表现事件广播不会泄露任何隐藏信息。
func request_effect_voice(player_id: int, effect_id: String) -> void:
	if _host.state == null or _host.state.game_over or effect_id.is_empty():
		return
	# 去重键；以当前规则事件为令牌，避免伤害续接恢复或嵌套结算对同一次事件重复发声。
	var dedup_key: String = "%s|%d|%s|%d|%s" % [_host.VOICE_KIND_EFFECT, player_id, effect_id, _host.state.current_event_id, ""]
	if _is_duplicate_voice_request(dedup_key):
		return
	# 只读表现负载；效果音是全局素材，因此不需要武将、牌名或性别字段。
	var presentation_data: Dictionary = {
		"kind": _host.VOICE_KIND_EFFECT,
		"player_id": player_id,
		"effect_id": effect_id,
	}
	_publish(presentation_data)


## 请求播放一次武将阵亡语音。
## 本端口是死亡内容服务的统一出口：死亡事实成立时按阵亡者的武将ID请求一次发音。
## 负载只含玩家与武将ID，二者在死亡结算中均已公开，因此可随联机表现事件安全广播。
## character_id 留空时按该玩家当前武将回退，使“只传玩家”的调用同样可用。
func request_die_voice(player_id: int, character_id: String = "") -> void:
	if _host.state == null or _host.state.game_over:
		return
	# 阵亡武将ID；优先采用调用方给出的死亡时武将，避免等待期间换将后取到新武将的音色。
	var resolved_character_id: String = character_id.strip_edges()
	if resolved_character_id.is_empty():
		resolved_character_id = _resolve_player_character_id(player_id)
	if resolved_character_id.is_empty():
		return
	# 去重键；同一事件内同一名武将只允许请求一次阵亡语音。
	# 武将ID参与去重，因此车轮战等模式中同一玩家先后阵亡的不同武将各自都能发声。
	var dedup_key: String = "%s|%d|%s|%d|%s" % [_host.VOICE_KIND_DIE, player_id, resolved_character_id, _host.state.current_event_id, ""]
	if _is_duplicate_voice_request(dedup_key):
		return
	# 只读表现负载；不包含手牌归属、身份或随机种子等任何隐藏信息。
	var presentation_data: Dictionary = {
		"kind": _host.VOICE_KIND_DIE,
		"player_id": player_id,
		"character_id": resolved_character_id,
	}
	_publish(presentation_data)


## 推导一次伤害对应的效果音标识；与无名杀的伤害音效命名规则逐项对齐。
## 命名规则与无名杀保持一致：护盾实际吸收伤害时使用 hujia_damage 系列，否则使用 damage 系列；
## 火与雷属性追加属性后缀，2点及以上伤害追加“2”后缀。
## 项目只定义普通、火焰与雷电三种伤害属性，其余属性取值一律回退到基础音效，不会命中不存在的素材。
func _resolve_damage_effect_id(nature: String, amount: int, shield_absorbed: int) -> String:
	# 效果音基名；护盾参与吸收即视为护甲承受伤害，与无名杀的护甲语义完全对应。
	var effect_id: String = _host.EFFECT_HUJIA_DAMAGE_BASE if shield_absorbed > 0 else _host.EFFECT_DAMAGE_BASE
	# 属性后缀；只有火与雷两种属性拥有独立音色，其它属性共用基础音效。
	if nature == "fire" or nature == "thunder":
		effect_id += "_%s" % nature
	# 点数后缀；2点及以上伤害使用加重的第二套音效，1点伤害使用基础音效。
	if amount > 1:
		effect_id += "2"
	return effect_id


## 推导装备槽位对应的效果音标识；未登记槽位返回空字符串，由请求端口直接跳过。
func _resolve_equipment_effect_id(slot: String) -> String:
	return str(_host.EQUIPMENT_EFFECT_IDS.get(slot, ""))


## 返回指定玩家的武将ID；玩家不存在或尚未选将时返回空字符串，音频层据此回退到通用音效。
func _resolve_player_character_id(player_id: int) -> String:
	if _host.state == null:
		return ""
	# 目标玩家状态；已离场或从未创建时无法取得武将信息。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return ""
	return str(player.character_id)


## 记录并判断一次音频请求是否为重复；重复请求返回 true，由调用方直接丢弃。
func _is_duplicate_voice_request(dedup_key: String) -> bool:
	dedup_key = "%s|%s" % [_host.state.match_id, dedup_key]
	if _host._voice_request_tokens.has(dedup_key):
		return true
	# 容量保护；达到上限后清空重建，避免长局中条目无限增长。
	if _host._voice_request_tokens.size() >= _host.VOICE_REQUEST_TOKEN_CAPACITY:
		_host._voice_request_tokens.clear()
	_host._voice_request_tokens[dedup_key] = true
	return false
