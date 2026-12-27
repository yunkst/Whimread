#!/usr/bin/env python3
"""Lightweight content and asset gate for the Whimread product site."""

from __future__ import annotations

import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent
SITE = ROOT / "index.html"
README = REPO / "README.md"

REQUIRED_META = {
    'name="description"',
    'rel="canonical"',
    'property="og:image"',
    'name="twitter:card"',
    'name="theme-color"',
}
REQUIRED_LINKS = (
    "https://github.com/yunkst/Whimread/releases/latest/download/app-arm64-v8a-release.apk",
    "https://github.com/yunkst/Whimread/releases/tag/v3.4.0-preview.3",
    "https://github.com/yunkst/Whimread/blob/master/LICENSE",
)
FORBIDDEN_PHRASES = (
    "装上就有用，AI 已内置",
    "匿名设备注册",
    "免费额度",
    "Star 补充 AI 额度",
    "Star 免费补",
    "云端脚本库",
    "崩溃自动弹报告可一键上传",
    "全局悬浮球",
    "v3.2.0",
    "docs/developer-guide.md",
    "打字机式流式演出",
    "任意站点都能加",
    "全部本地、永远属于你",
    "fonts.googleapis.com",
)
REQUIRED_COPY = (
    "把喜欢的故事，读成你想要的样子",
    "3.4.0-preview.3",
    "BYOK",
    "已缓存",
    "非商业",
)


class AssetParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.assets: list[str] = []
        self.ids: set[str] = set()
        self.h1_count = 0
        self.has_main = False
        self.has_skip = False
        self.buttons_without_names: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        values = {key: value or "" for key, value in attrs}
        if "id" in values:
            self.ids.add(values["id"])
        if tag == "main":
            self.has_main = True
        if tag == "h1":
            self.h1_count += 1
        if tag == "a" and "skip" in values.get("class", "").lower():
            self.has_skip = True
        if tag == "button":
            label = " ".join(
                (
                    values.get("aria-label", ""),
                    values.get("title", ""),
                    values.get("aria-labelledby", ""),
                )
            ).strip()
            if not label:
                self.buttons_without_names.append(str(values))
        for key in ("src", "href"):
            value = values.get(key, "")
            if value and not value.startswith(("#", "http:", "https:", "data:", "mailto:", "tel:")):
                self.assets.append(value)


def main() -> int:
    errors: list[str] = []
    warnings: list[str] = []

    for path in (SITE, README):
        if not path.exists():
            errors.append(f"missing required file: {path.relative_to(REPO)}")
            continue
        text = path.read_text(encoding="utf-8")
        for phrase in FORBIDDEN_PHRASES:
            if phrase in text:
                errors.append(f"{path.relative_to(REPO)} contains stale phrase: {phrase}")
        for phrase in REQUIRED_COPY:
            if phrase not in text:
                errors.append(f"{path.relative_to(REPO)} missing required copy: {phrase}")
        for link in REQUIRED_LINKS:
            if link not in text:
                errors.append(f"{path.relative_to(REPO)} missing required link: {link}")

    html = SITE.read_text(encoding="utf-8")
    for meta in REQUIRED_META:
        if meta not in html:
            errors.append(f"index.html missing meta: {meta}")

    parser = AssetParser()
    parser.feed(html)
    if parser.h1_count != 1:
        errors.append(f"index.html must contain exactly one h1, found {parser.h1_count}")
    if not parser.has_main:
        errors.append("index.html missing main landmark")
    if not parser.has_skip:
        errors.append("index.html missing skip link")
    if parser.buttons_without_names:
        errors.append(
            "buttons without accessible names: "
            + "; ".join(parser.buttons_without_names[:5])
        )

    for asset in sorted(set(parser.assets)):
        parsed = urlparse(asset)
        if parsed.scheme or parsed.netloc:
            continue
        target = (ROOT / unquote(parsed.path)).resolve()
        if not target.exists():
            errors.append(f"missing local asset: {asset}")
            continue
        if target.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".avif"}:
            size = target.stat().st_size
            if size > 700 * 1024:
                warnings.append(f"large image {asset}: {size / 1024:.0f} KB")

    if re.search(r"<html[^>]+lang=[\"'](?!(zh-CN|en)[\"'])", html, re.I):
        errors.append("index.html must declare a supported lang")

    for warning in warnings:
        print(f"warning: {warning}")
    if errors:
        for error in errors:
            print(f"error: {error}")
        print(f"\n{len(errors)} error(s) found.")
        return 1
    print("Site content, links, metadata and local assets are valid.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
