# 无止境 · NonStopWork

一款原生 macOS 菜单栏应用，可让 Mac 合盖后继续运行后台的 AI 编程、模型推理和脚本。支持 macOS 13 及以上版本，提供简体中文和英文界面。

## 使用

- 「距上次开启」从最近一次成功开启「防止休眠」的点击时刻起算。关掉开关或重启应用后继续累计，下次成功开启时重新计时。
- 「本次熄屏时长」从合盖或系统熄屏开始。开盖且屏幕亮起后，窗口保留这一次完整的熄屏时长。
- 两项时长各自显示小时、分钟、秒。哪一段时间内发生过系统休眠，对应的时长下方就会显示「曾因休眠中断」。关闭「防止休眠」后，两项时长立即显示为 `--:--:--`，已有记录会保留。
- 开启「合盖时关闭背光」，MacBook 合盖后会将内建屏幕的亮度设为零，开盖后恢复合盖前的亮度。应用会记住这个选项。
- 接入外接屏幕后，设置和菜单栏右键菜单会显示「合盖时熄灭外接屏幕」。首次默认关闭，以后记住选择。三个开关都开启时，合盖会让外接屏幕也进入待机。关闭「防止休眠」后，两个屏幕开关一起停用。
- 关闭窗口会收起 Dock 图标。菜单栏的 ∞ 表示正在防止休眠，带斜杠的 ∞ 表示已关闭。单击图标打开设置，右键可以切换功能或退出。

## 电源与亮度

开启时，应用确保系统设置为 **pmset -a disablesleep 1**，并运行 **caffeinate -i -w PID**。关闭主开关或退出时，应用只撤销本次会话对休眠设置的更改。

首次需要写入休眠设置时，macOS 会请求一次管理员授权。应用会为当前账户安装一条 sudoers 规则，只允许免密执行两条带固定参数的命令。此后切换、退出、重新打开应用及重启 Mac 都可复用授权。同一账户下的其他程序也可以调用这两条命令。

~~~sh
/usr/bin/pmset -a disablesleep 0
/usr/bin/pmset -a disablesleep 1
~~~

授权文件独立于应用，删除应用后仍会保留。如需撤销，退出应用后在终端运行以下命令。

~~~sh
sudo /bin/rm "/private/etc/sudoers.d/nonstopwork-$(/usr/bin/id -u)"
~~~

会话期间，IOKit 单独保持显示器唤醒。需要外屏息屏时，应用释放显示器的唤醒请求，再执行 `pmset displaysleepnow`。系统的 `caffeinate -i` 继续运行。开盖时，应用会唤醒由本次操作熄灭的屏幕。[Apple 的 pmset 手册](https://github.com/apple-oss-distributions/PowerManagement/blob/main/pmset/pmset.1)

合盖状态来自 IOKit 的 IOPMrootDomain。应用按 CoreGraphics 的内建显示器标记选择屏幕，通过动态加载的 DisplayServices 读写亮度。这个私有接口的可用性取决于 macOS 和显示器。面板重新上线后会重试待恢复的亮度。[Apple 的 IOPM 定义](https://github.com/apple/darwin-xnu/blob/main/iokit/IOKit/pwr_mgt/IOPM.h) · [DisplayServices 接口用例](https://github.com/nriley/brightness/blob/master/brightness.c)

强制结束进程可能使系统休眠设置或亮度暂时保留在会话状态。应用会在更改前保存恢复值，下次启动时尝试恢复。

## 构建和测试

使用包含 Swift 6 和 Swift Testing 的 Xcode 或 Command Line Tools，在仓库根目录运行以下命令。

~~~sh
./Scripts/test.sh
./Scripts/build-app.sh
open build/NonStopWork.app
~~~

构建脚本生成已本地签名的 Apple Silicon 和 Intel 通用应用。测试使用独立偏好域及模拟的电源和显示设备。

运行 `./Scripts/build-dmg.sh` 可生成带拖拽安装窗口的 `build/NonStopWork-macOS.dmg`。首次打包需要 Python 3.10 或更高版本及网络连接，打包工具会安装在项目的 `build/dmg-tools/` 中。

运行 `./Scripts/build-site.sh` 会在 `build/website/` 生成产品介绍页，两个下载按钮都指向本次构建的 DMG。

主站产品页位于 [ooooyasumi.com/products/nonstopwork/](https://ooooyasumi.com/products/nonstopwork/)。运行 `python3 Scripts/build-cos-site.py` 可从已构建的网站生成 `build/website-cos/public/` 中的 HTML 和 CSS。相邻的 `cos-objects.json` 列出本版安装包、网页图片、COS 对象路径及 SHA-256。

首页的 MacBook Pro 来自 Apple 产品展示的 2880 × 1520 原图。页面用遮罩裁出机身，仓库中的 JPG 保留下载时的原始像素。[Apple 原图](https://www.apple.com.cn/v/macbook-pro/liquid-retina-xdr-display/az/images/overview/product-viewer/pv-hero_endframe__gj2vkb4k0y6a_large_2x.jpg)
