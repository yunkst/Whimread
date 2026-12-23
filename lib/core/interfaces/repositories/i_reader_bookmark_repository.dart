import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../../../models/reader_bookmark.dart';

/// 阅读书签仓库接口（按章 toggle，UNIQUE(novelUrl, chapterUrl)）
abstract class IReaderBookmarkRepository {
  /// 获取指定小说的全部书签（按章序号升序；书签·笔记列表用）
  Future<List<ReaderBookmark>> getForNovel(String novelUrl);

  /// 获取指定章节的书签（无则 null；底栏书签按钮高亮态）
  Future<ReaderBookmark?> getForChapter(String novelUrl, String chapterUrl);

  /// 保存书签（同章已存在时覆盖更新锚点），返回落库后的行 ID
  Future<int> upsert(ReaderBookmark bookmark);

  /// 移除指定章节的书签，返回受影响行数（支持事务执行器）
  Future<int> deleteForChapter(String novelUrl, String chapterUrl,
      {DatabaseExecutor? executor});

  /// 删除指定小说所有书签（小说删除时级联清理）
  Future<int> deleteByNovel(String novelUrl, {DatabaseExecutor? executor});
}
