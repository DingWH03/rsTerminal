#!/usr/bin/env python3
"""Generate flutter/lib/src/app/web_json_codec.dart from Rust DTOs.

The Rust DTO definitions in flutter/rust/src/api/types.rs are the single source
of truth. This script parses their fields, applies the FRB Dart type mapping and
emits camelCase JSON decode/encode helpers for the Web bridge.
"""

from __future__ import annotations

import argparse
import difflib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RUST_TYPES = ROOT / "flutter/rust/src/api/types.rs"
OUTPUT = ROOT / "flutter/lib/src/app/web_json_codec.dart"

STRUCT_RE = re.compile(r"pub struct (\w+) \{(.*?)\n\}", re.S)
FIELD_RE = re.compile(r"^\s*pub (\w+): (.+?),?\s*$")

# Fields whose Dart value is derived from legacy data instead of a plain decode.
SPECIAL_DECODE: dict[tuple[str, str], tuple[list[str], str]] = {
    ("ConnectionData", "sshPassword"): (
        [
            "final sshPassword = m['sshPassword'] == null",
            "    ? null",
            "    : ((m['sshPassword'] as String? ?? ''));",
            "final hasSshPassword =",
            "    m['hasSshPassword'] as bool? ??",
            "    (sshPassword != null && sshPassword.isNotEmpty);",
        ],
        "sshPassword",
    ),
    ("ConnectionData", "hasSshPassword"): ([], "hasSshPassword"),
    ("UserData", "password"): (
        [
            "final password = m['password'] == null",
            "    ? null",
            "    : ((m['password'] as String? ?? ''));",
            "final hasPassword =",
            "    m['hasPassword'] as bool? ?? (password != null && password.isNotEmpty);",
        ],
        "password",
    ),
    ("UserData", "hasPassword"): ([], "hasPassword"),
}


def camel(name: str) -> str:
    parts = name.split("_")
    return parts[0] + "".join(p[:1].upper() + p[1:] for p in parts[1:])


def parse_structs() -> list[tuple[str, list[tuple[str, str]]]]:
    source = RUST_TYPES.read_text()
    structs: list[tuple[str, list[tuple[str, str]]]] = []
    for name, body in STRUCT_RE.findall(source):
        fields: list[tuple[str, str]] = []
        for line in body.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith(("///", "//", "#")):
                continue
            match = FIELD_RE.match(line)
            if match:
                fields.append((camel(match.group(1)), match.group(2).strip()))
        structs.append((name, fields))
    return structs


def split_generic(type_name: str, wrapper: str) -> str | None:
    prefix = f"{wrapper}<"
    if type_name.startswith(prefix) and type_name.endswith(">"):
        return type_name[len(prefix) : -1].strip()
    return None


def is_dto(type_name: str, dto_names: set[str]) -> bool:
    return type_name in dto_names


def decode_expr(type_name: str, key: str, dto_names: set[str]) -> str:
    inner = split_generic(type_name, "Option")
    if inner is not None:
        inner_expr = decode_non_option(inner, f"m['{key}']", dto_names)
        return f"m['{key}'] == null ? null : ({inner_expr})"
    return decode_non_option(type_name, f"m['{key}']", dto_names)


def decode_non_option(type_name: str, expr: str, dto_names: set[str]) -> str:
    if type_name == "String":
        return f"({expr} as String? ?? '')"
    if type_name == "bool":
        return f"({expr} as bool? ?? false)"
    if type_name in ("u32", "i32"):
        return f"(({expr} as num?)?.toInt() ?? 0)"
    if type_name == "f64":
        return f"(({expr} as num?)?.toDouble() ?? 0.0)"
    if type_name == "u64":
        return f"BigInt.parse('${{{expr} ?? 0}}')"
    if type_name == "i64":
        return f"PlatformInt64Util.from(({expr} as num?)?.toInt() ?? 0)"
    if type_name == "Vec<u32>":
        return (
            "Uint32List.fromList("
            f"({expr} as List? ?? const []).map((e) => (e as num).toInt()).toList(growable: false))"
        )
    if type_name == "Vec<u8>":
        return (
            "Uint8List.fromList("
            f"({expr} as List? ?? const []).map((e) => (e as num).toInt()).toList(growable: false))"
        )
    vec_inner = split_generic(type_name, "Vec")
    if vec_inner is not None:
        item = decode_item(vec_inner, "e", dto_names)
        return (
            f"(({expr} as List?) ?? const [])"
            f".map((e) => {item}).toList(growable: false)"
        )
    if is_dto(type_name, dto_names):
        return f"decode{type_name}({expr})"
    raise SystemExit(f"unsupported Rust DTO type: {type_name}")


def decode_item(type_name: str, var: str, dto_names: set[str]) -> str:
    if type_name == "String":
        return f"({var} as String? ?? '')"
    if type_name == "bool":
        return f"({var} as bool? ?? false)"
    if type_name in ("u32", "i32"):
        return f"(({var} as num?)?.toInt() ?? 0)"
    if type_name == "f64":
        return f"(({var} as num?)?.toDouble() ?? 0.0)"
    if type_name == "u64":
        return f"BigInt.parse('${{{var} ?? 0}}')"
    if type_name == "i64":
        return f"PlatformInt64Util.from(({var} as num?)?.toInt() ?? 0)"
    if is_dto(type_name, dto_names):
        return f"decode{type_name}({var})"
    raise SystemExit(f"unsupported list item type: {type_name}")


def encode_expr(type_name: str, access: str, dto_names: set[str]) -> str:
    inner = split_generic(type_name, "Option")
    if inner is not None:
        needs_unwrap = is_dto(inner, dto_names) or split_generic(inner, "Vec") is not None
        inner_access = f"{access}!" if needs_unwrap else access
        inner_expr = encode_non_option(inner, inner_access, dto_names)
        return f"{access} == null ? null : ({inner_expr})"
    return encode_non_option(type_name, access, dto_names)


def encode_non_option(type_name: str, access: str, dto_names: set[str]) -> str:
    if type_name in ("String", "bool", "u32", "i32", "f64"):
        return access
    if type_name == "u64":
        return f"{access}.toString()"
    if type_name == "i64":
        return f"int.parse({access}.toString())"
    if type_name in ("Vec<u32>", "Vec<u8>"):
        return f"{access}.toList(growable: false)"
    vec_inner = split_generic(type_name, "Vec")
    if vec_inner is not None:
        item = encode_item(vec_inner, "e", dto_names)
        if item == "e":
            return f"{access}.map((e) => e).toList(growable: false)"
        return f"{access}.map((e) => {item}).toList(growable: false)"
    if is_dto(type_name, dto_names):
        return f"encode{type_name}({access})"
    raise SystemExit(f"unsupported Rust DTO type: {type_name}")


def encode_item(type_name: str, var: str, dto_names: set[str]) -> str:
    if type_name in ("String", "bool", "u32", "i32", "f64"):
        return var
    if type_name == "u64":
        return f"{var}.toString()"
    if type_name == "i64":
        return f"int.parse({var}.toString())"
    if is_dto(type_name, dto_names):
        return f"encode{type_name}({var})"
    raise SystemExit(f"unsupported list item type: {type_name}")


def generate() -> str:
    structs = parse_structs()
    dto_names = {name for name, _ in structs}
    lines: list[str] = [
        "// Generated transport codec for the Flutter web bridge. Keep in sync with",
        "// flutter/lib/src/rust/api/types.dart (all DTOs are camelCase JSON).",
        "// Regenerate with: python3 scripts/generate_web_codec.py",
        "// ignore_for_file: unnecessary_cast, unnecessary_non_null_assertion",
        "import 'dart:typed_data';",
        "",
        "import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'",
        "    show PlatformInt64Util;",
        "",
        "import '../rust/api/types.dart';",
        "",
    ]
    for name, fields in structs:
        lines.append(f"{name} decode{name}(Object? raw) {{")
        lines.append("  final m = Map<String, dynamic>.from(raw as Map);")
        emitted_pre: set[str] = set()
        decoded_names: dict[str, str] = {}
        for key, rust_type in fields:
            special = SPECIAL_DECODE.get((name, key))
            if special is not None:
                pre_lines, var_name = special
                if pre_lines and name not in emitted_pre:
                    lines.extend(f"  {line}" for line in pre_lines)
                    emitted_pre.add(name)
                decoded_names[key] = var_name
            else:
                decoded_names[key] = decode_expr(rust_type, key, dto_names)
        if not fields:
            lines.append(f"  return {name}();")
        else:
            lines.append(f"  return {name}(")
            for key, _ in fields:
                lines.append(f"    {key}: {decoded_names[key]},")
            lines.append("  );")
        lines.append("}")
        lines.append("")
        lines.append(f"Map<String, dynamic> encode{name}({name} value) => {{")
        for key, rust_type in fields:
            if key in ("sshPassword", "hasSshPassword") and name == "ConnectionData":
                access = f"value.{key}"
            elif key in ("password", "hasPassword") and name == "UserData":
                access = f"value.{key}"
            else:
                access = f"value.{key}"
            lines.append(f"  '{key}': {encode_expr(rust_type, access, dto_names)},")
        lines.append("};")
        lines.append("")
    return "\n".join(lines).rstrip() + "\n"


def format_dart(path: Path) -> None:
    dart = shutil.which("dart")
    if not dart:
        return
    subprocess.run([dart, "format", str(path)], check=True, stdout=subprocess.DEVNULL)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    generated = generate()
    if args.check:
        if not shutil.which("dart"):
            print(
                "error: dart is required for generate_web_codec.py --check "
                "(run inside the Flutter toolchain/container)",
                file=sys.stderr,
            )
            return 2
        with tempfile.TemporaryDirectory() as tmp:
            candidate = Path(tmp) / "web_json_codec.dart"
            candidate.write_text(generated)
            format_dart(candidate)
            expected = candidate.read_text()
        actual = OUTPUT.read_text()
        if actual != expected:
            diff = difflib.unified_diff(
                actual.splitlines(),
                expected.splitlines(),
                fromfile=str(OUTPUT),
                tofile="generated",
                lineterm="",
            )
            print("\n".join(diff))
            return 1
        print("web_json_codec.dart is up to date")
        return 0
    OUTPUT.write_text(generated)
    format_dart(OUTPUT)
    print(f"generated {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
