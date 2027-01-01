#!/usr/bin/env python3
"""Check documentation version metadata, relative links and locale parity."""

from __future__ import annotations

import re
import subprocess
import sys
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def fail(message: str) -> None:
    print(f"error: {message}", file=sys.stderr)
    sys.exit(1)


def check_version_docs() -> None:
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    features = (ROOT / "docs/features.md").read_text(encoding="utf-8")
    lines = features.splitlines()
    summary = next((line for line in lines if "版本速览" in line), "")
    expected = f"`{version}` 为当前版本"
    if expected not in summary:
        fail(
            "docs/features.md 版本速览未声明当前 VERSION"
            f"（需要包含 {expected!r}，实际: {summary!r}）"
        )
    if not re.search(
        rf"^\|\s*{re.escape(version)}\s*(?:（[^）]*）)?\s*\|", features, re.MULTILINE
    ):
        fail(f"docs/features.md 版本摘要表缺少当前版本 {version}")

    roadmap = (ROOT / "docs/roadmap.md").read_text(encoding="utf-8")
    if re.search(r"(?:状态为|快照[：:]?\s*)20\d{2}-\d{2}-\d{2}", roadmap):
        fail("docs/roadmap.md 含固定日期快照，请改为随 VERSION/代码核对的表述")

    architecture = ROOT / "docs/architecture.md"
    if not architecture.is_file():
        fail("missing docs/architecture.md")
    arch_text = architecture.read_text(encoding="utf-8")
    for topic in ["terminal", "connection", "editor", "web", "memory", "runtime"]:
        link = f"architecture/{topic}.md"
        if link not in arch_text:
            fail(f"docs/architecture.md 缺少专题文档链接: {link}")
        if not (ROOT / "docs" / link).is_file():
            fail(f"缺少架构专题文档: docs/{link}")


def markdown_files() -> list[Path]:
    output = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "*.md"],
        cwd=ROOT,
        text=True,
    )
    paths: list[Path] = []
    seen: set[Path] = set()
    for line in output.splitlines():
        path = ROOT / line
        if path.is_file() and path not in seen:
            seen.add(path)
            paths.append(path)
    return paths


def strip_code(text: str) -> str:
    kept: list[str] = []
    fence: str | None = None
    for line in text.splitlines():
        stripped = line.lstrip()
        if fence is None:
            if stripped.startswith("```") or stripped.startswith("~~~"):
                fence = stripped[:3]
                continue
            kept.append(re.sub(r"`[^`\n]*`", "", line))
        elif stripped.startswith(fence):
            fence = None
    return "\n".join(kept)


def check_markdown_links() -> None:
    failures: list[str] = []
    inline_re = re.compile(r"!?\[[^\]\n]*\]\(([^)\n]+)\)")
    ref_re = re.compile(r"^\s*\[[^\]\n]+\]:\s*(\S+)", re.MULTILINE)
    for path in markdown_files():
        text = strip_code(path.read_text(encoding="utf-8"))
        targets = [match.group(1) for match in inline_re.finditer(text)]
        targets.extend(match.group(1) for match in ref_re.finditer(text))
        for raw_target in targets:
            target = raw_target.strip()
            if target.startswith("<") and ">" in target:
                target = target[1 : target.index(">")]
            else:
                target = target.split()[0] if target else ""
            if not target or target.startswith(("#", "/")):
                continue
            parsed = urllib.parse.urlparse(target)
            if parsed.scheme or parsed.netloc:
                continue
            relative = urllib.parse.unquote(parsed.path)
            if not relative:
                continue
            resolved = (path.parent / relative).resolve()
            if not resolved.exists():
                failures.append(
                    f"{path.relative_to(ROOT)} -> {raw_target} (resolved: {resolved})"
                )
    if failures:
        fail("Markdown 相对链接失效:\n  " + "\n  ".join(failures))


def parse_locale(path: Path) -> tuple[dict[str, str], list[str]]:
    entries: dict[str, str] = {}
    duplicates: list[str] = []
    for line_no, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line or line.startswith("#"):
            continue
        if line[0].isspace() and re.match(r"^\s+[A-Za-z0-9_]+:", line):
            fail(f"{path.relative_to(ROOT)}:{line_no}: locale 顶层键不应缩进")
        match = re.match(r"^([A-Za-z0-9_]+):\s*(.*)$", line)
        if not match:
            continue
        key, value = match.group(1), match.group(2)
        if key in entries:
            duplicates.append(f"{path.relative_to(ROOT)}:{line_no}: duplicate key {key}")
        entries[key] = value
    return entries, duplicates


def check_locales() -> None:
    en_path = ROOT / "flutter/assets/locales/en.yml"
    zh_path = ROOT / "flutter/assets/locales/zh-CN.yml"
    en, en_dups = parse_locale(en_path)
    zh, zh_dups = parse_locale(zh_path)
    failures = en_dups + zh_dups
    missing_zh = sorted(set(en) - set(zh))
    missing_en = sorted(set(zh) - set(en))
    if missing_zh:
        failures.append(f"zh-CN.yml 缺少 key: {', '.join(missing_zh)}")
    if missing_en:
        failures.append(f"en.yml 缺少 key: {', '.join(missing_en)}")
    placeholder_re = re.compile(r"%\{([A-Za-z0-9_]+)\}")
    for key in sorted(set(en) & set(zh)):
        en_vars = set(placeholder_re.findall(en[key]))
        zh_vars = set(placeholder_re.findall(zh[key]))
        if en_vars != zh_vars:
            failures.append(
                f"locale key {key} 占位符不一致: en={sorted(en_vars)} zh={sorted(zh_vars)}"
            )
    if len(en) <= 100:
        failures.append(f"en.yml 顶层 key 数量异常偏少: {len(en)}")
    if failures:
        fail("locale 检查失败:\n  " + "\n  ".join(failures))


def main() -> None:
    check_version_docs()
    check_markdown_links()
    check_locales()
    print("docs check OK: version metadata, links, locales")


if __name__ == "__main__":
    main()
