# 版本记录

<p>
  <a href="./CHANGELOG.md"><img src="https://img.shields.io/badge/Language-English-292827?style=flat-square" alt="English" /></a>
  <a href="./CHANGELOG.zh-CN.md"><img src="https://img.shields.io/badge/%E8%AF%AD%E8%A8%80-%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-6E63D6?style=flat-square" alt="简体中文" /></a>
  &nbsp;·&nbsp;
  <a href="./README.zh-CN.md">返回 README</a>
</p>

本文件记录 **无止境 · NonStopWork** 的所有重要版本变更。

---

## [1.6.0] - 2026-12-05

### 变更
- 将合盖手动调暗背光替换为原生显示器待机（`pmset displaysleepnow`），屏幕亮度与自动调节完全交由 macOS 原生管理。
- 开盖时通过 `IOPMAssertionDeclareUserActivity` 主动请求唤醒显示器，并在待机命令延迟返回时自动重试一次唤醒。
- 升级时保留两个屏幕开关的偏好设置，自动丢弃旧版保存的待恢复亮度值。
- 更新应用界面截图，并优化产品页底部下载按钮尺寸。

## [1.5.0] - 2026-12-04

### 新增
- 接入外接显示器时新增「合盖时熄灭外接屏幕」开关（同步支持设置窗口与菜单栏右键菜单）。
- 新增带拖拽安装界面的 DMG 打包脚本（`Scripts/build-dmg.sh`）以及带版本号的 COS 静态站构建脚本（`Scripts/build-cos-site.py`）。
- 产品页补充原生菜单栏截图与合盖息屏说明。

## [1.4.3] - 2026-12-04

### 变更
- 启用全新光圈风格应用图标（`Brand/AppIcon.svg`）与苹方字体标志（`Brand/NonStopWork.svg`）。
- 将系统兼容性说明移至产品页主下载区域附近。

## [1.4.2] - 2026-12-04

### 变更
- 关闭「防止休眠」时，两项计时统一显示为 `--:--:--`。
- 移除设置窗口顶部的冗余状态文案。

## [1.4.1] - 2026-12-04

### 变更
- 精简应用视觉标识，并围绕 MacBook Pro 展示图重构产品介绍页。

## [1.4.0] - 2026-12-04

### 新增
- 全新视觉风格与独立设置窗口外观（`SettingsAppearance.swift`）。
- 新增初版产品官网（`Website/` 及 `Scripts/build-site.sh`）。

## [1.3.0] - 2026-12-04

### 新增
- 新增系统休眠历史检测（`SystemSleepHistory.swift`），若统计周期内发生过系统休眠，自动在对应计时下方显示「曾因休眠中断」。
- 两个开关均关闭时计时显示为 `--:--:--`。

## [1.2.1] - 2026-12-04

### 修复
- 修复在切换电源设置与屏幕亮度期间，原生开关响应卡顿的问题。

## [1.2.0] - 2026-12-04

### 新增
- 新增「距上次开启」与「本次 / 上次熄屏时长」实时计时器（`ScreenOffTimer.swift`）。
- 新增自定义菜单栏状态图标渲染（`StatusIcon.swift`），区分开启（`∞`）与关闭状态。

## [1.1.0] - 2026-12-04

### 新增
- 新增按账户一次性授权机制（`SleepAuthorization.swift`），通过最小权限的 `sudoers.d` 规则仅放行两条固定的 `pmset -a disablesleep` 命令。
- 新增授权逻辑单元测试（`AuthorizationTests.swift`）。

## [1.0.0] - 2026-12-04

### 新增
- **无止境 · NonStopWork** 首个版本发布，基于 Swift 编写的原生 macOS 13+ 菜单栏应用。
- 通过 `pmset -a disablesleep 1` 与 `caffeinate -i -w` 实现合盖防休眠。
- 支持合盖息屏控制、设置窗口、菜单栏快捷操作、简体中文与英文双语界面、通用二进制构建脚本及单元测试。
