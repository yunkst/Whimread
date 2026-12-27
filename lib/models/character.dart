import 'dart:convert';

class Character {
  static const Object _unset = Object();
  final int? id;
  final String novelUrl;
  final String name;
  final int? age;
  final String? gender;
  final String? occupation;
  final String? personality;
  final String? bodyType;
  final String? clothingStyle;
  final String? appearanceFeatures;
  final String? backgroundStory;
  final String? facePrompts; // 面部提示词
  final String? bodyPrompts; // 身材提示词
  final String? avatarMediaId; // 头像媒体资源ID（图像/视频），经 MediaView 渲染
  final List<String>? aliases; // 别名列表，上限10个
  final int? firstAppearanceChapter; // 登场章节(0-based index),空=视为§0登场
  final String? speechStyle; // 说话风格（文字游戏台词语气/口头禅等）
  final String? currentState; // 当前状态（近况演化层：游戏/写作过程中动态回写）
  final DateTime createdAt;
  final DateTime? updatedAt;

  Character({
    this.id,
    required this.novelUrl,
    required this.name,
    this.age,
    this.gender,
    this.occupation,
    this.personality,
    this.bodyType,
    this.clothingStyle,
    this.appearanceFeatures,
    this.backgroundStory,
    this.facePrompts,
    this.bodyPrompts,
    this.avatarMediaId,
    this.aliases,
    this.firstAppearanceChapter,
    this.speechStyle,
    this.currentState,
    DateTime? createdAt,
    this.updatedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'novelUrl': novelUrl,
      'name': name,
      'age': age,
      'gender': gender,
      'occupation': occupation,
      'personality': personality,
      'bodyType': bodyType,
      'clothingStyle': clothingStyle,
      'appearanceFeatures': appearanceFeatures,
      'backgroundStory': backgroundStory,
      'facePrompts': facePrompts,
      'bodyPrompts': bodyPrompts,
      'avatarMediaId': avatarMediaId,
      'aliases': aliases?.isEmpty ?? true ? null : jsonEncode(aliases),
      'firstAppearanceChapter': firstAppearanceChapter,
      'speechStyle': speechStyle,
      'currentState': currentState,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'updatedAt': updatedAt?.millisecondsSinceEpoch,
    };
  }

  factory Character.fromMap(Map<String, dynamic> map) {
    List<String>? parseAliases(String? aliasesJson) {
      if (aliasesJson == null || aliasesJson.isEmpty) return null;
      try {
        final decoded = jsonDecode(aliasesJson) as List;
        return decoded.map((e) => e.toString()).toList();
      } catch (_) {
        return null;
      }
    }

    return Character(
      id: map['id']?.toInt(),
      novelUrl: map['novelUrl'] as String,
      name: map['name'] as String,
      age: map['age']?.toInt(),
      gender: map['gender'] as String?,
      occupation: map['occupation'] as String?,
      personality: map['personality'] as String?,
      bodyType: map['bodyType'] as String?,
      clothingStyle: map['clothingStyle'] as String?,
      appearanceFeatures: map['appearanceFeatures'] as String?,
      backgroundStory: map['backgroundStory'] as String?,
      facePrompts: map['facePrompts'] as String?,
      bodyPrompts: map['bodyPrompts'] as String?,
      avatarMediaId: map['avatarMediaId'] as String?,
      aliases: parseAliases(map['aliases'] as String?),
      firstAppearanceChapter: map['firstAppearanceChapter'] as int?,
      speechStyle: map['speechStyle'] as String?,
      currentState: map['currentState'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['createdAt']),
      updatedAt: map['updatedAt'] != null
          ? DateTime.fromMillisecondsSinceEpoch(map['updatedAt'])
          : null,
    );
  }

  Character copyWith({
    int? id,
    String? novelUrl,
    String? name,
    Object? age = _unset,
    Object? gender = _unset,
    Object? occupation = _unset,
    Object? personality = _unset,
    Object? bodyType = _unset,
    Object? clothingStyle = _unset,
    Object? appearanceFeatures = _unset,
    Object? backgroundStory = _unset,
    Object? facePrompts = _unset,
    Object? bodyPrompts = _unset,
    Object? avatarMediaId = _unset,
    Object? aliases = _unset,
    Object? firstAppearanceChapter = _unset,
    Object? speechStyle = _unset,
    Object? currentState = _unset,
    DateTime? createdAt,
    Object? updatedAt = _unset,
  }) {
    return Character(
      id: id ?? this.id,
      novelUrl: novelUrl ?? this.novelUrl,
      name: name ?? this.name,
      age: identical(age, _unset) ? this.age : age as int?,
      gender: identical(gender, _unset) ? this.gender : gender as String?,
      occupation: identical(occupation, _unset)
          ? this.occupation
          : occupation as String?,
      personality: identical(personality, _unset)
          ? this.personality
          : personality as String?,
      bodyType:
          identical(bodyType, _unset) ? this.bodyType : bodyType as String?,
      clothingStyle: identical(clothingStyle, _unset)
          ? this.clothingStyle
          : clothingStyle as String?,
      appearanceFeatures: identical(appearanceFeatures, _unset)
          ? this.appearanceFeatures
          : appearanceFeatures as String?,
      backgroundStory: identical(backgroundStory, _unset)
          ? this.backgroundStory
          : backgroundStory as String?,
      facePrompts: identical(facePrompts, _unset)
          ? this.facePrompts
          : facePrompts as String?,
      bodyPrompts: identical(bodyPrompts, _unset)
          ? this.bodyPrompts
          : bodyPrompts as String?,
      avatarMediaId: identical(avatarMediaId, _unset)
          ? this.avatarMediaId
          : avatarMediaId as String?,
      aliases:
          identical(aliases, _unset) ? this.aliases : aliases as List<String>?,
      firstAppearanceChapter: identical(firstAppearanceChapter, _unset)
          ? this.firstAppearanceChapter
          : firstAppearanceChapter as int?,
      speechStyle: identical(speechStyle, _unset)
          ? this.speechStyle
          : speechStyle as String?,
      currentState: identical(currentState, _unset)
          ? this.currentState
          : currentState as String?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: identical(updatedAt, _unset)
          ? DateTime.now()
          : updatedAt as DateTime?,
    );
  }

  // AI友好的格式化文本输出
  static String formatForAI(List<Character> characters) {
    if (characters.isEmpty) return '无特定角色出场';

    String rolesInfo = '【出场人物】\n';

    for (int i = 0; i < characters.length; i++) {
      final char = characters[i];
      rolesInfo += '''
${i + 1}. ${char.name}
   基本信息：${char.gender ?? '未知'}，${char.age ?? '未知'}岁，${char.occupation ?? '未知职业'}
   性格特点：${char.personality ?? '待补充'}
   外貌特征：${char.appearanceFeatures ?? '待补充'}
   身材体型：${char.bodyType ?? '待补充'}
   穿衣风格：${char.clothingStyle ?? '待补充'}
   背景经历：${char.backgroundStory ?? '待补充'}
''';
    }

    return rolesInfo;
  }
}
