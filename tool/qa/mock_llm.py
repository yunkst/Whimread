#!/usr/bin/env python3
"""Whimread APP 走查用 OpenAI 兼容 Mock LLM。

仅使用 Python 标准库。默认监听 0.0.0.0:8766。
- GET /v1/models：返回 qa-text / qa-tools。
- POST /v1/chat/completions：支持 stream=true 的 SSE 文本与 tool_calls delta，
  也支持 stream=false 的普通 JSON。
- 故障注入：query mode=401|429|500|slow，或请求头 X-QA-Mode。
  慢响应秒数：query delay=2 或 X-QA-Delay-Seconds: 2。
- 剧本：query script=game_turn、X-QA-Script: game_turn，或用户消息含
  [qa-script:game_turn]。也可把 model 设为某个剧本名。

内置剧本：text、create_novel、create_character、write_outline、create_chapter、
create_side_story、create_text_game、writing_flow、game_setup、game_turn、all_tools、
webview_extract（基于 messages 中 tool 结果的 execute_js/save_script 状态机）。
--script-file 可加载/覆盖 JSON 剧本，格式见 docs/qa/app-walkthrough.md。
--self-test 运行内置 webview_extract 状态机与 SSE smoke test，无需外部服务。
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urljoin, urlsplit


TEXT_RESPONSE = (
    "【QA Mock 文本流】雾港的雨停了。林舟把信收好，沿着灯火走向港口。"
    "这是一段可控的流式回复，用于验证打字机效果、取消、重试与日志记录。"
)
OUTLINE = "# QA 大纲\n\n## 第一卷：雾港来信\n- 林舟收到匿名信。\n- 与灯塔守卫沈砚结盟。\n- 在黎明前揭开旧档案。"
SIDE_STORY_TEXT = (
    "【QA 固定正文】沈砚还记得那个雨夜。灯塔第一次熄灭时，他听见有人敲响了底层的铁门。\n\n"
    "他把钥匙交给林舟，把守了十年的秘密交给黎明。海风穿过破损的玻璃，把旧档案里的纸页吹得沙沙作响。\n\n"
    "林舟没有立刻追问，只是沿着旋转楼梯向上走。每一级台阶都像一段被刻意遗忘的记忆，指引他们走向真相。\n\n"
    "灯塔顶层的风向标缓缓转向北方，远处的海面浮现出一艘船的轮廓。沈砚认出那是救援船失踪前最后的航线。\n\n"
    "他们沿着栈桥继续寻找，发现每扇舱门都刻着相同的潮汐标记。林舟把这些标记逐一记下，等待回到灯塔后对照。\n\n"
    "他们决定在黎明前核对旧档案，把每一个名字与船员的记录逐一比对。窗外的雨声渐渐变小，真相却越来越近。\n\n"
    "这一段固定正文用于验证章节保存、阅读、搜索与版本历史，长度超过当前保存工具的最低限制。"
)
DEFAULT_FIXTURE_URL = "http://127.0.0.1:8765/novels/qa-1/"
WEBVIEW_LIST_SCRIPT = """(async function() {
  const PAGE_URL = '{{URL}}';
  const absolute = (value) => new URL(value, PAGE_URL).href;
  const titleElement = document.querySelector('h1');
  const coverElement = document.querySelector('meta[property="og:image"]');
  const chapters = Array.from(document.querySelectorAll('a.chapter-link')).map((link) => ({
    title: (link.innerText || '').trim(),
    url: absolute(link.href),
  })).filter((chapter) => chapter.title && chapter.url);
  return JSON.stringify({
    title: (titleElement?.innerText || document.title || '').trim(),
    cover_url: coverElement?.content ? absolute(coverElement.content) : '',
    font_family: titleElement ? getComputedStyle(titleElement).fontFamily : '',
    chapters,
  });
})()"""
WEBVIEW_CONTENT_SCRIPT = """(async function() {
  const PAGE_URL = '{{URL}}';
  const titleElement = document.querySelector('h1');
  const article = document.querySelector('article.content');
  const paragraphs = Array.from(article?.querySelectorAll('p') || [])
    .map((paragraph) => (paragraph.innerText || '').trim())
    .filter(Boolean);
  return JSON.stringify({
    title: (titleElement?.innerText || document.title || '').trim(),
    content: paragraphs.join('\\n'),
    font_family: article ? getComputedStyle(article).fontFamily : '',
  });
})()"""


def tool(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    return {"tool": name, "arguments": arguments}


def builtin_scripts(novel_id: int) -> dict[str, list[Any]]:
    return {
        "text": [TEXT_RESPONSE],
        "create_novel": [
            tool("create_novel", {"title": "QA 新小说", "description": "由本地 Mock 创建的走查小说"}),
            "已调用 create_novel，可继续创建人物、大纲或章节。",
        ],
        "create_character": [
            tool("create_character", {
                "name": "QA 林舟", "gender": "男", "age": 26,
                "occupation": "档案修复师", "personality": "谨慎、好奇",
                "appearanceFeatures": "黑色短发，深灰风衣", "aliases": ["小舟"],
                "backgroundStory": "从外地回到雾港，寻找失踪父亲留下的线索。",
            }),
            "已调用 create_character，角色卡应出现在当前小说的人物列表。",
        ],
        "write_outline": [tool("write_outline", {"content": OUTLINE}), "已调用 write_outline。"],
        "create_chapter": [
            tool("save_chapter", {
                "position": 1, "title": "QA 第一章：雨夜来信", "content": SIDE_STORY_TEXT,
            }),
            "已调用 save_chapter（保留 create_chapter 剧本名以兼容旧命令）。",
        ],
        "create_side_story": [
            tool("create_side_story", {
                "title": "QA 灯塔往事", "requirement": "走查番外创建与正文保存",
                "anchorChapterPosition": 2,
            }),
            tool("save_side_story_chapter", {"position": 1, "title": "守灯人", "content": SIDE_STORY_TEXT}),
            "已创建 QA 灯塔往事，并保存第一章。",
        ],
        "create_text_game": [
            tool("create_text_game", {
                "title": "QA 雾港迷航", "source_novel_id": novel_id,
                "coreExperience": "第二人称、沉浸悬疑、每回合一个关键抉择。",
                "opening": "你在暴风雨中登上灯塔，手里的钥匙开始发烫。",
                "player_character_name": "QA 林舟",
                "character_names": ["QA 沈砚"], "choicesCount": 3,
                "imagePolicy": "manual", "narrativeStyle": "悬疑、克制",
            }),
            "已调用 create_text_game，请进入游戏验证回合流程。",
        ],
        "writing_flow": [
            tool("create_novel", {"title": "QA 写作流"}),
            tool("create_character", {"name": "QA 写作者", "occupation": "记录员"}),
            tool("write_outline", {"content": OUTLINE}),
            tool("save_chapter", {"position": 1, "title": "QA 写作流第一章", "content": SIDE_STORY_TEXT}),
            "写作流剧本执行完毕。",
        ],
        "game_setup": [
            tool("create_novel", {"title": "QA 游戏来源"}),
            tool("create_character", {"name": "QA 玩家", "gender": "未知", "occupation": "漂流者"}),
            tool("create_character", {"name": "QA 向导", "gender": "女", "occupation": "灯塔向导"}),
            tool("create_text_game", {
                "title": "QA 游戏创建", "source_novel_id": novel_id,
                "coreExperience": "快节奏探索，强调选择后果。",
                "opening": "你醒来时，飞船正停在一颗无名行星上。",
                "player_character_name": "QA 玩家", "character_names": ["QA 向导"],
                "imagePolicy": "manual",
            }),
            "游戏创建剧本执行完毕。",
        ],
        "game_turn": [
            tool("narrate", {"text": "灯塔的门在身后合拢。雨水顺着楼梯流下，墙上的航海图无风自动。 "}),
            tool("speak", {"character": "QA 沈砚", "text": "别碰那张图。它只在有人撒谎时才会动。"}),
            tool("roll_random_event", {"events": [
                {"label": "暗门开启", "weight": 70}, {"label": "机关触发", "weight": 30},
            ]}),
            tool("update_game_state", {"target": "world", "add_facts": ["灯塔底层出现一道暗门"], "reason": "检查航海图"}),
            tool("present_choices", {"choices": [
                {"label": "进入暗门", "hint": "可能发现旧档案"},
                {"label": "质问沈砚", "hint": "他的反应或许暴露秘密"},
                {"label": "烧掉航海图", "hint": "冒险终止异常"},
            ]}),
        ],
        "webview_extract": [],
        "all_tools": [
            tool("create_novel", {"title": "QA 全工具覆盖"}),
            tool("create_character", {"name": "QA 全能角色"}),
            tool("write_outline", {"content": OUTLINE}),
            tool("save_chapter", {"position": 1, "title": "QA 全工具章节", "content": SIDE_STORY_TEXT}),
            tool("create_side_story", {"title": "QA 全工具番外", "requirement": "工具覆盖", "anchorChapterPosition": 1}),
            tool("create_text_game", {
                "title": "QA 全工具游戏", "source_novel_id": novel_id,
                "coreExperience": "工具覆盖", "opening": "测试开始。",
                "player_character_name": "QA 全能角色",
            }),
            tool("narrate", {"text": "旁白覆盖。"}),
            tool("speak", {"character": "QA 全能角色", "text": "台词覆盖。"}),
            tool("roll_random_event", {"events": [{"label": "成功", "weight": 1}, {"label": "失败", "weight": 1}]}),
            tool("present_choices", {"choices": [{"label": "继续"}, {"label": "结束"}]}),
        ],
    }


def load_scripts(path: str | None, novel_id: int) -> dict[str, list[Any]]:
    scripts = builtin_scripts(novel_id)
    if not path:
        return scripts
    with open(path, "r", encoding="utf-8") as handle:
        extra = json.load(handle)
    if not isinstance(extra, dict):
        raise ValueError("script-file 顶层必须是 JSON 对象")
    for name, steps in extra.items():
        if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", name):
            raise ValueError(f"无效剧本名：{name!r}")
        if not isinstance(steps, list) or not steps:
            raise ValueError(f"剧本 {name} 必须是非空数组")
        normalized = []
        for step in steps:
            if isinstance(step, str):
                normalized.append(step)
            elif isinstance(step, dict) and isinstance(step.get("tool"), str) and isinstance(step.get("arguments", {}), dict):
                normalized.append(tool(step["tool"], step.get("arguments", {})))
            else:
                raise ValueError(f"剧本 {name} 含无效步骤；步骤应为字符串或 tool/arguments 对象")
        scripts[name] = normalized
    return scripts


def _message_text(message: dict[str, Any]) -> str:
    content = message.get("content", "")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return " ".join(
            str(item.get("text", "")) for item in content if isinstance(item, dict)
        )
    return ""


def _decode_tool_content(content: Any) -> dict[str, Any]:
    if isinstance(content, dict):
        return content
    if not isinstance(content, str):
        return {}
    try:
        decoded = json.loads(content)
    except json.JSONDecodeError:
        return {}
    return decoded if isinstance(decoded, dict) else {}


def _fixture_url(messages: list[Any]) -> str:
    candidates: list[str] = []
    for message in messages:
        if not isinstance(message, dict):
            continue
        for match in re.findall(r"https?://[^\s<>\"']+", _message_text(message)):
            candidates.append(match.rstrip(".,;:!?)]}>'\""))
    for candidate in candidates:
        if "/novels/" in candidate or "/chapter/" in candidate:
            return candidate
    return candidates[0] if candidates else DEFAULT_FIXTURE_URL


def _tool_events(messages: list[Any]) -> list[dict[str, Any]]:
    """按消息顺序还原 tool 调用及其结果，仅读取本请求的 messages。"""
    calls: dict[str, dict[str, Any]] = {}
    events: list[dict[str, Any]] = []
    for message in messages:
        if not isinstance(message, dict):
            continue
        if message.get("role") == "assistant":
            for call in message.get("tool_calls", []) or []:
                if not isinstance(call, dict):
                    continue
                function = call.get("function", {})
                if not isinstance(function, dict):
                    continue
                try:
                    arguments = json.loads(function.get("arguments", "{}"))
                except (json.JSONDecodeError, TypeError):
                    arguments = {}
                calls[str(call.get("id", ""))] = {
                    "name": str(function.get("name", "")),
                    "arguments": arguments if isinstance(arguments, dict) else {},
                }
        elif message.get("role") == "tool":
            call_id = str(message.get("tool_call_id", ""))
            call = calls.get(call_id, {})
            events.append({
                "name": call.get("name", ""),
                "arguments": call.get("arguments", {}),
                "data": _decode_tool_content(message.get("content", "")),
            })
    return events


def _webview_kind(event: dict[str, Any]) -> str | None:
    data = event.get("data", {})
    if isinstance(data.get("chapters"), list):
        return "chapter_list"
    if isinstance(data.get("content"), str):
        return "chapter_content"
    test_url = str(event.get("arguments", {}).get("test_url", ""))
    if "/chapter/" in test_url:
        return "chapter_content"
    script = str(event.get("arguments", {}).get("script", ""))
    if "article.content" in script:
        return "chapter_content"
    return "chapter_list"


def _execute_js(url: str, script_type: str) -> dict[str, Any]:
    script = WEBVIEW_CONTENT_SCRIPT if script_type == "chapter_content" else WEBVIEW_LIST_SCRIPT
    return tool("execute_js", {"script": script, "test_url": url})


def _save_script(url: str, run_id: str, script_type: str, display_name: bool = False) -> dict[str, Any]:
    host = urlsplit(url).hostname or "127.0.0.1"
    arguments: dict[str, Any] = {
        "domain": host,
        "run_id": run_id,
        "script_type": script_type,
        "test_url": url,
    }
    if display_name:
        arguments["display_name"] = "Whimread QA 小说站"
    return tool("save_script", arguments)


def webview_extract_steps(messages: list[Any]) -> list[Any]:
    """execute_js -> save_script -> execute_js -> save_script 的纯消息状态机。"""
    events = _tool_events(messages)
    execute_events = [event for event in events if event["name"] == "execute_js"]
    save_events = [event for event in events if event["name"] == "save_script"]

    for event in reversed(save_events):
        if event["data"].get("success") is False:
            reason = event["data"].get("reason", "unknown")
            return [f"QA Mock：save_script 失败（{reason}），状态机停止以避免重复保存。"]

    saved_types = {
        str(event["data"].get("script_type") or event["arguments"].get("script_type", ""))
        for event in save_events
        if event["data"].get("success") is not False
    }
    saved_types.discard("")

    if not execute_events:
        url = _fixture_url(messages)
        script_type = "chapter_content" if "/chapter/" in url else "chapter_list"
        return [_execute_js(url, script_type)]

    for event in reversed(execute_events):
        data = event["data"]
        meta = data.get("__meta", {})
        run_id = meta.get("run_id") if isinstance(meta, dict) else None
        if not run_id:
            return ["QA Mock：execute_js 结果缺少 __meta.run_id，状态机停止。"]
        script_type = _webview_kind(event)
        if script_type not in saved_types:
            url = str(event["arguments"].get("test_url") or _fixture_url(messages))
            return [_save_script(url, str(run_id), script_type, display_name=script_type == "chapter_list")]

    if "chapter_list" in saved_types and "chapter_content" not in saved_types:
        catalog_event = next(
            (event for event in reversed(execute_events) if _webview_kind(event) == "chapter_list"),
            None,
        )
        chapters = catalog_event["data"].get("chapters", []) if catalog_event else []
        chapter_url = ""
        if isinstance(chapters, list) and chapters:
            chapter = chapters[len(chapters) // 2]
            if isinstance(chapter, dict) and chapter.get("url"):
                base_url = str(catalog_event["arguments"].get("test_url") or _fixture_url(messages))
                chapter_url = urljoin(base_url, str(chapter["url"]))
        if not chapter_url:
            chapter_url = urljoin(_fixture_url(messages), "/novels/qa-1/chapter/2")
        return [_execute_js(chapter_url, "chapter_content")]

    if "chapter_content" in saved_types:
        return ["QA Mock：chapter_list 与 chapter_content 均已各保存一次，webview_extract 状态机完成。"]
    return ["QA Mock：webview_extract 状态机无可用步骤。"]


class MockState:
    def __init__(self, scripts: dict[str, list[Any]], default_script: str, chunk_delay: float):
        self.scripts = scripts
        self.default_script = default_script
        self.chunk_delay = chunk_delay
        self.request_count = 0


def completion_id() -> str:
    return "chatcmpl-qa-" + uuid.uuid4().hex[:16]


def sequential_script_steps(script_name: str, messages: list[Any], steps: list[Any]) -> list[Any]:
    """普通工具剧本按已完成 tool 结果逐条推进，避免一次返回多个互相依赖的工具。"""
    if not any(isinstance(step, dict) for step in steps):
        return steps
    events = _tool_events(messages)
    # 每个用户回合重新开始剧本；工具结果只推进当前回合，避免上一回合
    # 已完成后，下一回合永远只得到总结文本。
    last_user = max(
        (index for index, message in enumerate(messages)
         if isinstance(message, dict) and message.get("role") == "user"),
        default=-1,
    )
    if last_user >= 0:
        events = _tool_events(messages[last_user + 1:])
    progress = 0
    for event in events:
        if progress >= len(steps):
            break
        expected = steps[progress]
        if not isinstance(expected, dict) or event["name"] != expected["tool"]:
            break
        if event["data"].get("success") is False:
            reason = event["data"].get("reason") or event["data"].get("error") or "unknown"
            return [f"QA Mock：{event['name']} 失败（{reason}），剧本停止以避免重复写入。"]
        progress += 1
    if progress >= len(steps):
        return ["".join(step for step in steps if isinstance(step, str)) or "QA Mock：剧本执行完毕。"]
    return [steps[progress]]


def response_object(state: MockState, script_name: str, model: str, stream: bool, messages: list[Any] | None = None) -> dict[str, Any]:
    state.request_count += 1
    created = int(time.time())
    base = {"id": completion_id(), "created": created, "model": model or "qa-text"}
    steps = (
        webview_extract_steps(messages or [])
        if script_name == "webview_extract"
        else sequential_script_steps(script_name, messages or [], state.scripts[script_name])
    )
    content = "".join(step for step in steps if isinstance(step, str))
    calls = [step for step in steps if isinstance(step, dict)]
    message: dict[str, Any] = {"role": "assistant", "content": content or None}
    if calls:
        message["tool_calls"] = [
            {
                "id": f"call_qa_{index}_{uuid.uuid4().hex[:8]}", "type": "function",
                "function": {"name": step["tool"], "arguments": json.dumps(step["arguments"], ensure_ascii=False, separators=(",", ":"))},
            }
            for index, step in enumerate(calls)
        ]
    return {
        **base, "object": "chat.completion",
        "choices": [{"index": 0, "finish_reason": "tool_calls" if calls else "stop", "message": message}],
        "usage": {"prompt_tokens": 12, "completion_tokens": max(1, len(content) // 2), "total_tokens": 12 + max(1, len(content) // 2)},
        "x_qa_script": script_name,
    }


def chunk_object(base_id: str, created: int, model: str, delta: dict[str, Any], finish_reason: str | None = None) -> dict[str, Any]:
    return {
        "id": base_id, "created": created, "model": model, "object": "chat.completion.chunk",
        "choices": [{"index": 0, "delta": delta, "finish_reason": finish_reason}],
    }


class MockHandler(BaseHTTPRequestHandler):
    server_version = "WhimreadQAMockLLM/1.0"
    protocol_version = "HTTP/1.1"

    @property
    def state(self) -> MockState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, fmt: str, *args: object) -> None:
        print(f"[mock-llm] {self.address_string()} {fmt % args}", file=sys.stderr, flush=True)

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization, X-QA-Mode, X-QA-Script, X-QA-Delay-Seconds")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_HEAD(self) -> None:
        self._dispatch(send_body=False)

    def do_GET(self) -> None:
        self._dispatch(send_body=True)

    def do_POST(self) -> None:
        self._dispatch(send_body=True)

    def _dispatch(self, send_body: bool) -> None:
        parsed = urlsplit(self.path)
        path = parsed.path.rstrip("/") or "/"
        query = parse_qs(parsed.query)
        try:
            mode = self.headers.get("X-QA-Mode", query.get("mode", ["ok"])[0]).strip().lower()
            delay = float(self.headers.get("X-QA-Delay-Seconds", query.get("delay", ["0"])[0]))
            if not math.isfinite(delay) or delay < 0:
                raise ValueError
            delay = min(delay, 120.0)
            if mode == "slow" and delay == 0:
                delay = 5.0
            if delay:
                time.sleep(delay)
            if mode in ("401", "429", "500"):
                self._send_error(int(mode), send_body)
                return
            if mode not in ("ok", "slow", ""):
                self._send_error(400, send_body, f"未知 QA mode: {mode}")
                return

            if path == "/health":
                self._send_json(200, {"ok": True, "service": "whimread-qa-mock-llm", "scripts": sorted(self.state.scripts)}, send_body)
                return
            if path == "/v1/models":
                self._send_json(200, {
                    "object": "list",
                    "data": [
                        {"id": "qa-text", "object": "model", "created": 0, "owned_by": "whimread-qa"},
                        {"id": "qa-tools", "object": "model", "created": 0, "owned_by": "whimread-qa"},
                    ],
                }, send_body)
                return
            if path != "/v1/chat/completions":
                self._send_error(404, send_body, "端点不存在")
                return

            if "chunked" in self.headers.get("Transfer-Encoding", "").lower():
                chunks = bytearray()
                while True:
                    line = self.rfile.readline(128)
                    if not line:
                        raise ValueError("chunked 请求体不完整")
                    size_text = line.split(b";", 1)[0].strip()
                    chunk_size = int(size_text, 16)
                    if chunk_size == 0:
                        while self.rfile.readline(8192).strip():
                            pass
                        break
                    chunks.extend(self.rfile.read(chunk_size))
                    self.rfile.read(2)
                    if len(chunks) > 4 * 1024 * 1024:
                        raise ValueError("请求体超过 4 MiB")
                body_bytes = bytes(chunks)
            else:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 4 * 1024 * 1024:
                    self._send_error(400, send_body, f"请求体为空或超过 4 MiB（length={length}）")
                    return
                body_bytes = self.rfile.read(length)
            try:
                body = json.loads(body_bytes.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                self._send_error(400, send_body, "请求体不是合法 JSON")
                return
            if not isinstance(body, dict):
                self._send_error(400, send_body, "请求体必须是 JSON 对象")
                return
            script_name = self._choose_script(body, query)
            response = response_object(
                self.state, script_name, str(body.get("model", "")),
                bool(body.get("stream", False)), body.get("messages", []),
            )
            if body.get("stream", False):
                self._send_stream(response, send_body)
            else:
                self._send_json(200, response, send_body)
        except (BrokenPipeError, ConnectionResetError):
            return
        except ValueError as exc:
            self._send_error(400, send_body, str(exc))

    def _choose_script(self, body: dict[str, Any], query: dict[str, list[str]]) -> str:
        requested = self.headers.get("X-QA-Script") or (query.get("script", [None])[0]) or body.get("qa_script")
        if not requested:
            for message in reversed(body.get("messages", []) or []):
                if isinstance(message, dict):
                    match = re.search(r"\[qa-script:([A-Za-z0-9_-]+)\]", str(message.get("content", "")))
                    if match:
                        requested = match.group(1)
                        break
        if not requested and body.get("model") in self.state.scripts:
            requested = body["model"]
        name = str(requested or self.state.default_script)
        if name not in self.state.scripts:
            raise ValueError(f"未知剧本 {name!r}；可用：{', '.join(sorted(self.state.scripts))}")
        return name

    def _send_error(self, status: int, send_body: bool, message: str | None = None) -> None:
        details = {
            400: ("invalid_request_error", message or "请求无效"),
            401: ("invalid_api_key", "QA Mock：API Key 无效或缺失"),
            404: ("not_found", message or "端点不存在"),
            429: ("rate_limit_exceeded", "QA Mock：触发限流"),
            500: ("server_error", "QA Mock：触发服务端错误"),
        }
        code, text = details.get(status, ("mock_error", message or "Mock 错误"))
        print(f"[mock-llm] error status={status} message={text}", file=sys.stderr, flush=True)
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.send_header("X-QA-Mock", "whimread")
        self.close_connection = True
        if status == 429:
            self.send_header("Retry-After", "1")
        payload = json.dumps({"error": {"message": text, "type": code, "code": code}}, ensure_ascii=False).encode("utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if send_body:
            self.wfile.write(payload)

    def _send_json(self, status: int, value: Any, send_body: bool) -> None:
        payload = json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-QA-Mock", "whimread")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if send_body:
            self.wfile.write(payload)

    def _send_stream(self, response: dict[str, Any], send_body: bool) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.send_header("X-Accel-Buffering", "no")
        self.send_header("X-QA-Mock", "whimread")
        self.end_headers()
        self.close_connection = True
        if not send_body:
            return
        base_id = response["id"]
        created = response["created"]
        model = response["model"]
        message = response["choices"][0]["message"]

        def emit(value: dict[str, Any]) -> None:
            self.wfile.write(("data: " + json.dumps(value, ensure_ascii=False, separators=(",", ":")) + "\n\n").encode("utf-8"))
            self.wfile.flush()

        emit(chunk_object(base_id, created, model, {"role": "assistant", "content": ""}))
        content = message.get("content") or ""
        for offset in range(0, len(content), 12):
            if self.state.chunk_delay:
                time.sleep(self.state.chunk_delay)
            emit(chunk_object(base_id, created, model, {"content": content[offset:offset + 12]}))
        for index, call in enumerate(message.get("tool_calls", [])):
            function = call["function"]
            emit(chunk_object(base_id, created, model, {"tool_calls": [{
                "index": index, "id": call["id"], "type": "function",
                "function": {"name": function["name"], "arguments": ""},
            }]}))
            arguments = function["arguments"]
            for offset in range(0, len(arguments), 24):
                if self.state.chunk_delay:
                    time.sleep(self.state.chunk_delay)
                emit(chunk_object(base_id, created, model, {"tool_calls": [{
                    "index": index, "function": {"arguments": arguments[offset:offset + 24]},
                }]}))
        emit(chunk_object(base_id, created, model, {}, response["choices"][0]["finish_reason"]))
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()


def run_self_test(scripts: dict[str, list[Any]]) -> None:
    """在临时回环端口验证 webview_extract 状态机与 SSE，不依赖外部服务。"""
    import urllib.request

    server = ThreadingHTTPServer(("127.0.0.1", 0), MockHandler)
    server.daemon_threads = True
    server.state = MockState(scripts, "webview_extract", 0)  # type: ignore[attr-defined]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    base = f"http://127.0.0.1:{server.server_address[1]}"
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    messages: list[dict[str, Any]] = [
        {"role": "system", "content": f"URL: {DEFAULT_FIXTURE_URL}"},
        {"role": "user", "content": "[qa-script:webview_extract] 为 QA 小说站创建目录和正文提取脚本。"},
    ]
    observed: list[str] = []
    saved: list[dict[str, Any]] = []

    def post(payload: dict[str, Any], suffix: str = "") -> dict[str, Any]:
        request = urllib.request.Request(
            base + "/v1/chat/completions" + suffix,
            data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        with opener.open(request, timeout=5) as response:
            return json.load(response)

    try:
        for _ in range(6):
            response = post({"model": "qa-text", "messages": messages, "stream": False})
            message = response["choices"][0]["message"]
            calls = message.get("tool_calls", [])
            if not calls:
                break
            assert response["choices"][0]["finish_reason"] == "tool_calls"
            assert not any(call["function"]["name"] == "save_script" for call in calls) or not any(
                call["function"]["name"] == "execute_js" for call in calls
            ), "execute_js 与 save_script 不能出现在同一响应"
            messages.append({"role": "assistant", "content": message.get("content"), "tool_calls": calls})
            for call in calls:
                function = call["function"]
                name = function["name"]
                arguments = json.loads(function["arguments"])
                observed.append(name)
                if name == "execute_js":
                    assert "{{URL}}" in arguments["script"]
                    if "article.content" in arguments["script"]:
                        result = {
                            "title": "第 2 章 旧码头",
                            "content": "QA 正文。" * 20,
                            "font_family": "sans-serif",
                            "__meta": {"run_id": "exec_qa_content", "mode": "register"},
                        }
                    else:
                        result = {
                            "title": "QA 雾港来信", "cover_url": "", "font_family": "sans-serif",
                            "chapters": [
                                {"title": "第 1 章", "url": f"{DEFAULT_FIXTURE_URL}chapter/1"},
                                {"title": "第 2 章", "url": f"{DEFAULT_FIXTURE_URL}chapter/2"},
                                {"title": "第 3 章", "url": f"{DEFAULT_FIXTURE_URL}chapter/3"},
                            ],
                            "__meta": {"run_id": "exec_qa_list", "mode": "register"},
                        }
                elif name == "save_script":
                    assert arguments["domain"] == "127.0.0.1"
                    assert arguments["run_id"] in ("exec_qa_list", "exec_qa_content")
                    saved.append(arguments)
                    result = {"success": True, "domain": arguments["domain"], "script_type": arguments["script_type"]}
                else:
                    raise AssertionError(f"webview_extract 返回未知工具：{name}")
                messages.append({
                    "role": "tool", "tool_call_id": call["id"],
                    "content": json.dumps(result, ensure_ascii=False),
                })
        assert observed == ["execute_js", "save_script", "execute_js", "save_script"], observed
        assert [item["script_type"] for item in saved] == ["chapter_list", "chapter_content"], saved
        assert saved[0]["run_id"] == "exec_qa_list" and saved[1]["run_id"] == "exec_qa_content"

        flow = scripts["writing_flow"]
        assert sequential_script_steps("writing_flow", [], flow) == [flow[0]]
        completed = [
            {"role": "assistant", "tool_calls": [{
                "id": "call_1", "type": "function",
                "function": {"name": "create_novel", "arguments": json.dumps(flow[0]["arguments"])},
            }]},
            {"role": "tool", "tool_call_id": "call_1", "content": json.dumps({"success": True})},
        ]
        assert sequential_script_steps("writing_flow", completed, flow) == [flow[1]]
        failed = completed + [
            {"role": "assistant", "tool_calls": [{
                "id": "call_2", "type": "function",
                "function": {"name": "create_character", "arguments": json.dumps(flow[1]["arguments"])},
            }]},
            {"role": "tool", "tool_call_id": "call_2", "content": json.dumps({"success": False, "reason": "test"})},
        ]
        assert "剧本停止" in sequential_script_steps("writing_flow", failed, flow)[0]

        request = urllib.request.Request(
            base + "/v1/chat/completions?script=text",
            data=json.dumps({"model": "qa-text", "messages": [], "stream": True}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        with opener.open(request, timeout=5) as response:
            stream = response.read().decode("utf-8")
        assert "data: [DONE]" in stream and "QA Mock 文本流" in stream
        print("mock_llm --self-test OK: webview_extract 状态机 + SSE")
    finally:
        server.shutdown()
        server.server_close()
        thread.join(timeout=5)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="启动 Whimread QA OpenAI 兼容 Mock LLM（Python 标准库）")
    parser.add_argument("--host", default="0.0.0.0", help="监听地址（默认：0.0.0.0）")
    parser.add_argument("--port", type=int, default=8766, help="监听端口（默认：8766）")
    parser.add_argument("--script", default="text", help="默认剧本名（默认：text）")
    parser.add_argument("--script-file", help="额外/覆盖剧本 JSON 文件；值为步骤数组")
    parser.add_argument("--novel-id", type=int, default=1, help="内置游戏剧本引用的已存在小说 ID（默认：1）")
    parser.add_argument("--chunk-delay", type=float, default=0.02, help="SSE 分片间隔秒数（默认：0.02）")
    parser.add_argument("--self-test", action="store_true", help="运行 webview_extract 状态机与 SSE smoke test 后退出")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if not 0 <= args.port <= 65535:
        raise SystemExit("--port 必须在 0..65535 之间")
    if not math.isfinite(args.chunk_delay) or not 0 <= args.chunk_delay <= 1:
        raise SystemExit("--chunk-delay 必须在 0..1 秒之间")
    try:
        scripts = load_scripts(args.script_file, args.novel_id)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        raise SystemExit(f"加载剧本失败：{exc}") from exc
    if args.script not in scripts:
        raise SystemExit(f"未知默认剧本 {args.script!r}；可用：{', '.join(sorted(scripts))}")
    if args.self_test:
        run_self_test(scripts)
        return
    server = ThreadingHTTPServer((args.host, args.port), MockHandler)
    server.daemon_threads = True
    server.state = MockState(scripts, args.script, args.chunk_delay)  # type: ignore[attr-defined]
    host, port = server.server_address[:2]
    print(f"[mock-llm] listening on http://{host}:{port}", file=sys.stderr, flush=True)
    print(f"[mock-llm] scripts={','.join(sorted(scripts))}", file=sys.stderr, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[mock-llm] stopped", file=sys.stderr, flush=True)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
