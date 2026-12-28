import 'dart:async';
import 'dart:collection';
import '../models/chapter.dart';
import 'rate_limiter.dart';
import 'preload_task.dart';
import 'preload_progress_update.dart';
import 'preload_history_entry.dart';
import '../repositories/chapter_repository.dart';
import 'headless_webview_content_service.dart';
import 'headless_webview_errors.dart';
import 'logger_service.dart';

/// 全局预加载服务
///
/// 负责管理章节预加载任务队列，支持：
/// - 智能排序：当前章节之后（后续章节）优先，当前章节之前（前序章节）次之，
///   且随每次入队的最新锚点整体重排（跳章阅读后队列转向新锚点）
/// - 抢占恢复：被阅读器抢占的任务放回队头，恢复后立即执行
///   （下次入队重排时按新锚点归位）
/// - 速率限制：缓存命中立即执行，爬虫抓取 30 秒间隔
/// - 串行执行：全局唯一执行点，避免 WebView 资源竞争
/// - 去重机制：自动过滤队列内重复 URL 和已缓存章节
/// - 内存队列：App 关闭自动清空
/// - 暂停/恢复：阅读器请求优先时可暂停预加载，释放 WebView
///
/// 架构说明：
/// - 使用依赖注入，通过 Riverpod Provider 管理
/// - ChapterRepository 和 HeadlessWebViewContentService 通过构造函数注入
/// - 通过 @Riverpod(keepAlive: true) 全局单例，App 生命周期内不销毁
class PreloadService {
  // 核心组件
  final RateLimiter _rateLimiter = RateLimiter(interval: Duration(seconds: 30));

  /// 有序任务队列（FIFO；enqueueTasks 按最新锚点整体重排，
  /// 支持 addFirst 抢占恢复）
  final ListQueue<PreloadTask> _queue = ListQueue<PreloadTask>();

  /// 去重集合：已入队的 chapterUrl（仅用于 O(1) 判断重复）
  ///
  /// 与 [_queue] 保持同集合同步增删；处理中的任务两者都已移除。
  final Set<String> _enqueuedUrls = <String>{};

  // 历史记录上限（避免内存膨胀）
  static const int _historyLimit = 100;

  /// 已处理（成功）历史，最新在前
  final List<PreloadHistoryEntry> _processedHistory = [];

  /// 已失败历史，最新在前
  final List<PreloadHistoryEntry> _failedHistory = [];

  // 进度通知（供章节列表页面实时更新缓存状态）
  final StreamController<PreloadProgressUpdate> _progressController =
      StreamController<PreloadProgressUpdate>.broadcast();

  Stream<PreloadProgressUpdate> get progressStream =>
      _progressController.stream;

  // 小说状态跟踪
  final Map<String, int> _novelCurrentIndex = {}; // novelUrl -> 当前阅读章节索引
  String? _lastActiveNovel; // 最后活跃的小说URL

  // 执行状态
  bool _isRunning = false;

  /// 唤醒请求：循环运行中收到再投递/恢复请求，循环退出后自动重投（消丢失唤醒）
  bool _wakePending = false; // 🔒 串行锁：确保同一时间只有一个处理循环
  bool _shouldStop = false; // 停止标志（用于测试清理）
  bool _isPaused = false; // 暂停标志（阅读器请求优先时设置）
  int _pauseRequests = 0; // 多个阅读器/拼接请求的暂停引用计数
  int _totalProcessed = 0;
  int _totalFailed = 0;

  /// 当前正在处理的任务（供 UI 展示处理状态详情）
  PreloadTask? _currentTask;
  PreloadTask? get currentTask => _currentTask;

  // 服务依赖（通过构造函数注入）
  final ChapterRepository _chapterRepository;
  final HeadlessWebViewContentService? _headlessService;

  /// 构造函数
  ///
  /// 通过依赖注入接收 ChapterRepository 和 HeadlessWebViewContentService
  PreloadService({
    required ChapterRepository chapterRepository,
    HeadlessWebViewContentService? headlessService,
  })  : _chapterRepository = chapterRepository,
        _headlessService = headlessService {
    _logInitialization();
  }

  /// 记录初始化日志
  void _logInitialization() {
    LoggerService.instance.i(
      'PreloadService初始化完成',
      category: LogCategory.cache,
      tags: ['preload', 'init'],
    );
  }

  /// 添加预加载任务
  ///
  /// 以 [currentIndex] 为锚点整体重排队列：本小说已入队任务按
  /// 「后续章节正序优先、前序章节倒序次之」重新排列，未入队的新任务
  /// 插入到期望顺序对应位置（而非一律追加队尾）；已缓存或已不在章节
  /// 列表中的旧任务出队；其他小说的任务保持原有相对顺序。用户跳章
  /// 阅读后再次入队时，队列随新锚点转向，而不是沿用旧顺序。
  ///
  /// [novelUrl] 小说URL
  /// [novelTitle] 小说标题
  /// [chapterUrls] 所有章节URL列表
  /// [currentIndex] 当前阅读章节的索引
  Future<void> enqueueTasks({
    required String novelUrl,
    required String novelTitle,
    required List<String> chapterUrls,
    required int currentIndex,
  }) async {
    // 更新小说状态
    _novelCurrentIndex[novelUrl] = currentIndex;
    _lastActiveNovel = novelUrl;

    // 使用ChapterRepository的批量检查方法
    final uncachedUrls =
        await _chapterRepository.filterUncachedChapters(chapterUrls);

    // 用原始索引 + 未缓存 Set 计算期望顺序（避免过滤后索引错位）：
    // 后续章节正序优先，前序章节倒序次之；已全部缓存时为空序列
    final uncachedSet = uncachedUrls.toSet();
    final desiredTasks = _createTasks(
      novelUrl,
      novelTitle,
      chapterUrls,
      currentIndex,
      uncachedSet,
    );

    // 重排队列：
    // - 本小说已入队任务按期望顺序重新排列（复用原任务对象）；
    // - 已不在期望序列中的旧任务（已被阅读器缓存 / 章节列表变更）出队；
    // - 本小说任务块整体替换到原首个本小说任务的位置，其他小说任务原序保留。
    final enqueuedForNovel = <String, PreloadTask>{
      for (final task in _queue)
        if (task.novelUrl == novelUrl) task.chapterUrl: task,
    };

    int addedCount = 0;
    int reorderedCount = 0;
    final orderedForNovel = <PreloadTask>[];
    for (final task in desiredTasks) {
      final existing = enqueuedForNovel[task.chapterUrl];
      if (existing != null) {
        orderedForNovel.add(existing);
        reorderedCount++;
      } else if (!_enqueuedUrls.contains(task.chapterUrl)) {
        // 已被其他小说占用队列位的 URL 跳过，沿用原去重语义
        orderedForNovel.add(task);
        addedCount++;
      }
    }

    final newQueue = ListQueue<PreloadTask>();
    var spliced = false;
    for (final task in _queue) {
      if (task.novelUrl == novelUrl) {
        if (!spliced) {
          newQueue.addAll(orderedForNovel);
          spliced = true;
        }
        // 旧任务已由 orderedForNovel 接管（或已淘汰），跳过
      } else {
        newQueue.addLast(task);
      }
    }
    if (!spliced) newQueue.addAll(orderedForNovel);
    _queue
      ..clear()
      ..addAll(newQueue);
    _enqueuedUrls
      ..clear()
      ..addAll(newQueue.map((t) => t.chapterUrl));

    if (desiredTasks.isEmpty) {
      LoggerService.instance.i(
        '✅ "$novelTitle" 所有章节已缓存',
        category: LogCategory.cache,
        tags: ['preload', novelUrl],
      );
      return;
    }

    if (addedCount > 0 || reorderedCount > 0) {
      LoggerService.instance.i(
        '📚 预加载队列按第${currentIndex + 1}章重排: $novelTitle, '
        '新增$addedCount, 重排$reorderedCount, '
        '队列${_queue.length}个',
        category: LogCategory.cache,
        tags: ['preload', novelUrl, 'reorder'],
      );

      // 启动处理（如果未在运行且未暂停）
      if (!_isPaused) {
        _processQueue();
      }
    } else {
      LoggerService.instance.d(
        '⏭️ 队列顺序已是最新: $novelTitle, 队列${_queue.length}个',
        category: LogCategory.cache,
        tags: ['preload', novelUrl],
      );
    }
  }

  /// 创建预加载任务（后续章节优先，前序章节次之）
  ///
  /// 基于 [chapterUrls] 的原始 [currentIndex] 分割前后序，
  /// 通过 [uncachedSet] 跳过已缓存章节，避免索引映射错位。
  List<PreloadTask> _createTasks(
    String novelUrl,
    String novelTitle,
    List<String> chapterUrls,
    int currentIndex,
    Set<String> uncachedSet,
  ) {
    final tasks = <PreloadTask>[];

    if (chapterUrls.isEmpty || uncachedSet.isEmpty) {
      return tasks;
    }

    final safeIndex = currentIndex.clamp(0, chapterUrls.length - 1);

    // 首先添加后续章节（优先级高）
    for (int i = safeIndex + 1; i < chapterUrls.length; i++) {
      if (uncachedSet.contains(chapterUrls[i])) {
        tasks.add(PreloadTask(
          chapterUrl: chapterUrls[i],
          novelUrl: novelUrl,
          novelTitle: novelTitle,
          chapterIndex: i,
        ));
      }
    }

    // 然后添加前序章节（优先级低）
    for (int i = safeIndex - 1; i >= 0; i--) {
      if (uncachedSet.contains(chapterUrls[i])) {
        tasks.add(PreloadTask(
          chapterUrl: chapterUrls[i],
          novelUrl: novelUrl,
          novelTitle: novelTitle,
          chapterIndex: i,
        ));
      }
    }

    return tasks;
  }

  /// 串行处理队列（智能速率限制：缓存章节无等待，爬虫章节30秒间隔）
  ///
  /// 并发安全: 通过 _isRunning 标志确保同一时间只有一个循环执行
  Future<void> _processQueue() async {
    if (_isRunning) {
      // 已有循环在跑：记下唤醒请求，由循环退出时重投。旧实现直接静默
      // return——resume 撞上在途抓取时（阅读器占了 WebView，抓取返回 busy
      // → 任务放回 → break 退出）无人重启，队列整段会话搁浅。
      _wakePending = true;
      return;
    }
    _isRunning = true;

    final startTime = DateTime.now();

    try {
      while (_queue.isNotEmpty && !_shouldStop && !_isPaused) {
        // 从队列头部取出任务
        final task = _queue.removeFirst();
        _enqueuedUrls.remove(task.chapterUrl);
        _currentTask = task;

        try {
          // 获取内容 — 使用 low 优先级
          final result = await _fetchChapterContent(task.chapterUrl);

          // 如果结果是 busy（被抢占），将任务放回队列头部，退出循环等待恢复
          if (result.isBusy) {
            _queue.addFirst(task);
            _enqueuedUrls.add(task.chapterUrl);
            _currentTask = null;
            LoggerService.instance.i(
              'PreloadService: 任务被抢占，放回队列 url=${task.chapterUrl}',
              category: LogCategory.cache,
              tags: ['preload', 'preempted'],
            );
            break; // 退出循环，等待 resume
          }

          if (result.isNoScript) {
            // 无脚本，跳过此任务
            _totalFailed++;
            _addFailedHistory(task, 'noScript');
            LoggerService.instance.d(
              '预加载 noScript: url=${task.chapterUrl} domain=${Uri.tryParse(task.chapterUrl)?.host}',
              category: LogCategory.cache,
              tags: ['preload', 'no_script'],
            );
            _currentTask = null;
            await _rateLimiter.acquire();
            continue;
          }

          if (result.isLoadFailed || result.isScriptError) {
            // 页面加载失败 / 脚本缺陷：跳过此任务
            final reason = result.isScriptError ? 'scriptError' : 'loadFailed';
            _totalFailed++;
            _addFailedHistory(task, reason);
            LoggerService.instance.w(
              '预加载 $reason: url=${task.chapterUrl} domain=${Uri.tryParse(task.chapterUrl)?.host}',
              category: LogCategory.cache,
              tags: ['preload', reason],
            );
            _currentTask = null;
            await _rateLimiter.acquire();
            continue;
          }

          // 成功：保存到数据库
          final chapter = Chapter(
            url: task.chapterUrl,
            title: '',
            content: result.content.content,
          );
          await _chapterRepository.cacheChapter(
              task.novelUrl, chapter, result.content.content);

          _totalProcessed++;
          _addProcessedHistory(task);

          // 每处理5个汇总一次进度
          if (_totalProcessed % 5 == 0) {
            LoggerService.instance.d(
              '预加载进度: $_totalProcessed个已处理, $_totalFailed个失败, 剩余${_queue.length}个',
              category: LogCategory.cache,
              tags: ['preload', 'progress'],
            );
          }

          // 通知章节缓存完成（供章节列表页面更新UI）
          _progressController.add(PreloadProgressUpdate(
            novelUrl: task.novelUrl,
            chapterUrl: task.chapterUrl,
            novelTitle: task.novelTitle,
            chapterIndex: task.chapterIndex,
          ));

          _currentTask = null;

          // 根据来源控制速率
          if (result.content.fromCache) {
            // 缓存命中：重置速率限制器，下一条可以立即获取
            _rateLimiter.reset();
          } else {
            // 爬虫抓取：等待30秒间隔后再获取下一条
            await _rateLimiter.acquire();
          }
        } catch (e, st) {
          _totalFailed++;
          _addFailedHistory(task, e.toString());
          LoggerService.instance.e(
            '预加载单任务失败: url=${task.chapterUrl} - $e',
            stackTrace: st.toString(),
            category: LogCategory.cache,
            tags: ['preload', 'task_failed'],
          );
          _currentTask = null;
          // 失败时也等待间隔
          await _rateLimiter.acquire();
        }
      }

      final duration = DateTime.now().difference(startTime);

      if (_isPaused) {
        LoggerService.instance.i(
          '⏸️ 预加载已暂停: 剩余${_queue.length}个任务',
          category: LogCategory.cache,
          tags: ['preload', 'paused'],
        );
      } else {
        LoggerService.instance.i(
          '✅ 预加载完成: 成功$_totalProcessed个, 失败$_totalFailed个, 耗时${duration.inSeconds}s',
          category: LogCategory.cache,
          tags: ['preload', 'complete'],
        );
      }
    } catch (e) {
      LoggerService.instance.e(
        '❌ 队列处理异常: $e',
        category: LogCategory.cache,
        tags: ['preload', 'error'],
      );
    } finally {
      _isRunning = false; // 释放锁
      // 唤醒请求兜底重投：循环退出瞬间若还有排队请求且未停止/未暂停
      if (_wakePending) {
        _wakePending = false;
        if (_queue.isNotEmpty && !_shouldStop && !_isPaused) {
          unawaited(_processQueue());
        }
      }
    }
  }

  /// 获取统计信息
  Map<String, dynamic> getStatistics() {
    return {
      'queue_length': _queue.length,
      'is_processing': isProcessing,
      'is_paused': _isPaused,
      'last_active_novel': _lastActiveNovel,
      'novel_states': _novelCurrentIndex,
      'total_processed': _totalProcessed,
      'total_failed': _totalFailed,
      'enqueued_urls': _queue.length,
    };
  }

  /// 获取队列快照（按 FIFO 顺序，最先处理的在最前）
  List<PreloadTask> getQueueSnapshot() =>
      List<PreloadTask>.unmodifiable(_queue);

  /// 获取已处理（成功）历史快照，最新在前
  List<PreloadHistoryEntry> getProcessedHistory() =>
      List.unmodifiable(_processedHistory);

  /// 获取已失败历史快照，最新在前
  List<PreloadHistoryEntry> getFailedHistory() =>
      List.unmodifiable(_failedHistory);

  /// 添加成功历史（最新在前，超限移除末尾）
  void _addProcessedHistory(PreloadTask task) {
    _processedHistory.insert(
      0,
      PreloadHistoryEntry(
        novelTitle: task.novelTitle,
        chapterIndex: task.chapterIndex,
        chapterUrl: task.chapterUrl,
        novelUrl: task.novelUrl,
        time: DateTime.now(),
      ),
    );
    if (_processedHistory.length > _historyLimit) {
      _processedHistory.removeLast();
    }
  }

  /// 添加失败历史（最新在前，超限移除末尾）
  void _addFailedHistory(PreloadTask task, String error) {
    _failedHistory.insert(
      0,
      PreloadHistoryEntry(
        novelTitle: task.novelTitle,
        chapterIndex: task.chapterIndex,
        chapterUrl: task.chapterUrl,
        novelUrl: task.novelUrl,
        time: DateTime.now(),
        error: error,
      ),
    );
    if (_failedHistory.length > _historyLimit) {
      _failedHistory.removeLast();
    }
  }

  /// 清空队列（用于测试或强制重置）
  Future<void> clearQueue() async {
    // 设置停止标志，让正在运行的循环在下一次条件检查时退出
    _shouldStop = true;
    _queue.clear();
    _enqueuedUrls.clear();

    // 等待正在运行的循环退出（队列已空 + _shouldStop，会很快结束）
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (_isRunning && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_isRunning) {
      LoggerService.instance.w(
        'clearQueue: 等待处理退出超时（2s），强制重置 _isRunning',
        category: LogCategory.cache,
        tags: ['preload', 'force_reset'],
      );
      _isRunning = false;
    }

    // 清理其余状态
    _novelCurrentIndex.clear();
    _lastActiveNovel = null;
    _rateLimiter.reset();
    _totalProcessed = 0;
    _totalFailed = 0;
    _processedHistory.clear();
    _failedHistory.clear();
    _currentTask = null;

    // 重置停止和暂停标志
    _shouldStop = false;
    _isPaused = false;
    _pauseRequests = 0;

    LoggerService.instance.i(
      '预加载队列已清空',
      category: LogCategory.cache,
      tags: ['preload', 'clear'],
    );
  }

  /// 暂停预加载处理（引用计数）。
  ///
  /// 每个阅读器/拼接请求都必须配对调用 [resume]；只有最后一个请求释放后
  /// 才恢复队列，避免并发加载章节时先完成的请求误恢复 WebView 抢占。
  void pause() {
    _pauseRequests++;
    if (!_isPaused) {
      _isPaused = true;
      LoggerService.instance.i(
        'PreloadService: 预加载已暂停（阅读器请求优先，引用计数=$_pauseRequests）',
        category: LogCategory.cache,
        tags: ['preload', 'pause'],
      );
    }
  }

  /// 释放一个暂停请求；未暂停时调用为 no-op。
  void resume() {
    if (!_isPaused || _pauseRequests <= 0) return;
    _pauseRequests--;
    if (_pauseRequests > 0) return;
    _isPaused = false;
    LoggerService.instance.i(
      'PreloadService: 预加载已恢复',
      category: LogCategory.cache,
      tags: ['preload', 'resume'],
    );
    _processQueue();
  }

  /// 是否已暂停
  bool get isPaused => _isPaused;

  /// 当前队列中的章节 URL 顺序（队头在前，仅供测试断言与诊断使用）
  List<String> get queuedChapterUrls =>
      _queue.map((t) => t.chapterUrl).toList();

  /// 是否正在处理队列
  bool get isProcessing => _isRunning;

  /// 释放资源
  void dispose() {
    _progressController.close();
    _rateLimiter.reset();
    clearQueue();
  }

  /// 获取章节内容（纯 Headless WebView，不再回退后端 API）
  Future<FetchContentResult> _fetchChapterContent(String chapterUrl) async {
    // Headless WebView（如有该域名的提取脚本）
    if (_headlessService != null) {
      final result = await _headlessService!.fetchContent(
        chapterUrl,
        priority: FetchPriority.low,
      );
      if (result.isSuccess) {
        LoggerService.instance.d(
          '预加载: Headless WebView 获取成功',
          category: LogCategory.crawler,
          tags: ['preload', 'headless-webview'],
        );
        return result;
      }
      // busy 或 noScript 传递给调用方
      return result;
    }

    // 无 headless 服务
    LoggerService.instance.w(
      '预加载: 无提取脚本或 headless 获取失败: $chapterUrl',
      category: LogCategory.crawler,
      tags: ['preload', 'headless-webview', 'no-script'],
    );
    return FetchContentResult.noScript();
  }
}
