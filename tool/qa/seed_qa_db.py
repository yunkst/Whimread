#!/usr/bin/env python3
"""向显式指定的 Whimread SQLite 数据库写入可重复的 QA 夹具数据。

安全边界：
- 数据库路径必须作为位置参数显式传入，没有默认路径，也不会搜索真实数据。
- 写入前先做 SQLite online backup，再在单个事务内更新/插入夹具行。
- 只更新/插入带 QA 标记的稳定键数据；不会清空表，也不会删除非 QA 数据。
- 校验当前 schema（user_version=59）与必要表/列；不执行迁移，不修改 schema。
- 重复运行不会产生重复夹具。备份文件每次运行都会新建且不覆盖旧备份。

示例（请先复制待测 DB，勿直接指向正在运行 App 的数据库）：
  python -I tool/qa/seed_qa_db.py D:/tmp/qa/novel_reader.db \
      --fixture-base-url http://127.0.0.1:8765 --mock-base-url http://127.0.0.1:8766/v1
"""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit


CURRENT_SCHEMA_VERSION = 59
BASE_TIME_MS = 1767225600000  # 2026-01-01T00:00:00Z，固定值保证幂等
QA_MARK = "【QA 固定夹具】"

REQUIRED_COLUMNS: dict[str, set[str]] = {
    "bookshelf": {"id", "title", "author", "url", "addedAt", "isSideStory", "anchorNovelUrl", "anchorChapterUrl"},
    "novel_chapters": {"id", "novelUrl", "chapterUrl", "title", "chapterIndex", "isUserInserted"},
    "chapter_cache": {"id", "novelUrl", "chapterUrl", "title", "content", "chapterIndex", "cachedAt"},
    "characters": {"id", "novelUrl", "name", "createdAt", "aliases", "firstAppearanceChapter", "speechStyle", "currentState"},
    "outlines": {"id", "novel_url", "title", "content", "created_at", "updated_at"},
    "bookshelves": {"id", "name", "created_at"},
    "novel_bookshelves": {"id", "novel_url", "bookshelf_id", "created_at"},
    "character_relationships": {"id", "source_character_id", "target_character_id", "relation_type", "start_chapter", "novel_url", "created_at"},
    "chat_sessions": {"id", "scenarioId", "title", "createdAt", "updatedAt"},
    "chat_messages": {"id", "sessionId", "role", "content", "timestamp", "agentMsgIndex"},
    "text_games": {"id", "title", "sourceType", "sourceNovelId", "sourceNovelTitle", "settingsJson", "status", "chatSessionId", "createdAt", "updatedAt"},
    "reader_marks": {"id", "novelUrl", "chapterUrl", "chapterIndex", "paragraphIndex", "selStart", "selEnd", "selectedText", "kind", "note", "createdAt", "updatedAt"},
    "reader_bookmarks": {"id", "novelUrl", "chapterUrl", "chapterIndex", "paragraphIndex", "ratio", "chapterTitle", "createdAt"},
    "llm_configs": {"id", "name", "api_url", "api_key", "model", "is_default", "sort_order", "created_at", "updated_at"},
    "chapter_versions": {"id", "chapterUrl", "content", "source", "createdAt", "contentLength"},
    "character_revisions": {"id", "characterId", "snapshotJson", "source", "sourceRef", "reason", "createdAt"},
}


def validate_base_url(value: str, option: str) -> str:
    parsed = urlsplit(value)
    if parsed.scheme not in ("http", "https") or not parsed.netloc or parsed.query or parsed.fragment:
        raise ValueError(f"{option} 必须是无 query/fragment 的 HTTP(S) URL")
    return value.rstrip("/")


def open_readonly(path: Path) -> sqlite3.Connection:
    return sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=10)


def inspect_schema(path: Path) -> sqlite3.Connection:
    if not path.exists() or not path.is_file():
        raise ValueError(f"数据库文件不存在或不是普通文件：{path}")
    if path.stat().st_size == 0:
        raise ValueError("数据库文件为空；请先用 App 或测试初始化当前 schema")
    connection = open_readonly(path)
    try:
        version = int(connection.execute("PRAGMA user_version").fetchone()[0])
        if version != CURRENT_SCHEMA_VERSION:
            raise ValueError(f"schema 版本不匹配：数据库 v{version}，脚本要求 v{CURRENT_SCHEMA_VERSION}；请先用 App 升级数据库")
        tables = {row[0] for row in connection.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        missing_tables = sorted(set(REQUIRED_COLUMNS) - tables)
        if missing_tables:
            raise ValueError("缺少必要表：" + ", ".join(missing_tables))
        for table, required in REQUIRED_COLUMNS.items():
            columns = {row[1] for row in connection.execute(f'PRAGMA table_info("{table}")')}
            missing = sorted(required - columns)
            if missing:
                raise ValueError(f"表 {table} 缺少列：" + ", ".join(missing))
        integrity = connection.execute("PRAGMA quick_check").fetchone()[0]
        if integrity != "ok":
            raise ValueError(f"SQLite quick_check 未通过：{integrity}")
        return connection
    except Exception:
        connection.close()
        raise


def backup_database(source_path: Path) -> Path:
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    backup_path = source_path.with_name(source_path.name + f".qa-backup-{timestamp}")
    source = open_readonly(source_path)
    destination = sqlite3.connect(backup_path)
    try:
        source.backup(destination)
        result = destination.execute("PRAGMA quick_check").fetchone()[0]
        if result != "ok":
            raise RuntimeError(f"备份校验失败：{result}")
    except Exception:
        destination.close()
        backup_path.unlink(missing_ok=True)
        raise
    finally:
        source.close()
        destination.close()
    return backup_path


def table_columns(connection: sqlite3.Connection, table: str) -> set[str]:
    return {row[1] for row in connection.execute(f'PRAGMA table_info("{table}")')}


def upsert(connection: sqlite3.Connection, table: str, keys: dict[str, Any], values: dict[str, Any]) -> int:
    """按稳定键查找；存在则更新，不存在则插入。表名仅来自本脚本常量。"""
    available = table_columns(connection, table)
    row = {**keys, **values}
    row = {key: value for key, value in row.items() if key in available}
    missing_keys = set(keys) - set(row)
    if missing_keys:
        raise RuntimeError(f"{table} 缺少稳定键列：{sorted(missing_keys)}")
    where = " AND ".join(f'"{key}" = ?' for key in keys)
    found = connection.execute(f'SELECT id FROM "{table}" WHERE {where} LIMIT 1', tuple(keys.values())).fetchone()
    if found:
        updates = {key: value for key, value in row.items() if key not in keys and key != "id"}
        if updates:
            assignments = ", ".join(f'"{key}" = ?' for key in updates)
            connection.execute(f'UPDATE "{table}" SET {assignments} WHERE "id" = ?', (*updates.values(), found[0]))
        return int(found[0])
    columns = list(row)
    placeholders = ", ".join("?" for _ in columns)
    cursor = connection.execute(
        f'INSERT INTO "{table}" ({", ".join(chr(34) + key + chr(34) for key in columns)}) VALUES ({placeholders})',
        tuple(row[key] for key in columns),
    )
    return int(cursor.lastrowid)


def chapter_content(book_title: str, number: int, title: str) -> str:
    return (
        f"{QA_MARK}《{book_title}》第 {number} 章「{title}」。\n\n"
        "雾港的钟声在雨夜响起。林舟拆开那封没有署名的信，纸上只有一句：不要相信灯塔。\n\n"
        "旧码头的铜钥匙冰凉。沈砚站在灯下，确认信纸边缘的蓝色火漆来自十年前失踪的救援船。\n\n"
        "【QA 搜索锚点】灯塔底层藏着一份旧档案，每个名字都与雾港有关。\n\n"
        "雨渐渐停了。林舟把信收进内袋，决定在下一个岔路口做出自己的选择。"
    )


def seed(connection: sqlite3.Connection, fixture_base: str, mock_base: str, make_default: bool) -> dict[str, int]:
    connection.execute("PRAGMA foreign_keys = ON")
    connection.execute("BEGIN IMMEDIATE")
    try:
        books = [
            ("qa-1", "QA 雾港来信", "夹具作者", "用于目录分页、章节抓取、搜索与阅读器走查。", [
                "雾港的钟声", "旧码头", "灯塔守卫", "雨夜追踪", "海底档案", "黎明回信",
            ]),
            ("qa-2", "QA 星海拾遗", "星海记录员", "两章节短篇，用于多书选择与章节序号验证。", [
                "漂流瓶", "无名行星",
            ]),
            ("qa-3", "QA 空白新书", "原创", "空目录与空大纲，用于验证新建书籍的空状态。", []),
        ]
        book_ids: dict[str, int] = {}
        chapter_rows: list[tuple[str, int, str, str]] = []
        for offset, (slug, title, author, description, chapters) in enumerate(books):
            url = f"{fixture_base}/novels/{slug}/"
            book_ids[slug] = upsert(connection, "bookshelf", {"url": url}, {
                "title": title, "author": author, "coverUrl": None,
                "description": f"{QA_MARK}{description}",
                "backgroundSetting": f"{QA_MARK}现代都市悬疑；故事发生在多雾的海港城市。",
                "addedAt": BASE_TIME_MS + offset,
                "lastReadChapter": 1 if chapters else 0,
                "lastReadTime": BASE_TIME_MS + 86400000 if chapters else None,
                "lastReadAnchor": json.dumps({"chapterUrl": f"{url}chapter/1", "paragraphIndex": 1, "ratio": 0.25}, ensure_ascii=False) if chapters else None,
                "aiAccompanimentEnabled": 1 if slug == "qa-1" else 0,
                "aiInfoNotificationEnabled": 0, "isSideStory": 0,
                "anchorNovelUrl": None, "anchorChapterUrl": None,
            })
            for index, chapter_title in enumerate(chapters, 1):
                chapter_url = f"{url}chapter/{index}"
                content = chapter_content(title, index, chapter_title)
                upsert(connection, "novel_chapters", {"novelUrl": url, "chapterUrl": chapter_url}, {
                    "title": f"第 {index} 章 {chapter_title}", "chapterIndex": index - 1,
                    "isUserInserted": 0, "insertedAt": None, "readAt": BASE_TIME_MS + index if index <= 2 else None,
                    "isAccompanied": 1 if index == 1 else 0,
                })
                upsert(connection, "chapter_cache", {"chapterUrl": chapter_url}, {
                    "novelUrl": url, "title": f"第 {index} 章 {chapter_title}", "content": content,
                    "chapterIndex": index - 1, "cachedAt": BASE_TIME_MS + index, "isAccompanied": 1 if index == 1 else 0,
                })
                chapter_rows.append((url, index, chapter_url, content))
                upsert(connection, "chapter_versions", {"chapterUrl": chapter_url, "createdAt": BASE_TIME_MS + index}, {
                    "content": content, "source": "seed", "contentLength": len(content),
                })

        main_url = f"{fixture_base}/novels/qa-1/"
        main_anchor = f"{main_url}chapter/2"
        side_url = "custom://sidestory/qa-lighthouse"
        side_title = "QA 灯塔往事"
        upsert(connection, "bookshelf", {"url": side_url}, {
            "title": side_title, "author": "原创", "description": f"{QA_MARK}挂载在 QA 雾港来信第 2 章下的番外。",
            "backgroundSetting": "十年前的海港救援事件。", "addedAt": BASE_TIME_MS + 100,
            "lastReadChapter": 1, "lastReadTime": BASE_TIME_MS + 200, "isSideStory": 1,
            "anchorNovelUrl": main_url, "anchorChapterUrl": main_anchor,
        })
        for index, title in enumerate(["守灯人", "蓝色火漆"], 1):
            chapter_url = f"{side_url}/chapter/{index}"
            content = chapter_content(side_title, index, title)
            upsert(connection, "novel_chapters", {"novelUrl": side_url, "chapterUrl": chapter_url}, {
                "title": title, "chapterIndex": index - 1, "isUserInserted": 0,
                "insertedAt": BASE_TIME_MS + index, "readAt": BASE_TIME_MS + index, "isAccompanied": 0,
            })
            upsert(connection, "chapter_cache", {"chapterUrl": chapter_url}, {
                "novelUrl": side_url, "title": title, "content": content,
                "chapterIndex": index - 1, "cachedAt": BASE_TIME_MS + index, "isAccompanied": 0,
            })

        characters = [
            ("qa-1", "QA 林舟", "男", 26, "档案修复师", "谨慎、好奇", ["小舟"], 0, "你是一名从外地回到雾港的档案修复师。", "持有匿名信与铜钥匙。"),
            ("qa-1", "QA 沈砚", "男", 34, "灯塔守卫", "沉默、可靠", ["老沈"], 1, "沈砚说话简短，习惯先观察再行动。", "守护灯塔，知道蓝色火漆的来历。"),
            ("qa-1", "QA 苏澜", "女", 29, "记者", "敏锐、直接", ["阿澜"], 2, "苏澜的提问总是单刀直入。", "正在调查十年前失踪的救援船。"),
            ("qa-2", "QA 星野", "女", 30, "星海记录员", "冷静、浪漫", [], 0, "星野习惯用诗意的比喻描述星图。", "发现无名行星的坐标。"),
        ]
        character_ids: dict[str, int] = {}
        for index, (slug, name, gender, age, occupation, personality, aliases, appearance, speech, state) in enumerate(characters):
            novel_url = f"{fixture_base}/novels/{slug}/"
            snapshot = {
                "name": name, "gender": gender, "age": age, "occupation": occupation,
                "personality": personality, "aliases": aliases, "speechStyle": speech, "currentState": state,
            }
            character_id = upsert(connection, "characters", {"novelUrl": novel_url, "name": name}, {
                "gender": gender, "age": age, "occupation": occupation, "personality": personality,
                "bodyType": "匀称", "clothingStyle": "深色外套", "appearanceFeatures": f"{QA_MARK}固定角色外观 {index + 1}",
                "backgroundStory": f"{QA_MARK}{state}", "facePrompts": "portrait, cinematic light",
                "bodyPrompts": "full body, raincoat", "cachedImageUrl": None, "createdAt": BASE_TIME_MS + index,
                "updatedAt": BASE_TIME_MS + index, "aliases": json.dumps(aliases, ensure_ascii=False),
                "firstAppearanceChapter": appearance, "speechStyle": speech, "currentState": state,
            })
            character_ids[name] = character_id
            upsert(connection, "character_revisions", {"characterId": character_id, "source": "seed", "sourceRef": "qa-v1"}, {
                "snapshotJson": json.dumps(snapshot, ensure_ascii=False), "reason": "QA 初始角色卡", "createdAt": BASE_TIME_MS + index,
            })

        for source, target, relation, strength, start in [
            ("QA 林舟", "QA 沈砚", "companion", 4, 1),
            ("QA 林舟", "QA 苏澜", "friend", 3, 2),
        ]:
            upsert(connection, "character_relationships", {
                "source_character_id": character_ids[source], "target_character_id": character_ids[target],
                "relation_type": relation, "start_chapter": start,
            }, {
                "strength": strength, "end_chapter": None, "description": f"{QA_MARK}固定人物关系",
                "novel_url": main_url, "created_at": BASE_TIME_MS + start, "updated_at": BASE_TIME_MS + start,
            })

        for slug, title in [("qa-1", "QA 雾港来信"), ("qa-2", "QA 星海拾遗")]:
            novel_url = f"{fixture_base}/novels/{slug}/"
            content = f"# {title}\n\n## 第一卷\n- 主角收到关键线索。\n- 在港口结盟。\n- 黎明前做出选择。\n\n{QA_MARK}大纲用于验证展示、编辑与局部替换。"
            upsert(connection, "outlines", {"novel_url": novel_url}, {
                "title": title, "content": content, "created_at": BASE_TIME_MS, "updated_at": BASE_TIME_MS + 10,
            })

        bookshelf_id = upsert(connection, "bookshelves", {"name": "QA 环境"}, {"created_at": BASE_TIME_MS, "sort_order": 90, "icon": "science", "color": 0xFF6750A4, "is_system": 0})
        for slug in ("qa-1", "qa-2", "qa-3"):
            upsert(connection, "novel_bookshelves", {"novel_url": f"{fixture_base}/novels/{slug}/", "bookshelf_id": bookshelf_id}, {"created_at": BASE_TIME_MS})

        writing_session = upsert(connection, "chat_sessions", {"scenarioId": "writing", "title": "QA 写作会话"}, {
            "createdAt": BASE_TIME_MS, "updatedAt": BASE_TIME_MS + 60,
            "currentNovelId": book_ids["qa-1"], "currentNovelTitle": "QA 雾港来信",
        })
        game_session = upsert(connection, "chat_sessions", {"scenarioId": "text_game", "title": "QA 雾港迷航"}, {
            "createdAt": BASE_TIME_MS + 50, "updatedAt": BASE_TIME_MS + 70,
            "currentNovelId": book_ids["qa-1"], "currentNovelTitle": "QA 雾港来信",
        })
        for session_id, messages in [
            (writing_session, [("user", "请为 QA 雾港来信创建人物并写大纲。"), ("assistant", "【QA Mock】已完成写作准备。")]),
            (game_session, [("user", "进入灯塔。"), ("assistant", "【QA Mock】你来到灯塔底层，发现一扇暗门。")]),
        ]:
            for index, (role, content) in enumerate(messages):
                upsert(connection, "chat_messages", {"sessionId": session_id, "agentMsgIndex": index}, {
                    "role": role, "content": content, "toolCallsJson": None, "toolCallId": None,
                    "timestamp": BASE_TIME_MS + index,
                })

        game_settings = {
            "worldview": f"{QA_MARK}多雾的旧海港，灯塔隐藏着十年前的救援档案。",
            "opening": "你在暴风雨中登上灯塔，手里的钥匙开始发烫。",
            "characterIds": [character_ids["QA 林舟"], character_ids["QA 沈砚"], character_ids["QA 苏澜"]],
            "playerCharacterId": character_ids["QA 林舟"],
            "coreExperience": "第二人称、沉浸悬疑、每回合一个关键抉择。",
            "rules": {"narrativeStyle": "悬疑、克制", "contentBoundary": "无", "choicesCount": 3, "imagePolicy": "manual"},
            "worldNotes": ["灯塔底层出现一道暗门"],
        }
        upsert(connection, "text_games", {"chatSessionId": game_session}, {
            "title": "QA 雾港迷航", "sourceType": "novel", "sourceNovelId": book_ids["qa-1"],
            "sourceNovelTitle": "QA 雾港来信", "settingsJson": json.dumps(game_settings, ensure_ascii=False),
            "status": "active", "coverMediaId": None, "lastPlayedAt": BASE_TIME_MS + 70,
            "createdAt": BASE_TIME_MS + 50, "updatedAt": BASE_TIME_MS + 70,
        })

        main_url, chapter_index, main_chapter_url, main_content = chapter_rows[0]
        paragraph = main_content.split("\n\n")[0]
        upsert(connection, "reader_marks", {
            "chapterUrl": main_chapter_url, "paragraphIndex": 0, "kind": "note", "selectedText": paragraph,
        }, {
            "novelUrl": main_url, "chapterIndex": chapter_index - 1, "selStart": 0, "selEnd": 0,
            "note": f"{QA_MARK}段落想法", "createdAt": BASE_TIME_MS + 80, "updatedAt": BASE_TIME_MS + 80,
        })
        selected = "不要相信灯塔"
        sel_start = main_content.index(selected)
        upsert(connection, "reader_marks", {
            "chapterUrl": main_chapter_url, "paragraphIndex": 0, "kind": "highlight", "selectedText": selected, "note": "",
        }, {
            "novelUrl": main_url, "chapterIndex": chapter_index - 1, "selStart": sel_start, "selEnd": sel_start + len(selected),
            "createdAt": BASE_TIME_MS + 81, "updatedAt": BASE_TIME_MS + 81,
        })
        upsert(connection, "reader_bookmarks", {"novelUrl": main_url, "chapterUrl": main_chapter_url}, {
            "chapterIndex": chapter_index - 1, "paragraphIndex": 1, "ratio": 0.25,
            "chapterTitle": "第 1 章 雾港的钟声", "createdAt": BASE_TIME_MS + 82,
        })

        llm_id = upsert(connection, "llm_configs", {"name": "QA 本地 Mock"}, {
            "api_url": mock_base, "api_key": "qa-not-a-secret", "model": "qa-text",
            "is_default": 0, "sort_order": 90, "created_at": BASE_TIME_MS, "updated_at": BASE_TIME_MS,
        })
        if make_default:
            connection.execute("UPDATE llm_configs SET is_default = 0")
            connection.execute("UPDATE llm_configs SET is_default = 1 WHERE id = ?", (llm_id,))

        connection.commit()
        return {
            "books": len(books) + 1, "chapters": len(chapter_rows) + 2,
            "characters": len(characters), "games": 1, "llm_config_id": llm_id,
        }
    except Exception:
        connection.rollback()
        raise


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="为显式指定的 Whimread SQLite DB 写入幂等 QA 夹具（自动备份）")
    parser.add_argument("database", type=Path, help="待写入的数据库文件；必须显式指定，无默认值")
    parser.add_argument("--fixture-base-url", default="http://127.0.0.1:8765", help="fixture_site 基础 URL（默认：http://127.0.0.1:8765）")
    parser.add_argument("--mock-base-url", default="http://127.0.0.1:8766/v1", help="mock_llm OpenAI 基础 URL（默认：http://127.0.0.1:8766/v1）")
    parser.add_argument("--make-default", action="store_true", help="把 QA Mock 设为默认供应商（会重置其他供应商的 is_default）")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    try:
        database = args.database.expanduser().resolve(strict=True)
        fixture_base = validate_base_url(args.fixture_base_url, "--fixture-base-url")
        mock_base = validate_base_url(args.mock_base_url, "--mock-base-url")
        inspect_schema(database).close()
        backup_path = backup_database(database)
        connection = sqlite3.connect(database, timeout=15)
        try:
            counts = seed(connection, fixture_base, mock_base, args.make_default)
        finally:
            connection.close()
    except (OSError, ValueError, sqlite3.Error, RuntimeError) as exc:
        print(f"seed_qa_db 失败：{exc}", file=sys.stderr)
        raise SystemExit(1) from exc
    print(f"数据库：{database}")
    print(f"备份：{backup_path}")
    print(f"QA 夹具：{counts['books']} 本书（含 1 部番外）、{counts['chapters']} 章、{counts['characters']} 人、{counts['games']} 个文字游戏")
    print(f"LLM 配置 ID：{counts['llm_config_id']}（默认关闭；确认无误后可加 --make-default 重跑）")


if __name__ == "__main__":
    main()
