<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/hero-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-dark.webp">
    <img src="assets/readme/hero-light.webp" width="100%" alt="ClipPin，超轻量 Mac 原生截图工具 + 剪切板">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/Jafekin/ClipPin/releases"><b>下载</b></a> ·
  <a href="#截图与标注">截图</a> ·
  <a href="#剪贴板历史">剪贴板</a> ·
  <a href="#贴图与文字识别">贴图</a> ·
  <a href="docs/shortcuts.md">快捷键</a> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/Jafekin/ClipPin/releases"><img src="https://img.shields.io/badge/build-Universal-235ADF" alt="下载 Apple 芯片与 Intel 通用版"></a>
  <a href="#安装"><img src="https://img.shields.io/badge/macOS-14%2B-24334E" alt="安装说明，需要 macOS 14 或更高版本"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT--NC-235ADF" alt="MIT-NC 非商业许可"></a>
</p>

<p align="center">
  ClipPin 是一款 macOS 菜单栏工具，可以截图、标注、滚动截长图，也能把截图贴在桌面上。<br>
  剪贴板历史支持搜索图片里的文字。识别在本机完成，历史记录不跨设备同步。
</p>

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/memory-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/memory-dark.webp">
    <img src="assets/readme/memory-light.webp" width="100%" alt="ClipPin 1.1.0 的「关于」页显示内存占用 189.2 MB。连续运行 56 小时后，PixPin 3.7.4 占用 797 MB，Maccy 2.8.0 占用 950 MB，合计 1,747 MB。">
  </picture>
</p>

## 截图与标注

按 `⌃⇧A` **截图并编辑**。拖动框选区域，或等窗口高亮后单击截取整个窗口。在选区下方的工具栏里，可以画箭头、加文字、打码或识别图中文字。

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/capture-edit-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/capture-edit-dark.webp">
    <img src="assets/readme/capture-edit-light.webp" width="100%" alt="截图编辑界面。蓝色手柄框住海报，红框和箭头标出时间地点。选区下方是标注工具栏、颜色和线宽选项。">
  </picture>
</p>

像图中这样，按 `R` 框出放映时间，再按 `A` 画箭头。完成后按 `↩` 复制、`⌘S` 保存 PNG，或按 `⌘T` 贴到桌面。

- 按 `⌃⇧S` 可以**截图并直接复制**，选好区域或窗口就能粘贴。
- 截取网页或聊天记录时，框选后点工具栏里的 **[滚动长截图](assets/readme/capture-scroll.webp)**，向下滚动，拼接完点「完成」。
- 在框选前移动鼠标，用[放大镜取色](assets/readme/capture-hover.webp)。按 `Shift` 切换 HEX 和 RGB，按 `C` 复制色值并退出。

## 剪贴板历史

示例中，按 `⇧⌘C` 打开剪贴板，搜「海边」，就能同时找到放映会海报和提到它的备忘录。按 `⌘\` 展开右侧预览。

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/clipboard-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/clipboard-dark.webp">
    <img src="assets/readme/clipboard-light.webp" width="100%" alt="搜索「海边」，结果里有放映会海报、备忘录和文件。预览里可以复制图中文字。">
  </picture>
</p>

选中图片，按 `↩` 粘贴原图，按 `⌥↩` 粘贴图中文字。只想复制文字时，点预览里的「复制图中文字」。

## 贴图与文字识别

按 `⌃⇧D` 把刚复制的内容置顶，或在剪贴板历史中选中图片或文字后按 `⌥D`。图片贴到桌面后，按 `⌘E` 可以继续标注。点「提取文字/二维码」，就能选字、点高亮框分段复制或复制全文。

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/pin-ocr-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/pin-ocr-dark.webp">
    <img src="assets/readme/pin-ocr-light.webp" width="100%" alt="贴图中圈出了周六 19:30 和海滨公园东草坪，文字识别窗中可以选中文字、隐藏高亮或复制全文。">
  </picture>
</p>

## 安装

支持 macOS 14 及以上版本，Apple 芯片和 Intel Mac 使用同一个安装包。

1. 在 [Releases](https://github.com/Jafekin/ClipPin/releases) 下载文件名以 `macOS-universal.zip` 结尾的压缩包。
2. 退出旧版，解压后将 `ClipPin.app` 拖到「应用程序」，双击打开。

从 1.2.0 起，下载版使用固定的 ClipPin 自签名证书，未经 Apple 公证，macOS 可能会阻止打开。也可以[从源码构建安装](docs/development.md#从源码安装)。

菜单栏出现回形针图标后，复制两段文字，按 `⇧⌘C` 找回第一段，选中后按 `↩`。授予「辅助功能」权限后，ClipPin 会粘贴到原应用。未授权时，按 `⌘V` 即可手动粘贴。

截图需要「屏幕录制」权限。在 **设置 → 截图与通用 → 系统权限** 中点「系统设置…」即可授权。从临时签名版升级或换用其他签名时，macOS 可能要求重新授权屏幕录制和辅助功能，并重开应用。

从历史里粘贴 QQ、微信等应用的图片和文件时，macOS 可能不允许 ClipPin 读取它们的文件夹。遇到这种情况，ClipPin 会说明怎样授权。macOS 27.3 起，可以在「文件与文件夹」中只允许需要的文件夹。更早的系统需要打开「完全磁盘访问」，打开后 ClipPin 能读取你的所有文件。不授权不影响其他功能，但历史里看不到这些图片的预览。

### 自动更新

从 1.1.0 或更早版本升级，请手动安装一次 1.2.0 或更高版本。之后，ClipPin 默认每 6 小时检查 [GitHub 正式版](https://github.com/Jafekin/ClipPin/releases/latest)，自动下载并验证更新。关闭所有贴图（包括已隐藏的贴图）、结束截图并关掉 ClipPin 的窗口后，电脑空闲约半分钟，ClipPin 会自动重启。更新就绪后也可以正常退出，下次启动即使用新版。

点菜单栏的「检查更新…」可立即检查。在 **设置 → 关于** 里可以改为「仅自动检查」或「手动检查」。更新检查不会发送剪贴板、截图或贴图内容。

## 设置

点击菜单栏的回形针图标，选择「设置…」。

- 在「剪贴板与存储」里可以选择**在鼠标指针旁打开剪贴板**，也可以开启**输入时在文字光标旁打开剪贴板**。两项都开启时，文字光标优先。未授予辅助功能权限或无法定位光标时，面板按鼠标设置打开，默认在指针所在屏幕上方居中。
- 进入「快捷键」，按全局、剪贴板面板、截图与标注、桌面悬浮贴图分组改键。也可以直接点「关于」里的[常用快捷键](docs/shortcuts.md)进入对应分组。
- 「剪贴板与存储」里的**保留记录上限**默认为 200 条，设置范围为 50–1,000 条。按 `⌥P` 固定的记录不计入上限。
- 在「截图与通用」里更换**应用图标**，可选瓷白蓝、石墨白或米白墨，也可开启彩色菜单栏图标。应用内立即生效。下载版的访达图标为瓷白蓝，本地构建安装时会采用你上次选择的配色。
- 菜单栏图标旁出现橙点时，打开「快捷键」查看**按键冲突**，点选键位即可改绑。

## 数据与卸载

默认跳过标为敏感、临时或自动生成的内容，并忽略 1Password、Bitwarden、钥匙串访问和密码。未标记的敏感信息仍可能被记录，可在「剪贴板与存储」中添加要忽略的应用。

退出 ClipPin 后，删除安装位置的 `ClipPin.app` 即可卸载。如需一并删除历史、图片和偏好设置，再移除以下两处。自行保存的截图会保留在所选目录。

- `~/Library/Application Support/ClipPin/`
- `~/Library/Preferences/com.jafekin.ClipPin.plist`

## 开发与许可

在仓库根目录运行 `swift test`。演示模式、界面快照和自检参数见[开发指南](docs/development.md)。

[MIT-NC 非商业许可](LICENSE)允许个人、教学和非商业研究使用。商业用途须事先获得著作权人书面许可。
