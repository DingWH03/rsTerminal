#!/usr/bin/env python3
"""Keep Cargo.lock and flutter/pubspec.lock in sync with VERSION.

Usage: scripts/update-version-locks.py <version> [--check]
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def workspace_package_names() -> list[str]:
    cargo = (ROOT / "Cargo.toml").read_text()
    match = re.search(r"members\s*=\s*\[(.*?)\]", cargo, re.S)
    if not match:
        raise SystemExit("error: cannot parse Cargo.toml workspace members")
    names: list[str] = []
    for member in re.findall(r'"([^"]+)"', match.group(1)):
        manifest = ROOT / member / "Cargo.toml"
        if not manifest.exists():
            continue
        section = manifest.read_text()
        pkg = re.search(r"\[package\](.*?)(?=\n\[|\Z)", section, re.S)
        if not pkg:
            continue
        name = re.search(r'^\s*name\s*=\s*"([^"]+)"', pkg.group(1), re.M)
        if name:
            names.append(name.group(1))
    names.append("rust_lib_rsterm")
    return sorted(set(names))


def updated_cargo_lock(text: str, version: str, names: set[str]) -> str:
    blocks = re.split(r"(?m)(?=^\[\[package\]\])", text)
    out: list[str] = []
    for block in blocks:
        name = re.search(r'^name\s*=\s*"([^"]+)"', block, re.M)
        if name and name.group(1) in names:
            block = re.sub(
                r'(?m)^version\s*=\s*"[^"]+"',
                f'version = "{version}"',
                block,
                count=1,
            )
        out.append(block)
    return "".join(out)


def updated_pubspec_lock(text: str, version: str) -> str:
    blocks = re.split(r"(?m)(?=^  [A-Za-z0-9_]+:$)", text)
    updated = 0
    for index, block in enumerate(blocks):
        if block.startswith("  rust_lib_rsterm:\n"):
            block, count = re.subn(
                r'(?m)^    version: "[^"]+"$',
                f'    version: "{version}"',
                block,
                count=1,
            )
            if count == 1:
                blocks[index] = block
                updated += 1
    if updated != 1:
        raise SystemExit("error: rust_lib_rsterm entry missing from flutter/pubspec.lock")
    return "".join(blocks)


def main() -> int:
    args = [arg for arg in sys.argv[1:] if arg != "--check"]
    check = "--check" in sys.argv[1:]
    if len(args) != 1:
        print("Usage: update-version-locks.py <version> [--check]", file=sys.stderr)
        return 2
    version = args[0]
    names = set(workspace_package_names())
    changes: list[tuple[Path, str]] = []
    cargo_lock = ROOT / "Cargo.lock"
    cargo_text = cargo_lock.read_text()
    cargo_updated = updated_cargo_lock(cargo_text, version, names)
    changes.append((cargo_lock, cargo_updated))
    pub_lock = ROOT / "flutter/pubspec.lock"
    pub_text = pub_lock.read_text()
    pub_updated = updated_pubspec_lock(pub_text, version)
    changes.append((pub_lock, pub_updated))
    mismatched = [
        path.relative_to(ROOT)
        for path, updated in changes
        if updated != path.read_text()
    ]
    if mismatched:
        if check:
            print(
                "error: lock files not synchronized with VERSION: "
                + ", ".join(str(path) for path in mismatched),
                file=sys.stderr,
            )
            return 1
        for path, updated in changes:
            if updated != path.read_text():
                path.write_text(updated)
        print("updated lock file versions to " + version)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
