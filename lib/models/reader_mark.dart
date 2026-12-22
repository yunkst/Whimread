/// 划词标注模型（UI 2.0 P2）
///
/// 阅读器长按选句后产生的文字级标注，三种类型由 [kind] 区分：
/// - [ReaderMarkKind.highlight] 划线：只标记选中文字，无批注
/// - [ReaderMarkKind.note] 想法：选中文字 + 用户批注
/// - [ReaderMarkKind.ai] AI 批注：选中文字 + 重写指令，交给按批注重写
///
/// [selStart]/[selEnd] 为 trim 后段落文本内的选区偏移；`0/0` 是旧数据
/// 哨兵 = 整段级（v44 paragraph_annotations 迁入），渲染时整段染色。
/// [selectedText] 是选中文字快照：列表展示与高亮重放的真相源，章节内容
/// 被改写导致偏移失配时，按 indexOf(selectedText) 兜底重放。
class ReaderMark {
  final int? id;
  final String novelUrl;
  final String chapterUrl;

  /// 章序号（书签·笔记列表排序与「第 N 章」展示用）
  final int chapterIndex;

  /// 段落序号：与阅读锚点同口径（正文按 '\n' 拆分过滤空行后的序号）
  final int paragraphIndex;

  /// trim 后段落文本内的选区起始偏移（0/0 = 整段级哨兵）
  final int selStart;
  final int selEnd;

  /// 选中文字快照
  final String selectedText;
  final ReaderMarkKind kind;

  /// 用户批注（划线为空串）
  final String note;
  final int createdAt; // millisecondsSinceEpoch
  final int updatedAt; // millisecondsSinceEpoch

  const ReaderMark({
    this.id,
    required this.novelUrl,
    required this.chapterUrl,
    this.chapterIndex = 0,
    required this.paragraphIndex,
    this.selStart = 0,
    this.selEnd = 0,
    this.selectedText = '',
    required this.kind,
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
  });

  /// 整段级（v44 迁入的旧标注）：无精确选区，渲染时整段染色
  bool get isWholeParagraph => selStart == 0 && selEnd == 0;

  /// 格式化更新时间（如 12/23 14:30）
  String get formattedTime {
    final dt = DateTime.fromMillisecondsSinceEpoch(updatedAt);
    return '${dt.month}/${dt.day} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  ReaderMark copyWith({
    int? id,
    String? note,
    ReaderMarkKind? kind,
    int? updatedAt,
  }) {
    return ReaderMark(
      id: id ?? this.id,
      novelUrl: novelUrl,
      chapterUrl: chapterUrl,
      chapterIndex: chapterIndex,
      paragraphIndex: paragraphIndex,
      selStart: selStart,
      selEnd: selEnd,
      selectedText: selectedText,
      kind: kind ?? this.kind,
      note: note ?? this.note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory ReaderMark.fromMap(Map<String, dynamic> map) {
    return ReaderMark(
      id: map['id'] as int?,
      novelUrl: map['novelUrl'] as String,
      chapterUrl: map['chapterUrl'] as String,
      chapterIndex: map['chapterIndex'] as int? ?? 0,
      paragraphIndex: map['paragraphIndex'] as int,
      selStart: map['selStart'] as int? ?? 0,
      selEnd: map['selEnd'] as int? ?? 0,
      selectedText: map['selectedText'] as String? ?? '',
      kind: ReaderMarkKind.fromCode(map['kind'] as String? ?? 'note'),
      note: map['note'] as String? ?? '',
      createdAt: map['createdAt'] as int,
      updatedAt: map['updatedAt'] as int,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'novelUrl': novelUrl,
      'chapterUrl': chapterUrl,
      'chapterIndex': chapterIndex,
      'paragraphIndex': paragraphIndex,
      'selStart': selStart,
      'selEnd': selEnd,
      'selectedText': selectedText,
      'kind': kind.code,
      'note': note,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
    };
  }
}

/// 标注类型（reader_marks.kind 列的字符串编码）
enum ReaderMarkKind {
  highlight('hl', '划线'),
  note('note', '想法'),
  ai('ai', 'AI 批注');

  final String code;
  final String displayName;

  const ReaderMarkKind(this.code, this.displayName);

  static ReaderMarkKind fromCode(String code) => ReaderMarkKind.values
      .firstWhere((k) => k.code == code, orElse: () => ReaderMarkKind.note);
}
