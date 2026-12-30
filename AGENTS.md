# 项目约定（AGENTS.md）

## 音频素材规范（固定来源）
- **唯一默认音效与音乐来源**：**《极品飞车17》（NFS: Most Wanted 2012 移动版）**
  - 源目录：`/Users/voidvon/Downloads/games/极品飞车17/extracted/obb_assets/published/sounds/`
  - 提取工具：`tools/extract_nfs17_audio.py`（纯 Python 解包未加密 `FSB5 PCM16` 与直拷 `.mp3`）
  - 输出目录：`assets/audio/{music,engines,sfx,ui,ambience}/`
  - **禁止**随意混用其他游戏（如狂野飙车 8 或极品飞车 9）的音频素材；后续新增/调整 BGM、引擎声、传动啸叫、刹车/漂移胎啸、氮气、碰撞、环境音与 UI 音效均统一继续从 **《极品飞车17》** 提取。
  - **引擎样本增益规范**：NFS17 部分引擎 `.fsb` 母带较响且含削波，导出时统一衰减留余量（`-6 dB` 峰值余量 + 首尾 6ms 微淡入淡出）并接入 `Engine` 总线限幅器。
  - **版权边界**：仅限本地个人开发与测试使用，切勿用于公开发布或商业分发。

## 车辆与场景资产分工（现状）
- **操控物理基准**：`Need for Speed Most Wanted C/GLOBAL/attributes.bin`（NFS:MW 2005，`resources/nfsmw_handling.json`），**前进行驶缓慢充氮，漂移额外充氮**（起始 `nitro_amount = 0.0`，静止、倒车和喷射期间不充能）。
- **赛事规模规则**：所有竞速赛事的同场参赛车辆数量**至少为 5 辆及以上**（默认玩家 1 辆 + AI 对手 5 辆，共 6 辆，严禁少于 5 辆）。
- **环境贴图来源**：《狂野飙车8》环境贴图（`assets/textures/env/`）。
- **主赛道起点**：自由模式默认出生在演武大桥贴海高架观景段（`HuandaoTrackBuilder.START_SAMPLE_IDX = 46`，可完整远眺双子塔全貌）；双子塔下方起跑门架与赛道护栏保留在 `HuandaoTrackBuilder.TWIN_TOWERS_GANTRY_IDX = 114`。

## UI 视觉风格规范
- **全局直角风格（严禁圆角）**：项目所有 UI 界面元素——包括卡片、按钮、弹窗、缩略图框、进度条、悬浮面板与共享主题（`StyleBoxFlat`、`.tscn`、`.tres` 及自定义 `_draw()` 矩形控件）——统一采用**锐利直角（`corner_radius = 0`）**，禁止设置圆角（禁止 `set_corner_radius_all(>0)`、`corner_radius_* > 0` 或胶囊圆角条）。
- 仅功能性圆形符号本身（如小地图雷达标记点、秒表图标、图标 SVG 内部几何）不受矩形直角限制；后续新增或修改任何 UI 页面时均须严格遵循 0px 直角规范（参考首页 `scenes/home.tscn` 卡片风格）。

## 开发与验证约定
- Godot 二进制：`/opt/homebrew/bin/godot`（4.8 Mobile 渲染器）；Python 环境：`/Volumes/DATA/Space/NFS/.venv/bin/python3`。
- 临时测试/截图脚本放到对话 scratch 目录，不写入项目仓库。
- **子代理默认模型**：使用 Gemini 系列 AI 模型时，默认将子代理分配给 **`Gemini Helium (XHigh)`**（Helium 最高 / Extra），无需用户每次特意说明。

## Web 端打包、分包与渐进加载约定（目标平台）
- **渲染器兼容**：Web 导出必须使用 `gl_compatibility`（WebGL 2），后续新增 Shader 与后期效果避免依赖仅 Mobile/Forward+ 支持的特性（如 SSAO/compute shader）。
- **分包原则**：禁止把全量模型、音频与贴图塞进首屏主 `.pck`；目标拆分为：
  1. **首包（壳 + UI + 轻量着色器，目标 ≤ 5–8 MB）**：进页先渲染启动画面/大厅骨架与进度条；
  2. **车辆按需包（`cars/<id>.pck` 或独立远端 `.glb`/资源包）**：仅先加载当前选中车，切换车库车辆或开赛加载 AI 车时异步流式拉取；
  3. **地图与环境包（`map_xiamen.pck`）**：`resources/xiamen/` 地形/赛道核心 + 按需 HTTP 加载 `chunks/*.json` 与实际引用的环境贴图（排除未使用的环境贴图）；
  4. **音频延迟流式包**：音乐与引擎音频按需加载，不阻塞首屏；注意对外发布 Web 版前须替换受版权保护的第三方音频素材。
- **异步加载规范**：场景切换与大资源加载统一走 `ResourceLoader.load_threaded_request()` + 进度条，禁止在主线程 `_ready()` 同步阻塞 `load()` 全量车模/全量音频。
- **体积瘦身**：新增/导出 `.glb` 前避免重复内嵌/冗余大图（如共用碳纤维贴图去重、导出纹理降采样为 Web 友好尺寸与 VRAM 压缩格式）。
