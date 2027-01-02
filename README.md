<div align="center">

# StarMark 星拓

**为照片添加拍摄参数、签名和动态水印**

<p>
  <img src="https://img.shields.io/badge/Beta-69-996315?style=flat-square" alt="Beta 69" />
  <img src="https://img.shields.io/badge/Android-13%2B-26734C?style=flat-square" alt="Android 13 及以上" />
  <img src="https://img.shields.io/badge/MIUIX-0.9.5--rc08-2468C9?style=flat-square" alt="MIUIX 0.9.5-rc08" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MITNC--1.1-515865?style=flat-square" alt="源码许可 MITNC 1.1" /></a>
</p>

**[从 GitLab 下载](https://gitlab.com/Lorandal/StarMark/-/releases) · [从 GitHub 下载](https://github.com/Lorandal/StarMark/releases) · [更新日志](update.md)**

[核心功能](#核心功能) · [水印与字体](#水印与字体) · [导出与隐私](#导出与隐私) · [安装与升级](#安装与升级) · [从源码构建](#从源码构建) · [致谢与许可](#致谢与许可)

</div>

## 核心功能

<table>
  <tr>
    <td width="50%" valign="top">
      <strong>拍摄信息</strong><br />
      从照片读取机型、焦距、光圈、快门、ISO、时间和地点。可按系列浏览预设机型，也可用中文品牌名或别名搜索。
    </td>
    <td width="50%" valign="top">
      <strong>水印编辑</strong><br />
      边调整边预览文字、图片签名、背景和位置。支持自选文字颜色的模板可以直接输入或粘贴 HEX 色值。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <strong>动态照片</strong><br />
      新春、运动和新年系列共 8 款水印支持动态预览，导出 Live 照片时水印也能随画面播放。
    </td>
    <td valign="top">
      <strong>多图编辑</strong><br />
      逐张调整照片，导出前预览「各自水印」或「统一水印」。统一水印只用于本次导出，保留每张照片原有的编辑结果。
    </td>
  </tr>
  <tr>
    <td valign="top">
      <strong>收藏与草稿</strong><br />
      可收藏常用水印，快速找回最近用过的 8 款。编辑时支持撤销、重做，最多保留 20 条草稿。
    </td>
    <td valign="top">
      <strong>界面与大屏</strong><br />
      折叠屏内屏和平板横屏时，左侧预览照片，右侧调整水印。柔光效果可选「柔光磨砂」「MIUIX玻璃」或「关」，兼容设备还可选「柔光玻璃」。
    </td>
  </tr>
</table>

## 水印与字体

安装后即可离线使用 **17 款水印**，涵盖徕卡、标准、打卡和经典。下载其余 67 款后，共有 **11 类、84 款**，包括胶片、运动及节日系列。

- **水印下载**　首次启动时可选择下载水印合集。默认从 GitLab 下载，连接异常时会尝试 GitHub。稍后可在「设置 → 资源下载」补齐缺失的水印或检查更新，已是最新版本的水印无需重复下载。
- **MiSans 字体**　系统正在使用 MiSans 时无需下载。使用其他字体时，可在同意字体许可后从[小米官网](https://hyperos.mi.com/font/zh/download/)下载。
- **自定义模板**　支持水印 ZIP、水印合集和 StarUW 模板包。网页工作台使用样张设计模板，导入应用后即可用于自己的照片。

从相册或文件管理器选择「分享 → StarMark 星拓」，可导入单张或多张照片、水印包、字体和图片素材。

## 导出与隐私

照片编辑和导出在设备上完成。检查应用更新、下载水印或字体时需要联网。

| 导出选项 | 说明 |
| --- | --- |
| 清晰度与尺寸 | 单张和多图均可分别调节清晰度和尺寸，范围为 1%–100%。可查看预计文件大小和像素尺寸，并保存导出预设 |
| 嵌入原片 | 默认开启。关闭可减小文件体积，之后无法从成片还原原片 |
| 隐私副本 | 适用于静态 SDR 照片。移除拍摄元数据和嵌入的原片，可另外隐藏水印中的地点。原画面中已有的文字仍会保留 |
| HDR 与 Live | 保留效果取决于原文件格式、导出设置和设备能力 |

自动移除相机水印属于实验性功能，仅处理带有可验证恢复数据的照片。JPEG 重新编码可能产生画质损失。

## 安装与升级

支持 Android 13 及以上版本。多数手机和平板请选择 `arm64-v8a` 安装包。发布页提供同名 `.sha256` 文件和 `SHA256SUMS.txt`，可核对安装包完整性。

应用启动时会自动检查更新，也可在「关于」中手动检查。默认优先从 GitLab 下载更新。开启通知后，可在通知栏查看后台下载和批量导出进度。

Beta 与正式版共用应用标识 `com.realize.starmark`。使用官方签名的新版可覆盖升级。开发版独立安装，草稿和设置分开保存。

## 从源码构建

公开测试源码位于 [GitLab](https://gitlab.com/Lorandal/StarMark) 和 [GitHub](https://github.com/Lorandal/StarMark) 的 `Beta` 分支。界面基于 Kotlin 和 Jetpack Compose，Flutter 与 Dart 负责水印排版和绘制，Android 原生层处理照片编码与拍摄信息。

1. 配置 Flutter、JDK 和 Android SDK。公开源码不附带字体文件，请按 `pubspec.yaml` 的声明准备已获授权的字体资源。
2. 在 `version.properties` 中设置 `channel=Dev`，并将 `iteration` 设为 `0` 至 `49` 或 `100` 至 `499` 之间的整数。
3. 在项目根目录获取依赖并构建开发版。

```powershell
./scripts/flutter.ps1 pub get
./scripts/flutter.ps1 build apk --debug
```

自行构建使用本地开发签名，不能覆盖官方发布包。

## 致谢与许可

感谢 [MIUIX](https://github.com/compose-miuix-ui/miuix)、[Flutter](https://github.com/flutter/flutter)、[Haze](https://github.com/chrisbanes/haze)、[AndroidX Media3](https://github.com/androidx/media) 和 [mozjpeg](https://github.com/mozilla/mozjpeg) 等项目。

StarMark 自有代码采用 [MITNC 1.1（MIT + No Capture）](LICENSE) 源码可用许可证。字体、水印素材和第三方组件分别遵循各自的许可条款。
