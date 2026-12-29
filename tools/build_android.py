#!/usr/bin/env python3
"""Make 的 Godot Android 构建入口。仅使用 Python 标准库，无需安装额外依赖。"""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
LOG_DIR = BUILD / "make-logs"

PRESETS = {
    "debug": ("Android", BUILD / "ludao_feiche_debug.apk", "--export-debug", "android_debug.apk"),
    "release": ("Android Release", BUILD / "ludao_feiche_release.apk", "--export-release", "android_release.apk"),
}


def godot_path() -> Path:
    override = os.environ.get("GODOT")
    if override:
        candidates = [Path(shutil.which(override) or override).expanduser()]
    else:
        candidates = [
            Path("/opt/homebrew/bin/godot"),
            Path("/Applications/Godot.app/Contents/MacOS/Godot"),
        ]
        found = shutil.which("godot")
        if found:
            candidates.insert(0, Path(found))
    for path in candidates:
        if path.is_file() and os.access(path, os.X_OK):
            return path.resolve()
    searched = "、".join(str(p) for p in candidates)
    raise RuntimeError(f"找不到 Godot 可执行文件，已检查：{searched}。请通过 GODOT 指定路径。")


def godot_version(godot: Path) -> str:
    result = subprocess.run([str(godot), "--version"], capture_output=True, text=True, check=True)
    raw = (result.stdout or result.stderr).strip()
    match = re.match(r"(\d+\.\d+(?:\.\d+)?\.\w+)", raw)
    if not match:
        raise RuntimeError(f"无法解析 Godot 版本：{raw}")
    return match.group(1)


def godot_data_dir() -> Path:
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support/Godot"
    return Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "godot"


def templates_dir(version: str) -> Path:
    return godot_data_dir() / "export_templates" / version


def configure_release_signing(env: dict[str, str]) -> None:
    """只向 Godot 子进程传递签名信息，不在命令行或日志中输出密码。"""
    local = godot_data_dir() / "keystores/nfs_release_local.keystore"
    prefix = "GODOT_ANDROID_KEYSTORE_RELEASE_"
    keystore = Path(env.get(prefix + "PATH") or local).expanduser().resolve()
    if not keystore.is_file():
        raise RuntimeError(f"找不到 Android Release 签名库：{keystore}")
    env[prefix + "PATH"] = str(keystore)

    # 外部指定的其他签名库不能混用本机的别名和密码。
    if keystore == local.resolve():
        env[prefix + "USER"] = env.get(prefix + "USER") or "nfs_xiamen_release"
        if not env.get(prefix + "PASSWORD"):
            password_file = local.with_suffix(".pass")
            if not password_file.is_file():
                raise RuntimeError(f"找不到 Android Release 签名密码文件：{password_file}")
            env[prefix + "PASSWORD"] = password_file.read_text(encoding="utf-8").rstrip("\r\n")
    for field in ("USER", "PASSWORD"):
        if not env.get(prefix + field):
            raise RuntimeError(f"缺少 Android Release 签名配置：{prefix}{field}")


def ensure_build_gdignore() -> None:
    BUILD.mkdir(parents=True, exist_ok=True)
    gdignore = BUILD / ".gdignore"
    if not gdignore.exists():
        gdignore.write_text("", encoding="utf-8")


def java_home_path() -> Path | None:
    override = os.environ.get("JAVA_HOME")
    if override:
        return Path(override).expanduser().resolve()
    candidates = [
        Path("/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"),
    ]
    for folder in (Path("/Library/Java/JavaVirtualMachines"),):
        if folder.is_dir():
            for install in sorted(folder.glob("*"), reverse=True):
                candidates.append(install / "Contents/Home")
                candidates.append(install)
    for home in candidates:
        if (home / "bin/java").is_file() and os.access(home / "bin/java", os.X_OK):
            return home.resolve()
    java = shutil.which("java")
    if java and Path(java).resolve() != Path("/usr/bin/java"):
        return Path(java).resolve().parent.parent
    return None


def android_sdk_path() -> Path | None:
    for key in ("ANDROID_SDK_ROOT", "ANDROID_HOME"):
        val = os.environ.get(key)
        if val:
            return Path(val).expanduser().resolve()
    default = Path.home() / ("Library/Android/sdk" if sys.platform == "darwin" else "Android/Sdk")
    return default if default.is_dir() else None


def run(command: list[str], env: dict[str, str], log=None, cwd: Path = ROOT) -> None:
    """实时输出日志，并同步写入构建日志文件。"""
    process = subprocess.Popen(
        command,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
    )
    try:
        assert process.stdout is not None
        for line in process.stdout:
            print(line, end="", flush=True)
            if log:
                log.write(line)
                log.flush()
        code = process.wait()
    except KeyboardInterrupt:
        process.terminate()
        process.wait()
        raise
    if code != 0:
        raise RuntimeError(f"{Path(command[0]).name} 执行失败，退出码 {code}。")


def doctor(godot: Path) -> None:
    version = godot_version(godot)
    tpl_dir = templates_dir(version)
    sdk = android_sdk_path()
    java_home = java_home_path()

    print(f"Godot: {godot} ({version})")
    print(f"导出模板目录: {tpl_dir} ({'存在' if tpl_dir.is_dir() else '缺失'})")
    for name in ("android_debug.apk", "android_release.apk", "web_nothreads_debug.zip", "web_nothreads_release.zip"):
        status = "OK" if (tpl_dir / name).is_file() else "缺失"
        print(f"  - {name}: {status}")
    print(f"JAVA_HOME: {java_home or '未找到（请安装 Java 17 或设置 JAVA_HOME）'}")
    if java_home and (java_home / "bin/java").is_file():
        res = subprocess.run([str(java_home / "bin/java"), "-version"], capture_output=True, text=True)
        first = (res.stderr or res.stdout).splitlines()[0] if (res.stderr or res.stdout) else ""
        print(f"  Java 版本: {first}")
    print(f"ANDROID_SDK_ROOT: {sdk or '未找到（请设置 ANDROID_SDK_ROOT）'}")

    missing = []
    if not (tpl_dir / "android_release.apk").is_file():
        missing.append("android_release.apk 导出模板")
    if not java_home:
        missing.append("JAVA_HOME (JDK 17+)")
    if not sdk or not sdk.is_dir():
        missing.append("ANDROID_SDK_ROOT")
    if missing:
        raise RuntimeError("环境检查未通过，缺少：" + "、".join(missing))
    configure_release_signing(os.environ.copy())
    print("Android Release 签名库和凭据已配置。")
    print("Godot Android / Web 构建环境检查通过。")


def build_apk(mode: str, godot: Path) -> None:
    preset_name, output_path, export_flag, template_name = PRESETS[mode]
    version = godot_version(godot)
    tpl_file = templates_dir(version) / template_name
    if not tpl_file.is_file():
        raise RuntimeError(f"缺少 Android 导出模板：{tpl_file}")

    ensure_build_gdignore()
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    log_path = LOG_DIR / f"apk-{mode}.log"

    env = os.environ.copy()
    if mode == "release":
        configure_release_signing(env)
    java_home = java_home_path()
    if java_home:
        env.setdefault("JAVA_HOME", str(java_home))
        env["PATH"] = str(java_home / "bin") + os.pathsep + env.get("PATH", "")
    sdk = android_sdk_path()
    if sdk:
        env.setdefault("ANDROID_HOME", str(sdk))
        env.setdefault("ANDROID_SDK_ROOT", str(sdk))

    print(f"开始 Android {mode} 构建（预设：{preset_name}），日志：{log_path}", flush=True)
    rel_output = output_path.relative_to(ROOT)
    cmd = [str(godot), "--headless", "--path", str(ROOT), export_flag, preset_name, str(rel_output)]
    with log_path.open("w", encoding="utf-8") as log:
        run(cmd, env, log)

    if not output_path.is_file():
        raise RuntimeError(f"Godot 未生成 APK：{output_path}，请检查 {log_path}。")
    size_mb = output_path.stat().st_size / 1024 / 1024
    print(f"\nAPK 已生成：{output_path}（{size_mb:.1f} MB）")


def clean() -> None:
    targets = [
        BUILD / "ludao_feiche_debug.apk",
        BUILD / "ludao_feiche_debug.apk.idsig",
        BUILD / "ludao_feiche_release.apk",
        BUILD / "ludao_feiche_release.apk.idsig",
    ]
    for target in targets:
        if target.is_file():
            target.unlink()
    for folder in (BUILD / "web", LOG_DIR):
        if folder.is_dir():
            shutil.rmtree(folder, ignore_errors=True)
    print("已清理 Make 生成的 APK、Web 输出与构建日志。")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["doctor", "debug", "release", "clean"])
    command = parser.parse_args().command
    if command == "clean":
        clean()
        return
    godot = godot_path()
    if command == "doctor":
        doctor(godot)
        return
    build_apk(command, godot)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"错误：{error}", file=sys.stderr)
        sys.exit(1)
