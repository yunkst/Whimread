import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../../../models/reader_mark.dart';

/// 划词标注仓库接口（划线/想法/AI 批注，kind 区分）
abstract class IReaderMarkRepository {
  /// 获取指定章节的全部划词标注（按段落序号、更新时间升序）
  Future<List<ReaderMark>> getForChapter(String chapterUrl);

  /// 获取指定小说的全部划词标注（按章序号、段落序号升序；
  /// 目录抽屉「书签·笔记」列表用）
  Future<List<ReaderMark>> getForNovel(String novelUrl);

  /// 保存标注：同章同段同选区同类型已存在时更新（想法编辑），否则新增
  ///
  /// 返回落库后的行 ID
  Future<int> upsert(ReaderMark mark);

  /// 更新批注文本（想法气泡重新编辑），返回受影响行数
  Future<int> updateNote(int id, String note);

  /// 删除指定标注，返回受影响行数
  Future<int> delete(int id);

  /// 按启动快照条件删除章节标注：仅删除 id 与 updatedAt 均未变化的行。
  /// 改写期间新增或修改的标注保留；空快照不删除任何数据。
  Future<int> deleteSnapshotForChapter(
    String chapterUrl,
    List<ReaderMark> snapshot, {
    DatabaseExecutor? executor,
  });

  /// 删除指定章节的所有划词标注（按批注重写成功后整章清理；
  /// 删除章节时级联清理；支持事务执行器）
  Future<int> deleteByChapter(String chapterUrl, {DatabaseExecutor? executor});

  /// 删除指定小说所有划词标注（小说删除时级联清理）
  Future<int> deleteByNovel(String novelUrl, {DatabaseExecutor? executor});
}
