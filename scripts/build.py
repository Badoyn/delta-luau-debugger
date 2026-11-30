#!/usr/bin/env python3
"""Bundles src/*.lua modules into self-contained Delta Executor artifacts."""

import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_DIR = ROOT / "src"
DIST_DIR = ROOT / "dist"
DELTA_SCRIPTS_DIR = Path("/storage/emulated/0/Delta/Scripts")

MODULES = [
    "compat",
    "json",
    "utils",
    "logger",
    "explorer",
    "debugger",
    "ui",
    "init",
]


def indent_block(text: str, prefix: str = "\t\t") -> str:
    return "\n".join((prefix + line) if line else "" for line in text.splitlines())


def build_module_bundle() -> str:
    parts = [
        "-- Delta Custom Luau Debugger & Script Exporter (Bundled Module)",
        "-- Returns the DeltaLuauDebugger table.",
        "",
        "return (function()",
        "\tlocal __MODULE_CACHE = {}",
        "\tlocal __MODULE_LOADERS = {}",
        "\tlocal __ORIG_REQUIRE = require",
        "",
        "\tlocal function require(name)",
        "\t\tlocal key = string.gsub(tostring(name), \"^%./\", \"\")",
        "\t\tkey = string.gsub(key, \"^src%.\", \"\")",
        "\t\tif __MODULE_CACHE[key] ~= nil then",
        "\t\t\treturn __MODULE_CACHE[key]",
        "\t\tend",
        "\t\tlocal loader = __MODULE_LOADERS[key]",
        "\t\tif loader then",
        "\t\t\tlocal mod = loader()",
        "\t\t\t__MODULE_CACHE[key] = mod",
        "\t\t\treturn mod",
        "\t\tend",
        "\t\tif type(__ORIG_REQUIRE) == \"function\" then",
        "\t\t\treturn __ORIG_REQUIRE(name)",
        "\t\tend",
        "\t\terror(\"DeltaLuauDebugger: module not found: \" .. tostring(name))",
        "\tend",
        "",
    ]

    for mod_name in MODULES:
        content = (SRC_DIR / f"{mod_name}.lua").read_text(encoding="utf-8")
        parts.append(f"\t__MODULE_LOADERS[{mod_name!r}] = function()")
        parts.append(indent_block(content, "\t\t"))
        parts.append("\tend")
        parts.append("")

    parts.append("\treturn require(\"init\")")
    parts.append("end)()")
    parts.append("")
    return "\n".join(parts)


def main() -> None:
    DIST_DIR.mkdir(parents=True, exist_ok=True)
    module_bundle = build_module_bundle()

    module_path = DIST_DIR / "DeltaLuauDebugger.module.lua"
    module_path.write_text(module_bundle, encoding="utf-8")

    standalone_lines = [
        "-- Delta Custom Luau Debugger & Script Exporter (Standalone Executor Script)",
        "-- Execute directly in Delta Executor to open Script Explorer & Luau Debugger.",
        "",
        "local DeltaLuauDebugger = (function()",
        module_bundle.rstrip(),
        "end)()",
        "",
        "return DeltaLuauDebugger.start()",
        "",
    ]
    standalone_path = DIST_DIR / "LuauDebugger.lua"
    standalone_path.write_text("\n".join(standalone_lines), encoding="utf-8")

    print(f"Built {module_path} ({module_path.stat().st_size} bytes)")
    print(f"Built {standalone_path} ({standalone_path.stat().st_size} bytes)")

    if DELTA_SCRIPTS_DIR.exists():
        try:
            target = DELTA_SCRIPTS_DIR / "LuauDebugger.lua"
            shutil.copyfile(standalone_path, target)
            print(f"Deployed to {target}")
        except OSError as exc:
            print(f"Note: could not deploy to {DELTA_SCRIPTS_DIR}: {exc}")


if __name__ == "__main__":
    main()
