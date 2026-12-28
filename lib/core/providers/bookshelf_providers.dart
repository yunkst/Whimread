/// Riverpod Providers for BookshelfScreen
///
/// 管理书架屏幕的所有状态和依赖
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:riverpod/riverpod.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../models/bookshelf.dart';
import '../../models/novel.dart';
import '../../core/providers/database_providers.dart';
import '../../services/logger_service.dart';

part 'bookshelf_providers.g.dart';

/// 有藏书的联网来源站点 host 列表
///
/// 供 [bookshelfShelvesProvider] 生成按站点拆分的联网 Tab；
/// 依赖 [onlineNovelsProvider] 使增删小说后 Tab 列表同步刷新。
@riverpod
Future<List<String>> bookshelfSiteDomains(Ref ref) async {
  await ref.watch(onlineNovelsProvider.future);
  final bookshelfRepository = ref.watch(bookshelfRepositoryProvider);
  return bookshelfRepository.getOnlineSourceDomains();
}

/// 站点显示名映射（`domain -> display_name`）
///
/// 取自 `site_scripts.display_name`（提取 Agent 在 save_script 时从页面
/// 推断登记，如 `www.qidian.com -> 起点中文网`）。与 [onlineNovelsProvider]
/// 同生命周期：提取会话导入小说后随 Tab 列表一起刷新。
@riverpod
Future<Map<String, String>> siteDisplayNames(Ref ref) async {
  await ref.watch(onlineNovelsProvider.future);
  final siteScriptRepository = ref.watch(siteScriptRepositoryProvider);
  return siteScriptRepository.getDisplayNamesByDomain();
}

/// 书架 Tab 列表
///
/// 全部/原创固定 + 按来源站点拆分的联网书架（见 [Bookshelf.tabShelves]）。
/// 站点 Tab 名优先用 [siteDisplayNamesProvider] 登记的站点名，回退 host。
@riverpod
Future<List<Bookshelf>> bookshelfShelves(Ref ref) async {
  final siteDomains = await ref.watch(bookshelfSiteDomainsProvider.future);
  final displayNames = await ref.watch(siteDisplayNamesProvider.future);
  return Bookshelf.tabShelves(siteDomains, displayNames: displayNames);
}

/// 联网小说列表（全部站点聚合）
///
/// 站点 Tab 列表的数据源；增删小说后经 invalidate 刷新。
@riverpod
Future<List<Novel>> onlineNovels(Ref ref) async {
  final bookshelfRepository = ref.watch(bookshelfRepositoryProvider);
  return bookshelfRepository.getNovelsByBookshelf(BookshelfKind.online);
}

/// 指定书架的小说列表（family · keepAlive）
///
/// 卡片式滑动切换需要相邻书架的数据即时可用，故按 [Bookshelf] 分桶缓存并
/// keepAlive（避免离开书架页后再回来被 autoDispose 清掉），保证跟手滑动时
/// 下一张"卡片"已经渲染完成。
///
/// 写路径经 [BookshelfMutationNotifier] invalidate 整个 family 刷新。
@Riverpod(keepAlive: true)
Future<List<Novel>> shelfNovels(Ref ref, Bookshelf shelf) async {
  // Web环境特殊处理
  if (kIsWeb) {
    return [
      Novel(
        title: '测试小说1',
        author: '测试作者1',
        url: 'https://example.com/novel1',
        coverUrl: '',
        description: '这是一个测试小说描述',
      ),
      Novel(
        title: '测试小说2',
        author: '测试作者2',
        url: 'https://example.com/novel2',
        coverUrl: '',
        description: '这是另一个测试小说描述',
      ),
    ];
  }

  final bookshelfRepository = ref.watch(bookshelfRepositoryProvider);
  try {
    final novels = shelf.isSiteShelf
        ? await bookshelfRepository.getNovelsBySourceDomain(shelf.domain!)
        : await bookshelfRepository.getNovelsByBookshelf(shelf.kind);
    LoggerService.instance.d(
      '书架小说列表加载成功: shelf=$shelf, count=${novels.length}',
      category: LogCategory.database,
      tags: ['provider', 'bookshelf', 'load'],
    );
    return novels;
  } catch (e, st) {
    LoggerService.instance.e(
      '加载书架小说列表失败: $e',
      stackTrace: st.toString(),
      category: LogCategory.database,
      tags: ['provider', 'bookshelf', 'load'],
    );
    rethrow;
  }
}

/// 指定书架的缓存统计（family · keepAlive）
///
/// 缓存统计依赖同书架的小说列表；同 [shelfNovelsProvider] 一起 keepAlive，
/// 保证滑动切换时元信息条 / 章节进度条数据不抖。
@Riverpod(keepAlive: true)
Future<Map<String, CacheStats>> shelfCacheStats(
    Ref ref, Bookshelf shelf) async {
  final novels = await ref.watch(shelfNovelsProvider(shelf).future);
  final chapterRepo = ref.watch(chapterRepositoryProvider);

  // 单条 GROUP BY 批量取计数，替代逐本 2 次 COUNT 的 N+1 模式
  final counts = await chapterRepo
      .getChapterCountsForNovels(novels.map((n) => n.url).toList());

  final stats = <String, CacheStats>{};
  for (final novel in novels) {
    final count = counts[novel.url];
    if (count != null && count.total > 0) {
      stats[novel.url] = CacheStats(cached: count.cached, total: count.total);
    }
  }
  return stats;
}

/// 缓存统计
class CacheStats {
  final int cached;
  final int total;

  const CacheStats({required this.cached, required this.total});

  double get percent => total > 0 ? (cached / total).clamp(0.0, 1.0) : 0.0;
}
