part of 'text_game_scenario.dart';

/// 文字游戏工具执行分支（narrate/speak/present_choices/生图/状态回写/
/// 游戏内建卡/概率判定）与执行结果组装。
extension _TextGameScenarioTools on TextGameScenario {
  Future<String> _runToolExecution(
    String name,
    Map<String, dynamic> args,
  ) async {
    LoggerService.instance.d(
      'TextGameScenario 执行工具: $name (game=${game.id})',
      category: LogCategory.ai,
      tags: ['agent', 'scenario', 'text_game', name],
    );
    switch (name) {
      case 'narrate':
        return _executeNarrate(args);
      case 'speak':
        return _executeSpeak(args);
      case 'present_choices':
        return _executePresentChoices(args);
      case 'create_scene_image':
        // 同步生图：与 create_images 共用统一门面（await 到出图完成）
        final prompt = (args['prompt'] as String?)?.trim() ?? '';
        final aspectRatio = (args['aspect_ratio'] as String?)?.trim();
        final outcome =
            await _ref.read(imageGenerationServiceProvider).generate(
                  prompt: prompt,
                  aspectRatio: aspectRatio,
                );
        if (!outcome.ok) return jsonEncode(outcome.errorJson!);
        return jsonEncode({
          'success': true,
          'message': '场景图已生成。',
          // 与 create_images 结果同构：画廊解析可直接渲染
          'images': outcome.result!.mediaIds
              .map((m) => {
                    'mediaId': m,
                    'prompt': prompt,
                    'modelName': outcome.result!.modelName,
                  })
              .toList(),
          'count': outcome.result!.mediaIds.length,
        });
      case 'update_game_state':
        return await _executeUpdateGameState(args);
      case 'create_character':
        return await _executeCreateCharacter(args);
      case 'roll_random_event':
        return _executeRollEvent(args);
      default:
        return jsonEncode({
          'error': 'unknown_tool',
          'message': '文字游戏场景没有工具 $name',
        });
    }
  }

  Future<String> _executeNarrate(Map<String, dynamic> args) async {
    final text = (args['text'] as String?)?.trim() ?? '';
    if (text.isEmpty) {
      return jsonEncode({
        'error': 'empty_text',
        'message': 'narrate 的 text 不能为空，请重新调用并给出旁白内容',
      });
    }
    return '{"ok":true}';
  }

  Future<String> _executeSpeak(Map<String, dynamic> args) async {
    final character = (args['character'] as String?)?.trim() ?? '';
    final text = (args['text'] as String?)?.trim() ?? '';
    if (text.isEmpty) {
      return jsonEncode({
        'error': 'empty_text',
        'message': 'speak 的 text 不能为空',
      });
    }
    final known = _npcCards.map((c) => c.name).toList();
    if (character.isEmpty) {
      return jsonEncode({
        'error': 'missing_character',
        'message': 'speak 必须传 character（登场角色名或别名）。'
            '可用角色：${known.isEmpty ? "（无，先 create_character）" : known.join('、')}',
      });
    }
    // 别名也算已知角色（角色卡 aliases）
    final nameOrAlias = _npcCards
        .where((c) =>
            c.name == character || (c.aliases?.contains(character) ?? false))
        .toList();
    if (nameOrAlias.isEmpty) {
      return jsonEncode({
        'error': 'unknown_character',
        'message': known.isEmpty
            ? '参战名单没有角色。剧情需要角色时先调用 create_character 创建'
            : '未知角色「$character」。登场角色：${known.join('、')}。'
                '新角色请先调用 create_character 创建角色卡。',
        'knownCharacters': known,
      });
    }
    return '{"ok":true}';
  }

  Future<String> _executePresentChoices(Map<String, dynamic> args) async {
    final raw = args['choices'];
    final labels = <String>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          final label = (item['label'] as String?)?.trim() ?? '';
          if (label.isNotEmpty) labels.add(label);
        } else if (item is String && item.trim().isNotEmpty) {
          labels.add(item.trim()); // 宽容：LLM 直接给字符串数组
        }
      }
    }
    if (labels.length < 2) {
      return jsonEncode({
        'error': 'too_few_choices',
        'message': 'present_choices 至少需要 2 个选项（当前 ${labels.length} 个），'
            '请重新调用补足 2-4 个',
      });
    }
    if (labels.length > 4) {
      return jsonEncode({
        'error': 'too_many_choices',
        'message': 'present_choices 最多 4 个选项（当前 ${labels.length} 个），'
            '请精简后重新调用',
      });
    }
    return jsonEncode({
      'ok': true,
      'note': '选项已提交给玩家。不要再输出任何内容，等待玩家的选择。',
    });
  }

  /// 状态账本回写：add/remove 条目写入三类目标之一——
  /// 具体角色卡 / 玩家角色卡（省略 character_name）/ 世界与剧情线
  /// （target="world"，写 settings_json.worldNotes，不进版本管理）。
  ///
  /// 角色卡写入基于**最新 DB 卡**（同回合可能已写过一次），只改 currentState
  ///（一行一条），落版本记录 source='text_game'；下一轮 factory 重载后
  /// buildDynamicContext 即带上新条目。
  Future<String> _executeUpdateGameState(Map<String, dynamic> args) async {
    final characterName = (args['character_name'] as String?)?.trim() ?? '';
    final targetKind = (args['target'] as String?)?.trim() ?? 'player';
    final reason = (args['reason'] as String?)?.trim();
    final addFacts = _stringListArg(args['add_facts']);
    final removeFacts = _stringListArg(args['remove_facts']);

    if (addFacts.isEmpty && removeFacts.isEmpty) {
      return jsonEncode({
        'error': 'empty_facts',
        'message': 'add_facts 与 remove_facts 至少提供一个（新增/划掉条目）',
      });
    }
    final tooLong = [...addFacts, ...removeFacts]
        .where((f) => f.length > kGameStateFactMaxLength)
        .toList();
    if (tooLong.isNotEmpty) {
      return jsonEncode({
        'error': 'fact_too_long',
        'message': '每条需 $kGameStateFactMaxLength 字以内，超长：${tooLong.join('；')}',
      });
    }

    if (targetKind == 'world') {
      if (characterName.isNotEmpty) {
        return jsonEncode({
          'error': 'conflicting_target',
          'message': 'target="world" 记录世界与剧情线，不针对具体角色，'
              '请去掉 character_name（角色变化就不要传 target）',
        });
      }
      return _updateWorldNotes(addFacts, removeFacts, reason);
    }

    // 目标卡：character_name 优先（名字/别名）；省略 = 玩家角色卡
    final Character? target;
    if (characterName.isEmpty) {
      target = _playerCard;
      if (target == null) {
        return jsonEncode({
          'error': 'no_player_character',
          'message': '本游戏未设置玩家角色卡，无法记录玩家状态；'
              '请带 character_name 记录具体角色，或用 target="world" 记世界线',
        });
      }
    } else {
      final matched = cast
          .where((c) =>
              c.name == characterName ||
              (c.aliases?.contains(characterName) ?? false))
          .toList();
      target = matched.isEmpty ? null : matched.first;
      if (target == null) {
        return jsonEncode({
          'error': 'unknown_character',
          'message': '未知角色「$characterName」，参战角色：'
              '${cast.isEmpty ? "（无）" : cast.map((c) => c.name).join("、")}。'
              '新角色请先 create_character 创建',
          'knownCharacters': cast.map((c) => c.name).toList(),
        });
      }
    }

    final cardRepo = _ref.read(characterRepositoryProvider);
    final fresh =
        target.id == null ? null : await cardRepo.getCharacter(target.id!);
    if (fresh == null) {
      return jsonEncode({
        'error': 'character_missing',
        'message': '角色卡「${target.name}」已不存在（可能刚被删除）',
      });
    }

    final entries = gameStateEntries(fresh.currentState);
    final ledger =
        applyStateLedger(entries, addFacts: addFacts, removeFacts: removeFacts);
    if (!ledger.changed) {
      return jsonEncode({
        'ok': true,
        'changed': false,
        'currentFacts': entries,
        'note': _ledgerNote(ledger, '没有产生实际变化'),
      });
    }

    await cardRepo.updateCharacter(
      fresh.copyWith(currentState: entries.join('\n')),
      source: CharacterRevisionSource.textGame,
      sourceRef: '文字游戏《${game.title}》',
      reason: (reason?.isNotEmpty == true) ? reason : '剧情状态回写',
    );

    LoggerService.instance.i(
      '记录游戏状态: gameId=${game.id} target=${fresh.name} '
      'add=${ledger.added.length} remove=${ledger.removed.length}',
      category: LogCategory.ai,
      tags: ['agent', 'scenario', 'text_game', 'update_game_state'],
    );
    return jsonEncode({
      'ok': true,
      'changed': true,
      'added': ledger.added,
      'removed': ledger.removed,
      'unmatched': ledger.unmatched,
      'notAdded': ledger.overflow,
      'currentFacts': entries,
      'note': _ledgerNote(ledger, '状态已记录，下一轮生效。继续当前输出。'),
    });
  }

  /// 世界与剧情线账本：settings_json.worldNotes（游戏侧数据，不进版本管理）
  Future<String> _updateWorldNotes(
    List<String> addFacts,
    List<String> removeFacts,
    String? reason,
  ) async {
    final gameId = game.id;
    if (gameId == null) {
      return jsonEncode({
        'error': 'game_missing',
        'message': '当前游戏未落库，无法记录世界状态',
      });
    }
    final gameRepo = _ref.read(textGameRepositoryProvider);
    final freshGame = await gameRepo.getById(gameId);
    if (freshGame == null) {
      return jsonEncode({
        'error': 'game_missing',
        'message': '游戏已不存在（可能刚被删除）',
      });
    }

    final entries = [...freshGame.settings.worldNotes];
    final ledger =
        applyStateLedger(entries, addFacts: addFacts, removeFacts: removeFacts);
    if (!ledger.changed) {
      return jsonEncode({
        'ok': true,
        'changed': false,
        'currentWorldNotes': entries,
        'note': _ledgerNote(ledger, '没有产生实际变化'),
      });
    }

    await gameRepo.update(freshGame.copyWith(
        settings: freshGame.settings.copyWith(worldNotes: entries)));
    _ref.invalidate(textGamesProvider);
    LoggerService.instance.i(
      '记录世界状态: gameId=$gameId add=${ledger.added.length} '
      'remove=${ledger.removed.length}${reason == null ? "" : " reason=$reason"}',
      category: LogCategory.ai,
      tags: ['agent', 'scenario', 'text_game', 'update_game_state', 'world'],
    );
    return jsonEncode({
      'ok': true,
      'changed': true,
      'added': ledger.added,
      'removed': ledger.removed,
      'unmatched': ledger.unmatched,
      'notAdded': ledger.overflow,
      'currentWorldNotes': entries,
      'note': _ledgerNote(ledger, '世界状态已记录，下一轮生效。继续当前输出。'),
    });
  }

  /// 工具结果 note：账本明细引导（未命中/超限），让 GM 下一轮自我纠偏
  String _ledgerNote(StateLedgerResult ledger, String prefix) {
    final hints = <String>[prefix];
    if (ledger.unmatched.isNotEmpty) {
      hints.add('remove 未命中（已忽略）：${ledger.unmatched.join('；')}');
    }
    if (ledger.overflow.isNotEmpty) {
      hints.add('条目已达 $kGameStateMaxEntries 条上限，未加入：'
          '${ledger.overflow.join('；')}（请先 remove 过期条目）');
    }
    return hints.join('。');
  }

  /// 解析字符串数组参数（宽容：非字符串项转字符串，空项跳过）
  List<String> _stringListArg(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// 游戏内建角色卡：剧情引入新角色时，落小说 characters 表（版本记录
  /// source='text_game'）并自动加入游戏参战名单。
  Future<String> _executeCreateCharacter(Map<String, dynamic> args) async {
    final name = (args['name'] as String?)?.trim() ?? '';
    final novelRef = novel;
    if (novelRef == null) {
      return jsonEncode({
        'error': 'novel_missing',
        'message': '绑定的小说已不存在，无法创建角色卡',
      });
    }
    if (name.isEmpty) {
      return jsonEncode({
        'error': 'missing_name',
        'message': 'name 不能为空',
      });
    }

    final cardRepo = _ref.read(characterRepositoryProvider);
    final gameRepo = _ref.read(textGameRepositoryProvider);
    final reason = (args['reason'] as String?)?.trim();

    // 同名卡已存在 → 不重建，直接加入参战名单
    final existing = await cardRepo.findCharacterByName(novelRef.url, name);
    Character? card;
    if (existing != null) {
      card = existing;
    } else {
      final id = await cardRepo.createCharacter(
        Character(
          novelUrl: novelRef.url,
          name: name,
          occupation: (args['identity'] as String?)?.trim(),
          personality: (args['personality'] as String?)?.trim(),
          appearanceFeatures: (args['appearance'] as String?)?.trim(),
          backgroundStory: (args['background'] as String?)?.trim(),
          speechStyle: (args['speech_style'] as String?)?.trim(),
        ),
        source: CharacterRevisionSource.textGame,
        sourceRef: '文字游戏《${game.title}》',
        reason: (reason?.isNotEmpty == true) ? reason : '剧情引入新角色',
      );
      card = await cardRepo.getCharacter(id);
      if (card == null) {
        return jsonEncode({
          'error': 'create_failed',
          'message': '角色卡创建失败，请重试',
        });
      }
    }

    // 加入参战名单（基于最新游戏行 patch，避免覆盖同回合其他变更）
    final gameId = game.id;
    if (gameId != null) {
      final freshGame = await gameRepo.getById(gameId);
      if (freshGame != null &&
          !freshGame.settings.characterIds.contains(card.id)) {
        await gameRepo.update(
          freshGame.copyWith(
              settings: freshGame.settings.withCharacter(card.id!)),
        );
        _ref.invalidate(textGamesProvider);
      }
    }

    // 同步内存 cast：本轮后续 speak/update_game_state 按 _npcCards（cast
    // 派生）校验，工具返回 note 已承诺"可用 speak 让其说话"——cast 是
    // 构造时加载的固定列表，不同步会让本回合的 speak 立即收到
    // unknown_character，GM 陷入"重建→再 speak→再被拒"的循环
    // （cardId 提到闭包外：card 是可空局部变量，闭包内不做类型提升）
    final cardId = card.id;
    if (cardId != null && !cast.any((c) => c.id == cardId)) {
      cast.add(card);
    }

    LoggerService.instance.i(
      '游戏内创建角色卡: game=${game.id} name=${card.name} id=${card.id}'
      '${existing != null ? "（复用已有卡）" : ""}',
      category: LogCategory.ai,
      tags: ['agent', 'scenario', 'text_game', 'create_character'],
    );
    return jsonEncode({
      'ok': true,
      'characterId': card.id,
      'name': card.name,
      'note': existing != null
          ? '「${card.name}」已有角色卡，已加入参战名单，可直接用 speak 让其说话。'
          : '角色卡「${card.name}」已创建并加入参战名单，可用 speak 让其说话。',
    });
  }

  /// 概率判定：按权重随机抽取一个分支作为既定事实返回。
  ///
  /// 参数校验从严（错误信息引导 GM 自纠）：分支 2-6 个、label 非空、
  /// weight 为正数（宽容解析字符串数字，缺省 1）。结果即锁定——note 明示
  /// 不得改写/重判，日志留档每次判定的分支与权重供回溯。
  Future<String> _executeRollEvent(Map<String, dynamic> args) async {
    final reason = (args['reason'] as String?)?.trim() ?? '';
    final raw = args['events'];
    if (raw is! List || raw.isEmpty) {
      return jsonEncode({
        'error': 'missing_events',
        'message': 'events 不能为空：列出全部分支（2-6 个，含失败/意外分支）'
            '与相对权重后再调用',
      });
    }
    final events = <WeightedEvent>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      final label =
          (item is Map ? item['label'] : item)?.toString().trim() ?? '';
      if (label.isEmpty) {
        return jsonEncode({
          'error': 'invalid_event',
          'message': '第 ${i + 1} 个分支缺少 label，请补全每个分支的结果标签'
              '（如「战斗胜利」）后重新调用',
        });
      }
      final rawWeight = item is Map ? item['weight'] : null;
      final weight = rawWeight == null
          ? 1.0
          : rawWeight is num
              ? rawWeight.toDouble()
              : double.tryParse('$rawWeight');
      if (weight == null || weight <= 0) {
        return jsonEncode({
          'error': 'invalid_weight',
          'message': '分支「$label」的 weight 必须是正数（相对权重，如 70 与 30 '
              '表示七三开），省略视为 1',
        });
      }
      events.add(WeightedEvent(label: label, weight: weight));
    }
    if (events.length < 2) {
      return jsonEncode({
        'error': 'too_few_events',
        'message': '至少 2 个分支才有随机意义（当前 ${events.length} 个）。'
            '请把失败/意外分支也列入 events，如 胜利(70) + 失败(30)',
      });
    }
    if (events.length > 6) {
      return jsonEncode({
        'error': 'too_many_events',
        'message': '最多 6 个分支（当前 ${events.length} 个），请合并同类结果',
      });
    }

    final total = events.fold<double>(0, (s, e) => s + e.weight);
    final picked = pickWeightedEvent(events, _random.nextDouble() * total);

    LoggerService.instance.i(
      '概率判定: game=${game.id}'
      '${reason.isEmpty ? "" : " reason=$reason"} '
      'branches=${events.map((e) => "${e.label}:${e.weight}").join("/")} '
      '→ ${picked.label}',
      category: LogCategory.ai,
      tags: ['agent', 'scenario', 'text_game', 'roll_random_event'],
    );
    return jsonEncode({
      'ok': true,
      'selected': picked.label,
      'selectedPercent': weightedPercent(picked.weight, total),
      'branches': [
        for (final e in events)
          {
            'label': e.label,
            'weight': e.weight,
            'percent': weightedPercent(e.weight, total),
          },
      ],
      'note': '随机判定完成：本回合剧情必须按「${picked.label}」推进，'
          '不得改写，也不要重复判定换结果。请用 narrate/speak 演出该结果，'
          '最后仍需 present_choices 收尾。',
    });
  }
}
