import 'package:sqflite/sqflite.dart';
import 'migration_helpers.dart';

/// 执行 v21 → v40 的数据库迁移步骤。
Future<void> migrateV21ToV40(DatabaseExecutor db, int version) async {
  switch (version) {
    // ========== 版本 21：性能优化索引 ==========
    case 21:
      await createIndexIfNotExists(
          db, 'idx_chapter_cache_chapter_url', 'chapter_cache', 'chapterUrl');
      await createIndexIfNotExists(
          db, 'idx_chapter_cache_novel_url', 'chapter_cache', 'novelUrl');
      await createIndexIfNotExists(
          db, 'idx_novel_chapters_novel_url', 'novel_chapters', 'novelUrl');
      await createIndexIfNotExists(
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
      await createIndexIfNotExists(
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
      await createIndexIfNotExists(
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
      await createIndexIfNotExists(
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
      await createIndexIfNotExists(
          db, 'idx_site_scripts_domain', 'site_scripts', 'domain');
      break;

    // ========== 版本 26：prompt_history 关联标签快照 ==========
    case 26:
      await addColumnIfNotExists(db, 'prompt_history', 'tag_group_ids', 'TEXT');
      logMigration('迁移 v25 → v26: 添加 prompt_history.tag_group_ids 列');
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
      await createIndexIfNotExists(
          db, 'idx_agent_memory_scenario', 'agent_memory', 'scenario_id');
      logMigration('迁移 v26 → v27: 创建 agent_memory 表');
      break;

    // ========== 版本 28：prompt_tags 加 reason 列 + prompt_tag_history 表 ==========
    case 28:
      await addColumnIfNotExists(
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
      await createIndexIfNotExists(
          db, 'idx_tag_history_tag_id', 'prompt_tag_history', 'tag_id');
      logMigration(
          '迁移 v27 → v28: prompt_tags 加 reason 列 + 创建 prompt_tag_history 表');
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
      await createIndexIfNotExists(
          db, 'idx_llm_configs_sort', 'llm_configs', 'sort_order');
      logMigration('迁移 v28 → v29: 创建 llm_configs 表');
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
      await createIndexIfNotExists(db, 'idx_chapter_versions_chapter_url',
          'chapter_versions', 'chapterUrl');
      await createIndexIfNotExists(db, 'idx_chapter_versions_created_at',
          'chapter_versions', 'createdAt');
      logMigration('迁移 v29 → v30: 创建 chapter_versions 表');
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
      await createIndexIfNotExists(db, 'idx_chat_sessions_scenario_updated',
          'chat_sessions', 'scenarioId');
      // sessions 按 (scenarioId, updatedAt DESC) 列出，建复合索引
      await createIndexIfNotExists(
          db,
          'idx_chat_sessions_scenario_updated_desc',
          'chat_sessions',
          'scenarioId, updatedAt DESC');
      await createIndexIfNotExists(
          db, 'idx_chat_messages_session', 'chat_messages', 'sessionId');
      // messages 按 (sessionId, orderIndex ASC) 取出，建复合索引
      await createIndexIfNotExists(db, 'idx_chat_messages_session_order',
          'chat_messages', 'sessionId, orderIndex ASC');
      logMigration(
          '迁移 v30 → v31: 创建 chat_sessions + chat_messages 表（含外键 CASCADE）');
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
      // 这样幂等重跑 v1→v32 时，v31 的 createIndexIfNotExists 查到同名索引已存在而跳过，
      // 不会因表已无 orderIndex 列而报错。
      await createIndexIfNotExists(db, 'idx_chat_messages_session_order',
          'chat_messages', 'sessionId, agentMsgIndex ASC');
      logMigration('迁移 v31 → v32: 重建 chat_messages 表（存完整 agent message，旧消息清空）');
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
      await createIndexIfNotExists(
          db, 'idx_media_items_kind', 'media_items', 'kind');
      await createIndexIfNotExists(
          db, 'idx_media_items_last_access', 'media_items', 'lastAccessedAt');
      await addColumnIfNotExists(db, 'characters', 'avatarMediaId', 'TEXT');
      await db.execute('DROP TABLE IF EXISTS scene_illustrations');
      logMigration(
          '迁移 v33 → v34: 新建 media_items 表，characters 加 avatarMediaId 列，删除 scene_illustrations 死表');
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
      await addColumnIfNotExists(
          db, 'characters', 'firstAppearanceChapter', 'INTEGER');
      logMigration(
          '迁移 v34 → v35: 重建 character_relationships 为区间模型, characters 加 firstAppearanceChapter');
      break;

    // ========== 版本 36：小说封面媒体化 ==========
    // bookshelf 加 coverMediaId 列（小说封面迁移到 mediaId 体系）：
    //   - 存 create_images / create_image_to_video 返回的 mediaId
    //   - 由 set_novel_cover 工具写入，NovelCover 命中时走 MediaView 渲染
    // 旧 coverUrl 列保留不动（历史遗留，2026-07-08 爬虫移除后基本为 null）。
    case 36:
      await addColumnIfNotExists(db, 'bookshelf', 'coverMediaId', 'TEXT');
      logMigration('迁移 v35 → v36: bookshelf 加 coverMediaId 列');
      break;

    // ========== 版本 37：site_scripts 加 ocr 列（字体反爬 OCR 标记） ==========
    // ocr=1 表示该站点提取器需要 OCR 后处理（番茄小说等 PUA 字体反爬）。
    // 默认 0，所有现有提取器自动是非 OCR 模式，零破坏。
    // 由 save_script 落库时写入；HeadlessWebView service 读取决定是否走 OCR 还原。
    case 37:
      await addColumnIfNotExists(
          db, 'site_scripts', 'ocr', 'INTEGER NOT NULL DEFAULT 0');
      logMigration('迁移 v36 → v37: site_scripts 加 ocr 列');
      break;

    // ========== 版本 38：删除 webview 模型下载表 ==========
    // webview 浏览器不再支持下载模型到 /app/models，删除整张表。
    // 已有的 in-flight 任务一并清理（功能不可用，旧任务无意义保留）。
    case 38:
      await db.execute('DROP TABLE IF EXISTS model_download_tasks');
      logMigration('迁移 v37 → v38: 删除 model_download_tasks 表');
      break;

    // ========== 版本 39：site_scripts 拆 ocr 为两列 ==========
    // 番茄等字体反爬站点，目录页 title/chapter.title 是正常汉字（无 PUA），
    // 正文页 content 才有 PUA。单一 ocr 列被 save_script 分次保存时互相覆盖，
    // 导致 ChapterListService 对正常目录页白跑 OCR、或 ContentService 漏跑 OCR。
    // 拆成 chapter_list_ocr / chapter_content_ocr 两列，各自独立标记。
    // 旧 ocr 列保留不读不写（SQLite < 3.35 不支持 DROP COLUMN，Android < 12 风险）。
    case 39:
      await addColumnIfNotExists(
          db, 'site_scripts', 'chapter_list_ocr', 'INTEGER NOT NULL DEFAULT 0');
      await addColumnIfNotExists(db, 'site_scripts', 'chapter_content_ocr',
          'INTEGER NOT NULL DEFAULT 0');
      logMigration(
          '迁移 v38 → v39: site_scripts 加 chapter_list_ocr / chapter_content_ocr 两列');
      break;

    // ========== 版本 40：site_scripts 加 bookshelf_js 列（网站书架提取脚本槽） ==========
    // 在小说站"我的书架/收藏"页运行的第三个提取脚本槽：
    // 返回 {novels:[{title,url}]}，url 为该站小说目录页路径，
    // 供「导入网站书架」跳转/批量导入复用 chapter_list_js 链路。
    case 40:
      await addColumnIfNotExists(
          db, 'site_scripts', 'bookshelf_js', 'TEXT NOT NULL DEFAULT \'\'');
      logMigration('迁移 v39 → v40: site_scripts 加 bookshelf_js 列');
      break;
  }
}
