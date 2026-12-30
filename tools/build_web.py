#!/usr/bin/env python3
"""构建并通过 HTTP 运行 Godot Web 版；无需 Android SDK 或 JDK。"""

from __future__ import annotations

import argparse
import hashlib
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import mimetypes
import os
from pathlib import Path
import shutil
import sys

from build_android import BUILD, LOG_DIR, ROOT, ensure_build_gdignore, godot_path, godot_version, run, templates_dir


PRESET_NAME = "Web"
OUTPUT = BUILD / "web"


def build(mode: str = "release") -> None:
    godot = godot_path()
    version = godot_version(godot)
    template_name = "web_nothreads_debug.zip" if mode == "debug" else "web_nothreads_release.zip"
    tpl_file = templates_dir(version) / template_name
    if not tpl_file.is_file():
        raise RuntimeError(f"缺少 Web 导出模板：{tpl_file}")

    ensure_build_gdignore()
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    # 清理旧的导出产物（包含历史遗留的 .import 文件），确保输出目录干净。
    if OUTPUT.is_dir():
        shutil.rmtree(OUTPUT)
    OUTPUT.mkdir(parents=True, exist_ok=True)

    log_path = LOG_DIR / ("web-debug.log" if mode == "debug" else "web.log")
    export_flag = "--export-debug" if mode == "debug" else "--export-release"
    output_html = OUTPUT / "index.html"
    rel_output = output_html.relative_to(ROOT)

    print(f"开始 Web {mode} 构建（预设：{PRESET_NAME}），日志：{log_path}", flush=True)
    cmd = [str(godot), "--headless", "--path", str(ROOT), export_flag, PRESET_NAME, str(rel_output)]
    with log_path.open("w", encoding="utf-8") as log:
        run(cmd, os.environ.copy(), log)

    if not output_html.is_file():
        raise RuntimeError(f"Godot 未生成 Web 入口：{output_html}，请检查 {log_path}。")

    # LonghuGrove requests this map resource only for free roam and stages 07/08.
    trees = ROOT / "resources" / "xiamen" / "strada"
    map_dir = OUTPUT / "map_xiamen"
    map_dir.mkdir(exist_ok=True)
    for filename in ("trees.res", "LICENSE.txt"):
        shutil.copyfile(trees / filename, map_dir / filename)

    (map_dir / "chunks").mkdir()
    run([str(godot), "--headless", "--path", str(ROOT), "--script",
         "res://tools/xiamen/pack_web_map.gd"], os.environ.copy())
    # Version the map independently of the shell. Browsers can cache immutable cell groups.
    version = hashlib.sha256((OUTPUT / "map_xiamen.pck").read_bytes()).hexdigest()[:24]
    html = output_html.read_text(encoding="utf-8")
    if "</head>" not in html:
        raise RuntimeError("Web template lacks </head>")
    output_html.write_text(html.replace("</head>", f'<meta name="xiamen-map" content="{version}"></head>', 1),
                           encoding="utf-8")

    summary = []
    for name in ("index.html", "index.js", "index.wasm", "index.pck", "map_xiamen.pck"):
        p = OUTPUT / name
        if p.is_file():
            size_mb = p.stat().st_size / 1024 / 1024
            summary.append(f"  - {name}: {size_mb:.2f} MB")
    print(f"\nWeb 已生成：{OUTPUT}")
    if summary:
        print("\n".join(summary))
    print("运行 make web-serve 后访问 http://127.0.0.1:8080/ 。")


def serve(host: str, port: int) -> None:
    if not (OUTPUT / "index.html").is_file():
        raise RuntimeError("尚未生成 Web 版本，请先运行 make web。")
    mimetypes.add_type("application/wasm", ".wasm")
    mimetypes.add_type("application/octet-stream", ".pck")
    handler = partial(SimpleHTTPRequestHandler, directory=str(OUTPUT))
    with ThreadingHTTPServer((host, port), handler) as server:
        print(f"Web 服务：http://{host}:{server.server_port}/ （Ctrl+C 停止）", flush=True)
        if host == "0.0.0.0":
            print(f"本机：http://127.0.0.1:{server.server_port}/\n局域网：http://电脑的局域网IP:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["build", "debug", "serve"])
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    if args.command == "serve":
        serve(args.host, args.port)
    else:
        build("debug" if args.command == "debug" else "release")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError) as error:
        print(f"错误：{error}", file=sys.stderr)
        sys.exit(1)
