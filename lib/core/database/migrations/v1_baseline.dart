import 'package:sqflite/sqflite.dart';
import 'migration_helpers.dart';

/// 创建 v1 基础表
///
/// 仅创建最早版本的核心字段，不含后续迁移添加的字段。
/// 创建完成后由调用方通过 `DatabaseMigrations.upgrade` 继续升级到最新版本。
Future<void> createV1BaselineTables(Database db) async {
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

  logMigration('v1 基础表创建完成');
}
