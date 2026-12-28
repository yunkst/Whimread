import 'package:sqflite/sqflite.dart';
import 'migration_helpers.dart';

/// 执行 v2 → v20 的数据库迁移步骤。
Future<void> migrateV2ToV20(DatabaseExecutor db, int version) async {
  switch (version) {
    // ========== 版本 2：用户插入章节标记 ==========
    case 2:
      await addColumnIfNotExists(
          db, 'novel_chapters', 'isUserInserted', 'INTEGER DEFAULT 0');
      await addColumnIfNotExists(db, 'novel_chapters', 'insertedAt', 'INTEGER');
      break;

    // ========== 版本 3：背景设定字段（v1 已包含，此迁移安全跳过）==========
    case 3:
      await addColumnIfNotExists(db, 'bookshelf', 'backgroundSetting', 'TEXT');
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
      // 必须用 ALTER TABLE 显式补列（已有表走 addColumnIfNotExists 分支）
      await addColumnIfNotExists(db, 'characters', 'updatedAt', 'INTEGER');
      break;

    // ========== 版本 5：提示词字段 ==========
    case 5:
      await addColumnIfNotExists(db, 'characters', 'facePrompts', 'TEXT');
      await addColumnIfNotExists(db, 'characters', 'bodyPrompts', 'TEXT');
      break;

    // ========== 版本 6：缓存图片URL ==========
    case 6:
      await addColumnIfNotExists(db, 'characters', 'cachedImageUrl', 'TEXT');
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
      final hasTaskId = tableInfo.any((column) => column['name'] == 'task_id');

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
        logMigration('数据库 v8: 重新创建 scene_illustrations 表，添加 task_id 字段');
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
      await addColumnIfNotExists(db, 'novel_chapters', 'readAt', 'INTEGER');
      break;

    // ========== 版本 12：角色别名字段 ==========
    case 12:
      await addColumnIfNotExists(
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
      await addColumnIfNotExists(
          db, 'bookshelf', 'aiAccompanimentEnabled', 'INTEGER DEFAULT 0');
      await addColumnIfNotExists(
          db, 'bookshelf', 'aiInfoNotificationEnabled', 'INTEGER DEFAULT 0');
      break;

    // ========== 版本 15：章节伴读标记 ==========
    case 15:
      await addColumnIfNotExists(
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
      final existingLinks =
          await db.rawQuery('SELECT COUNT(*) as count FROM novel_bookshelves');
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
      await addColumnIfNotExists(db, 'characters', 'facePrompts', 'TEXT');
      await addColumnIfNotExists(db, 'characters', 'bodyPrompts', 'TEXT');
      await addColumnIfNotExists(db, 'characters', 'cachedImageUrl', 'TEXT');
      break;

    // ========== 版本 18：AI伴读标记字段标准化 ==========
    case 18:
      await addColumnIfNotExists(
          db, 'chapter_cache', 'isAccompanied', 'INTEGER DEFAULT 0');
      await addColumnIfNotExists(
          db, 'novel_chapters', 'isAccompanied', 'INTEGER DEFAULT 0');
      break;

    // ========== 版本 19：字段重命名 ai_accompanied → isAccompanied ==========
    case 19:
      await renameColumnIfExists(
        db,
        'chapter_cache',
        'ai_accompanied',
        'isAccompanied',
        'INTEGER DEFAULT 0',
      );
      await renameColumnIfExists(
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
  }
}
