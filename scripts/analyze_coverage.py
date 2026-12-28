#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Parse lcov.info and enforce the repository coverage gate.

The threshold and include/exclude globs live in docs/coverage_config.yaml.
This script intentionally has no third-party dependencies so CI and local
shell/bat wrappers execute exactly the same gate.
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable

if sys.platform == "win32":
    import io

    sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8")


class CoverageError(Exception):
    """Invalid configuration or coverage input."""


@dataclass
class CoverageConfig:
    minimum_lines: float
    include: list[str]
    exclude: list[str]
    fail_on_under_coverage: bool


@dataclass
class FileCoverage:
    path: str
    lines: dict[int, int] = field(default_factory=dict)

    @property
    def total(self) -> int:
        return len(self.lines)

    @property
    def covered(self) -> int:
        return sum(1 for hits in self.lines.values() if hits > 0)


def _strip_yaml_comment(value: str) -> str:
    quote: str | None = None
    escaped = False
    for index, char in enumerate(value):
        if escaped:
            escaped = False
            continue
        if char == "\\" and quote == '"':
            escaped = True
            continue
        if quote is not None:
            if char == quote:
                quote = None
            continue
        if char in {"'", '"'}:
            quote = char
        elif char == "#":
            return value[:index].rstrip()
    return value.rstrip()


def _scalar(value: str) -> str:
    value = _strip_yaml_comment(value).strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
        return value[1:-1]
    return value


def load_config(path: Path) -> CoverageConfig:
    if not path.is_file():
        raise CoverageError(f"覆盖率配置不存在: {path}")

    minimum_lines: float | None = None
    fail_on_under_coverage = True
    include: list[str] = []
    exclude: list[str] = []
    section: str | None = None

    for line_number, raw_line in enumerate(
        path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        if not raw_line.strip() or raw_line.lstrip().startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip())
        text = _strip_yaml_comment(raw_line).strip()
        if not text:
            continue

        if indent == 0:
            if text.endswith(":"):
                section = text[:-1].strip()
                continue
            key, separator, value = text.partition(":")
            if not separator:
                raise CoverageError(f"配置第 {line_number} 行格式错误")
            section = None
            if key.strip() == "fail_on_under_coverage":
                bool_text = _scalar(value).lower()
                if bool_text not in {"true", "false"}:
                    raise CoverageError(
                        f"配置第 {line_number} 行 fail_on_under_coverage 必须是布尔值"
                    )
                fail_on_under_coverage = bool_text == "true"
            continue

        if section == "minimum_coverage":
            key, separator, value = text.partition(":")
            if separator and key.strip() == "lines":
                try:
                    minimum_lines = float(_scalar(value))
                except ValueError as error:
                    raise CoverageError(
                        f"配置第 {line_number} 行 lines 必须是数字"
                    ) from error
        elif section in {"include", "exclude"}:
            if not text.startswith("-"):
                raise CoverageError(
                    f"配置第 {line_number} 行 {section} 必须使用列表"
                )
            pattern = _scalar(text[1:].strip())
            if not pattern:
                raise CoverageError(f"配置第 {line_number} 行存在空 glob")
            (include if section == "include" else exclude).append(pattern)

    if minimum_lines is None:
        raise CoverageError("配置缺少 minimum_coverage.lines")
    if not 0 <= minimum_lines <= 100:
        raise CoverageError("minimum_coverage.lines 必须在 0 到 100 之间")
    return CoverageConfig(
        minimum_lines=minimum_lines,
        include=include,
        exclude=exclude,
        fail_on_under_coverage=fail_on_under_coverage,
    )


def _glob_matches(path: str, pattern: str) -> bool:
    """Match path globs where **/ also matches zero directories."""
    pattern = pattern.replace("\\", "/")
    regex = ""
    index = 0
    while index < len(pattern):
        char = pattern[index]
        if char == "*":
            if index + 1 < len(pattern) and pattern[index + 1] == "*":
                index += 2
                if index < len(pattern) and pattern[index] == "/":
                    regex += "(?:.*/)?"
                    index += 1
                else:
                    regex += ".*"
                continue
            regex += "[^/]*"
        elif char == "?":
            regex += "[^/]"
        else:
            regex += re.escape(char)
        index += 1
    return re.fullmatch(regex, path) is not None


def _normalize_lcov_path(raw_path: str) -> str:
    path = raw_path.strip().replace("\\", "/")
    while path.startswith("./"):
        path = path[2:]
    if path.startswith("file://"):
        path = path[7:]
    marker = "/lib/"
    if marker in path:
        path = "lib/" + path.split(marker, 1)[1]
    return path


def _selected(path: str, config: CoverageConfig) -> bool:
    if config.include and not any(
        _glob_matches(path, pattern) for pattern in config.include
    ):
        return False
    return not any(_glob_matches(path, pattern) for pattern in config.exclude)


def parse_lcov(path: Path, config: CoverageConfig) -> tuple[list[FileCoverage], int, int]:
    if not path.is_file():
        raise CoverageError(
            f"覆盖率文件不存在: {path}；请先运行 flutter test --coverage"
        )

    records: list[FileCoverage] = []
    current: FileCoverage | None = None
    sf_count = 0
    da_count = 0

    for line_number, raw_line in enumerate(
        path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        line = raw_line.strip()
        if line.startswith("SF:"):
            if current is not None:
                raise CoverageError(
                    f"lcov 第 {line_number} 行前一个 SF 记录缺少 end_of_record"
                )
            raw_path = line[3:].strip()
            if not raw_path:
                raise CoverageError(f"lcov 第 {line_number} 行 SF 路径为空")
            current = FileCoverage(_normalize_lcov_path(raw_path))
            sf_count += 1
        elif line.startswith("DA:"):
            if current is None:
                raise CoverageError(
                    f"lcov 第 {line_number} 行 DA 记录没有对应 SF"
                )
            match = re.fullmatch(r"DA:(\d+),(\d+)(?:,.*)?", line)
            if match is None:
                raise CoverageError(f"lcov 第 {line_number} 行 DA 格式错误")
            line_number_in_file = int(match.group(1))
            hits = int(match.group(2))
            current.lines[line_number_in_file] = max(
                hits, current.lines.get(line_number_in_file, 0)
            )
            da_count += 1
        elif line == "end_of_record":
            if current is None:
                raise CoverageError(
                    f"lcov 第 {line_number} 行 end_of_record 没有对应 SF"
                )
            records.append(current)
            current = None

    if current is not None:
        raise CoverageError("lcov 末尾的 SF 记录缺少 end_of_record")
    if sf_count == 0:
        raise CoverageError("lcov.info 中没有任何 SF 记录")
    if da_count == 0:
        raise CoverageError("lcov.info 中没有任何 DA 记录")

    selected = [record for record in records if _selected(record.path, config)]
    if not selected:
        raise CoverageError("include/exclude 过滤后没有可检查的源文件")
    total = sum(record.total for record in selected)
    if total == 0:
        raise CoverageError("include/exclude 过滤后总可执行行数为 0")
    return selected, sf_count - len(selected), total


def _print_file_summary(files: Iterable[FileCoverage]) -> None:
    ranked = sorted(
        ((record.covered / record.total, record) for record in files if record.total),
        key=lambda item: item[0],
    )
    if not ranked:
        return
    print("\n最低覆盖率文件:")
    for coverage, record in ranked[:5]:
        print(
            f"  {coverage * 100:6.2f}%  {record.covered}/{record.total}  "
            f"{record.path}"
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="检查 Flutter lcov 行覆盖率门禁")
    parser.add_argument("--config", type=Path, default=Path("docs/coverage_config.yaml"))
    parser.add_argument("--lcov", type=Path, default=Path("coverage/lcov.info"))
    args = parser.parse_args(argv)

    try:
        config = load_config(args.config)
        files, excluded_count, _ = parse_lcov(args.lcov, config)
        total = sum(record.total for record in files)
        covered = sum(record.covered for record in files)
        coverage = covered * 100.0 / total
    except (CoverageError, OSError, UnicodeError) as error:
        print(f"[coverage] 失败: {error}", file=sys.stderr)
        return 2

    print(f"[coverage] 配置: {args.config}")
    print(f"[coverage] 数据: {args.lcov}")
    print(f"[coverage] 检查文件: {len(files)}，过滤文件: {excluded_count}")
    print(f"[coverage] 行覆盖率: {covered}/{total} = {coverage:.2f}%")
    print(f"[coverage] 阈值: {config.minimum_lines:.2f}%")
    _print_file_summary(files)

    if coverage + 1e-9 < config.minimum_lines:
        print(
            f"[coverage] 失败: {coverage:.2f}% 低于阈值 "
            f"{config.minimum_lines:.2f}%",
            file=sys.stderr,
        )
        return 1 if config.fail_on_under_coverage else 0
    print("[coverage] 通过")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
