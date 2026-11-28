# Metal Frame Limiter (MFL)

[中文](README.md) | [English](README.en.md)

## 简介

Metal Frame Limiter 是一个面向 **PlayCover / PlayTools** 的 macOS 帧率限制工具，它通过控制游戏 Metal 呈现路径中的 `CAMetalLayer.nextDrawable` 节拍，让游戏按指定目标帧率获取 drawable，并提供一个菜单栏控制面板。

![Metal Frame Limiter 菜单栏控制面板](image.png)

## 风险

- 非官方项目，与米哈游、PlayCover、PlayTools 无隶属关系。
- 注入插件和修改呈现节拍可能违反游戏服务条款，存在账号风险。
- 请先使用小号或离线环境验证；使用风险由使用者自行承担。
- 不提供反作弊绕过、完整性校验绕过或账号修改功能。

## 功能

- **限制帧率**：通过限制 `CAMetalLayer.nextDrawable` 的呈现节拍来限制游戏帧率。
- **控制面板**：菜单栏 App，支持快捷预设、目标帧率和按下行为。
- **键盘快捷键**：需要输入监控权限。
- **手柄快捷键**：使用 `GCController.input` 事件。

## 适用条件

- 最新版 PlayCover + PlayTools。
- 游戏通过 `CAMetalLayer.nextDrawable` 呈现画面。
- 其他插件不能已经占用或替换同一条 `nextDrawable` Hook。
- 安装、卸载和测试前先完全退出游戏。

## 安装与卸载

下载 Release 中的 `MetalFrameLimiter-<version>.zip`，解压后双击 `Install.command` 安装，双击 `Uninstall.command` 卸载。

安装脚本会把 dylib 放入 PlayCover 的 `UserPlugins`，把菜单 App 放入 `MetalFrameLimiter` 控制目录，并写入默认配置。

首次使用键盘快捷键时，需要在“系统设置 → 隐私与安全性 → 输入监控/辅助功能”中给游戏 App 授权。

卸载会删除插件、菜单 App、配置、偏好和缓存；TCC 权限需要手动移除。

## 构建

需要 Xcode Command Line Tools：

```sh
cd MetalFrameLimiter
make build
make test
make release
```

产物：

```text
build/MetalFrameLimiter.dylib
build/MetalFrameLimiterMenu.app
release/MetalFrameLimiter-<version>.zip
```

## 诊断

需要排查问题时，在菜单中开启“记录诊断日志”，日志会写入 `MetalFrameLimiter/log/diagnostics.log`，可用菜单里的“查看诊断文件”直接查看。

## 许可证

GPL-3.0-only。见 [LICENSE](LICENSE)。
