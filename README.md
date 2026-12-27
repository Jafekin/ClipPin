<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/hero-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-dark.webp">
    <img src="assets/readme/hero-light.webp" width="100%" alt="ClipPin：将剪贴板历史、截图标注与桌面贴图合成一个菜单栏图标">
  </picture>
</p>

<p align="center">
  <a href="#快速开始"><b>快速开始</b></a> ·
  <a href="#实测效果">实测效果</a> ·
  <a href="#核心功能">核心功能</a> ·
  <a href="#工作原理">工作原理</a> ·
  <a href="docs/shortcuts.md">快捷键速查</a> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.0.0-005FCC" alt="版本 1.0.0">
  <img src="https://img.shields.io/badge/macOS-14.0%2B-111C33" alt="支持 macOS 14.0 及以上">
  <img src="https://img.shields.io/badge/build-Command_Line_Tools-3D4B66" alt="仅需 Swift Command Line Tools 即可构建">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT--NC-C22B12" alt="MIT-NC 非商业许可证"></a>
</p>

<h3 align="center">合并剪贴板历史、截图标注和桌面贴图的 macOS 菜单栏工具。</h3>

<p align="center">
  基于纯 Swift 与系统原生框架构建，静默物理内存约 <code>10.3 MB</code>，零联网请求。<br>
  仅支持 macOS 14.0+；不含视频 / GIF 录屏与多端云同步。
</p>

## 实测效果

按下 `⇧⌘C` 呼出双栏剪贴板：左侧同时检索文本、来源应用与图片内的中英文 OCR 字句，右侧直接在本地解码 JWT 令牌、美化 JSON、换算 Unix 时间戳或高亮代码。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/clipboard-dark.webp">
    <img src="assets/readme/clipboard-light.webp" width="100%" alt="双栏剪贴板界面：左侧列出代码、Retina 截图、色值、链接、文件与时间戳，右侧离线解析 ES256 JWT 头部与载荷">
  </picture>
</p>

同一台机器上用单进程替代「剪贴板管理 + 截图贴图」两套常驻软件后，活动监视器中的内存占用对比如下：

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/memory-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/memory-dark.webp">
    <img src="assets/readme/memory-light.webp" width="100%" alt="活动监视器内存对比：ClipPin 1.0 为 10.3 MB，PixPin 3.7.4 为 797 MB，Maccy 2.8.0 为 950 MB">
  </picture>
</p>

测试条件：Apple M3，2026-12-27，读取系统 `TASK_VM_INFO.phys_footprint`（即 macOS 活动监视器「内存」列口径）。对照组 `Maccy 2.8.0` 与 `PixPin 3.7.4.8` 已在日常剪贴与截图工作流下连续驻留 56 小时，其账面值中有 93%–96% 为被系统换出的压缩虚拟内存页（活跃 Dirty 物理内存分别约 `35 MB` 与 `25 MB`）；`ClipPin 1.0.0` 通过压缩落盘与关窗即毁缓存消除这类压缩页堆积，打开四栏 SwiftUI 设置窗口时也仅占约 `23.5 MB`。

## 核心功能

### 离线语义剪贴板与直拖导出

除常规文本与图片外，右侧预览栏可识别并处理 7 类高频开发内容：代码语法高亮（带行号）、JSON 一键格式化与压缩、秒 / 毫秒级 Unix 时间戳本地与 ISO-8601 换算、JWT 载荷与过期校验、HEX / RGB 色卡、URL 跳转卡片以及访达文件定位。任意记录都能直接用鼠标拖进访达、微信、Keynote 或编辑器；默认保留 `200` 条未固定历史（最高可调至 `5,000` 条），固定条目永久置顶。

### 窗口吸附截图、像素取色与滚动长截图

冻结多屏画面后自动避开 MacBook 刘海、菜单栏与程序坞安全区，鼠标悬停即以 `11pt` 连续圆角高亮目标应用窗口并显示标题与尺寸。光标旁 `11×11` 像素放大镜支持方向键 `1px` 微调、`Shift` 切换 `HEX` / `RGB`、`C` 键直拷色值；纵向滚动长截图纯靠系统 Accelerate 框架在本地完成拼接，不引入 OpenCV 或 FFmpeg。

<p align="center">
  <img src="assets/readme/capture-snap.webp" width="100%" alt="窗口吸附高亮显示 Safari 窗口标题与 1480×800 尺寸胶囊，下方紧跟 11×11 像素放大镜与 #F5F7FC 色值">
</p>

### 16 工具矢量标注与智能磁吸参考线

内置选择、矩形、椭圆、圆角聚光灯、渐变锥形箭头、直线 / 折线、画笔、荧光笔、光学放大镜、原地文字、递增序号圆章、平铺斜向水印、矩形 / 画笔马赛克、Vision 一键文字自动打码（`≥85%` 覆盖自动去重）与橡皮擦。所有已画元素均支持单键切换、二次拖拽缩放、改色与无限撤销；移动元素时自动渲染 `4pt` 双对比度青色虚线参考线，对齐画布中心或相邻图形边缘。

<p align="center">
  <img src="assets/readme/annotation-guides.webp" width="100%" alt="矢量标注画布：拖拽圆角框时自动触发画布中心与相邻顶边的 4pt 青色虚线磁吸参考线">
</p>

### 触控板悬浮贴图与归档恢复

选区或剪贴板内容可随时按 `⌘T` / `⌃⇧D` 置顶贴在桌面：支持 MacBook 触控板双指捏合缩放（`10%–500%`）、`⌥ + 滚轮` 连续调节半透明度对照写代码、`⌘R` 90° 无损连带内部矢量标注同步旋转、双击折叠为 `34pt` 迷你浮标，以及 `⌘L` 鼠标点击穿透锁定。按 `ESC` 关闭的贴图会连同可编辑矢量层保存在归档栈中（上限 `20` 张），随时从菜单栏按条恢复。

<details>
<summary>更多界面截图：贴图离线实况 OCR 与快捷键冲突检测</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/pin-ocr-dark.webp">
    <img src="assets/readme/pin-ocr-light.webp" width="72%" alt="桌面悬浮贴图开启离线 OCR 后高亮框出图中每一行文字，点击即可分段复制">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/settings-dark.webp">
    <img src="assets/readme/settings-light.webp" width="88%" alt="原生 NSToolbar 偏好设置窗口实时标出与运行中 PixPin 和 Maccy 的默认热键冲突，点击键帽即可改绑">
  </picture>
</p>

</details>

## 快速开始

需要 **macOS 14.0+** 与 **Swift 5.10+ Command Line Tools**（无需安装几十 GB 的完整 Xcode；未装命令行工具时可先执行 `xcode-select --install`）。

```bash
git clone https://github.com/Jafekin/ClipPin.git && cd ClipPin
bash scripts/build_app.sh
open ~/Applications/ClipPin.app
```

启动后 Dock 不会出现图标，右上角菜单栏会多出一个剪贴板准星图标。首次触发截图时系统会提示授予「屏幕录制」权限，随后即可使用以下全局快捷键（全部支持在 **菜单栏 → 设置… → 快捷键** 中改绑）：

| 功能 | 默认快捷键 | 作用 |
| --- | --- | --- |
| 呼出剪贴板历史 | `⇧⌘C` | 打开或收起双栏剪贴板搜索与语义预览面板 |
| 截图并编辑 | `⌃⇧A` | 冻结屏幕，开启窗口吸附与 16 工具矢量标注栏 |
| 截图并直接复制 | `⌃⇧S` | 框选区域或单击窗口后直接复制 144 DPI `@2x` PNG |
| 从剪贴板贴图 | `⌃⇧D` | 将当前剪贴板里的图片或文本置顶贴到桌面 |
| 显示 / 隐藏全部贴图 | `⌃⇧H` | 临时隐藏或恢复桌面上所有悬浮贴图 |

三大面板内的完整单键与手势列表见 [快捷键速查手册](docs/shortcuts.md)。

## 更多用法

以下启动参数传给 `~/Applications/ClipPin.app/Contents/MacOS/ClipPin`：

| 想做什么 | 参数或操作 |
| --- | --- |
| 不碰真实数据库、不抢热键试用界面 | `--demo-preview` |
| 输出 `physFootprintMB`、热键与权限 JSON | `--self-test` |
| 静默自检后按指定秒数自动退出 | `--self-test-exit-after 3.5` |
| 导出全套 78 张浅色与深色 `@2x` 快照 | `--snapshot-suite /tmp/shots` |
| 与运行中的 Maccy / PixPin 并行试用 | 点击菜单栏橙色冲突提示改绑热键，并在「剪贴板与存储」中点 `+ PixPin 元数据` |

## 工作原理

`ClipPin` 每 `0.35s`（带 `0.1s` 节能调度容差）检查一次 `NSPasteboard.general.changeCount`，遇到密码管理器或 `ConcealedType` / `TransientType` / `AutoGeneratedType` 隐私标记直接丢弃。捕获到的图像不会以数十 MB 的未压缩 TIFF 留在堆内存或写回剪贴板，而是统一经 `ImageIO` 编码为 144 DPI `@2x` 压缩 PNG 写入磁盘并按 SHA-256 去重，SQLite 仅存文本与元数据索引。列表滑动时只读取 `360px` JPEG 缩略图，面板一关闭立即清空内存 `NSCache` 与预览位图。中英文 OCR、二维码识别和自动打码按需调用系统内置 `Vision` 框架，不维护常驻推理内存池；进程退出时自动对 SQLite 执行 `WAL TRUNCATE` 检查点与 `PRAGMA optimize`。

## 数据与边界

- **本地存储路径**：数据库与图片位于 `~/Library/Application Support/ClipPin/`（`db.sqlite3`、`Images/`、`Thumbs/`），配置位于 `~/Library/Preferences/com.jafekin.ClipPin.plist`，应用位于 `~/Applications/ClipPin.app`。
- **零联网与隐私过滤**：不发起任何网络请求，无统计遥测；预设自动忽略 `1Password`、`Bitwarden`、系统「钥匙串访问」与「密码」的复制记录，支持通过可视化应用选择器增删忽略名单。
- **系统权限边界**：「屏幕录制」用于区域截图、窗口吸附、放大镜取色与长截图；「辅助功能」为可选项，授权后在剪贴板面板按 `↩` 可自动向原应用发送 `⌘V`，未授权时自动降级为仅写入系统剪贴板。
- **彻底卸载**：退出菜单栏 ClipPin 后，删除 `~/Applications/ClipPin.app`、`~/Library/Application Support/ClipPin` 与 `~/Library/Preferences/com.jafekin.ClipPin.plist` 即无任何残留。
- **已知限制**：仅支持 `macOS 14.0` 及更高版本；不提供屏幕录像 / GIF 导出、网页剪藏插件与跨设备云同步。

## 参与开发与许可

在仓库根目录运行 `swift test` 会在隔离临时路径下执行全部 `44` 项存储、编解码与矢量几何单元测试，不会读写个人剪贴板数据。

本项目采用 [MIT-NC 非商业许可证](LICENSE) 发布：允许个人、学术与非商业用途免费使用、修改和分发；任何商业销售或商业服务集成需事先获得作者书面授权。
