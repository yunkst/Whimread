import 'package:sqflite/sqflite.dart';
import '../../services/logger_service.dart';

/// 数据库迁移逻辑单例
///
/// 职责：
/// - 提供 v1 基础表创建逻辑
/// - 提供 v1 → v21 完整迁移逻辑
/// - 两个逻辑均由 DatabaseConnection 和 TestDatabaseSetup 共享调用
///
/// 设计原则：单一数据源，避免迁移逻辑重复维护
class DatabaseMigrations {
  /// 当前数据库版本
  static const int currentVersion = 59;

  /// ========== v1 基础表创建 ==========
  /// 新安装时调用，与 _onUpgrade(1) 共同构建完整数据库

  /// 创建 v1 基础表
  ///
  /// 仅创建最早版本的核心字段，不含后续迁移添加的字段。
  /// 创建完成后会调用 [upgradeFromV1] 将数据库升级到最新版本。
  static Future<void> createV1Tables(Database db) async {
    // 小说表（v1，包含完整字段）
    // lastReadChapter/lastReadTime 用于阅读进度追踪
    // aiAccompanimentEnabled/aiInfoNotificationEnabled 用于AI伴读设置
    await db.execute('''
    CREATE TABLE bookshelf (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      author TEXT NOT NULL,
      url TEXT NOT NULL UNIQUE,
      coverUrl TEXT,
      description TEXT,
      backgroundSetting TEXT,
      addedAt INTEGER NOT NULL,
      lastReadChapter INTEGER DEFAULT 0,
      lastReadTime INTEGER,
      aiAccompanimentEnabled INTEGER DEFAULT 0,
      aiInfoNotificationEnabled INTEGER DEFAULT 0
    )
  ''');

    // 章节缓存表（v1，最小字段集）
    // isAccompanied 字段在 v18 迁移中添加
    await db.execute('''
    CREATE TABLE chapter_cache (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      novelUrl TEXT NOT NULL,
      chapterUrl TEXT NOT NULL UNIQUE,
      title TEXT NOT NULL,
      content TEXT NOT NULL,
      chapterIndex INTEGER,
      cachedAt INTEGER NOT NULL
    )
  ''');

    // 小说章节列表缓存表（v1，最小字段集）
    // isUserInserted/insertedAt 在 v2 添加
    // isAccompanied/readAt 在 v18 添加
    await db.execute('''
    CREATE TABLE novel_chapters (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      novelUrl TEXT NOT NULL,
      chapterUrl TEXT NOT NULL,
      title TEXT NOT NULL,
      chapterIndex INTEGER,
      UNIQUE(novelUrl, chapterUrl)
    )
  ''');

    // 人物表（v1，无扩展字段）
    await db.execute('''
    CREATE TABLE characters (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      novelUrl TEXT NOT NULL,
      name TEXT NOT NULL,
      age INTEGER,
      gender TEXT,
      occupation TEXT,
      personality TEXT,
      bodyType TEXT,
      clothingStyle TEXT,
      appearanceFeatures TEXT,
      backgroundStory TEXT,
      createdAt INTEGER NOT NULL,
      UNIQUE(novelUrl, name)
    )
  ''');

    // 场景插图表（v1，有 task_id）
    await db.execute('''
    CREATE TABLE scene_illustrations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      novel_url TEXT NOT NULL,
      chapter_id TEXT NOT NULL,
      task_id TEXT NOT NULL UNIQUE,
      content TEXT NOT NULL,
      roles TEXT NOT NULL,
      image_count INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending',
      images TEXT DEFAULT '',
      prompts TEXT,
      created_at TEXT NOT NULL,
      completed_at TEXT
    )
  ''');

    // 索引（v1）
    await db.execute('''
    CREATE INDEX idx_chapter_cache_chapter_url ON chapter_cache(chapterUrl)
  ''');
    await db.execute('''
    CREATE INDEX idx_chapter_cache_novel_url ON chapter_cache(novelUrl)
  ''');
    await db.execute('''
    CREATE INDEX idx_novel_chapters_novel_url ON novel_chapters(novelUrl)
  ''');

    _log('v1 基础表创建完成');
  }

  /// ========== 数据库升级逻辑 ==========
  /// 从指定版本升级到 [toVersion]

  /// 执行数据库升级
  ///
  /// 核心方法：执行从 [fromVersion] 到 [toVersion] 的所有迁移。
  /// 入口：
  /// - 新安装：fromVersion=1
  /// - 版本升级：由 sqflite 的 onUpgrade 回调传入
  ///
  /// 每个版本一个事务：版本内任一语句失败时整版本回滚，
  /// 避免设备断电/磁盘满时 schema 处于半完成的中间态。
  static Future<void> upgrade(
      Database db, int fromVersion, int toVersion) async {
    final startTime = DateTime.now();

    // 执行每个版本的迁移
    for (int version = fromVersion + 1; version <= toVersion; version++) {
      _log('开始迁移 v${version - 1} → v$version...');
      // v31 需要开启 foreign_keys，但 SQLite 的 `PRAGMA foreign_keys`
      // 在事务内是 no-op（只允许在事务外启用/禁用），因此必须在
      // 开事务之前执行；迁移体内的同语句保持幂等，两种调用方式都正确。
      if (version == 31) {
        await db.execute('PRAGMA foreign_keys = ON');
      }
      await db.transaction((txn) async {
        await _migrateToVersion(txn, version);
      });
      _log('迁移完成 v$version');
    }

    final duration = DateTime.now().difference(startTime);
    _log('数据库升级成功: v$fromVersion → v$toVersion, 耗时${duration.inMilliseconds}ms');
  }

  /// 升级到指定版本
  ///
  /// 每个版本一个迁移块，版本号对应数据库 schema 版本。
  /// 迁移使用 `IF NOT EXISTS` / `IF NOT EXISTS` 等安全写法，
  /// 确保在已有表/字段时不报错。
  ///
  /// 调用方（[upgrade]）已经把整个版本包进事务，方法内不应再开新事务。
  /// 参数改为 `DatabaseExecutor` 以兼容事务内的 `txn`。
  static Future<void> _migrateToVersion(
      DatabaseExecutor db, int version) async {
    switch (version) {
      // ========== 版本 2：用户插入章节标记 ==========
      case 2:
        await _addColumnIfNotExists(
            db, 'novel_chapters', 'isUserInserted', 'INTEGER DEFAULT 0');
        await _addColumnIfNotExists(
            db, 'novel_chapters', 'insertedAt', 'INTEGER');
        break;

      // ========== 版本 3：背景设定字段（v1 已包含，此迁移安全跳过）==========
      case 3:
        await _addColumnIfNotExists(
            db, 'bookshelf', 'backgroundSetting', 'TEXT');
        break;

      // ========== 版本 4：人物表（重建，带完整字段） ==========
      case 4:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS characters (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novelUrl TEXT NOT NULL,
          name TEXT NOT NULL,
          age INTEGER,
          gender TEXT,
          occupation TEXT,
          personality TEXT,
          bodyType TEXT,
          clothingStyle TEXT,
          appearanceFeatures TEXT,
          backgroundStory TEXT,
          facePrompts TEXT,
          bodyPrompts TEXT,
          cachedImageUrl TEXT,
          createdAt INTEGER NOT NULL,
          updatedAt INTEGER,
          UNIQUE(novelUrl, name)
        )
      ''');
        // Bug fix: IF NOT EXISTS 不会给 v1 已存在的 characters 表加 updatedAt
        // 必须用 ALTER TABLE 显式补列（已有表走 _addColumnIfNotExists 分支）
        await _addColumnIfNotExists(db, 'characters', 'updatedAt', 'INTEGER');
        break;

      // ========== 版本 5：提示词字段 ==========
      case 5:
        await _addColumnIfNotExists(
            db, 'characters', 'facePrompts', 'TEXT');
        await _addColumnIfNotExists(
            db, 'characters', 'bodyPrompts', 'TEXT');
        break;

      // ========== 版本 6：缓存图片URL ==========
      case 6:
        await _addColumnIfNotExists(
            db, 'characters', 'cachedImageUrl', 'TEXT');
        break;

      // ========== 版本 7：场景插图表 ==========
      case 7:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS scene_illustrations (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novel_url TEXT NOT NULL,
          chapter_id TEXT NOT NULL,
          task_id TEXT NOT NULL UNIQUE,
          content TEXT NOT NULL,
          roles TEXT NOT NULL,
          image_count INTEGER NOT NULL,
          status TEXT NOT NULL DEFAULT 'pending',
          images TEXT DEFAULT '',
          prompts TEXT,
          created_at TEXT NOT NULL,
          completed_at TEXT
        )
      ''');
        break;

      // ========== 版本 8：修复场景插图表（添加 task_id） ==========
      case 8:
        final tableInfo =
            await db.rawQuery("PRAGMA table_info(scene_illustrations)");
        final hasTaskId =
            tableInfo.any((column) => column['name'] == 'task_id');

        if (!hasTaskId) {
          await db.execute('DROP TABLE IF EXISTS scene_illustrations');
          await db.execute('''
          CREATE TABLE scene_illustrations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            novel_url TEXT NOT NULL,
            chapter_id TEXT NOT NULL,
            task_id TEXT NOT NULL UNIQUE,
            content TEXT NOT NULL,
            roles TEXT NOT NULL,
            image_count INTEGER NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            images TEXT DEFAULT '',
            prompts TEXT,
            created_at TEXT NOT NULL,
            completed_at TEXT
          )
        ''');
          _log('数据库 v8: 重新创建 scene_illustrations 表，添加 task_id 字段');
        }
        break;

      // ========== 版本 9：大纲表 ==========
      case 9:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS outlines (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novel_url TEXT NOT NULL UNIQUE,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        break;

      // ========== 版本 10：聊天场景表 ==========
      case 10:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS chat_scenes (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          updatedAt INTEGER
        )
      ''');
        await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_chat_scenes_title ON chat_scenes(title)
      ''');
        break;

      // ========== 版本 11：章节已读时间戳 ==========
      case 11:
        await _addColumnIfNotExists(
            db, 'novel_chapters', 'readAt', 'INTEGER');
        break;

      // ========== 版本 12：角色别名字段 ==========
      case 12:
        await _addColumnIfNotExists(
            db, 'characters', 'aliases', "TEXT DEFAULT '[]'");
        break;

      // ========== 版本 13：角色关系表 ==========
      case 13:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS character_relationships (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          source_character_id INTEGER NOT NULL,
          target_character_id INTEGER NOT NULL,
          relationship_type TEXT NOT NULL,
          description TEXT,
          created_at INTEGER NOT NULL,
          updated_at INTEGER,
          FOREIGN KEY (source_character_id) REFERENCES characters(id) ON DELETE CASCADE,
          FOREIGN KEY (target_character_id) REFERENCES characters(id) ON DELETE CASCADE,
          UNIQUE(source_character_id, target_character_id, relationship_type)
        )
      ''');
        await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_relationships_source ON character_relationships(source_character_id)
      ''');
        await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_relationships_target ON character_relationships(target_character_id)
      ''');
        break;

      // ========== 版本 14：AI伴读设置 ==========
      case 14:
        await _addColumnIfNotExists(
            db, 'bookshelf', 'aiAccompanimentEnabled', 'INTEGER DEFAULT 0');
        await _addColumnIfNotExists(
            db, 'bookshelf', 'aiInfoNotificationEnabled', 'INTEGER DEFAULT 0');
        break;

      // ========== 版本 15：章节伴读标记 ==========
      case 15:
        await _addColumnIfNotExists(
            db, 'chapter_cache', 'ai_accompanied', 'INTEGER DEFAULT 0');
        break;

      // ========== 版本 16：多书架功能 ==========
      case 16:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS bookshelves (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
          sort_order INTEGER DEFAULT 0,
          icon TEXT DEFAULT 'book',
          color INTEGER DEFAULT 0xFF2196F3,
          is_system INTEGER DEFAULT 0
        )
      ''');
        await db.execute('''
        CREATE TABLE IF NOT EXISTS novel_bookshelves (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novel_url TEXT NOT NULL,
          bookshelf_id INTEGER NOT NULL,
          created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
          FOREIGN KEY (novel_url) REFERENCES bookshelf(url) ON DELETE CASCADE,
          FOREIGN KEY (bookshelf_id) REFERENCES bookshelves(id) ON DELETE CASCADE,
          UNIQUE(novel_url, bookshelf_id)
        )
      ''');
        await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_novel_bookshelf_url ON novel_bookshelves(novel_url)
      ''');
        await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_bookshelf_id ON novel_bookshelves(bookshelf_id)
      ''');
        await db.execute('''
        INSERT OR IGNORE INTO bookshelves (id, name, created_at, sort_order, is_system)
        VALUES
          (1, '全部小说', strftime('%s', 'now'), 0, 1),
          (2, '我的收藏', strftime('%s', 'now'), 1, 1)
      ''');
        // 仅在 novel_bookshelves 为空时迁移现有书籍到"我的收藏"
        // 避免重复执行时覆盖用户手动移除的关联
        final existingLinks = await db.rawQuery(
            'SELECT COUNT(*) as count FROM novel_bookshelves');
        final linkCount = existingLinks.first['count'] as int? ?? 0;
        if (linkCount == 0) {
          await db.execute('''
          INSERT OR IGNORE INTO novel_bookshelves (novel_url, bookshelf_id, created_at)
          SELECT url, 2, strftime('%s', 'now')
          FROM bookshelf
          WHERE url IS NOT NULL
        ''');
        }
        break;

      // ========== 版本 17：修复人物表字段 ==========
      case 17:
        await _addColumnIfNotExists(
            db, 'characters', 'facePrompts', 'TEXT');
        await _addColumnIfNotExists(
            db, 'characters', 'bodyPrompts', 'TEXT');
        await _addColumnIfNotExists(
            db, 'characters', 'cachedImageUrl', 'TEXT');
        break;

      // ========== 版本 18：AI伴读标记字段标准化 ==========
      case 18:
        await _addColumnIfNotExists(
            db, 'chapter_cache', 'isAccompanied', 'INTEGER DEFAULT 0');
        await _addColumnIfNotExists(
            db, 'novel_chapters', 'isAccompanied', 'INTEGER DEFAULT 0');
        break;

      // ========== 版本 19：字段重命名 ai_accompanied → isAccompanied ==========
      case 19:
        await _renameColumnIfExists(
          db,
          'chapter_cache',
          'ai_accompanied',
          'isAccompanied',
          'INTEGER DEFAULT 0',
        );
        await _renameColumnIfExists(
          db,
          'novel_chapters',
          'ai_accompanied',
          'isAccompanied',
          'INTEGER DEFAULT 0',
        );
        break;

      // ========== 版本 20：novels 视图 ==========
      case 20:
        await db.execute('''
        CREATE VIEW IF NOT EXISTS novels AS
        SELECT
          id,
          title,
          author,
          url,
          coverUrl,
          description,
          backgroundSetting,
          addedAt,
          lastReadChapter,
          lastReadTime,
          aiAccompanimentEnabled,
          aiInfoNotificationEnabled
        FROM bookshelf
      ''');
        break;

      // ========== 版本 21：性能优化索引 ==========
      case 21:
        await _createIndexIfNotExists(
            db, 'idx_chapter_cache_chapter_url', 'chapter_cache', 'chapterUrl');
        await _createIndexIfNotExists(
            db, 'idx_chapter_cache_novel_url', 'chapter_cache', 'novelUrl');
        await _createIndexIfNotExists(
            db, 'idx_novel_chapters_novel_url', 'novel_chapters', 'novelUrl');
        await _createIndexIfNotExists(
            db, 'idx_novel_chapters_chapter_url', 'novel_chapters', 'chapterUrl');
        break;

      // ========== 版本 22：用户提示词历史记录表 ==========
      case 22:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS prompt_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          prompt_text TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          tag_group_ids TEXT
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_prompt_history_updated_at', 'prompt_history', 'updated_at');
        break;

      // ========== 版本 23：提示词标签分类 + 标签表 ==========
      case 23:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS prompt_tag_categories (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        await db.execute('''
        CREATE TABLE IF NOT EXISTS prompt_tags (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          category_id INTEGER NOT NULL,
          name TEXT NOT NULL,
          prompt_text TEXT NOT NULL,
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_prompt_tags_category_id', 'prompt_tags', 'category_id');
        break;

      // ========== 版本 24：移除 prompt_tags 的 UNIQUE(category_id, name) 约束 ==========
      case 24:
        // SQLite 不支持直接删除约束，需要重建表
        await db.execute('''
        CREATE TABLE prompt_tags_new (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          category_id INTEGER NOT NULL,
          name TEXT NOT NULL,
          prompt_text TEXT NOT NULL,
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        await db.execute('''
        INSERT INTO prompt_tags_new (id, category_id, name, prompt_text, sort_order, created_at, updated_at)
        SELECT id, category_id, name, prompt_text, sort_order, created_at, updated_at
        FROM prompt_tags
      ''');
        await db.execute('DROP TABLE prompt_tags');
        await db.execute('ALTER TABLE prompt_tags_new RENAME TO prompt_tags');
        await _createIndexIfNotExists(
            db, 'idx_prompt_tags_category_id', 'prompt_tags', 'category_id');
        break;

      // ========== 版本 25：站点提取脚本表 ==========
      case 25:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS site_scripts (
          id TEXT PRIMARY KEY,
          domain TEXT NOT NULL,
          url_pattern TEXT NOT NULL DEFAULT '',
          chapter_list_js TEXT NOT NULL,
          chapter_content_js TEXT NOT NULL,
          sample_url TEXT NOT NULL DEFAULT '',
          created_at INTEGER NOT NULL,
          last_used_at INTEGER NOT NULL,
          use_count INTEGER NOT NULL DEFAULT 0,
          verified INTEGER NOT NULL DEFAULT 0
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_site_scripts_domain', 'site_scripts', 'domain');
        break;

      // ========== 版本 26：prompt_history 关联标签快照 ==========
      case 26:
        await _addColumnIfNotExists(
            db, 'prompt_history', 'tag_group_ids', 'TEXT');
        _log('迁移 v25 → v26: 添加 prompt_history.tag_group_ids 列');
        break;

      // ========== 版本 27：Agent 场景经验记忆表 ==========
      case 27:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS agent_memory (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          scenario_id TEXT NOT NULL,
          content TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_agent_memory_scenario', 'agent_memory', 'scenario_id');
        _log('迁移 v26 → v27: 创建 agent_memory 表');
        break;

      // ========== 版本 28：prompt_tags 加 reason 列 + prompt_tag_history 表 ==========
      case 28:
        await _addColumnIfNotExists(
            db, 'prompt_tags', 'reason', 'TEXT NOT NULL DEFAULT \'\'');
        await db.execute('''
        CREATE TABLE IF NOT EXISTS prompt_tag_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          tag_id INTEGER NOT NULL,
          novel_url TEXT NOT NULL,
          change_type TEXT NOT NULL,
          old_value TEXT,
          new_value TEXT NOT NULL,
          reason TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          FOREIGN KEY (tag_id) REFERENCES prompt_tags(id) ON DELETE CASCADE
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_tag_history_tag_id', 'prompt_tag_history', 'tag_id');
        _log('迁移 v27 → v28: prompt_tags 加 reason 列 + 创建 prompt_tag_history 表');
        break;

      case 29:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS llm_configs (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          api_url TEXT NOT NULL,
          api_key TEXT NOT NULL,
          model TEXT NOT NULL DEFAULT '',
          is_default INTEGER NOT NULL DEFAULT 0,
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_llm_configs_sort', 'llm_configs', 'sort_order');
        _log('迁移 v28 → v29: 创建 llm_configs 表');
        break;

      // ========== 版本 30：章节版本历史表 ==========
      case 30:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS chapter_versions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          chapterUrl TEXT NOT NULL,
          content TEXT NOT NULL,
          source TEXT NOT NULL DEFAULT 'edit',
          createdAt INTEGER NOT NULL,
          contentLength INTEGER NOT NULL DEFAULT 0
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_chapter_versions_chapter_url', 'chapter_versions', 'chapterUrl');
        await _createIndexIfNotExists(
            db, 'idx_chapter_versions_created_at', 'chapter_versions', 'createdAt');
        _log('迁移 v29 → v30: 创建 chapter_versions 表');
        break;

      // ========== 版本 31：AI 对话会话历史 ==========
      // chat_sessions + chat_messages 两表 + 外键 CASCADE。
      // SQLite 默认关闭 foreign_keys，迁移自开启以让 FK CASCADE 在所有入口生效
      // （生产连接由 DatabaseConnection._initDatabase 末尾开启；测试走本迁移）。
      case 31:
        await db.execute('PRAGMA foreign_keys = ON');
        await db.execute('''
        CREATE TABLE IF NOT EXISTS chat_sessions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          scenarioId TEXT NOT NULL,
          title TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          updatedAt INTEGER NOT NULL,
          currentNovelId INTEGER,
          currentNovelTitle TEXT
        )
      ''');
        await db.execute('''
        CREATE TABLE IF NOT EXISTS chat_messages (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          sessionId INTEGER NOT NULL,
          role TEXT NOT NULL,
          content TEXT NOT NULL,
          segmentsJson TEXT NOT NULL DEFAULT '[]',
          timestamp INTEGER NOT NULL,
          orderIndex INTEGER NOT NULL,
          FOREIGN KEY (sessionId) REFERENCES chat_sessions(id) ON DELETE CASCADE
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_chat_sessions_scenario_updated', 'chat_sessions', 'scenarioId');
        // sessions 按 (scenarioId, updatedAt DESC) 列出，建复合索引
        await _createIndexIfNotExists(
            db, 'idx_chat_sessions_scenario_updated_desc', 'chat_sessions', 'scenarioId, updatedAt DESC');
        await _createIndexIfNotExists(
            db, 'idx_chat_messages_session', 'chat_messages', 'sessionId');
        // messages 按 (sessionId, orderIndex ASC) 取出，建复合索引
        await _createIndexIfNotExists(
            db, 'idx_chat_messages_session_order', 'chat_messages', 'sessionId, orderIndex ASC');
        _log('迁移 v30 → v31: 创建 chat_sessions + chat_messages 表（含外键 CASCADE）');
        break;

      // ========== 版本 32：chat_messages 改存完整 agent message ==========
      // 破坏性迁移：旧数据（segmentsJson / orderIndex）直接丢弃，不做兼容。
      // 设计变更：DB 直接存 agent 内部 ChatMessage（含 role:'tool' / role:'system' 压缩提示 /
      //   toolCalls / toolCallId / agentMsgIndex），hydrate 时 1:1 还原，不再从 UI 视角重建。
      // 解决：跨会话续聊工具结果丢失、压缩后无法重建、_buildHistoryAndOwners 对齐漂移。
      case 32:
        // foreign_keys 由 v31 的 PRAGMA（同连接内已开启）或 _onConfigure 负责开启。
        // 旧表结构不兼容（缺 toolCallsJson/toolCallId/agentMsgIndex，多 segmentsJson/orderIndex），
        // 直接 DROP + CREATE 重建。旧会话消息全部清空，chat_sessions 行保留。
        //
        // repair() 会重放全部 case，必须按表结构判定：新结构已存在时跳过
        // DROP，否则会把当前版本的用户聊天记录清空（2026-12-23 质量审计确认）。
        final chatCols = await db.rawQuery('PRAGMA table_info(chat_messages)');
        final chatHasNewSchema =
            chatCols.any((c) => c['name'] == 'agentMsgIndex') &&
                chatCols.any((c) => c['name'] == 'toolCallsJson');
        if (!chatHasNewSchema) {
          await db.execute('DROP TABLE IF EXISTS chat_messages');
          await db.execute('''
          CREATE TABLE IF NOT EXISTS chat_messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            sessionId INTEGER NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            toolCallsJson TEXT,
            toolCallId TEXT,
            timestamp INTEGER NOT NULL,
            agentMsgIndex INTEGER NOT NULL,
            FOREIGN KEY (sessionId) REFERENCES chat_sessions(id) ON DELETE CASCADE
          )
        ''');
        }
        // 按 (sessionId, agentMsgIndex ASC) 还原 agent 内部消息顺序。
        // 复用 v31 的索引名 idx_chat_messages_session_order（指向新列 agentMsgIndex），
        // 这样幂等重跑 v1→v32 时，v31 的 _createIndexIfNotExists 查到同名索引已存在而跳过，
        // 不会因表已无 orderIndex 列而报错。
        await _createIndexIfNotExists(
            db, 'idx_chat_messages_session_order', 'chat_messages', 'sessionId, agentMsgIndex ASC');
        _log('迁移 v31 → v32: 重建 chat_messages 表（存完整 agent message，旧消息清空）');
        break;

      // ========== 版本 33：无 schema 变更，有意跳过 ==========

      // ========== 版本 34：统一媒体代理器 ==========
      // 新建 media_items 表（统一管理 AI 生成图/视频 + 用户上传的本地映射）：
      //   - mediaId：统一句柄。AI 生成 = backend task_id；用户上传 = app 本地生成 id。
      //   - kind：'image' | 'video'。source：'text2img' | 'image_to_video' | 'local_upload'。
      //   - localOnly=1 表示用户上传、不可回源、不可被"清空可回源缓存"批量删除。
      // characters 加 avatarMediaId 列（角色头像迁移到 mediaId 体系）；旧 cachedImageUrl
      // 保留兼容，展示层优先读 avatarMediaId、为空时回退 cachedImageUrl，不在迁移中搬文件。
      // 删除废弃的 scene_illustrations 死表（service/repository/widget 早已删除）。
      case 34:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS media_items (
          mediaId TEXT PRIMARY KEY,
          kind TEXT NOT NULL,
          source TEXT NOT NULL,
          prompt TEXT,
          modelName TEXT,
          createdAt INTEGER NOT NULL,
          lastAccessedAt INTEGER NOT NULL,
          localBytes INTEGER NOT NULL DEFAULT 0,
          localOnly INTEGER NOT NULL DEFAULT 0
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_media_items_kind', 'media_items', 'kind');
        await _createIndexIfNotExists(
            db, 'idx_media_items_last_access', 'media_items', 'lastAccessedAt');
        await _addColumnIfNotExists(db, 'characters', 'avatarMediaId', 'TEXT');
        await db.execute('DROP TABLE IF EXISTS scene_illustrations');
        _log('迁移 v33 → v34: 新建 media_items 表，characters 加 avatarMediaId 列，删除 scene_illustrations 死表');
        break;

      // ========== 版本 35：人物关系图重设计 ==========
      // character_relationships 重建为区间模型(旧表从未被 UI 使用,空表):
      //   - relation_type 存 RelationType 枚举名(替代旧自由文本 relationship_type)
      //   - strength(1-5)/ start_chapter / end_chapter / novel_url
      //   - UNIQUE(source, target, relation_type, start_chapter)
      // characters 加 firstAppearanceChapter(登场章节,0-based,空=§0)。
      case 35:
        // 同 v32：repair() 重放时若已是区间模型新结构，跳过 DROP 保留用户关系数据。
        final relCols =
            await db.rawQuery('PRAGMA table_info(character_relationships)');
        final relHasNewSchema =
            relCols.any((c) => c['name'] == 'relation_type') &&
                relCols.any((c) => c['name'] == 'start_chapter');
        if (!relHasNewSchema) {
          await db.execute('DROP TABLE IF EXISTS character_relationships');
          await db.execute('''
          CREATE TABLE character_relationships (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            source_character_id INTEGER NOT NULL,
            target_character_id INTEGER NOT NULL,
            relation_type TEXT NOT NULL,
            strength INTEGER NOT NULL DEFAULT 3,
            start_chapter INTEGER NOT NULL,
            end_chapter INTEGER,
            description TEXT,
            novel_url TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER,
            FOREIGN KEY (source_character_id) REFERENCES characters(id) ON DELETE CASCADE,
            FOREIGN KEY (target_character_id) REFERENCES characters(id) ON DELETE CASCADE,
            UNIQUE(source_character_id, target_character_id, relation_type, start_chapter)
          )
          ''');
        }
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_rel_source ON character_relationships(source_character_id)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_rel_target ON character_relationships(target_character_id)');
        await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_rel_novel_chapter ON character_relationships(novel_url, start_chapter, end_chapter)');
        await _addColumnIfNotExists(
            db, 'characters', 'firstAppearanceChapter', 'INTEGER');
        _log('迁移 v34 → v35: 重建 character_relationships 为区间模型, characters 加 firstAppearanceChapter');
        break;

      // ========== 版本 36：小说封面媒体化 ==========
      // bookshelf 加 coverMediaId 列（小说封面迁移到 mediaId 体系）：
      //   - 存 create_images / create_image_to_video 返回的 mediaId
      //   - 由 set_novel_cover 工具写入，NovelCover 命中时走 MediaView 渲染
      // 旧 coverUrl 列保留不动（历史遗留，2026-07-08 爬虫移除后基本为 null）。
      case 36:
        await _addColumnIfNotExists(db, 'bookshelf', 'coverMediaId', 'TEXT');
        _log('迁移 v35 → v36: bookshelf 加 coverMediaId 列');
        break;

      // ========== 版本 37：site_scripts 加 ocr 列（字体反爬 OCR 标记） ==========
      // ocr=1 表示该站点提取器需要 OCR 后处理（番茄小说等 PUA 字体反爬）。
      // 默认 0，所有现有提取器自动是非 OCR 模式，零破坏。
      // 由 save_script 落库时写入；HeadlessWebView service 读取决定是否走 OCR 还原。
      case 37:
        await _addColumnIfNotExists(
            db, 'site_scripts', 'ocr', 'INTEGER NOT NULL DEFAULT 0');
        _log('迁移 v36 → v37: site_scripts 加 ocr 列');
        break;

      // ========== 版本 38：删除 webview 模型下载表 ==========
      // webview 浏览器不再支持下载模型到 /app/models，删除整张表。
      // 已有的 in-flight 任务一并清理（功能不可用，旧任务无意义保留）。
      case 38:
        await db.execute('DROP TABLE IF EXISTS model_download_tasks');
        _log('迁移 v37 → v38: 删除 model_download_tasks 表');
        break;

      // ========== 版本 39：site_scripts 拆 ocr 为两列 ==========
      // 番茄等字体反爬站点，目录页 title/chapter.title 是正常汉字（无 PUA），
      // 正文页 content 才有 PUA。单一 ocr 列被 save_script 分次保存时互相覆盖，
      // 导致 ChapterListService 对正常目录页白跑 OCR、或 ContentService 漏跑 OCR。
      // 拆成 chapter_list_ocr / chapter_content_ocr 两列，各自独立标记。
      // 旧 ocr 列保留不读不写（SQLite < 3.35 不支持 DROP COLUMN，Android < 12 风险）。
      case 39:
        await _addColumnIfNotExists(
            db, 'site_scripts', 'chapter_list_ocr', 'INTEGER NOT NULL DEFAULT 0');
        await _addColumnIfNotExists(db, 'site_scripts', 'chapter_content_ocr',
            'INTEGER NOT NULL DEFAULT 0');
        _log('迁移 v38 → v39: site_scripts 加 chapter_list_ocr / chapter_content_ocr 两列');
        break;

      // ========== 版本 40：site_scripts 加 bookshelf_js 列（网站书架提取脚本槽） ==========
      // 在小说站"我的书架/收藏"页运行的第三个提取脚本槽：
      // 返回 {novels:[{title,url}]}，url 为该站小说目录页路径，
      // 供「导入网站书架」跳转/批量导入复用 chapter_list_js 链路。
      case 40:
        await _addColumnIfNotExists(
            db, 'site_scripts', 'bookshelf_js', 'TEXT NOT NULL DEFAULT \'\'');
        _log('迁移 v39 → v40: site_scripts 加 bookshelf_js 列');
        break;

      // ========== 版本 41：本地生图模型管理 ==========
      // 新建 image_models 表（用户导入的本地 SD 模型 + 元数据）：
      //   - name：用户自定义名字，全局唯一，agent 作为 create_images 的 modelName key
      //   - description/tags：模型"特点"，自由文本 + 结构化标签，agent 据此选模型
      //   - backend_type：'local_sd'（未来可扩展 'qnn'），create_images 路由到
      //     对应 ImageGenerationBackend
      //   - file_path/file_size：导入的 .gguf 模型文件（必填）
      //   - preview_media_id：可选预览图，关联 media_items.media_id
      //   - default_*：出图默认参数，agent 未显式指定时由后端采用
      // name 唯一性由 repository 层 save/getByName 保证（SQLite 加 UNIQUE 索引）。
      case 41:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS image_models (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          description TEXT NOT NULL DEFAULT '',
          tags TEXT NOT NULL DEFAULT '[]',
          backend_type TEXT NOT NULL DEFAULT 'local_sd',
          file_path TEXT NOT NULL DEFAULT '',
          file_size INTEGER NOT NULL DEFAULT 0,
          preview_media_id TEXT,
          default_width INTEGER NOT NULL DEFAULT 512,
          default_height INTEGER NOT NULL DEFAULT 512,
          default_steps INTEGER NOT NULL DEFAULT 20,
          default_cfg REAL NOT NULL DEFAULT 7.0,
          is_enabled INTEGER NOT NULL DEFAULT 1,
          is_default INTEGER NOT NULL DEFAULT 0,
          sort_order INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
        await db.execute(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_image_models_name ON image_models(name)');
        await _createIndexIfNotExists(
            db, 'idx_image_models_sort', 'image_models', 'sort_order');
        await _createIndexIfNotExists(
            db, 'idx_image_models_enabled', 'image_models', 'is_enabled');
        _log('迁移 v40 → v41: 新建 image_models 表（本地生图模型管理）');
        break;

      // ========== 版本 42：生图模型生命周期 + 负向提示词预设 + 来源快照 ==========
      // image_models 加 7 列，支撑「浏览器下载 → 端上转换 → 可用」全生命周期：
      //   - negative_prompt：负向提示词预设（LLM 只传正向 prompt，负向随模型走）
      //   - status：downloading|paused|converting|ready|failed。
      //     存量行默认 'ready' 零影响；getEnabled 只取 ready，agent 看不到半成品。
      //   - progress：下载/转换进度 0-100，列表内联进度条
      //   - source_url：文件直链（断点续传/重试）
      //   - source_page_url / page_snapshot：介绍页 URL + 文本快照（≤50KB），
      //     为后续「AI 填充 description/tags」存原料
      //   - error_message：失败原因摘要（重试按钮旁展示）
      case 42:
        await _addColumnIfNotExists(db, 'image_models',
            'negative_prompt', 'TEXT NOT NULL DEFAULT \'\'');
        await _addColumnIfNotExists(db, 'image_models',
            'status', 'TEXT NOT NULL DEFAULT \'ready\'');
        await _addColumnIfNotExists(db, 'image_models',
            'progress', 'INTEGER NOT NULL DEFAULT 0');
        await _addColumnIfNotExists(db, 'image_models',
            'source_url', 'TEXT NOT NULL DEFAULT \'\'');
        await _addColumnIfNotExists(db, 'image_models',
            'source_page_url', 'TEXT NOT NULL DEFAULT \'\'');
        await _addColumnIfNotExists(db, 'image_models',
            'page_snapshot', 'TEXT NOT NULL DEFAULT \'\'');
        await _addColumnIfNotExists(db, 'image_models',
            'error_message', 'TEXT NOT NULL DEFAULT \'\'');
        _log('迁移 v41 → v42: image_models 加生命周期/负向预设/来源快照 7 列');
        break;

      // ========== 版本 43：重建 novels 视图覆盖 bookshelf 所有列 ==========
      // 背景：v20 创建的 novels 视图固定列清单（id, title, author, url, coverUrl,
      //   description, backgroundSetting, addedAt, lastReadChapter, lastReadTime,
      //   aiAccompanimentEnabled, aiInfoNotificationEnabled）。v36 给 bookshelf 加了
      //   coverMediaId 列但视图未重建，导致 novel_repository.getNovels() 读到的
      //   coverMediaId 恒为 null（实际调用方 agent_novel_picker_dialog /
      //   novel_navigation_executor 已观察到）。
      // 修复：DROP 旧视图后用 SELECT * FROM bookshelf 重建，自动包含后续加列；
      //   旧 view 的列清单已迁到 getNovels 行映射代码（grep 验证），无需手工维护。
      // 防漂移：未来给 bookshelf 加列时，若忘了走 v(N+1) DROP 重建视图，会被下方
      //   单测 test/unit/core/database_migration_v43_test.dart::novels_view_contains_all_bookshelf_columns 立刻暴露。
      case 43:
        await db.execute('DROP VIEW IF EXISTS novels');
        await db.execute('CREATE VIEW novels AS SELECT * FROM bookshelf');
        _log('迁移 v42 → v43: 重建 novels 视图覆盖 bookshelf 所有列');
        break;

      // ========== 版本 44：段落标注表 ==========
      // 阅读时长按段落写的个人标注（类段评交互），每个段落最多一条：
      //   - UNIQUE(chapterUrl, paragraphIndex)：重复长按同段落 = 编辑，upsert 幂等
      //   - paragraphIndex 为阅读页按 '\n' 拆分过滤空行后的段落序号，
      //     与章节内容强相关；paragraphPreview 存段落前 80 字供编辑弹窗回显
      //   - 章节缓存/小说删除时由 ChapterRepository 级联清理（同版本历史策略）
      case 44:
        await db.execute('''
        CREATE TABLE IF NOT EXISTS paragraph_annotations (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novelUrl TEXT NOT NULL,
          chapterUrl TEXT NOT NULL,
          paragraphIndex INTEGER NOT NULL,
          paragraphPreview TEXT NOT NULL DEFAULT '',
          content TEXT NOT NULL,
          createdAt INTEGER NOT NULL,
          updatedAt INTEGER NOT NULL,
          UNIQUE(chapterUrl, paragraphIndex)
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_paragraph_annotations_chapter', 'paragraph_annotations', 'chapterUrl');
        _log('迁移 v43 → v44: 创建 paragraph_annotations 表（段落标注）');
        break;

      // ========== 版本 45：站点显示名 ==========
      // site_scripts 加 display_name 列：网站自身的名字（如「起点中文网」），
      // 由提取 Agent 在 save_script 时从页面（logo/标题/品牌文案）推断填写。
      // 书架页按站点拆分的 Tab 优先显示该名字，未填写时回退 host。
      // 空串 = 未填写；仅存名字，不参与脚本匹配/去重（键仍是 domain）。
      case 45:
        await _addColumnIfNotExists(
            db, 'site_scripts', 'display_name', 'TEXT NOT NULL DEFAULT \'\'');
        _log('迁移 v44 → v45: site_scripts 加 display_name 列（站点显示名）');
        break;

      // ========== 版本 46：脚本创作模式 ==========
      // site_scripts 加 preferred_mode 列：脚本创作/验证时的浏览器展示模式
      // （1=桌面、2=手机、0=未设置）。执行时按此模式准备 Headless WebView，
      // 避免用户切换桌面/手机模式后，脚本在另一种 DOM 上跑失效。
      // 0 = 老脚本未记录，执行时回退当前全局模式。
      case 46:
        await _addColumnIfNotExists(
            db, 'site_scripts', 'preferred_mode', 'INTEGER NOT NULL DEFAULT 0');
        _log('迁移 v45 → v46: site_scripts 加 preferred_mode 列（脚本创作模式）');
        break;

      // ========== 版本 47：脚本来源与共享状态 ==========
      // 爬虫脚本共享功能：区分本地自建与云端下载，记录远端版本/指纹/同步时间，
      // 并提供与 verified（自动验证语义）解耦的显式启用开关。
      // - source: 'local'=本地自建（默认），'remote'=从云端脚本仓库下载
      // - remote_id: 云端脚本主键（uuid），local 时为 NULL
      // - remote_version: 云端版本号，用于检查更新
      // - sha256: 脚本载荷指纹，上传去重与下载完整性校验
      // - shared: 本地脚本是否已共享到云端（0/1）
      // - last_synced_at: 最近一次与云端同步的毫秒时间戳
      // - enabled: 用户显式启停开关，默认 1；与 verified（连续失败自动
      //   unverified 的自动化语义）互不覆盖
      case 47:
        await _addColumnIfNotExists(db, 'site_scripts', 'source',
            "TEXT NOT NULL DEFAULT 'local'");
        await _addColumnIfNotExists(db, 'site_scripts', 'remote_id', 'TEXT');
        await _addColumnIfNotExists(
            db, 'site_scripts', 'remote_version', 'INTEGER NOT NULL DEFAULT 0');
        await _addColumnIfNotExists(db, 'site_scripts', 'sha256', 'TEXT');
        await _addColumnIfNotExists(
            db, 'site_scripts', 'shared', 'INTEGER NOT NULL DEFAULT 0');
        await _addColumnIfNotExists(
            db, 'site_scripts', 'last_synced_at', 'INTEGER NOT NULL DEFAULT 0');
        await _addColumnIfNotExists(
            db, 'site_scripts', 'enabled', 'INTEGER NOT NULL DEFAULT 1');
        await _createIndexIfNotExists(
            db, 'idx_site_scripts_remote_id', 'site_scripts', 'remote_id');
        await _createIndexIfNotExists(
            db, 'idx_site_scripts_source', 'site_scripts', 'source');
        _log('迁移 v46 → v47: site_scripts 加来源/共享/启用列（脚本共享）');
        break;

      // ========== 版本 48：Local Dream 远程设备生图 ==========
      // image_models 加远程设备列（backend_type='local_dream' 用）：
      // - remote_host: 设备地址（如 192.168.31.76，不含 scheme 与端口；
      //   控制端口 8808 / 生成端口 8081 为 Local Dream 协议常量）
      // - remote_model_id: 设备上的模型 id（对应 /models 返回的 id，
      //   如 illustrious_v16），/select 与 /generate 均以它为准
      case 48:
        await _addColumnIfNotExists(db, 'image_models', 'remote_host',
            "TEXT NOT NULL DEFAULT ''");
        await _addColumnIfNotExists(db, 'image_models', 'remote_model_id',
            "TEXT NOT NULL DEFAULT ''");
        _log('迁移 v47 → v48: image_models 加远程设备列（Local Dream 生图）');
        break;

      // ========== 版本 49：章内阅读位置锚点 ==========
      // bookshelf 加 lastReadAnchor（JSON TEXT），存「章节 URL + 章内段落
      // 序号 + 段内比例」，重开同一章时恢复到上次阅读位置。
      // 像素偏移会随字号/窗口尺寸/拼接内容漂移，故存语义锚点。
      case 49:
        await _addColumnIfNotExists(db, 'bookshelf', 'lastReadAnchor', 'TEXT');
        _log('迁移 v48 → v49: bookshelf 加 lastReadAnchor 列（章内阅读位置）');
        break;

      // ========== 版本 50：角色图集 ==========
      // characters 只有单张 avatarMediaId（v34），图集需要一对多关联表：
      // - characterId: 所属角色；角色删除时由 repository 层联动清理本表
      // - mediaId: media_items 的句柄（本地生成/上传共享，不级联删媒体文件）
      // - sort: 展示顺序，插入时取 max+1
      case 50:
        await db.execute('''
          CREATE TABLE IF NOT EXISTS character_images (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            characterId INTEGER NOT NULL,
            mediaId TEXT NOT NULL,
            sort INTEGER NOT NULL DEFAULT 0,
            createdAt INTEGER NOT NULL
          )
        ''');
        await _createIndexIfNotExists(
            db, 'idx_character_images_character', 'character_images', 'characterId');
        _log('迁移 v49 → v50: 新建 character_images 表（角色图集）');
        break;

      // ========== 版本 51：清理死表与遗留媒体来源 ==========
      // chat_scenes（v10）/ prompt_history（v22）/ prompt_tag_history（v28）
      // 建表后业务代码从未读写（模型与仓储均已移除），属死表，统一 DROP。
      // 唯一索引随表删除，无需单独处理。
      case 51:
        await db.execute('DROP TABLE IF EXISTS chat_scenes');
        await db.execute('DROP TABLE IF EXISTS prompt_history');
        await db.execute('DROP TABLE IF EXISTS prompt_tag_history');
        // text2img / image_to_video 回源端点已随 ComfyUI 后端下线，
        // 存量记录归一为 local_upload（不可回源语义），与 MediaSource
        // 枚举瘦身配套（api_service_wrapper 的两个 fetch 方法已删）。
        await db.execute(
          "UPDATE media_items SET source = 'local_upload' "
          "WHERE source IN ('text2img', 'image_to_video')",
        );
        _log('迁移 v50 → v51: 清理死表 chat_scenes/prompt_history/prompt_tag_history'
            '，media_items 遗留来源归一为 local_upload');
        break;

      // ========== 版本 52：文字游戏 ==========
      // 每个游戏一行，剧情历史复用 chat_sessions/chat_messages（chat_session_id
      // 关联），设定结构化存 settings_json：
      // - sourceType: 'novel'（sourceNovelId 指向 bookshelf.id）| 'custom'
      // - status: 'active' | 'finished' | 'abandoned'
      // - 无 FK：删游戏时由 TextGameRepository 联动删会话（messages 经现有
      //   FK CASCADE 随之删除）；小说删除不删游戏（settings_json 已是快照）
      // - 幂等：CREATE TABLE IF NOT EXISTS + _createIndexIfNotExists
      case 52:
        await db.execute('''
          CREATE TABLE IF NOT EXISTS text_games (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            sourceType TEXT NOT NULL DEFAULT 'custom',
            sourceNovelId INTEGER,
            sourceNovelTitle TEXT,
            settingsJson TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'active',
            chatSessionId INTEGER NOT NULL,
            coverMediaId TEXT,
            lastPlayedAt INTEGER,
            createdAt INTEGER NOT NULL,
            updatedAt INTEGER NOT NULL
          )
        ''');
        await _createIndexIfNotExists(
            db, 'idx_text_games_session', 'text_games', 'chatSessionId');
        _log('迁移 v51 → v52: 新建 text_games 表（文字游戏）');
        break;

      // ========== 版本 53：角色卡共享 + 版本管理 ==========
      // 文字游戏改为绑定小说共享角色卡（不再拷贝进 settings_json）：
      // - characters 加 speechStyle（说话风格）/ currentState（近况演化层，
      //   写作与游戏共同维护，头像 avatarMediaId 既有列直接共享）
      // - character_revisions：角色卡版本表，快照式（每次修改后存整卡 JSON +
      //   来源 + 原因），回滚 = 写回快照并追加 rollback 版本，append-only
      case 53:
        await _addColumnIfNotExists(db, 'characters', 'speechStyle', 'TEXT');
        await _addColumnIfNotExists(db, 'characters', 'currentState', 'TEXT');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS character_revisions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            characterId INTEGER NOT NULL,
            snapshotJson TEXT NOT NULL,
            source TEXT NOT NULL,
            sourceRef TEXT,
            reason TEXT,
            createdAt INTEGER NOT NULL
          )
        ''');
        await _createIndexIfNotExists(db, 'idx_character_revisions_char',
            'character_revisions', 'characterId');
        _log('迁移 v52 → v53: characters 加 speechStyle/currentState 列，'
            '新建 character_revisions 表（角色卡版本管理）');
        break;

      // ========== 版本 54：生图后端收敛 ==========
      // 生图只保留 local_dream_embedded 嵌入式引擎：
      // - local_sd（端侧 sd.cpp FFI）/ local_dream（局域网设备宿主）两个
      //   后端连同各自链路（单文件下载/转换/设备配对）已从代码移除，其
      //   模型行不再可用，删除（磁盘模型文件保留不删，由用户自行清理）
      // - image_models 加 catalog_id 列：内置目录条目 id，供下载页判定
      //   "已添加"（替代原 name 字符串拼接匹配）
      case 54:
        await db.execute(
          "DELETE FROM image_models WHERE backend_type IN "
          "('local_sd', 'local_dream', 'comfyui')",
        );
        await _addColumnIfNotExists(db, 'image_models', 'catalog_id', 'TEXT');
        _log('迁移 v53 → v54: 删除已下线后端（local_sd/local_dream）的模型行，'
            'image_models 加 catalog_id 列');
        break;

      // ========== 版本 55：模型默认出图比例 ==========
      // SDXL 引擎在固定 1024 画布上按 aspect_ratio 合成重绘裁切，把比例
      // 作为模型级预设持久化（空 = 1:1）；Agent 未显式传 aspect_ratio 时
      // 由统一门面回退到该值。旧 default_width/height 像素列已无消费者，
      // 保留不删（不做表重建）。
      case 55:
        await _addColumnIfNotExists(
            db, 'image_models', 'default_aspect_ratio', 'TEXT');
        _log('迁移 v54 → v55: image_models 加 default_aspect_ratio 列');
        break;

      // ========== 版本 56：生图参数留痕（为「重新生成/抽卡」提供复现依据） ==========
      case 56:
        // genParams 存出图时的**生效参数** JSON（steps/cfg/negativePrompt/
        // aspectRatio；刻意不含 seed——用户不需要复现同一张图）。与已存在的
        // prompt 列、modelName 列合起来 = 「这张图怎么生成的」完整快照：
        // 模型预设被改/删后仍可按原参数重新生成。存量行为 null（读取方
        // 回退当前模型预设推导）。
        await _addColumnIfNotExists(db, 'media_items', 'genParams', 'TEXT');
        _log('迁移 v55 → v56: media_items 加 genParams 列（生图参数留痕）');
        break;

      // ========== 版本 57：媒体来源恢复双值（AI 生成 / 用户上传） ==========
      case 57:
        // v51 曾把全部来源归一为 local_upload（当时云回源刚下线、无法区分）。
        // v56 给 AI 生成图加了 genParams 留痕——它只有 AI 生成路径会写，
        // 以此为准把存量 AI 图归回 ai_generated；用户上传图保持不变。
        await db.execute(
            "UPDATE media_items SET source = 'ai_generated' "
            "WHERE genParams IS NOT NULL AND source = 'local_upload'");
        _log('迁移 v56 → v57: 按 genParams 把 AI 生成图归回 ai_generated 来源');
        break;

      // ========== 版本 58：番外撰写（bookshelf 行承载番外元数据） ==========
      case 58:
        // 番外 = 一条「不入书架」的 bookshelf 行（isSideStory=1，URL 为
        // custom://sidestory/<ts>），其章节就是 novel_chapters/chapter_cache
        // 里该番外 novelUrl 下的普通章节行——章节列表页/阅读器/AI 写章工具
        // 全部直接复用，且番外章节的重排/删除与主线天然隔离（各自 novelUrl）。
        // anchorNovelUrl/anchorChapterUrl 指向宿主章节，支持番外套番外
        // （anchorNovelUrl 可以是另一个番外的 URL）。书架/搜索/分类查询
        // 统一排除 isSideStory=1 的行。
        await _addColumnIfNotExists(
            db, 'bookshelf', 'isSideStory', 'INTEGER DEFAULT 0');
        await _addColumnIfNotExists(db, 'bookshelf', 'anchorNovelUrl', 'TEXT');
        await _addColumnIfNotExists(db, 'bookshelf', 'anchorChapterUrl', 'TEXT');
        _log('迁移 v57 → v58: bookshelf 加 isSideStory/anchorNovelUrl/'
            'anchorChapterUrl 三列（番外撰写）');
        break;

      // ========== 版本 59：划词标注 + 阅读书签（UI 2.0 P2） ==========
      case 59:
        // repair() 会重放全部迁移：若 reader_marks 在本次迁移前已存在，
        // 说明 v59 已迁移过，跳过旧 paragraph_annotations 搬运——
        // 否则用户删除过的旧笔记会被重新插入（旧表保留不删），编辑过的
        // 笔记还会因字段查重不匹配而重复。
        final marksExistedBefore = (await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name = 'reader_marks'",
        ))
            .isNotEmpty;
        // reader_marks：划线/想法/AI 批注三种文字级标注（kind 区分）。
        //   - selStart/selEnd 为 trim 后段落文本内的选区偏移；
        //     0/0 为旧数据哨兵 = 整段级（v44 paragraph_annotations 迁入）
        //   - selectedText 是选中文字快照：列表展示与高亮重放的真相源，
        //     偏移失配（章节内容被改写）时按 indexOf(selectedText) 兜底重放
        //   - chapterIndex 供书签·笔记列表按章排序与「第 N 章」展示
        await db.execute('''
        CREATE TABLE IF NOT EXISTS reader_marks (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novelUrl TEXT NOT NULL,
          chapterUrl TEXT NOT NULL,
          chapterIndex INTEGER NOT NULL DEFAULT 0,
          paragraphIndex INTEGER NOT NULL,
          selStart INTEGER NOT NULL DEFAULT 0,
          selEnd INTEGER NOT NULL DEFAULT 0,
          selectedText TEXT NOT NULL DEFAULT '',
          kind TEXT NOT NULL DEFAULT 'note',
          note TEXT NOT NULL DEFAULT '',
          createdAt INTEGER NOT NULL,
          updatedAt INTEGER NOT NULL
        )
      ''');
        await _createIndexIfNotExists(
            db, 'idx_reader_marks_chapter', 'reader_marks', 'chapterUrl');
        await _createIndexIfNotExists(
            db, 'idx_reader_marks_novel', 'reader_marks', 'novelUrl');

        // reader_bookmarks：阅读书签，按章 toggle（同章再加=更新锚点），
        // UNIQUE(novelUrl, chapterUrl) 一章一条；锚点三件（paragraphIndex
        // + ratio + chapterTitle）供列表点击直接定位到页。
        await db.execute('''
        CREATE TABLE IF NOT EXISTS reader_bookmarks (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          novelUrl TEXT NOT NULL,
          chapterUrl TEXT NOT NULL,
          chapterIndex INTEGER NOT NULL DEFAULT 0,
          paragraphIndex INTEGER NOT NULL DEFAULT 0,
          ratio REAL NOT NULL DEFAULT 0,
          chapterTitle TEXT NOT NULL DEFAULT '',
          createdAt INTEGER NOT NULL,
          UNIQUE(novelUrl, chapterUrl)
        )
      ''');

        if (marksExistedBefore) {
          _log('迁移 v58 → v59: reader_marks 已存在（已迁移/repair），'
              '跳过旧标注搬运');
          break;
        }
        // 旧段落标注（v44 整段级）搬入 reader_marks：kind='note'、整段哨兵
        // （selStart=selEnd=0）。仅首次 v58→v59 迁移时执行；repair 重放时
        // 由上方 marksExistedBefore 短路，避免已删旧笔记复活。
        // 表可能不存在（v44 之前起的存量库跳过建表），先查 sqlite_master。
        final legacyTable = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' "
          "AND name = 'paragraph_annotations'",
        );
        if (legacyTable.isEmpty) {
          _log('迁移 v58 → v59: 无 paragraph_annotations 表（v44 前存量库），'
              '跳过旧标注搬运');
          break;
        }
        final legacy = await db.query('paragraph_annotations');
        for (final row in legacy) {
          final String chapterUrl = row['chapterUrl'] as String;
          final int paragraphIndex = row['paragraphIndex'] as int;
          final int createdAt = row['createdAt'] as int;
          final String note = row['content'] as String? ?? '';
          final String selectedText = row['paragraphPreview'] as String? ?? '';
          final dup = await db.query(
            'reader_marks',
            where: 'chapterUrl = ? AND paragraphIndex = ? AND kind = ? '
                'AND selectedText = ? AND note = ?',
            whereArgs: [chapterUrl, paragraphIndex, 'note', selectedText, note],
            limit: 1,
          );
          if (dup.isNotEmpty) continue;
          // 章序号尽力回填（novel_chapters 查不到时落 0，仅影响排序展示）
          final chapterRow = await db.query(
            'novel_chapters',
            columns: ['chapterIndex'],
            where: 'chapterUrl = ?',
            whereArgs: [chapterUrl],
            limit: 1,
          );
          await db.insert('reader_marks', {
            'novelUrl': row['novelUrl'],
            'chapterUrl': chapterUrl,
            'chapterIndex': chapterRow.isEmpty
                ? 0
                : (chapterRow.first['chapterIndex'] as int? ?? 0),
            'paragraphIndex': paragraphIndex,
            'selStart': 0,
            'selEnd': 0,
            'selectedText': selectedText,
            'kind': 'note',
            'note': note,
            'createdAt': createdAt,
            'updatedAt': row['updatedAt'] as int? ?? createdAt,
          });
        }
        _log('迁移 v58 → v59: 创建 reader_marks/reader_bookmarks 表'
            '（划词标注+阅读书签），迁入旧段落标注 ${legacy.length} 条');
        break;
    }
  }

  // ========== 辅助方法 ==========

  /// 修复数据库：重新执行 v1→currentVersion 所有迁移
  ///
  /// 目标是非破坏性补齐缺失的表/列/索引。适用于数据库损坏、缺少表或列的
  /// 修复场景。旧版本中 v32/v35 的 DROP 重建与 v59 的旧标注搬运均已加
  /// 结构/状态守卫：当前 schema 已就位时直接跳过，不会清空聊天记录/人物
  /// 关系，也不会让已删除的旧笔记复活（2026-12-23 审计修复）。
  /// 例外：v51 会 DROP 死表（chat_scenes/prompt_history/prompt_tag_history）
  /// 并归一 media_items 遗留来源；v54 删除已下线生图后端行——重复执行无
  /// 业务数据副作用。
  static Future<void> repair(Database db) async {
    _log('开始数据库修复（检查并补全缺失的表/列/索引）...');
    await upgrade(db, 1, currentVersion);
    _log('数据库修复完成');
  }

  /// 安全添加列（如果不存在）
  static Future<void> _addColumnIfNotExists(
      DatabaseExecutor db, String table, String column, String type) async {
    _assertSafeIdentifier(table, role: 'table');
    _assertSafeIdentifier(column, role: 'column');
    try {
      final columns = await db.rawQuery("PRAGMA table_info($table)");
      final hasColumn = columns.any((c) => c['name'] == column);
      if (!hasColumn) {
        await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
      }
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '添加列失败: $table.$column - $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['migration', 'add_column', 'failed'],
      );
      rethrow;
    }
  }

  /// 安全创建索引（如果不存在）
  ///
  /// [columnExpr] 是索引的列表达式，直接拼入 `ON table(...)`：
  /// - 单列：`'scenarioId'`（向后兼容旧调用）
  /// - 复合列：`'scenarioId, updatedAt DESC'`（不带外层括号，模板会加）
  static Future<void> _createIndexIfNotExists(
      DatabaseExecutor db, String indexName, String table, String columnExpr) async {
    _assertSafeIdentifier(indexName, role: 'indexName');
    _assertSafeIdentifier(table, role: 'table');
    try {
      final indexes = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='index' AND name = ?",
          [indexName]);
      if (indexes.isEmpty) {
        await db.execute(
            'CREATE INDEX IF NOT EXISTS $indexName ON $table($columnExpr)');
      }
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '创建索引失败: $indexName on $table.$columnExpr - $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['migration', 'create_index', 'failed'],
      );
      rethrow;
    }
  }

  /// 安全重命名字段（如果旧字段存在且新字段不存在）
  ///
  /// SQLite 不支持直接重命名列，使用重建表的方式实现。
  /// 重建时通过 `PRAGMA table_info` 还原每列的类型 / NOT NULL / 默认值 /
  /// 主键约束，避免旧实现只取列名导致约束丢失（PRIMARY KEY、NOT NULL、
  /// UNIQUE、DEFAULT 全部丢失，重建后的表是"裸列"）。
  static Future<void> _renameColumnIfExists(
    DatabaseExecutor db,
    String table,
    String oldColumn,
    String newColumn,
    String newColumnType,
  ) async {
    _assertSafeIdentifier(table, role: 'table');
    _assertSafeIdentifier(oldColumn, role: 'oldColumn');
    _assertSafeIdentifier(newColumn, role: 'newColumn');
    try {
      // 检查旧字段是否存在，新字段是否不存在
      final tableInfo = await db.rawQuery("PRAGMA table_info($table)");
      final hasOldColumn = tableInfo.any((c) => c['name'] == oldColumn);
      final hasNewColumn = tableInfo.any((c) => c['name'] == newColumn);

      if (!hasOldColumn || hasNewColumn) return;

      // 还原每列的完整定义（列名 + 类型 + 约束），其中目标列替换为新名/新类型。
      final newColumnDefs = <String>[];
      for (final col in tableInfo) {
        final name = col['name'] as String;
        if (name == oldColumn) {
          newColumnDefs.add(_buildColumnDef(newColumn, newColumnType));
        } else {
          newColumnDefs.add(_buildColumnDef(
            name,
            _reconstructColumnDef(col),
          ));
        }
      }

      // 旧列名顺序用于 INSERT ... SELECT * 的列对齐
      final oldColumnList =
          tableInfo.map((c) => c['name'] as String).join(', ');

      await db.execute('''
        CREATE TABLE ${table}_new (
          ${newColumnDefs.join(',\n          ')}
        )
      ''');

      await db.execute('''
        INSERT INTO ${table}_new ($oldColumnList)
        SELECT $oldColumnList FROM $table
      ''');

      await db.execute('DROP TABLE $table');
      await db.execute('ALTER TABLE ${table}_new RENAME TO $table');

      _log('数据库迁移: 重命名 $table.$oldColumn → $newColumn');
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '重命名字段失败: $table.$oldColumn → $newColumn - $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.database,
        tags: ['migration', 'rename_column', 'failed'],
      );
      rethrow;
    }
  }

  /// 从 `PRAGMA table_info` 单行还原列定义字符串（类型 + 约束）。
  ///
  /// `PRAGMA table_info` 每行含 cid/name/type/notnull/dflt_value/pk。
  /// 注意：UNIQUE / 外键等表级约束不在 table_info 中，重建表会丢失它们，
  /// 因此本方法仅还原 PRIMARY KEY / NOT NULL / DEFAULT —— 对内部迁移
  /// 够用；涉及复杂约束的表不应走列重命名路径。
  static String _reconstructColumnDef(Map<String, Object?> col) {
    final type = (col['type'] as String?)?.trim();
    final typePart = (type == null || type.isEmpty) ? '' : type;
    final notNull = (col['notnull'] as int?) == 1;
    final dflt = col['dflt_value'] as String?;
    final pk = (col['pk'] as int?) ?? 0;

    final parts = <String>[typePart];
    if (pk > 0) parts.add('PRIMARY KEY AUTOINCREMENT');
    if (notNull) parts.add('NOT NULL');
    if (dflt != null) parts.add('DEFAULT $dflt');

    // parts[0] 可能是空串（无类型列），过滤后 join
    final def = parts.where((s) => s.isNotEmpty).join(' ');
    return def.isEmpty ? '' : def;
  }

  /// 拼接 "列名 列定义"，空定义时仅返回列名。
  static String _buildColumnDef(String name, String def) {
    return def.isEmpty ? name : '$name $def';
  }

  /// 校验 SQL 标识符（表名/列名/索引名）安全 — 只允许字母、数字、下划线，
  /// 且必须以字母或下划线开头。SQLite 标识符本身不支持包含特殊字符，
  /// 通过此函数可在静态分析时拒绝非法拼接，防止把用户输入拼到 DDL。
  static void _assertSafeIdentifier(String name, {String role = 'identifier'}) {
    final ok = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name);
    if (!ok) {
      throw ArgumentError.value(
          name, role, 'SQL identifier 包含非法字符（仅允许字母/数字/下划线）');
    }
  }

  /// 记录日志（统一使用 LoggerService）
  static void _log(String message) {
    try {
      LoggerService.instance.i(
        message,
        category: LogCategory.database,
        tags: ['migration'],
      );
    } catch (_) {
      // LoggerService 未初始化时静默忽略
    }
  }
}
