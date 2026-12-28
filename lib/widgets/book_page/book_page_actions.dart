import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../constants/chapter_constants.dart';
import '../../core/providers/bookshelf_mutation_provider.dart';
import '../../core/providers/chapter_list_providers.dart';
import '../../core/providers/chapter_mutation_provider.dart';
import '../../core/providers/database_providers.dart';
import '../../dialogs/novel_edit_dialog.dart';
import '../../models/chapter.dart';
import '../../models/novel.dart';
import '../../screens/insert_chapter_screen.dart';
import '../../screens/reader_screen.dart';
import '../../screens/side_story_list_screen.dart';
import '../../services/image_picker_service.dart';
import '../../services/logger_service.dart';
import '../../services/media/media_proxy.dart';
import '../../services/media/media_types.dart';
import '../../utils/error_helper.dart';
import '../../utils/toast_utils.dart';
import '../common/confirm_dialog.dart';

/// 作品页的交互 / 异步动作收口。
///
/// 从 BookPageScreen 拆出，保持页面 State 只负责组合与一次性资源
/// （novel、_anchorChapterTitle、_novelId、滚动控制器）；本类通过
/// 回调把结果回写给页面，并沿用原来的 context.mounted 时机。
class BookPageActions {
  final BuildContext context;
  final WidgetRef ref;
  final Novel Function() readNovel;
  final ValueChanged<Novel> onNovelChanged;
  final ValueChanged<int> onNovelIdResolved;
  final ScrollController scrollController;

  BookPageActions({
    required this.context,
    required this.ref,
    required this.readNovel,
    required this.onNovelChanged,
    required this.onNovelIdResolved,
    required this.scrollController,
  });

  /// 入口 Novel 未带 id 时按 URL 回查补齐。
  Future<void> resolveNovelId() async {
    final novel = readNovel();
    if (novel.id != null) return;
    try {
      final resolved =
          await ref.read(novelRepositoryProvider).getNovelByUrl(novel.url);
      if (context.mounted && resolved?.id != null) {
        onNovelIdResolved(resolved!.id!);
      }
    } catch (_) {
      // 查不到 id 时互动页签保持空态，不影响其余功能
    }
  }

  /// 解析番外的锚点章标题（AppBar 副标题用）；宿主章已删除时不回调。
  Future<void> resolveAnchorChapterTitle(
      ValueChanged<String> onResolved) async {
    final novel = readNovel();
    final anchorNovelUrl = novel.anchorNovelUrl;
    final anchorChapterUrl = novel.anchorChapterUrl;
    if (!novel.isSideStory ||
        anchorNovelUrl == null ||
        anchorChapterUrl == null) {
      return;
    }
    try {
      final chapters = await ref
          .read(chapterRepositoryProvider)
          .getCachedNovelChapters(anchorNovelUrl);
      for (final c in chapters) {
        if (c.url == anchorChapterUrl) {
          if (context.mounted) onResolved(c.title);
          return;
        }
      }
      // 未命中 = 锚点章已被删除；保持 null（AppBar 显示「原章节已移除」）
    } catch (_) {
      // 解析失败不阻断页面，副标题回退为「原章节已移除」
    }
  }

  /// 主按钮：进阅读器（无记录第一章，有记录续读）
  Future<void> continueReadingFromBookPage(
      List<Chapter> chapters, int lastRead) async {
    if (chapters.isEmpty) {
      if (context.mounted) ToastUtils.showWarning('章节列表为空', context: context);
      return;
    }
    int index = lastRead;
    if (index < 0 || index >= chapters.length) index = 0;
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ReaderScreen(
          novel: readNovel(),
          chapter: chapters[index],
          chapters: chapters,
        ),
      ),
    );
    if (context.mounted) {
      await ref
          .read(chapterListByUrlProvider(readNovel().url).notifier)
          .reloadLastReadChapter();
      await ref
          .read(chapterListByUrlProvider(readNovel().url).notifier)
          .refreshCacheStatus();
    }
  }

  /// 编辑书名（作品页 ⋯）
  Future<void> editTitle() async {
    await NovelEditDialog.show(
      context: context,
      originalTitle: readNovel().title,
      onConfirm: (newTitle) async {
        try {
          await ref
              .read(bookshelfMutationProvider.notifier)
              .updateTitle(readNovel().url, newTitle);
          if (context.mounted) {
            onNovelChanged(readNovel().copyWith(title: newTitle));
            ToastUtils.showSuccess('书名修改成功', context: context);
          }
        } catch (e, stackTrace) {
          if (!context.mounted) return;
          ErrorHelper.showErrorWithLog(
            context,
            '修改书名失败',
            error: e,
            stackTrace: stackTrace,
            category: LogCategory.database,
            tags: ['book_page', 'edit_title', 'failed'],
          );
        }
      },
    );
  }

  /// 设置封面（作品页 ⋯；与书架长按菜单同一实现）
  Future<void> setCover() async {
    Uint8List? bytes;
    try {
      bytes = await ImagePickerService().pickAndCrop();
    } on ImageTooLargeException catch (e) {
      if (!context.mounted) return;
      ToastUtils.showError('$e', context: context);
      return;
    } catch (e, stackTrace) {
      if (!context.mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '选择图片失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['book_page', 'cover', 'pick', 'failed'],
      );
      return;
    }
    if (bytes == null) return;
    if (!context.mounted) return;
    try {
      final mediaId =
          await ref.read(mediaProxyProvider).upload(bytes, MediaKind.image);
      if (!context.mounted) return;
      await ref
          .read(bookshelfMutationProvider.notifier)
          .updateCoverMediaId(readNovel().url, mediaId);
      if (context.mounted) {
        onNovelChanged(readNovel().copyWith(coverMediaId: mediaId));
        ToastUtils.showSuccess('封面已设置', context: context);
      }
    } catch (e, stackTrace) {
      if (!context.mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '设置封面失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.database,
        tags: ['book_page', 'cover', 'set', 'failed'],
      );
    }
  }

  /// 切换书架状态（移出走统一级联 + 二次确认；加入走 toggleBookshelf）
  Future<void> toggleBookshelf(ChapterListLogic notifier) async {
    final state = ref.read(chapterListByUrlProvider(readNovel().url));
    try {
      if (state.isInBookshelf) {
        final mutation = ref.read(bookshelfMutationProvider.notifier);
        final boundGames = await mutation.boundGames(readNovel());
        if (!context.mounted) return;
        final novel = readNovel();
        final confirmed = await ConfirmDialog.show(
          context,
          title: '移出书架',
          message: boundGames.isEmpty
              ? '把《${novel.title}》移出书架吗？\n已缓存的章节会保留，'
                  '之后可重新添加。'
              : '《${novel.title}》被 ${boundGames.length} 个文字游戏绑定'
                  '（共享其角色卡），移除后将一并删除这些游戏及其剧情记录，'
                  '已缓存的章节会保留。\n确定移出吗？',
          confirmText: '移出书架',
        );
        if (confirmed != true || !context.mounted) return;
        await mutation.removeNovelCascade(readNovel());
        if (context.mounted) {
          ToastUtils.showInfo('已从书架移除');
          // 同步目录 state.isInBookshelf（作品页 ⋯ 菜单文案依赖）
          await notifier.refreshBookshelfStatus();
        }
      } else {
        await notifier.toggleBookshelf();
        if (context.mounted) ToastUtils.show('已添加到书架');
      }
    } catch (e) {
      if (context.mounted) {
        ToastUtils.showError('操作失败: $e');
      }
    }
  }

  /// 显示清除缓存对话框
  ///
  /// 与项目其它确认弹窗统一走共享组件 [ConfirmDialog]；
  /// barrierDismissible: false 保持原「点外部不可关闭」语义。
  Future<void> showClearCacheDialog(ChapterListLogic notifier) async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '清除缓存',
      message: '确定要清除该小说的所有缓存吗？',
      confirmText: '确定',
      cancelText: '取消',
      barrierDismissible: false,
    );

    if (confirmed == true && context.mounted) {
      try {
        await notifier.clearCache();
        if (context.mounted) {
          ToastUtils.show('缓存已清除');
        }
      } catch (e) {
        if (context.mounted) {
          ToastUtils.showError('清除缓存失败: $e');
        }
      }
    }
  }

  /// 导航到阅读页面
  Future<void> navigateToReader(Chapter chapter, ChapterListState state) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ReaderScreen(
          novel: readNovel(),
          chapter: chapter,
          chapters: state.chapters,
        ),
      ),
    );

    // 返回时重新加载上次阅读位置并跳转
    if (context.mounted) {
      await ref
          .read(chapterListByUrlProvider(readNovel().url).notifier)
          .reloadLastReadChapter();
      // 刷新章节缓存标记：阅读期间被缓存的章节需要更新 isCached
      // ReaderContentController 直接写入 chapter_cache 时不经过 PreloadService，
      // 因此返回时需主动从本地数据库重新读取最新状态
      await ref
          .read(chapterListByUrlProvider(readNovel().url).notifier)
          .refreshCacheStatus();
      // 滚动到上次阅读位置
      scrollToLastReadChapter();
    }
  }

  /// 打开某章的番外列表（章节徽标入口；点击章节行其余区域仍是进入阅读）
  Future<void> openChapterSideStories(Chapter chapter) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SideStoryListScreen(
          novel: readNovel(),
          anchorChapterUrl: chapter.url,
          anchorChapterTitle: chapter.title,
        ),
      ),
    );
  }

  /// 滚动到上次阅读章节
  void scrollToLastReadChapter() {
    final novel = readNovel();
    final state = ref.read(chapterListByUrlProvider(novel.url));
    if (state.lastReadChapterIndex < 0 || state.chapters.isEmpty) {
      return;
    }

    // 1. 计算目标页码
    const chaptersPerPage = ChapterConstants.chaptersPerPage;
    final targetPage = (state.lastReadChapterIndex ~/ chaptersPerPage) + 1;

    // 2. 如果目标页不是当前页，先跳转到目标页
    if (targetPage != state.currentPage) {
      ref
          .read(chapterListByUrlProvider(novel.url).notifier)
          .goToPage(targetPage);
    }

    // 3. 延迟滚动，确保页面跳转和ListView重建完成
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!scrollController.hasClients) return;

        // 4. 计算目标章节在目标页中的索引
        final startIndex = (targetPage - 1) * chaptersPerPage;
        final indexInPage = state.lastReadChapterIndex - startIndex;

        // 5. 计算滚动位置
        final itemHeight = 56.0;
        final targetOffset = indexInPage * itemHeight;

        // 获取可视区域高度
        final viewportHeight = scrollController.position.viewportDimension;
        final adjustedOffset = (targetOffset - viewportHeight * 0.25)
            .clamp(0.0, scrollController.position.maxScrollExtent);

        // 6. 执行滚动动画
        scrollController.animateTo(
          adjustedOffset,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
        );
      });
    });
  }

  /// 显示插入章节对话框
  Future<void> showInsertChapterDialog(int afterIndex) async {
    final state = ref.read(chapterListByUrlProvider(readNovel().url));

    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (context) => InsertChapterScreen(
          novel: readNovel(),
          afterIndex: afterIndex,
          chapters: state.chapters,
        ),
      ),
    );

    if (result == null || result.isEmpty || !context.mounted) return;

    final title = result['title'] as String;
    final content = result['content'] as String;
    final insertIndex = state.chapters.isEmpty ? 0 : afterIndex + 1;

    try {
      // 走 ChapterMutationNotifier 收口：单事务 shift+insert + bump signal
      // 触发章节列表软刷新
      final newId =
          await ref.read(chapterMutationProvider.notifier).createChapter(
                novelUrl: readNovel().url,
                title: title,
                content: content,
                insertIndex: insertIndex,
              );

      // createChapter 已 bump signal 触发章节列表软刷新；这里主动 await 一次
      // softReload，保证随后读取的 state.chapters 已包含新章节（导航需要）
      if (context.mounted) {
        await ref
            .read(chapterListByUrlProvider(readNovel().url).notifier)
            .softReload();
      }

      if (context.mounted) {
        final newState = ref.read(chapterListByUrlProvider(readNovel().url));

        // 优先按新行 id 定位，避免章节重名时打开旧章节。
        final insertedChapter = newState.chapters.firstWhere(
          (c) => c.id == newId,
          orElse: () => newState.chapters.isNotEmpty
              ? newState
                  .chapters[insertIndex.clamp(0, newState.chapters.length - 1)]
              : throw StateError('插入后章节列表为空'),
        );

        // 跳转到阅读页面
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
            builder: (context) => ReaderScreen(
              novel: readNovel(),
              chapter: insertedChapter,
              chapters: newState.chapters,
            ),
          ),
          (route) => route.isFirst,
        );
      }
    } catch (e) {
      if (context.mounted) {
        ToastUtils.showError('插入章节失败: $e');
      }
    }
  }

  /// 菜单「刷新章节」：从书源重新抓取章节列表。
  ///
  /// 确认交互收口在 UI 层，provider 只负责数据刷新。本地小说无书源，
  /// 直接重读数据库；书源小说的重抓走 headless WebView、耗时较长，
  /// 需先确认，取消则列表保持原样。
  Future<void> refreshChaptersFromSource() async {
    if (readNovel().url.startsWith('custom://')) {
      await ref
          .read(chapterListByUrlProvider(readNovel().url).notifier)
          .refreshChapters(forceRefresh: true);
      return;
    }

    final confirmed = await ConfirmDialog.show(
      context,
      title: '刷新章节列表',
      message: '将从源站重新抓取最新章节列表，可能需要较长时间。\n\n确定要继续吗？',
      confirmText: '重新抓取',
      cancelText: '取消',
    );

    if (confirmed == true && context.mounted) {
      await ref
          .read(chapterListByUrlProvider(readNovel().url).notifier)
          .refreshChapters(forceRefresh: true);
    }
  }

  /// 显示删除章节确认对话框
  ///
  /// 删除不可恢复，属危险操作：isDangerous: true 使确认按钮走
  /// colorScheme.error（与原 error 色按钮语义一致）。
  Future<void> showDeleteChapterDialog(Chapter chapter) async {
    final state = ref.read(chapterListByUrlProvider(readNovel().url));

    final confirmed = await ConfirmDialog.show(
      context,
      title: '删除章节',
      message: '确定要删除章节"${chapter.title}"吗？\n\n'
          '共有 ${state.chapters.length} 个章节，删除后无法恢复。',
      confirmText: '删除',
      cancelText: '取消',
      isDangerous: true,
    );

    if (confirmed == true && context.mounted) {
      await deleteChapter(chapter);
    }
  }

  /// 删除章节
  Future<void> deleteChapter(Chapter chapter) async {
    try {
      // 显示加载提示
      if (context.mounted) {
        ToastUtils.show('正在删除章节...');
      }

      // 走 ChapterMutationNotifier 收口：单事务 delete+reindex + bump signal
      // 触发章节列表软刷新，无需手动 refreshChapters
      await ref
          .read(chapterMutationProvider.notifier)
          .deleteChapter(readNovel().url, chapter.url);

      // 显示成功提示
      if (context.mounted) {
        ToastUtils.showSuccess('章节删除成功');
      }
    } catch (e) {
      // 显示错误提示
      if (context.mounted) {
        ToastUtils.showError('删除章节失败: $e');
      }
    }
  }
}
