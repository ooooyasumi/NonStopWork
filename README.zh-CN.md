<div align="center">

<img src="./Brand/AppIcon.svg" alt="无止境 · NonStopWork 应用图标" width="96" height="96" />

# 无止境 · NonStopWork

**让 Mac 合盖后继续保持运行。**<br />
一款原生 macOS 菜单栏应用，专为后台 AI 编程、本地模型推理与长时脚本打造。<br />
项目主页：<a href="https://ooooyasumi.com/products/nonstopwork/">ooooyasumi.com/products/nonstopwork</a>
&nbsp;·&nbsp;
<a href="https://github.com/ooooyasumi/NonStopWork/releases/latest/download/NonStopWork-macOS.dmg">下载 DMG 安装包 (v1.6.0)</a>

<p>
  <img src="https://img.shields.io/badge/macOS-13.0%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 13.0+" />
  <img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel-555555?style=flat-square" alt="通用二进制" />
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <a href="https://github.com/ooooyasumi/NonStopWork/releases/latest"><img src="https://img.shields.io/badge/Release-v1.6.0-6E63D6?style=flat-square" alt="版本 v1.6.0" /></a>
  <a href="https://ooooyasumi.com/products/nonstopwork/"><img src="https://img.shields.io/badge/%E5%AE%98%E7%BD%91-nonstopwork-292827?style=flat-square" alt="产品主页" /></a>
</p>

<p>
  <a href="./README.md">English</a>
  &nbsp;|&nbsp;
  <strong>简体中文</strong>
</p>

<p>
  <a href="https://ooooyasumi.com/products/nonstopwork/">产品主页</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/ooooyasumi/NonStopWork/releases">Releases 下载</a>
  &nbsp;·&nbsp;
  <a href="#功能特性">功能特性</a>
  &nbsp;·&nbsp;
  <a href="#使用说明">使用说明</a>
  &nbsp;·&nbsp;
  <a href="#系统休眠与显示器待机">工作原理</a>
  &nbsp;·&nbsp;
  <a href="#构建和测试">构建和测试</a>
  &nbsp;·&nbsp;
  <a href="./CHANGELOG.zh-CN.md">版本记录</a>
</p>

</div>

---

## 界面预览

<table>
  <tr>
    <td align="center" width="58%">
      <img src="./Website/assets/settings.webp" alt="NonStopWork 设置窗口" width="420" />
      <br />
      <sub>设置窗口与实时计时</sub>
    </td>
    <td align="center" width="42%">
      <img src="./Website/assets/menu-bar.webp" alt="NonStopWork 菜单栏菜单" width="280" />
      <br />
      <sub>菜单栏快捷控制</sub>
    </td>
  </tr>
</table>

## 功能特性

- **合盖持续运行** — 阻止合盖后的系统休眠，让 AI 编程代理、本地模型推理、编译构建与后台脚本不中断运行。
- **原生合盖息屏** — 合盖后自动请求内置屏幕（及可选的外接屏幕）进入原生待机状态，开盖自动唤醒，亮度交由 macOS 原生管理。
- **运行与熄屏计时** — 实时记录「距上次开启」和「本次 / 上次熄屏时长」（`时:分:秒`），若期间发生过系统休眠会自动标记「曾因休眠中断」。
- **一次授权、最小权限** — 首次启用时为当前账户写入仅限两条固定 `pmset` 命令的 `sudoers.d` 规则，之后切换、重启应用或重启 Mac 均无需反复输密码。
- **轻量菜单栏常驻** — 菜单栏 `∞` 图标直观指示运行状态，关闭窗口自动隐藏 Dock 图标，提供简体中文和英文界面。
- **通用二进制支持** — 原生 Swift 构建，同时支持 Apple Silicon 与 Intel 机型，兼容 macOS 13 及以上版本。

## 使用说明

- 「距上次开启」从最近一次成功开启「防止休眠」的点击时刻起算。关掉开关或重启应用后继续累计，下次成功开启时重新计时。
- 「本次熄屏时长」从合盖或系统熄屏开始。开盖且屏幕亮起后，窗口保留这一次完整的熄屏时长。
- 两项时长各自显示小时、分钟、秒。哪一段时间内发生过系统休眠，对应的时长下方就会显示「曾因休眠中断」。关闭「防止休眠」后，两项时长立即显示为 `--:--:--`，已有记录会保留。
- 单独使用 MacBook 时，开启「防止休眠」和「合盖时息屏」，合盖会请求内屏待机，开盖会请求唤醒。亮度由 macOS 管理。
- 接入外接屏幕后，设置和右键菜单会出现「合盖时熄灭外接屏幕」。首次默认关闭，以后记住选择。关闭时，应用跳过整组显示器的待机请求，内屏由 macOS 处理。三个开关都开启时，合盖会让内外屏一起待机。关闭「防止休眠」后，两个屏幕选项一起停用。
- 关闭窗口会收起 Dock 图标。菜单栏的 `∞` 表示正在防止休眠，带斜杠的 `∞` 表示已关闭。单击图标打开设置，右键可以切换功能或退出。

## 系统休眠与显示器待机

开启时，应用确保系统设置为 `pmset -a disablesleep 1`，并运行 `caffeinate -i -w PID`。关闭主开关或退出时，应用只撤销本次会话对休眠设置的更改。

首次需要写入休眠设置时，macOS 会请求一次管理员授权。应用会为当前账户安装一条 sudoers 规则，只允许免密执行两条带固定参数的命令。此后切换、退出、重新打开应用及重启 Mac 都可复用授权。同一账户下的其他程序也可以调用这两条命令。

```sh
/usr/bin/pmset -a disablesleep 0
/usr/bin/pmset -a disablesleep 1
```

授权文件独立于应用，删除应用后仍会保留。如需撤销，退出应用后在终端运行以下命令：

```sh
sudo /bin/rm "/private/etc/sudoers.d/nonstopwork-$(/usr/bin/id -u)"
```

合盖状态来自 IOKit 的 `IOPMrootDomain`。合盖稳定后，应用通过 CoreGraphics 再次检查在线显示器。符合所选条件时，它释放防止显示器空闲休眠的断言，并用 `pmset displaysleepnow` 向系统请求一次显示器待机。`caffeinate -i` 和系统防休眠设置继续生效。同一次合盖中，手动唤醒显示器后可以继续使用。（参见 [Apple 的 `pmset` 手册](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmset/pmset.1)）

开盖会取消排队中的待机请求。已经提交时，应用通过 `IOPMAssertionDeclareUserActivity` 请求唤醒显示器。如果待机命令在开盖后才返回，应用会再请求唤醒一次。屏幕亮度和自动调节始终由 macOS 管理。升级时保留两个屏幕开关的偏好，并丢弃旧版保存的待恢复亮度值。

强制结束进程可能使系统休眠设置暂时保留在会话状态。应用会在更改前保存这项设置的原值，下次启动时尝试恢复。

## 构建和测试

使用包含 Swift 6 和 Swift Testing 的 Xcode 或 Command Line Tools，在仓库根目录运行以下命令：

```sh
./Scripts/test.sh
./Scripts/build-app.sh
open build/NonStopWork.app
```

- **构建通用应用**：`./Scripts/build-app.sh` 生成已本地签名的 Apple Silicon 和 Intel 通用应用。测试使用独立偏好域及模拟的电源和显示设备。
- **打包 DMG 安装镜像**：运行 `./Scripts/build-dmg.sh` 可生成带拖拽安装窗口的 `build/NonStopWork-macOS.dmg`。首次打包需要 Python 3.10 或更高版本及网络连接，打包工具会安装在项目的 `build/dmg-tools/` 中。
- **构建产品官网**：运行 `./Scripts/build-site.sh` 会在 `build/website/` 生成产品介绍页，两个下载按钮都指向本次构建的 DMG。主站产品页位于 [ooooyasumi.com/products/nonstopwork/](https://ooooyasumi.com/products/nonstopwork/)。运行 `python3 Scripts/build-cos-site.py` 可从已构建的网站生成 `build/website-cos/public/` 中的 HTML 和 CSS，相邻的 `cos-objects.json` 列出本版安装包、网页图片、COS 对象路径及 SHA-256。

> 首页的 MacBook Pro 来自 Apple 产品展示的 2880 × 1520 原图（[Apple 原图](https://www.apple.com.cn/v/macbook-pro/liquid-retina-xdr-display/az/images/overview/product-viewer/pv-hero_endframe__gj2vkb4k0y6a_large_2x.jpg)）。页面用遮罩裁出机身，仓库中的 JPG 保留下载时的原始像素。

## 版本记录

完整的历史变更请查看 [CHANGELOG.zh-CN.md](./CHANGELOG.zh-CN.md)（[English Changelog](./CHANGELOG.md)）。
