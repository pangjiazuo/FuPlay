# FuPlay 安装与测试

## 准备配件凭据

iOS 签名用于安装 App，MFi 配件凭据用于连接 CarPlay。两者都需要。请只使用你有权使用的配件证书和配套私钥。

1. 在 Mac 上下载本项目源码并安装 Xcode。在项目根目录新建 `offline-mfi` 文件夹，放入自己的 `certificate.p7b` 和 `identity.pk8`。
2. 打开终端，在项目根目录运行 `sh Tools/resources.sh --export`，会生成 `offline-mfi/FuPlay-Identity.plist`。已有同名文件时脚本会停止，以免覆盖。
3. 将文件安全传到自己的 iPhone，在 FuPlay 的「设置」里点「导入配件凭据」，选中这个文件。导入成功后，凭据保存在本机钥匙串，可在设置里删除。

**导入文件含有明文私钥，请勿分享或提交到仓库。** 导入成功后，请删除手机和 Mac 上用于传输的 plist 副本，妥善保管原始凭据。

## 用 Xcode 安装

用 Xcode 打开 `FuPlay.xcodeproj`，选择 FuPlay 目标，在 Signing & Capabilities 选择自己的 Team。如标识符已被占用，请改用自己的唯一 Bundle Identifier。连接已开启开发者模式的 iPhone，选为运行设备，按 ⌘R。

Debug 构建会在本地凭据齐全时自动打包，供本人测试，不需要再导入。**不要分享带凭据的 Debug 构建或缓存。** Release 构建始终排除这些文件，需要在手机上导入。

## 设置与 Wi-Fi

- 右上角齿轮内可查看权限管理、连接记录和版本号。首次开始投屏时允许本地网络访问，若已拒绝可从权限管理前往系统设置修改。
- 签名支持 Access Wi-Fi Information 时，将目标的 TDS_WIFI_ENTITLEMENTS 设置为 App/FuPlay.entitlements，使用含有 com.apple.developer.networking.wifi-info 的描述文件重新签名。允许使用期间访问精确位置后，App 在打开和返回前台时读取当前网络名。连接中不会更改本次投屏使用的名称。
- 当前签名缺少此能力时，直接启动会显示上次填写的名称。可在 iPhone「快捷指令」新建操作，先「获取网络详细信息」选择 Wi-Fi 的网络名称，然后添加「填写 FuPlay Wi-Fi 名称」，把上一操作的结果作为参数。用该快捷指令启动 FuPlay 即可带入网络名。也可以将这两个动作放入打开 FuPlay 时运行的个人自动化。
- 密码不会写入偏好设置。名称改变时会清空当前密码。

## 实车检查

- 让 iPhone 和车机接入同一个允许设备互访的网络，车机打开亿连无线投屏，允许 App 访问本地网络。请在可信网络使用，亿连视频通道没有加密。
- App 通过 Bonjour 自动连接首个发现的亿连车机，测试时请只开启目标车机的亿连服务。
- 填写 iPhone 当前 Wi-Fi 名称、密码和实际信道，点击「开始投屏」。App 与车机协商尺寸后启动本机 CarPlay。请确认系统提示并保持 App 在前台。手机不显示视频预览。点「黑屏投屏」可在前台显示纯黑画面，轻点恢复。锁屏或切换应用时保留连接并申请有限后台时间，系统挂起后仍可能断连。
- 首帧显示后直接在车机上操作。连接时自动按车机原始分辨率与协商的视频尺寸映射单指坐标。0x20 的字段布局为推测，尚待实车验证。每次连接的前 6 条触摸报文会记入连接记录，分享前请注意其中包含触点位置。
- 右上角可查看和分享本次运行记录。检查是否出现回连、尺寸、MFi 认证、视频接收和首帧写出。投屏中表示已完成首帧写入，实际显示需看车机。若 CarPlay 启动失败，检查信道、iOS 版本及 CarPlay 系统提示。
- 测试停止和再次连接。暂不处理音频转发、USB、Wi-Fi Direct 组网或要求额外许可的车机。沿用安卓握手字段以进入已验证的 H.264 模式。视频仅做传输解密和封包，不解码、不重新编码。连接记录每约 5 秒报告接收和写出速率，写出速率不代表车机实际显示帧率。等待 CarPlay 启动时按协议发送空帧，车机若提前超时需要结合实车记录调整。

## 本地验证

下面的签名测试需要先把自己的配件凭据放到 `offline-mfi/`。在项目根目录执行以下命令。测试占用 10920–10922 和 10930 端口。在可信网络运行。

```sh
xcodebuild -project FuPlay.xcodeproj -scheme FuPlay -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
bash Tests/check.sh "$PWD/DerivedData/Build/Products/Debug-iphoneos/FuPlay.app"
```

模拟车机使用回环地址，验证 MFi 本地签名、PXC 双通道、控制、自动坐标映射及模拟按下、移动、抬起，以及模拟 H.264 参数集与关键帧封包。未覆盖 Bonjour、私有系统接口、实际 CarPlay 视频和实车解码。

## 来源

本机接收部分基于 [TDS Car Kit](https://github.com/thomasdye12/tds-car-kit/tree/d383a1b3b89b6af61a4f4ef7a9bce60a77a05055)，保留 LICENSE、第三方声明和 BigInt 许可。工程改为 iPhone 目标，替换界面与资源打包，调整停止逻辑。CoreAccessories 私有接口可能因 iOS 版本或权限而不可用。亿连部分依据项目交接报告及 easyconn-dev/easytest 编写。
