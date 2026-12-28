.DEFAULT_GOAL := help

PYTHON ?= python3
# 环境变量和 make 命令行变量会自动传给子进程。
# 不 export 未定义变量，避免空值遮住环境默认配置。
WEB_HOST ?= 0.0.0.0
WEB_PORT ?= 8080

.PHONY: help build-apk debug release web web-debug web-serve doctor clean
.NOTPARALLEL:

help:
	@printf '%s\n' \
	  'make build-apk  构建 Release APK → build/ludao_feiche_release.apk' \
	  'make debug      构建 Debug APK   → build/ludao_feiche_debug.apk' \
	  'make web        构建 Web Release → build/web/' \
	  'make web-debug  构建 Web Debug   → build/web/' \
	  'make web-serve  启动 Web 局域网服务 → http://电脑的局域网IP:$(WEB_PORT)/' \
	  'make doctor     检查 Godot、导出模板、Java 和 Android 工具链' \
	  'make clean      清理 Make 生成的 APK、Web 输出与构建日志' \
	  '路径可覆盖：make build-apk GODOT="/path/to/godot" ANDROID_SDK_ROOT="/path/to/sdk"' \
	  '端口可覆盖：make web-serve WEB_PORT=8081'

build-apk release:
	@$(PYTHON) tools/build_android.py release

debug:
	@$(PYTHON) tools/build_android.py debug

doctor clean:
	@$(PYTHON) tools/build_android.py $@

web:
	@$(PYTHON) tools/build_web.py build

web-debug:
	@$(PYTHON) tools/build_web.py debug

web-serve:
	@$(PYTHON) tools/build_web.py serve --host "$(WEB_HOST)" --port "$(WEB_PORT)"
