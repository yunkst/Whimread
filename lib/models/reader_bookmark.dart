/// 阅读书签模型（UI 2.0 P2）
///
/// 阅读器底栏「书签」按章 toggle：加入 = 记录当时锚点；再按 = 移除；
/// 同章重复加入 = 更新锚点。一章一条由 UNIQUE(novelUrl, chapterUrl) 保证。
/// 锚点三件（paragraphIndex + ratio + chapterTitle）供书签·笔记列表
/// 点击后直接定位（分页模式定位到含锚点的页）。
///
/// 命名避开浏览器收藏夹的 `Bookmark`（bookmark_service.dart）。
class ReaderBookmark {
  final int? id;
  final String novelUrl;
  final String chapterUrl;
  final int chapterIndex;
  final int paragraphIndex;
  final double ratio;
  final String chapterTitle;
  final int createdAt; // millisecondsSinceEpoch

  const ReaderBookmark({
    this.id,
    required this.novelUrl,
    required this.chapterUrl,
    this.chapterIndex = 0,
    this.paragraphIndex = 0,
    this.ratio = 0,
    this.chapterTitle = '',
    required this.createdAt,
  });

  ReaderBookmark copyWith({int? paragraphIndex, double? ratio}) {
    return ReaderBookmark(
      id: id,
      novelUrl: novelUrl,
      chapterUrl: chapterUrl,
      chapterIndex: chapterIndex,
      paragraphIndex: paragraphIndex ?? this.paragraphIndex,
      ratio: ratio ?? this.ratio,
      chapterTitle: chapterTitle,
      createdAt: createdAt,
    );
  }

  factory ReaderBookmark.fromMap(Map<String, dynamic> map) {
    return ReaderBookmark(
      id: map['id'] as int?,
      novelUrl: map['novelUrl'] as String,
      chapterUrl: map['chapterUrl'] as String,
      chapterIndex: map['chapterIndex'] as int? ?? 0,
      paragraphIndex: map['paragraphIndex'] as int? ?? 0,
      ratio: (map['ratio'] as num?)?.toDouble() ?? 0,
      chapterTitle: map['chapterTitle'] as String? ?? '',
      createdAt: map['createdAt'] as int,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      // 不携带 id：upsert 走 UNIQUE(novelUrl, chapterUrl) 冲突替换
      'novelUrl': novelUrl,
      'chapterUrl': chapterUrl,
      'chapterIndex': chapterIndex,
      'paragraphIndex': paragraphIndex,
      'ratio': ratio,
      'chapterTitle': chapterTitle,
      'createdAt': createdAt,
    };
  }
}
