# Usage Notes

[English](NOTES.en.md) | [中文](NOTES.md)

- This is an unofficial project. Injection and frame pacing may carry account risk; test with a disposable account or in an offline environment first.
- Quit the game and the menu bar app completely before installing or uninstalling.
- Double-click `Install.command` or `Uninstall.command` to run it. If macOS blocks it, open System Settings → Privacy & Security and click “Open Anyway” at the bottom.
- Do not use other plugins that also hook `CAMetalLayer.nextDrawable`.
- The keyboard shortcut requires Input Monitoring or Accessibility permission for the game app. You may need to grant it again after reinstalling or re-signing.
- To troubleshoot, enable “Record diagnostic log,” then use “View diagnostic file” to open `diagnostics.log`.
- The project uses an ad-hoc signature and is not notarized. When running the installer or menu app on another Mac for the first time, macOS may report that the developer cannot be verified or that the app is damaged. Open System Settings → Privacy & Security and click “Open Anyway” at the bottom; macOS 15 and later no longer support right-click Open as a bypass.
- Uninstalling removes the plugin, menu app, configuration, preferences, and caches. Input Monitoring permissions must be removed manually.
