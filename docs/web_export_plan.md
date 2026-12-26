# Web 端打包、分包与渐进加载方案

> 对齐 [AGENTS.md](file:///Volumes/DATA/Space/NFS/AGENTS.md) 中的 Web 端规范。本文数据全部来自当前仓库实测统计。

## 1. 当前环境与资产盘点

- **Godot Web 导出模板**：已安装 `4.8.stable`（`~/Library/Application Support/Godot/export_templates/4.8.stable/`）：
  - `web_release.zip`（9.3 MB，多线程，需服务端下发 COOP/COEP 响应头开启 `SharedArrayBuffer`）
  - `web_nothreads_release.zip`（9.3 MB，单线程，适合 GitHub Pages / 普通 CDN / 静态托管，推荐首版优先）
  - 另含 `web_debug.zip`、`web_nothreads_debug.zip` 与 `web_dlink_*`。
- **export_presets.cfg**：尚未创建（待切换 Web 导出时新建）。
- **桌面端渲染器保持不变**：`project.godot` 继续保留 `renderer/rendering_method="mobile"` 以保证桌面端画质；Web 导出预设单独使用 `gl_compatibility`（WebGL 2）。

| 目录 / 类型 | 原始体积 | 备注 |
| --- | --- | --- |
| `scripts/` + `scenes/` + `shaders/` + `showcase_theme.tres` + `nfsmw_handling.json` | **~0.47 MB** | 核心壳包代码与 UI |
| `assets/models/`（6 辆车 `.glb` + sidecar `.png`） | **36 MB**（35.31 MB 精确和） | 含 14.04 MB 重复 `CARBONFIBRE` |
| `assets/textures/env/`（47 张 A8 环境贴图） | **~18.47 MB**（目录含 `.import` 24 MB） | 其中 25 张（7.88 MB PNG）未被引用 |
| `resources/xiamen/` | **4.4 MB** | 核心 2.4 MB + `chunks/` 160 个 JSON 共 2.0 MB |
| `assets/audio/`（NFS17 素材，仅限本地开发） | **30.65 MB** | 音乐 22.04 MB / 引擎 5.76 MB / SFX 1.27 MB / 环境 0.85 MB / UI 0.73 MB |
| `.godot/imported/` | **105.41 MB** | 未瘦身全量导入缓存（含未使用贴图 `.ctex` 19.85 MB） |

## 2. 分包目标架构

### 包 1：首屏壳包（`index.pck`，目标 **≤ 5–8 MB**）
- **包含**：`project.godot`、`scenes/{home,garage,free_roam,race}.tscn`、`scripts/*.gd`（含 `LoadingOverlay`）、`shaders/*.gdshader`、`resources/showcase_theme.tres`、`resources/nfsmw_handling.json`、子集化中文字体（见第 5 节）。
- **排除**：`assets/models/*`、`assets/audio/*`、`resources/xiamen/*`、`assets/textures/env/*`、`scenes/{main,showcase,model_viewer_card}.tscn`。
- **首屏体验**（已落地）：进页立即渲染大厅 UI 骨架与 `LoadingOverlay` / 车模内联进度条，启动时 **零同步全量音频加载**；背景音乐、3D 车模与赛道按需异步加载。

### 包 2：车辆按需包（`cars/<id>.pck` 或独立远端 `.glb`）
仅先加载当前选中车（默认 `AMG_GT_BLACK_SERIES`），切换车库车辆或开赛加载 AI 对手时按需拉取，走 `GameState.preload_car_async()` / `preload_cars_async()`：

| 车辆 ID | `.glb` | Sidecar PNG | `.godot/imported` `.scn` | Sidecar `.ctex` | 去重优化建议 |
| --- | --- | --- | --- | --- | --- |
| `AMG_GT_BLACK_SERIES` | 3.93 MB | 2.21 MB | 1.47 MB | 6.26 MB | 纹理上限 1024px + WebP/VRAM |
| `BMWM3GTRE46` | 4.45 MB | 3.89 MB | 0.48 MB | 1.51 MB | 抽离共享 `CARBONFIBRE`（省 5.62 MB） |
| `BMWM3GTR` | 4.32 MB | 3.79 MB | 0.45 MB | 1.40 MB | 抽离共享 `CARBONFIBRE`（省 5.62 MB） |
| `911GT2` | 4.25 MB | 3.75 MB | 0.44 MB | 12.71 MB | 抽离共享 `CARBONFIBRE` + 排查 `.etc2/.s3tc` 双份 5.34 MB |
| `911TURBO` | 1.45 MB | 0.97 MB | 0.41 MB | 7.31 MB | 降采样 / Lossy VRAM 压缩 |
| `997S` | 1.42 MB | 0.87 MB | 0.47 MB | 7.39 MB | 降采样 / Lossy VRAM 压缩 |

### 包 3：地图与环境包（`map_xiamen.pck`）
- **核心包（进赛/自由模式时加载）**：`resources/xiamen/{xiamen_manifest.json,xiamen_overview.json,xiamen_heightmap.bin,xiamen_heightmap.json,xiamen_terrain_mesh.bin,xiamen_ocean_mask.png,huandao_main_track.json}`（原始约 **2.3 MB**）+ **仅 22 张实际引用环境贴图**（原始 10.59 MB，Web 建议限制 ≤1024px 并用 Lossy/Basis Universal 压缩至 ~2–4 MB）。
- **流式分块（运行时 HTTP 按需拉取）**：`resources/xiamen/chunks/*.json`（160 个文件共 **2.0 MB**），后续在 Web 端可配合 `HTTPRequest` 仅拉取 `LOAD_RADIUS = 2` 邻域 chunk，并缓存至浏览器 IndexedDB / Cache API。

### 包 4：音频延迟流式包
- `audio_ui.pck`（0.73 MB）：点击/返回/切换提示音（首次交互后加载）。
- `audio_engines_<bank>.pck`：按引擎库拆为 `amg` / `m3` / `porsche` + `trans`（共 5.76 MB，进驾驶场景按当前车辆加载）。
- `audio_sfx_ambience.pck`（2.12 MB）：胎噪、氮气、碰撞与城市环境声。
- `music/*.mp3`（共 22.04 MB）：**不打入首包或单一 `.pck`**，走 HTTP 流式单独请求（`frontend_01.mp3` 3.08 MB、`loading_01.mp3` 1.19 MB、`race_chase.mp3` 4.18 MB、`race_electric.mp3` 4.08 MB、`race_galvanize.mp3` 6.16 MB、`race_red_lights.mp3` 3.35 MB）。

## 3. 重复 `CARBONFIBRE` 去重清单（预计立省 **~14.0 MB**）

实测三份 sidecar PNG 完全相同（SHA-256 前缀 `b7a83d3554dd252c`，各 2.81 MB），且三个 `.glb` 内均各自再次内嵌了一份 2.81 MB 的 `CARBONFIBRE`：
- Sidecar PNG（合计 8.42 MB）：
  - `assets/models/911GT2_CARBONFIBRE.png`（2.81 MB）
  - `assets/models/BMWM3GTRE46_CARBONFIBRE.png`（2.81 MB）
  - `assets/models/BMWM3GTR_CARBONFIBRE.png`（2.81 MB）
- GLB 内嵌副本（合计 8.42 MB）：
  - `assets/models/911GT2.glb` -> `CARBONFIBRE`（2.81 MB）
  - `assets/models/BMWM3GTRE46.glb` -> `CARBONFIBRE`（2.81 MB）
  - `assets/models/BMWM3GTR.glb` -> `CARBONFIBRE`（2.81 MB）
- **总冗余**：16.84 MB → 保留 1 份共享 `assets/textures/shared_carbonfibre.png`（推荐同时缩至 512px/1024px WebP，可压到 < 200 KB）并让 3 个模型引用同一材质/URI，仅原始文件就省下 **~14.03 MB**。
- 另注意 `.godot/imported/911GT2_CARBONFIBRE.png-*.{etc2,s3tc}.ctex` 额外占了 5.34 MB 导入缓存。

## 4. 未使用的 25 张 A8 环境贴图清单（Web 导出必须排除）

经全局代码扫描（`scripts/`、`scenes/`、`shaders/`、`resources/`），`assets/textures/env/` 中仅 22 张贴图被实际引用；以下 **25 张**（PNG 合计 **7.88 MB**，`.godot/imported` `.ctex` 合计 **19.85 MB**）未被引用，导出 Web 时直接排除：

1. `airport_apron.png` (145 KB)
2. `barrier_alpha_dfa.png` (237 KB)
3. `barrier_road.png` (398 KB)
4. `bridge_panel.png` (295 KB)
5. `facade_modern_01_mk.png` (1 KB)
6. `facade_modern_02_mk.png` (1 KB)
7. `facade_modern_03.png` (43 KB)
8. `facade_modern_04_mk.png` (2 KB)
9. `facade_modern_05.png` (38 KB)
10. `facade_modern_05_mk.png` (1 KB)
11. `facade_modern_06.png` (22 KB)
12. `facade_modern_06_mk.png` (1 KB)
13. `facade_wall_light.png` (82 KB)
14. `ground_asphalt_sand.png` (522 KB)
15. `ground_soil_park.png` (603 KB)
16. `pavement_plaza.png` (666 KB)
17. `road_asphalt_harbor.png` (229 KB)
18. `road_stripes_dfa.png` (74 KB)
19. `road_stripes_yellow.png` (16 KB)
20. `sidewalk_park.png` (362 KB)
21. `sky_clouds_tile.png` (20 KB)
22. `sky_coastal_bar.png` (2472 KB)
23. `veg_coastal_dfa.png` (419 KB)
24. `veg_dub_atlas_dfa.png` (1329 KB)
25. `wood_planks.png` (93 KB)

*(实际引用的 22 张保留：`airport_hangar_wall.png`、`bridge_concrete.png`、`concrete_panel.png`、`concrete_port.png`、`facade_brick_stone.png`、`facade_brick_warm.png`、`facade_modern_01.png`、`facade_modern_02.png`、`facade_modern_04.png`、`facade_wall_coastal.png`、`fence_concrete.png`、`ground_grass_coastal.png`、`ground_grass_hill.png`、`ground_grass_park.png`、`ground_sand.png`、`road_asphalt_basic.png`、`road_asphalt_coastal.png`、`road_asphalt_express.png`、`road_concrete.png`、`sidewalk_a.png`、`sky_coastal_chn.png`、`veg_bark.png`。)*

## 5. WebGL 2（`gl_compatibility`）切换与兼容性检查

- **已检查着色器（均兼容 WebGL 2）**：`turntable.gdshader`、`xiamen_ocean.gdshader`、`xiamen_sky.gdshader`、`xiamen_terrain.gdshader` —— 均未依赖 compute shader、SSAO、SSIL 或 SDFGI。
- **需在切换 Web 时适配的 3 处风险**：
  1. `scripts/showroom_stage.gd:183` 设置了 `env.ssao_enabled = true`（实测 Godot 4.8 `--import` 提示 *SSAO is only available when using the Forward+ or Compatibility renderers* —— 即当前桌面 Mobile 渲染器会报警告且未生效；而 Web `gl_compatibility` 虽支持但移动端/WebGL 2 开销较高，建议按性能开关或关闭）。
  2. `scenes/home.tscn` 与 `scenes/garage.tscn` 的 `SubViewport` 开启了 `msaa_3d = 2`（4x MSAA），WebGL 2 低端核显/移动端可按 `OS.has_feature("web")` 降至关闭或 2x 以提升帧率。
  3. `resources/showcase_theme.tres` 当前使用 `SystemFont`（`PingFang SC` / `Microsoft YaHei` 等），**浏览器 WASM 沙箱无法直接访问系统本地字体**，会导致中文变成方框。Web 导出前必须打包一份子集化中文字体（如 Noto Sans SC 常用字子集 `.woff2`/`.ttf`）作为 fallback 或主字体。
- **多线程与静态托管**：`ResourceLoader.load_threaded_request` 在代码中已自动按 `not OS.has_feature("web")` 关闭 `use_sub_threads`，兼容 `web_nothreads_release.zip`；若改用 `web_release.zip`（多线程），服务器必须配置：
  - `Cross-Origin-Opener-Policy: same-origin`
  - `Cross-Origin-Embedder-Policy: require-corp`

## 6. 版权与合规提醒

> [!CAUTION]
> **对外公开发布 Web 版前，必须替换所有受版权保护的第三方游戏素材**：
> - `assets/audio/*` 全部来自《极品飞车17》（NFS: Most Wanted 2012 移动版），仅限本地个人开发与测试；
> - `assets/models/*` 与 `assets/textures/env/*` 分别来自《极品飞车9：最高通缉》与《狂野飙车8》，公开部署前须替换为原创或获得授权的资产与音乐。
