# 使用注意事项

[中文](NOTES.md) | [English](NOTES.en.md)

- 非官方项目，注入和改帧可能带来账号风险，请先用小号或离线环境测试。
- 安装或卸载前必须完全退出游戏和菜单栏 App。
- 双击 `Install.command` 或 `Uninstall.command` 即可运行；如果 macOS 拦截，右键选择“打开”。
- 不要同时使用其他会 Hook `CAMetalLayer.nextDrawable` 的插件。
- 键盘快捷键需要给游戏 App 授予输入监控或辅助功能权限；重新安装或重新签名后可能需要重新授权。
- 需要排查问题时，打开“记录诊断日志”，再用“查看诊断文件”打开 `diagnostics.log`。
- 卸载会删除配置、偏好和缓存，且不保留恢复目录。
