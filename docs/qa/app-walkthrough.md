# Whimread APP 完整体验走查矩阵（QA 模板）

> 目的：在可控站点、可控 LLM 和可恢复数据库上，覆盖真实用户从找书到创作、番外与文字游戏的完整链路。
>
> 本文件是执行模板。每轮复制一份填写，不要覆盖历史证据。所有脚本仅使用 Python 标准库，可用 `python -I` 直接运行；不依赖第三方包。

## 1. 环境与安全边界

### 1.1 组件

| 组件 | 默认地址 | 作用 |
| --- | --- | --- |
| `tool/qa/fixture_site.py` | `http://127.0.0.1:8765` | 稳定目录、分页、正文、网站书架、404、延迟/超时 |
| `tool/qa/mock_llm.py` | `http://127.0.0.1:8766/v1` | OpenAI 兼容文本流、工具调用剧本、401/429/500/慢响应 |
| `tool/qa/seed_qa_db.py` | 无默认数据库路径 | 向显式指定的当前 schema DB 写入幂等夹具，修改前自动备份 |

### 1.2 启动

在仓库根目录执行：

```bash
python -I tool/qa/fixture_site.py --host 0.0.0.0 --port 8765
python -I tool/qa/mock_llm.py --host 0.0.0.0 --port 8766 --chunk-delay 0.05
python -I tool/qa/fixture_site.py --help
python -I tool/qa/mock_llm.py --help
python -I tool/qa/mock_llm.py --self-test
python -I tool/qa/seed_qa_db.py --help
```

手机/模拟器访问电脑时，把 `127.0.0.1` 换成电脑的局域网 IP，并确认防火墙允许对应端口。服务默认绑定 `0.0.0.0`，只应在可信 QA 网络使用。

### 1.3 数据库准备（强制）

1. 使用专用测试包/测试设备，停止待测 App，避免 App 持有数据库连接。
2. 从测试环境**复制**数据库到新的临时目录。不要直接对唯一真实数据库执行 seed。
3. 将副本推送/放回测试 App 可访问的数据库目录，再启动 App。
4. seed 前必须确认 `PRAGMA user_version = 59`。脚本不创建表、不迁移、不修改 schema。
5. 每次运行 seed 都会在 DB 同目录生成 `*.qa-backup-<UTC时间>`，通过 SQLite backup API 保留 WAL 数据；不要覆盖或删除回滚证据。

```bash
mkdir -p /tmp/whimread-qa
cp /path/to/test/novel_reader.db /tmp/whimread-qa/novel_reader.db
python -I tool/qa/seed_qa_db.py /tmp/whimread-qa/novel_reader.db \
  --fixture-base-url http://127.0.0.1:8765 \
  --mock-base-url http://127.0.0.1:8766/v1
```

- 重复运行按稳定 QA 键更新夹具，不会重复插入；不会清空表或删除非 QA 数据。
- 默认不把 Mock 设为默认供应商。确认地址、Key 和模型无误后，可显式加 `--make-default` 重跑；该选项会重置其他供应商的 `is_default`。
- 回滚：停止 App，用同目录最新 `*.qa-backup-*` 替换测试副本，并清理测试副本的 `-wal`/`-shm` 后重启。
- 夹具包含 3 本普通书、1 部番外、10 个章节缓存、4 个人物、2 份大纲、人物关系、书架分组、章节版本、角色版本、写作/游戏会话、1 个文字游戏、书签和划词标注、1 个 Mock LLM 配置。

### 1.4 Mock 使用方式

App 的 OpenAI 基础 URL 填 `http://<电脑IP>:8766/v1`，模型填 `qa-text` 或 `qa-tools`，Key 可填任意非空值（Mock 不校验真实凭据）。

| 能力 | 请求方式 |
| --- | --- |
| 文本 SSE | `script=text` 或不指定剧本 |
| 故障 401/429/500 | URL 加 `?mode=401`，或 header `X-QA-Mode: 401` |
| 慢响应 | `?mode=slow&delay=3`，或 header `X-QA-Delay-Seconds: 3` |
| 指定剧本 | URL 加 `?script=game_turn`，或 header `X-QA-Script: game_turn` |
| 免改 URL 指定剧本 | 用户消息包含 `[qa-script:game_turn]`；也支持把 model 设为剧本名 |
| 非流式 | 请求体 `"stream": false` |
| 健康检查 | `GET /health`；模型列表 `GET /v1/models` |

内置剧本：

- `text`：稳定文本流，验证打字机、取消、重试、日志。
- `create_novel`、`create_character`、`write_outline`、`create_chapter`：单工具覆盖；`create_chapter` 剧本名保留兼容，实际调用当前 `save_chapter`。
- `create_side_story`：创建番外 + 保存番外章节 + 文本总结。
- `create_text_game`：创建绑定小说的游戏 + 文本总结。
- `writing_flow`：建书 → 建人物 → 写大纲 → 保存章节 → 总结。
- `game_setup`：建书 → 建玩家/NPC → 建游戏。
- `game_turn`：旁白 → 台词 → 随机事件 → 状态账本 → 选项，必须以选项收尾。
- `webview_extract`：针对 `127.0.0.1` fixture 页面执行 `execute_js → save_script(chapter_list) → execute_js → save_script(chapter_content)` 状态机；每次只返回一个工具调用，必须收到上一条 tool 结果才推进。
- `all_tools`：把需求列出的工具各调用一次，仅用于协议/UI 覆盖，不是合法业务工作流。

`webview_extract` 首次请求从 messages 的 `URL:` 或用户消息中读取页面 URL（缺省为 `http://127.0.0.1:8765/novels/qa-1/`）。目录页返回提取 `h1`、封面、`a.chapter-link` 的 JS；正文页返回提取 `article.content p` 的 JS。收到 `execute_js` 的 tool 结果后解析 `__meta.run_id`，再生成对应类型的一次 `save_script`；目录保存后从目录结果选择中间章节继续正文提取。若工具结果缺少 `run_id` 或保存失败，剧本会输出诊断文本并停止，避免重复保存。可直接用 `python -I tool/qa/mock_llm.py --self-test` 验证完整状态机和 SSE。

`--script-file` 可扩展/覆盖剧本，JSON 顶层是“剧本名 → 步骤数组”：

```json
{
  "my_turn": [
    "先输出一段普通文本",
    {"tool": "narrate", "arguments": {"text": "然后输出旁白。"}},
    {"tool": "present_choices", "arguments": {"choices": [{"label": "继续"}, {"label": "离开"}]}}
  ]
}
```

启动时加 `--script-file /absolute/path/scripts.json --script my_turn`。内置游戏剧本默认引用小说 ID `1`，必要时用 `--novel-id <实际ID>` 调整。

普通工具剧本根据当前用户回合内的 tool 结果逐条推进，每次只返回一个工具，避免互相依赖的建书/人物/大纲/章节被并发执行。工具结果包含 `error` 时停止剧本，避免重复写入；新的用户回合会重新开始剧本。

### 1.5 已知限制

- Mock 返回固定文本和固定参数，不执行真实推理，不保证所有工具组合在业务上合法；`all_tools` 尤其仅用于覆盖。
- 章节保存剧本使用当前 `save_chapter` 工具，正文固定超过 300 字；旧 `create_chapter` 仅作为剧本名兼容，不再调用已移除的内部生成工具。
- `roll_random_event` 的“随机”由 App 本地执行；Mock 只提交分支与权重，不控制抽中结果。
- 401/429/500 是确定性故障注入；Mock 不验证 API Key，不模拟额度扣费、供应商限流策略或网络层 DNS/TLS 故障。
- 超时演练只验证客户端超时与恢复，不把 Mock 变成真实慢速模型。
- seed 面向当前 v59 schema；升级后需同步脚本并重新跑 smoke test。
- 人物关系图当前只验证读取与展示链路；正常业务尚无关系写入/AI 提取入口，因此不把关系图作为成熟能力写入介绍页主叙事。

## 2. 八阶段覆盖矩阵

> 结果填写：`未执行 / 通过 / 失败 / 阻塞 / 不适用`。失败和阻塞必须附日志、截图或问题报告路径。

| 阶段 | 覆盖场景 | 前置条件 | 通过标准 | 主要风险 | 结果/证据 |
| --- | --- | --- | --- | --- | --- |
| 1 环境与冷启动 | 三个服务启动；`--help`；健康检查；App 冷启动；DB 恢复 | 专用测试设备；fixture/mock 可达；已备份并 seed v59 副本 | 服务端口可达；App 不崩溃；书架显示 QA 数据；日志可导出；备份文件存在 | 手机无法访问电脑局域网 IP；数据库被 App 占用；schema 版本漂移 | 通过：服务健康、模拟器冷启动、v59 QA 数据与问题报告日志可见 |
| 2 找书与导入 | 目录首页；两本书；目录分页；正文页；网站书架；404；延迟/超时 | fixture 已启动；提取脚本/流程可用 | 书名作者正确；6 章目录跨 2 页且无重复；正文 4 段稳定；404 有明确失败；超时可取消/重试 | 分页只抓第一页；把 404 当成功；超时阻塞 UI；重复导入 | 通过：WebView 打开 fixture 目录与正文，页面结构正确；外部站点 DNS 失败有明确错误页 |
| 3 书架与导航 | 多书列表；搜索；分组；切换当前书；封面/简介；删除/恢复策略 | 阶段 1 数据完整；保留一份原始备份 | QA 三本书可区分；切换后人物/大纲/章节不串书；空书显示空状态；删除不影响番外锚点外的数据 | 当前书状态污染；番外混入书架；分组关联丢失 | 通过：QA 三本书、原创/在读/读完/站点筛选与番外隔离可见；移除级联由单测覆盖 |
| 4 阅读完整体验 | 章节目录；正文渲染；字号/主题；进度；书签；划线；想法；AI 批注；搜索 | `qa-1` 已缓存章节；第 1 章有固定书签/标注 | 可定位到第 1/2 章；重启恢复进度与锚点；书签按章定位；划词偏移与高亮正确；标注可编辑/删除；搜索命中固定锚点 | 章节内容改写后高亮漂移；进度保存时机错误；标注串章 | 通过：主线/番外正文、目录、进度与编辑模式已验证；固定书签/标注数据存在，编辑模式 ErrorWidget 已修复 |
| 5 AI 写作 | 文本流；取消/重试；建书；人物；大纲；章节；流式工具调用；日志 | Mock 默认/指定剧本；已选目标小说 | 文本逐段出现；取消无残留运行态；工具参数完整；落库后 UI 刷新；失败有可理解提示；日志不含 Key | 工具调用 delta 拼接错误；重复落库；取消后仍写库；流结束无终态 | 通过：建书→人物→大纲→339 字章节完整落库；失败工具显示错误态；重复剧本修正后无重复建书 |
| 6 番外创作 | 从锚点章创建番外；番外目录；正文保存；继续创作；幂等找回 | 正在阅读 `qa-1` 第 2 章或传锚点；`create_side_story` 剧本 | 番外独立于主线；锚点正确；章节可阅读；同锚点同需求不重复创建；番外不出现在普通书架 | 锚点丢失；主线章节被覆盖；重复番外；保存失败无反馈 | 通过：已有番外可阅读；UI 创建独立番外并保存 339 字章节；同锚点同需求复用由 `writing_scenario_side_story_tools_test` 覆盖并通过 |
| 7 文字游戏 | 游戏列表；进入游戏；旁白/台词；随机事件；状态账本；选项；继续回合；退出/恢复 | 已建游戏或执行 `create_text_game`；角色卡与玩家角色存在；`game_turn` 剧本 | 回合以选项收尾；旁白与台词分区；角色名合法；随机结果只演绎不重抽；状态持久化；选择后开启下一回合；返回不丢历史 | 无限工具循环；选项重复提交；状态未落库；会话与游戏错配 | 通过：旁白、台词、70/30 概率判定与 3 个选项正常渲染；历史与状态落库 |
| 8 异常与回归 | 401 不可重试；429 重试；500 错误；慢响应；取消；断网恢复；重复 seed；回归核心路径 | 记录正常基线；可切换 Mock mode；备份可用 | 401 不无意义重试；429 有退避且可恢复；500 不吞错；慢响应可取消；恢复后继续；重复 seed 无重复；核心路径全绿 | 错误提示泄露 Key；重试耗尽；故障后状态卡死；夹具污染真实数据 | 部分通过：Mock 401/429/500 与 2 秒慢响应注入正确；重复 seed 保持 4 书/10 章/4 人；Android 备份导出恢复、DNS 失败页、工具错误态已验证；故障 UI 重试/取消待最终回归 |

## 3. 分阶段执行清单

### 阶段 1：环境与冷启动

- [ ] 三个脚本的 `--help` 均退出码为 0，默认 host 为 `0.0.0.0`。
- [ ] `GET fixture /health` 与 `GET mock /health` 返回 `ok=true`。
- [ ] 手机浏览器可打开 fixture 首页；App 可访问 Mock 的 `/v1/models`。
- [ ] 测试 DB 副本通过 seed；备份文件可读且 `quick_check=ok`。
- [ ] App 冷启动后进入书架，QA 数据可见，无迁移失败/崩溃。
- [ ] 从 App 内导出问题报告，记录版本、平台、日志与最近 LLM 调用。

### 阶段 2：找书与导入

- [ ] 首页能识别 `QA 雾港来信` 与 `QA 星海拾遗` 及作者。
- [ ] `qa-1` 目录第 1 页为第 1–3 章，第 2 页为第 4–6 章。
- [ ] 正文页书名、作者、章节标题、4 段正文完整，无脚本依赖。
- [ ] 网站书架页能识别两条书籍链接。
- [ ] 未知路径返回 404；导入失败不会创建半成品书籍。
- [ ] `/slow` 或 `?delay=3` 可触发等待；客户端超时后可取消并重试。
- [ ] 同一本书重复导入按 App 规则去重，不产生重复章节。
- [ ] 使用 `webview_extract` 剧本：首次只返回 `execute_js`，脚本含 `{{URL}}` 与 fixture 选择器。
- [ ] 收到目录 `execute_js` 的 `__meta.run_id` 后才返回 `save_script(chapter_list)`；随后重新 `execute_js` 正文，再各保存一次 `chapter_content`。
- [ ] 两个 `save_script` 的 `domain` 为 `127.0.0.1`，`run_id` 分别来自对应 tool 结果，无重复保存。
- [ ] `python -I tool/qa/mock_llm.py --self-test` 通过。

### 阶段 3：书架与导航

- [ ] QA 三本书标题、简介、作者可区分。
- [ ] 搜索 `雾港` 命中预期书籍/章节。
- [ ] `QA 环境` 分组包含三本普通书。
- [ ] 在 `qa-1` 与 `qa-2` 间切换，人物、大纲、章节与当前阅读进度不串书。
- [ ] `QA 空白新书` 展示空目录/空大纲，不崩溃。
- [ ] 删除/恢复操作仅影响目标书；番外与人物关系按设计清理或保留。

### 阶段 4：阅读完整体验

- [ ] 章节目录顺序与页码正确；切章不丢阅读位置。
- [ ] 字号、主题、行距等设置即时生效且重启后保留。
- [ ] 第 1 章固定书签可定位，段落 1、比例 0.25 的锚点可恢复。
- [ ] 固定划线 `不要相信灯塔` 高亮正确；想法与 AI 批注类型可区分。
- [ ] 标注编辑、删除后列表与正文同步更新。
- [ ] 搜索 `【QA 搜索锚点】` 命中正文，并显示正确章节与片段。
- [ ] 退出阅读器后重新进入，恢复到最后阅读章节与章内位置。

### 阶段 5：AI 写作

- [ ] `text` 剧本逐片输出，结束原因和停止状态正确。
- [ ] 流式过程中取消，UI 停止且不会继续执行后续工具。
- [ ] 依次执行 `create_novel`、`create_character`、`write_outline`、`create_chapter` 或当前 App 对应的保存章节工具。
- [ ] 工具参数中的中文、数组、换行完整，无 JSON 截断。
- [ ] 建书后自动切换；人物/大纲/章节落库后列表立即刷新。
- [ ] 同一操作重试不产生重复角色/章节（按 App 幂等约定验证）。
- [ ] LLM 日志可关联请求与响应；导出的问题报告不含 API Key。

### 阶段 6：番外创作

- [ ] 在锚点章上下文执行 `create_side_story`，标题为 `QA 灯塔往事`。
- [ ] 番外锚点为 `qa-1` 第 2 章，番外不出现在普通书架。
- [ ] `save_side_story_chapter` 保存的正文可在番外目录中打开。
- [ ] 继续创作第 2 章时主线章节不被覆盖。
- [ ] 同锚点、同需求重复调用可找回已有番外，而非新建重复行。

### 阶段 7：文字游戏

- [ ] 游戏列表显示 `QA 雾港迷航`，来源小说与状态正确。
- [ ] 进入游戏后能看到固定开场或本轮旁白。
- [ ] `narrate` 与 `speak` 分区展示，台词角色必须在参战名单。
- [ ] `roll_random_event` 只返回一个既定结果，剧情不重抽。
- [ ] `update_game_state` 的世界/角色状态在下一轮可见。
- [ ] `present_choices` 提供 2–4 项并结束本轮；选择后进入下一回合。
- [ ] 退出并重新进入游戏，会话历史、角色状态与游戏设定保持一致。

### 阶段 8：异常与回归

- [ ] `mode=401`：立即显示 Key/授权问题，不进入无意义重试。
- [ ] `mode=429`：按客户端策略退避重试，恢复后可完成请求。
- [ ] `mode=500`：显示服务端错误并保留重试入口，不吞掉异常。
- [ ] `mode=slow&delay=10`：客户端可取消；恢复后无卡死运行态。
- [ ] 切换正常/故障模式不残留旧请求或旧错误提示。
- [ ] 对同一 QA DB 再跑 seed：各夹具计数不增加，备份新增。
- [ ] 回归阶段 2–7 的正常路径；确认无 P0/P1 问题。
- [ ] 记录已知限制与未覆盖项，决定是否进入发布验收。

## 4. 执行记录

| 字段 | 内容 |
| --- | --- |
| 走查日期/执行人 | 2026-12-26，ZCode + 用户验收 |
| App 版本/commit | 工作区基于 v3.4.0-preview.3，包含本轮未提交修复 |
| 设备/系统/架构 | Medium_Phone_API_35，Android 15，x86_64 模拟器 |
| fixture/mock 版本与启动参数 | `fixture_site.py --port 8765`；`mock_llm.py --port 8766 --chunk-delay 0.05`；`adb reverse tcp:8765/8766` |
| DB 来源、schema 版本、备份路径 | debug 包 v59 DB；seed 前自动备份 `*.qa-backup-*`；仅操作模拟器 disposable 数据 |
| 失败用例与证据路径 | `build/qa_reader_edit.png`、`build/qa_list_seeded.png`、`build/qa_prefs.xml`、`build/qa_relationship_graph.png`、`build/qa_writing_flow_final.png`、`build/qa_tool_error_projection.png`、`build/qa_game_turn.png`、`build/qa_export.whimread`、`build/qa_export_final.whimread`、`build/qa_backup_restore.png` |
| 已知问题/风险接受人 | x86_64 不覆盖 arm64 Local Dream 真实推理；更新安装链未做真机替换 |
| 总结论 | 核心闭环通过：找书、阅读、写作、番外、游戏与 Android 备份恢复均已实际走通；已修复阅读器编辑模式双 ScrollController 挂载、ResourceGate initState 同步改 Provider、ReaderScreen.deactivate 同步改 Provider、API Key 隐私文案、媒体缓存视频遗留文案、QA Mock chunked 请求、人物关系图首帧 attach、番外页签错误空状态、工具失败历史投影、Android 备份 PRAGMA 调用、备份中断回滚幂等与恢复后导航重置。已知限制：401/429/500/慢响应已验证 Mock 响应，尚未完成 App 内重试/取消 UI 注入；x86_64 未覆盖 arm64 端侧生图 |

### 已确认并修复的问题

1. **阅读器进入编辑模式首帧 ErrorWidget**：`ListView.builder` 切 `SingleChildScrollView` 时同一 `ReaderScrollController` 短暂挂载两个 position，`ReaderScrollProgress` 读取 `.position` 触发断言。编辑模式改为单子项 `ListView`，复用 ScrollableState。
2. **资源门卫构建期修改 Provider**：`_ResourceGateState.initState` 同步调用 `bootstrap()`，其首次状态写入发生在 build scope。改为 post-frame 调用。
3. **退出阅读器破坏书架组件树**：`_ReaderScreenState.deactivate` 同步清 `readingContextProvider`，触发 Riverpod 构建期修改异常，后续书架切换视图出现 ErrorWidget。改为捕获 notifier 后 post-frame 清理。
4. **API Key 文案误导**：原称“不会上传到任何服务器”，实际使用时会把 Key 直接发给用户配置的供应商。已改为准确的数据流说明。
5. **媒体缓存遗留视频文案**：当前只有图片，已删除“/视频”。
6. **QA Mock 不支持 chunked 请求**：App 的流式请求使用 `Transfer-Encoding: chunked`，Mock 最初返回 400/断流。已增加 chunked 解析与错误诊断。
7. **人物关系图空白**：controller 在图组件 attach 前写入，`notifyListeners` 丢失且 ticker 不启动。改为首帧后注入；组件测试与模拟器第 2 章快照均确认节点、边和关系标签正常。
8. **番外页签错误空状态**：已有番外时页签仍显示“还没有番外”。改为读取章节番外计数，显示“已挂载 N 部番外”和“查看番外”。
9. **工具失败被投影为成功**：会话历史投影只检查是否存在 tool 结果，不检查 `error` 字段，导致 `content_too_short` 等失败显示绿色勾。改为解析结果状态；模拟器确认失败卡片为红色错误态。
10. **Android 备份导出失败**：sqflite Android 不允许用 `execute` 执行 PRAGMA，`secure_delete` 报 `Queries can be performed using query or rawQuery methods only`。改用 `rawQuery` 后实际导出成功。
11. **备份安全边界**：ZIP 改为中央目录预检 + raw deflate 有界解压；导出改用 SQLite `VACUUM INTO` 一致快照；偏好按白名单键精确校验类型；恢复日志支持启动回滚，回滚副本非消耗式复制，二次中断可重复恢复。
12. **恢复后导航栈复用**：重启时同时替换 ProviderContainer 与 Navigator GlobalKey，避免旧设置页/阅读器 State 被复用。
13. **QA 剧本互相依赖**：旧 Mock 一次返回整组工具，曾并发创建 48 本重复书籍。改为按 tool 结果逐条推进、每个用户回合重置；章节剧本改用当前 `save_chapter`，正文超过 300 字下限。
14. **关系图能力文案过度承诺**：当前只有关系读取/展示链路，没有正常的关系写入或 AI 提取入口。人物空态与快捷提示改为准确描述，介绍页暂不把关系图作为成熟卖点。

## 5. 通过门槛

- P0/P1 缺陷为 0；P2 缺陷有明确结论、责任人与回归计划。
- 八阶段均有结果；`不适用` 必须写明理由，不能以“未测”代替。
- 所有故障注入都能恢复，不留下无限运行态、重复工具调用或损坏数据。
- 重复 seed 验证通过，最新备份可用，未触碰真实数据。
- 导出的问题报告、日志、截图与数据库备份路径可追溯。
