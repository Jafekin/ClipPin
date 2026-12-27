# 本地构建与调试

[返回首页](../README.md) · [English](development.en.md)

## 从源码安装

需要 macOS 14 或更高版本和 Xcode 命令行工具。[Package.swift](../Package.swift) 指定 Swift 工具版本为 5.10。运行测试还需要包含 Swift Testing 的工具链。更新前先退出旧版。

```bash
git clone https://github.com/Jafekin/ClipPin.git
cd ClipPin
bash scripts/build_app.sh && open ~/Applications/ClipPin.app
```

[构建脚本](../scripts/build_app.sh) 生成 `dist/ClipPin.app`，用本地临时签名签署并校验，然后替换 `~/Applications/ClipPin.app`。默认构建目录是 `/tmp/clippin-build-release`，可用 `CLIPPIN_SCRATCH_PATH` 指定其他位置。

[图标生成器](../scripts/generate_icon.swift) 与应用共用[回形针图形和三套配色](../Sources/ClipPinCore/AppIconStyle.swift)。本地打包时读取上次选择，首次安装默认瓷白蓝。运行时切换配色只更新应用内图标及可选的彩色菜单栏图标，不改写已签名的应用包。

## 预览与快照

在仓库根目录运行 `swift build` 和 `swift test`，然后按需打开预览或导出快照。

```bash
.build/debug/ClipPin --demo-preview
.build/debug/ClipPin --snapshot-suite /tmp/clippin-shots
```

第一条命令用示例内容打开剪贴板、设置和贴图。退出预览后再运行第二条，可在指定目录获得深浅色 PNG，进程会在导出后退出。两种模式均不监听剪贴板或注册全局快捷键。

预览仍会初始化存储目录。生成文档配图时，可以为调试进程指定临时主目录，避免读取日常使用的历史库。

```bash
work=$(mktemp -d)
HOME="$work" CFFIXED_USER_HOME="$work" .build/debug/ClipPin --snapshot-suite "$work/shots"
```

首页用一张虚构的放映会海报演示截图、剪贴板和贴图。截图示例用 [CaptureOverlayView](../Sources/ClipPinCapture/CaptureOverlayWindow.swift) 和标注工具栏渲染，滚动截图示例取自 `capture_longshot_paused_hud`。剪贴板和贴图使用 `clipboard_search` 和 `pin_image` 快照，文字来自对贴图的本机识别。首图和贴图的排版源文件在 [assets/readme/src](../assets/readme/src/)。

## 自动发布

发布时将根目录的 [VERSION](../VERSION) 改为新的三段式版本号，例如 `1.0.1`，随代码一起推送到 `master`。如需补充更新说明，可一并提交 `docs/releases/v1.0.1.md`。无需手动打标签。普通提交不会触发发布。

[Publish ClipPin](../.github/workflows/release.yml) 会运行测试，分别编译 arm64 和 x86_64，再合并、签名、解压校验。全部通过后，工作流会创建指向该提交的 `v1.0.1` 标签和 [GitHub Release](https://github.com/Jafekin/ClipPin/releases)，并附上通用版 ZIP 和 SHA-256 校验文件。若发布中断，可在 Actions 中选择该工作流，在 `master` 上手动运行。已发布的标签不会移到其他提交。

本地运行 `bash scripts/build_app.sh --archive` 可以在 `dist/` 里生成同格式的发布包，不会安装应用。验证下载时，将 ZIP 和同名的 `.sha256` 文件放在同一目录，在该目录运行以下命令。

```bash
shasum -a 256 -c ClipPin-*-macOS-universal.zip.sha256
```

## 自检

先退出已运行的 ClipPin。自检会启动剪贴板监听和快捷键服务，使用当前用户的配置和数据。

```bash
~/Applications/ClipPin.app/Contents/MacOS/ClipPin --self-test-exit-after 3.5
```

启动约 3 秒后会输出一行 JSON，包括菜单栏状态、快捷键冲突、屏幕录制与辅助功能权限，以及当时的内存占用。单用 `--self-test` 会继续运行，直到退出。单次采样不能反映长期占用。
