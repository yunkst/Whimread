#!/usr/bin/env python3
"""Whimread APP 走查用的稳定小说站点夹具。

仅使用 Python 标准库。默认监听 0.0.0.0:8765，可用 --host/--port 调整。
所有页面使用固定文案与 data-qa-* 标记，不访问外网，不读取本地文件。

路由：
  /                                  站点目录
  /bookshelf                          网站书架
  /novels/qa-1/                       QA 雾港来信目录（6 章，每页 3 章）
  /novels/qa-1/page/2                 第二页目录（也支持 ?page=2）
  /novels/qa-1/chapter/1 .. 6         正文页
  /novels/qa-2/ .. /chapter/1 .. 2    第二本书，验证多书选择
  /slow                               延迟后返回目录；?delay=秒数
  /timeout?delay=秒数                 延迟后返回目录，用于客户端超时演练
  /health                             健康检查
  /robots.txt                         允许所有抓取
未知路径返回 404；所有路径可用 ?delay=秒数 增加响应延迟（上限 30 秒）。
"""

from __future__ import annotations

import argparse
import html
import math
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit


BOOKS = {
    "qa-1": {
        "title": "QA 雾港来信",
        "author": "夹具作者",
        "description": "用于验证目录分页、章节抓取与阅读体验的固定测试小说。",
        "chapters": [
            ("雾港的钟声", "雾港的钟声在雨夜响起。林舟拆开那封没有署名的信，纸上只有一句：不要相信灯塔。"),
            ("旧码头", "林舟沿着旧码头前行，在第七根木桩下找到一枚铜钥匙。远处的货轮拉响了汽笛。"),
            ("灯塔守卫", "守卫沈砚拦住去路。他认得那枚钥匙，也认得信纸边缘独特的蓝色火漆。"),
            ("雨夜追踪", "两人穿过狭窄的巷子。脚步声从身后逼近，雨幕里出现三盏摇晃的灯。"),
            ("海底档案", "密室中的档案记载着一场被遗忘的救援。每一个名字，都与雾港有关。"),
            ("黎明回信", "天光落下时，林舟终于写下回信。雾港的秘密仍在，但不再由他独自背负。"),
        ],
    },
    "qa-2": {
        "title": "QA 星海拾遗",
        "author": "星海记录员",
        "description": "两章节的短篇夹具，用于验证多书目录与章节序号。",
        "chapters": [
            ("漂流瓶", "星海记录员捞起一只漂流瓶。瓶中的星图指向一颗早已从名录删除的行星。"),
            ("无名行星", "行星表面铺满发光的沙。沙粒之间，停泊着无数等待归航的旧飞船。"),
        ],
    },
}

PAGE_SIZE = 3


def page_html(title: str, body: str) -> bytes:
    return f"""<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{html.escape(title)}</title>
  <style>
    body {{ max-width: 760px; margin: 32px auto; padding: 0 18px; font: 17px/1.8 sans-serif; color: #20242a; }}
    a {{ color: #165d8c; }} h1, h2 {{ line-height: 1.35; }}
    .meta, .pagination {{ color: #59636e; }} .chapter {{ margin: 12px 0; }}
    .content p {{ margin: 1.2em 0; text-indent: 2em; }}
    nav {{ margin-top: 28px; }} .fixture-note {{ color: #6b7280; font-size: 14px; }}
  </style>
</head>
<body data-qa-site="whimread-fixture">{body}</body>
</html>
""".encode("utf-8")


def home_html() -> bytes:
    links = "".join(
        f'<li><a class="book-link" href="/novels/{book_id}/">'
        f'{html.escape(book["title"])}</a> — {html.escape(book["author"])}</li>'
        for book_id, book in BOOKS.items()
    )
    return page_html(
        "Whimread QA 小说站",
        '<main data-qa-page="directory"><h1>Whimread QA 小说站</h1>'
        '<p class="fixture-note">稳定夹具：无外链、无脚本、无随机内容。</p>'
        f'<ul>{links}</ul><p><a href="/bookshelf">网站书架</a></p></main>',
    )


def bookshelf_html() -> bytes:
    links = "".join(
        f'<li data-qa-bookshelf-item="{book_id}"><a href="/novels/{book_id}/">'
        f'{html.escape(book["title"])}</a><span class="author"> — '
        f'{html.escape(book["author"])}</span></li>'
        for book_id, book in BOOKS.items()
    )
    return page_html(
        "我的网站书架",
        '<main data-qa-page="bookshelf"><h1>我的网站书架</h1>'
        f'<ul>{links}</ul><p><a href="/">返回目录</a></p></main>',
    )


def chapter_html(book_id: str, chapter_number: int) -> bytes:
    book = BOOKS[book_id]
    chapter_title, first_paragraph = book["chapters"][chapter_number - 1]
    paragraphs = [
        first_paragraph,
        "街道两侧的窗依次亮起，又依次熄灭。有人在高处低声念出那个名字，仿佛怕惊动海面下的东西。",
        "【QA 固定夹具】本段用于搜索、划词、书签和阅读位置恢复。钟声之后，旅程继续。",
        "雨渐渐停了。林舟把信收进内袋，决定在下一个岔路口做出自己的选择。",
    ]
    content = "".join(f"<p>{html.escape(text)}</p>" for text in paragraphs)
    return page_html(
        f"第 {chapter_number} 章 {chapter_title}",
        f'<main data-qa-page="chapter" data-qa-book="{book_id}" '
        f'data-qa-chapter="{chapter_number}"><h1>第 {chapter_number} 章 '
        f'{html.escape(chapter_title)}</h1><p class="meta">书名：'
        f'{html.escape(book["title"])}；作者：{html.escape(book["author"])}</p>'
        f'<article class="content">{content}</article><nav>'
        f'<a href="/novels/{book_id}/">返回目录</a></nav></main>',
    )


class FixtureHandler(BaseHTTPRequestHandler):
    server_version = "WhimreadQAFixture/1.0"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args: object) -> None:
        print(f"[fixture] {self.address_string()} {fmt % args}", flush=True)

    def do_HEAD(self) -> None:
        self._serve(send_body=False)

    def do_GET(self) -> None:
        self._serve(send_body=True)

    def _serve(self, send_body: bool) -> None:
        parsed = urlsplit(self.path)
        path = unquote(parsed.path).rstrip("/") or "/"
        query = parse_qs(parsed.query)
        try:
            delay = float(query.get("delay", ["0"])[0])
            if not math.isfinite(delay) or delay < 0:
                raise ValueError
            delay = min(delay, 30.0)
        except ValueError:
            self._send(400, page_html("请求无效", "<h1>400</h1><p>delay 必须是非负秒数。</p>"), send_body)
            return

        if path == "/slow":
            delay = max(delay, 5.0)
            path = "/"
        elif path == "/timeout":
            delay = float(query.get("delay", ["10"])[0]) if query.get("delay") else 10.0
            delay = min(max(delay, 0.0), 30.0)
            path = "/"
        if delay:
            time.sleep(delay)

        if path == "/health":
            payload = b'{"ok":true,"service":"whimread-qa-fixture"}\n'
            self._send(200, payload, send_body, "application/json; charset=utf-8")
            return
        if path == "/robots.txt":
            self._send(200, b"User-agent: *\nAllow: /\n", send_body, "text/plain; charset=utf-8")
            return
        if path == "/":
            self._send(200, home_html(), send_body)
            return
        if path == "/bookshelf":
            self._send(200, bookshelf_html(), send_body)
            return

        parts = [part for part in path.split("/") if part]
        if len(parts) == 4 and parts[0] == "novels" and parts[1] in BOOKS and parts[2] == "chapter":
            if not parts[3].isdigit():
                self._send(404, page_html("404", "<h1>404</h1><p>章节不存在。</p>"), send_body)
                return
            number = int(parts[3])
            if not 1 <= number <= len(BOOKS[parts[1]]["chapters"]):
                self._send(404, page_html("404", "<h1>404</h1><p>章节不存在。</p>"), send_body)
                return
            self._send(200, chapter_html(parts[1], number), send_body)
            return

        if len(parts) in (2, 4) and parts[0] == "novels" and parts[1] in BOOKS:
            book_id = parts[1]
            page_number = 1
            if len(parts) == 4:
                if parts[2] != "page" or not parts[3].isdigit():
                    self._send(404, page_html("404", "<h1>404</h1><p>目录页不存在。</p>"), send_body)
                    return
                page_number = int(parts[3])
            elif query.get("page"):
                try:
                    page_number = int(query["page"][0])
                except ValueError:
                    self._send(404, page_html("404", "<h1>404</h1><p>页码无效。</p>"), send_body)
                    return
            chapter_count = len(BOOKS[book_id]["chapters"])
            page_count = math.ceil(chapter_count / PAGE_SIZE)
            if not 1 <= page_number <= page_count:
                self._send(404, page_html("404", "<h1>404</h1><p>页码不存在。</p>"), send_body)
                return
            start = (page_number - 1) * PAGE_SIZE
            chapters = BOOKS[book_id]["chapters"][start:start + PAGE_SIZE]
            links = "".join(
                f'<div class="chapter"><a class="chapter-link" '
                f'data-qa-chapter-index="{number}" href="/novels/{book_id}/chapter/{number}">'
                f'第 {number} 章 {html.escape(title)}</a></div>'
                for number, (title, _) in enumerate(chapters, start + 1)
            )
            pagination = []
            if page_number > 1:
                previous = f"/novels/{book_id}/" if page_number == 2 else f"/novels/{book_id}/page/{page_number - 1}"
                pagination.append(f'<a rel="prev" href="{previous}">上一页</a>')
            if page_number < page_count:
                pagination.append(f'<a rel="next" href="/novels/{book_id}/page/{page_number + 1}">下一页</a>')
            body = (
                f'<main data-qa-page="catalog" data-qa-page-number="{page_number}">'
                f'<h1>{html.escape(BOOKS[book_id]["title"])}</h1>'
                f'<p class="meta">作者：{html.escape(BOOKS[book_id]["author"])}；'
                f'第 {page_number}/{page_count} 页</p><nav aria-label="章节列表">{links}</nav>'
                f'<nav class="pagination">{" · ".join(pagination)}</nav></main>'
            )
            self._send(200, page_html(BOOKS[book_id]["title"], body), send_body)
            return

        self._send(404, page_html("404", '<main data-qa-page="not-found"><h1>404</h1><p>页面不存在。</p></main>'), send_body)

    def _send(self, status: int, payload: bytes, send_body: bool, content_type: str = "text/html; charset=utf-8") -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-QA-Fixture", "whimread")
        self.end_headers()
        if send_body:
            self.wfile.write(payload)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="启动 Whimread QA 小说站点夹具（Python 标准库）")
    parser.add_argument("--host", default="0.0.0.0", help="监听地址（默认：0.0.0.0）")
    parser.add_argument("--port", type=int, default=8765, help="监听端口（默认：8765）")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    if not 0 <= args.port <= 65535:
        raise SystemExit("--port 必须在 0..65535 之间")
    server = ThreadingHTTPServer((args.host, args.port), FixtureHandler)
    server.daemon_threads = True
    host, port = server.server_address[:2]
    print(f"[fixture] listening on http://{host}:{port}", flush=True)
    print("[fixture] directory=/ bookshelf=/bookshelf slow=/slow timeout=/timeout", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[fixture] stopped", flush=True)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
