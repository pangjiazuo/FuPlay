# FuPlay

FuPlay 能把 iPhone 上的 CarPlay 画面，通过「亿连无线投屏」显示在车机上。连上后，试着直接在车机屏幕上点按或滑动。

需要 iOS 16.4 或更新版本，以及支持亿连无线投屏的车机。目前只传画面，声音不会传到车机。触控效果还要看具体车型。

## 怎么用

1. 从 [Releases 下载 IPA](https://github.com/pangjiazuo/FuPlay/releases/latest)，自行签名后装到 iPhone 上。
2. 打开 FuPlay，点右上角的齿轮，选择「导入配件凭据」。**投屏需要你自己的 MFi 配件凭据，安装包里没有。** [查看凭据准备方法](docs/setup.md#准备配件凭据)
3. 让手机和车机连上同一个 Wi-Fi，在车机上打开「亿连无线投屏」。
4. 在手机上填写 Wi-Fi 名称、密码和实际信道，点「开始投屏」，按提示允许访问本地网络并确认 CarPlay 连接。

投屏时请让 FuPlay 留在前台。想让手机屏幕暗下来，可以点「黑屏投屏」，轻点屏幕就能恢复。锁屏可能会断开连接。

请停车后再操作。亿连的视频传输没有加密，请使用可信的 Wi-Fi。

[用 Xcode 安装、排查连接问题和查看项目来源](docs/setup.md) · [开源许可](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.txt)
