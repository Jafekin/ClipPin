<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/hero-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-dark.webp">
    <img src="assets/readme/hero-light.webp" width="100%" alt="ClipPin，把截图贴在手边">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/Jafekin/ClipPin/releases"><b>下载</b></a> ·
  <a href="#安装">安装</a> ·
  <a href="#用法">用法</a> ·
  <a href="#设置">设置</a> ·
  <a href="docs/shortcuts.md">快捷键</a> ·
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/Jafekin/ClipPin/releases"><img src="https://img.shields.io/badge/build-Universal-235ADF" alt="下载 Apple 芯片与 Intel 通用版"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-24334E" alt="需要 macOS 14 或更高版本">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT--NC-235ADF" alt="MIT-NC 非商业许可"></a>
</p>

<p align="center">
  ClipPin 是一款 macOS 菜单栏工具，可以查找剪贴板历史、标注截图，把文字和图片置顶。<br>
  图片里的字也能搜。文字识别在本机完成，历史记录不跨设备同步。
</p>

## 用法

示例中，按 `⇧⌘C` 打开剪贴板，搜「海边」，就能同时找到放映会海报和提到它的备忘录。按 `⌘\` 展开右侧预览。

<p align="center">
  <picture>
    <source media="(max-width: 600px)" srcset="assets/readme/clipboard-phone.webp">
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/clipboard-dark.webp">
    <img src="assets/readme/clipboard-light.webp" width="100%" alt="搜索「海边」，结果里有放映会海报、备忘录和文件。预览里可以复制图中文字。">
  </picture>
</p>

- 选中图片，按 `⌥↩` **粘贴图中文字**。只想复制时，点预览里的「复制图中文字」。
- 在历史里选中图片或文字，按 `⌥D` **贴到桌面**。在贴图上按 `⌘E`，就能圈出海报上的时间和地点。
- 按 `⌃⇧A` **截图并编辑**。框选区域或点选窗口后，可以画箭头、打码或滚动截长图。标注后按 `⌘T` 贴到桌面，按 `↩` 复制。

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

下载版使用临时签名，未经 Apple 公证，macOS 可能会阻止打开。也可以[从源码构建安装](docs/development.md#从源码安装)。

菜单栏出现回形针图标后，复制两段文字，按 `⇧⌘C` 找回第一段，选中后按 `↩`。授予「辅助功能」权限后，ClipPin 会粘贴到原应用。未授权时，按 `⌘V` 即可手动粘贴。

截图需要「屏幕录制」权限。在 **设置 → 截图与通用 → 系统权限** 中点「系统设置…」即可授权。本地重新构建后，macOS 可能要求重新授权并重开应用。

## 设置

点击菜单栏的回形针图标，选择「设置…」。

- 想让面板**在鼠标旁打开**，可在「剪贴板与存储」里开启「在鼠标指针旁打开剪贴板」。默认在指针所在屏幕的上方居中打开。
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
