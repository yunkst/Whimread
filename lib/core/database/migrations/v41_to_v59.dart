import 'package:sqflite/sqflite.dart';
import 'migration_helpers.dart';

/// 执行 v41 → v59 的数据库迁移步骤。
Future<void> migrateV41ToV59(DatabaseExecutor db, int version) async {
  switch (version) {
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
      await createIndexIfNotExists(
          db, 'idx_image_models_sort', 'image_models', 'sort_order');
      await createIndexIfNotExists(
          db, 'idx_image_models_enabled', 'image_models', 'is_enabled');
      logMigration('迁移 v40 → v41: 新建 image_models 表（本地生图模型管理）');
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
      await addColumnIfNotExists(
          db, 'image_models', 'negative_prompt', 'TEXT NOT NULL DEFAULT \'\'');
      await addColumnIfNotExists(
          db, 'image_models', 'status', 'TEXT NOT NULL DEFAULT \'ready\'');
      await addColumnIfNotExists(
          db, 'image_models', 'progress', 'INTEGER NOT NULL DEFAULT 0');
      await addColumnIfNotExists(
          db, 'image_models', 'source_url', 'TEXT NOT NULL DEFAULT \'\'');
      await addColumnIfNotExists(
          db, 'image_models', 'source_page_url', 'TEXT NOT NULL DEFAULT \'\'');
      await addColumnIfNotExists(
          db, 'image_models', 'page_snapshot', 'TEXT NOT NULL DEFAULT \'\'');
      await addColumnIfNotExists(
          db, 'image_models', 'error_message', 'TEXT NOT NULL DEFAULT \'\'');
      logMigration('迁移 v41 → v42: image_models 加生命周期/负向预设/来源快照 7 列');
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
      logMigration('迁移 v42 → v43: 重建 novels 视图覆盖 bookshelf 所有列');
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
      await createIndexIfNotExists(db, 'idx_paragraph_annotations_chapter',
          'paragraph_annotations', 'chapterUrl');
      logMigration('迁移 v43 → v44: 创建 paragraph_annotations 表（段落标注）');
      break;

    // ========== 版本 45：站点显示名 ==========
    // site_scripts 加 display_name 列：网站自身的名字（如「起点中文网」），
    // 由提取 Agent 在 save_script 时从页面（logo/标题/品牌文案）推断填写。
    // 书架页按站点拆分的 Tab 优先显示该名字，未填写时回退 host。
    // 空串 = 未填写；仅存名字，不参与脚本匹配/去重（键仍是 domain）。
    case 45:
      await addColumnIfNotExists(
          db, 'site_scripts', 'display_name', 'TEXT NOT NULL DEFAULT \'\'');
      logMigration('迁移 v44 → v45: site_scripts 加 display_name 列（站点显示名）');
      break;

    // ========== 版本 46：脚本创作模式 ==========
    // site_scripts 加 preferred_mode 列：脚本创作/验证时的浏览器展示模式
    // （1=桌面、2=手机、0=未设置）。执行时按此模式准备 Headless WebView，
    // 避免用户切换桌面/手机模式后，脚本在另一种 DOM 上跑失效。
    // 0 = 老脚本未记录，执行时回退当前全局模式。
    case 46:
      await addColumnIfNotExists(
          db, 'site_scripts', 'preferred_mode', 'INTEGER NOT NULL DEFAULT 0');
      logMigration('迁移 v45 → v46: site_scripts 加 preferred_mode 列（脚本创作模式）');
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
      await addColumnIfNotExists(
          db, 'site_scripts', 'source', "TEXT NOT NULL DEFAULT 'local'");
      await addColumnIfNotExists(db, 'site_scripts', 'remote_id', 'TEXT');
      await addColumnIfNotExists(
          db, 'site_scripts', 'remote_version', 'INTEGER NOT NULL DEFAULT 0');
      await addColumnIfNotExists(db, 'site_scripts', 'sha256', 'TEXT');
      await addColumnIfNotExists(
          db, 'site_scripts', 'shared', 'INTEGER NOT NULL DEFAULT 0');
      await addColumnIfNotExists(
          db, 'site_scripts', 'last_synced_at', 'INTEGER NOT NULL DEFAULT 0');
      await addColumnIfNotExists(
          db, 'site_scripts', 'enabled', 'INTEGER NOT NULL DEFAULT 1');
      await createIndexIfNotExists(
          db, 'idx_site_scripts_remote_id', 'site_scripts', 'remote_id');
      await createIndexIfNotExists(
          db, 'idx_site_scripts_source', 'site_scripts', 'source');
      logMigration('迁移 v46 → v47: site_scripts 加来源/共享/启用列（脚本共享）');
      break;

    // ========== 版本 48：Local Dream 远程设备生图 ==========
    // image_models 加远程设备列（backend_type='local_dream' 用）：
    // - remote_host: 设备地址（如 192.168.31.76，不含 scheme 与端口；
    //   控制端口 8808 / 生成端口 8081 为 Local Dream 协议常量）
    // - remote_model_id: 设备上的模型 id（对应 /models 返回的 id，
    //   如 illustrious_v16），/select 与 /generate 均以它为准
    case 48:
      await addColumnIfNotExists(
          db, 'image_models', 'remote_host', "TEXT NOT NULL DEFAULT ''");
      await addColumnIfNotExists(
          db, 'image_models', 'remote_model_id', "TEXT NOT NULL DEFAULT ''");
      logMigration('迁移 v47 → v48: image_models 加远程设备列（Local Dream 生图）');
      break;

    // ========== 版本 49：章内阅读位置锚点 ==========
    // bookshelf 加 lastReadAnchor（JSON TEXT），存「章节 URL + 章内段落
    // 序号 + 段内比例」，重开同一章时恢复到上次阅读位置。
    // 像素偏移会随字号/窗口尺寸/拼接内容漂移，故存语义锚点。
    case 49:
      await addColumnIfNotExists(db, 'bookshelf', 'lastReadAnchor', 'TEXT');
      logMigration('迁移 v48 → v49: bookshelf 加 lastReadAnchor 列（章内阅读位置）');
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
      await createIndexIfNotExists(db, 'idx_character_images_character',
          'character_images', 'characterId');
      logMigration('迁移 v49 → v50: 新建 character_images 表（角色图集）');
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
      logMigration(
          '迁移 v50 → v51: 清理死表 chat_scenes/prompt_history/prompt_tag_history'
          '，media_items 遗留来源归一为 local_upload');
      break;

    // ========== 版本 52：文字游戏 ==========
    // 每个游戏一行，剧情历史复用 chat_sessions/chat_messages（chat_session_id
    // 关联），设定结构化存 settings_json：
    // - sourceType: 'novel'（sourceNovelId 指向 bookshelf.id）| 'custom'
    // - status: 'active' | 'finished' | 'abandoned'
    // - 无 FK：删游戏时由 TextGameRepository 联动删会话（messages 经现有
    //   FK CASCADE 随之删除）；小说删除不删游戏（settings_json 已是快照）
    // - 幂等：CREATE TABLE IF NOT EXISTS + createIndexIfNotExists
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
      await createIndexIfNotExists(
          db, 'idx_text_games_session', 'text_games', 'chatSessionId');
      logMigration('迁移 v51 → v52: 新建 text_games 表（文字游戏）');
      break;

    // ========== 版本 53：角色卡共享 + 版本管理 ==========
    // 文字游戏改为绑定小说共享角色卡（不再拷贝进 settings_json）：
    // - characters 加 speechStyle（说话风格）/ currentState（近况演化层，
    //   写作与游戏共同维护，头像 avatarMediaId 既有列直接共享）
    // - character_revisions：角色卡版本表，快照式（每次修改后存整卡 JSON +
    //   来源 + 原因），回滚 = 写回快照并追加 rollback 版本，append-only
    case 53:
      await addColumnIfNotExists(db, 'characters', 'speechStyle', 'TEXT');
      await addColumnIfNotExists(db, 'characters', 'currentState', 'TEXT');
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
      await createIndexIfNotExists(db, 'idx_character_revisions_char',
          'character_revisions', 'characterId');
      logMigration('迁移 v52 → v53: characters 加 speechStyle/currentState 列，'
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
      await addColumnIfNotExists(db, 'image_models', 'catalog_id', 'TEXT');
      logMigration('迁移 v53 → v54: 删除已下线后端（local_sd/local_dream）的模型行，'
          'image_models 加 catalog_id 列');
      break;

    // ========== 版本 55：模型默认出图比例 ==========
    // SDXL 引擎在固定 1024 画布上按 aspect_ratio 合成重绘裁切，把比例
    // 作为模型级预设持久化（空 = 1:1）；Agent 未显式传 aspect_ratio 时
    // 由统一门面回退到该值。旧 default_width/height 像素列已无消费者，
    // 保留不删（不做表重建）。
    case 55:
      await addColumnIfNotExists(
          db, 'image_models', 'default_aspect_ratio', 'TEXT');
      logMigration('迁移 v54 → v55: image_models 加 default_aspect_ratio 列');
      break;

    // ========== 版本 56：生图参数留痕（为「重新生成/抽卡」提供复现依据） ==========
    case 56:
      // genParams 存出图时的**生效参数** JSON（steps/cfg/negativePrompt/
      // aspectRatio；刻意不含 seed——用户不需要复现同一张图）。与已存在的
      // prompt 列、modelName 列合起来 = 「这张图怎么生成的」完整快照：
      // 模型预设被改/删后仍可按原参数重新生成。存量行为 null（读取方
      // 回退当前模型预设推导）。
      await addColumnIfNotExists(db, 'media_items', 'genParams', 'TEXT');
      logMigration('迁移 v55 → v56: media_items 加 genParams 列（生图参数留痕）');
      break;

    // ========== 版本 57：媒体来源恢复双值（AI 生成 / 用户上传） ==========
    case 57:
      // v51 曾把全部来源归一为 local_upload（当时云回源刚下线、无法区分）。
      // v56 给 AI 生成图加了 genParams 留痕——它只有 AI 生成路径会写，
      // 以此为准把存量 AI 图归回 ai_generated；用户上传图保持不变。
      await db.execute("UPDATE media_items SET source = 'ai_generated' "
          "WHERE genParams IS NOT NULL AND source = 'local_upload'");
      logMigration('迁移 v56 → v57: 按 genParams 把 AI 生成图归回 ai_generated 来源');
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
      await addColumnIfNotExists(
          db, 'bookshelf', 'isSideStory', 'INTEGER DEFAULT 0');
      await addColumnIfNotExists(db, 'bookshelf', 'anchorNovelUrl', 'TEXT');
      await addColumnIfNotExists(db, 'bookshelf', 'anchorChapterUrl', 'TEXT');
      logMigration('迁移 v57 → v58: bookshelf 加 isSideStory/anchorNovelUrl/'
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
      await createIndexIfNotExists(
          db, 'idx_reader_marks_chapter', 'reader_marks', 'chapterUrl');
      await createIndexIfNotExists(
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
        logMigration('迁移 v58 → v59: reader_marks 已存在（已迁移/repair），'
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
        logMigration('迁移 v58 → v59: 无 paragraph_annotations 表（v44 前存量库），'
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
      logMigration('迁移 v58 → v59: 创建 reader_marks/reader_bookmarks 表'
          '（划词标注+阅读书签），迁入旧段落标注 ${legacy.length} 条');
      break;
  }
}
