# DashCast.Ford · CarPlay 亿连投屏（福特车机适配版）

面向支持无线 Wi-Fi 亿连（EasyConn / CarbitLink）的车机与仪表的 iPhone CarPlay 投屏实验项目。应用在 iPhone 上建立本机 CarPlay 会话，经 VideoToolbox 实时转码后通过亿连兼容的 Wi-Fi 通道发送 H.264 画面，并支持将车机屏幕触控回传给 CarPlay。

本项目基于 [shaoqilan/DashCast.Haojue](https://github.com/shaoqilan/DashCast.Haojue)（其上游为 [thomasdye12/tds-car-kit](https://github.com/thomasdye12/tds-car-kit)）二次开发，继续采用 **GPL-3.0-or-later** 许可。完整项目谱系与第三方归属见 [NOTICE](NOTICE)、[LICENSE](LICENSE) 与 [第三方声明](THIRD_PARTY_NOTICES.txt)。

> 非 Apple、福特（Ford）、豪爵或亿连（Carbit）官方产品，未获其背书，不宣称 MFi 认证。兼容性以实际车机、手机和 iOS 版本实测为准。

## 相对上游的新增适配内容

面向 **2022 款改款福特蒙迪欧 27 英寸横屏（4032×756 / 推荐半屏显示）** 及其他无线亿连车机，在保留原 `800×384` 豪爵仪表兼容性的基础上进行了如下改造：

- **动态分辨率与亿连协商适配**：放开上游固定 `800×384`、`fps=0` 与 `4 Mbps` 的强校验，支持最大 `4096×4096` 视频协商；按车机 `0x0010` 请求的分辨率、帧率与码率动态调整输出，并在占位帧尺寸不一致时按车机尺寸即时重编码。
- **宽屏分辨率预设与自动匹配**：设置页恢复分辨率选择，默认 **自动匹配车机（默认 2016×756 蒙迪欧半屏）**，另提供 `2016×756`、`1920×720`、`1600×720`、`1280×720`、`1024×600`、`800×480`、`800×384` 预设；首次连接成功后自动记住车机协商尺寸，方便下次点对点渲染 CarPlay。
- **高分辨率 H.264 转码升级**：将 VideoToolbox 编码级别由 `Baseline 3.0` 升级为 `Baseline AutoLevel`，并按像素规模动态分配目标码率（如 `800×384` 保持 4 Mbps，`2016×756` 使用 8 Mbps，更大宽屏最高 10 Mbps）。
- **大屏物理尺寸（Retina 比例）适配**：大屏 CarPlay 按约 155 PPI 动态计算物理宽高（如 `2016×756` 约 `330×124 mm`），在 27 英寸半屏上呈现更舒适的 2x 布局比例；小屏仪表仍维持原 180 mm 基准。
- **车机触控回传**：接入亿连 `0x40010` 单指触控事件（按下/移动/抬起），按等比缩放区域反向映射至 CarPlay HID 坐标，并在设置中提供“车机触控回传”开关（默认开启）。

## 原有核心功能（继承自上游）

- 独立连接车机/仪表与开启 CarPlay；支持占位画面、手机端预览与点击全屏。
- 兼容标准 Carbit 仪表二维码与手动 IP 配置；无 IP 时尝试 `_EasyConn._tcp` mDNS 与系统 Wi-Fi 网关候选，握手成功才算连接。
- 声音由 iPhone 当前输出设备播放（车机场景建议手机直接连车机蓝牙音频），不创建虚拟 CarPlay 音频路由。
- 支持左右舵、方角画面、可配置 CarPlay 控制端口、仪表天气查询（Open-Meteo）、快捷指令自动化、可选静音音频/实时活动与 BLE 后台保活实验。
- 完整日志保存到文件 App 的应用 `Logs` 目录；认证文件支持安装包优先、应用 `Identity` 文件夹备用。

## 使用说明

1. 从本仓库 GitHub Actions 下载并校验未签名 IPA，自行签名安装（建议保留实时活动扩展 `TDSCarKitActivity.appex`）。
2. **仅测试车机亿连通道（无需证书）**：先让 iPhone 连上车机无线亿连 Wi-Fi，允许本地网络权限，填写车机 Wi-Fi 配置（IP 可留空自动发现）后点击连接。若车机走兼容的明文亿连协议，车机屏会显示占位画面，且可在 `Logs` 中查看车机协商的分辨率、帧率、码率及触控日志。
3. **开启本机 CarPlay（需自备认证文件）**：在文件 App → “我的 iPhone → 仪表投屏 → `Identity`” 中放入有权使用的整套认证文件（`certificate.p7b`、`leaf.cer`、`private.x963`）；公共仓库和公共 IPA 不提供任何证书或私钥。
4. 蒙迪欧 27 英寸屏建议先以车机分屏/半屏打开亿连；若车机以全屏发起连接，可在设置中将 CarPlay 分辨率切换为 `2016 × 756（蒙迪欧半屏）`。
5. 排查问题时可导出 `Logs`；分享日志前请自行检查是否包含不希望公开的网络或设备信息。

认证文件格式、GitHub 构建参数、安装与本地开发步骤见 [构建与安装](docs/BUILDING.md)。

## GitHub Actions 构建

向 `main` 推送或手动运行 **Unsigned iOS IPA** 工作流，会自动执行项目校验、协议/音频/视频与宽屏转码冒烟测试，并构建 arm64 Release 未签名 IPA。手动运行可选填 `version` 和 `build_number`。

[打开 Actions](https://github.com/ccb6d/DashCast.Ford/actions/workflows/unsigned-ios.yml)。产物包含 `DashCast-Haojue.ipa`、SHA-256 校验文件及构建诊断资料。无需配置签名或个人 Wi-Fi secrets。

## 项目结构

| 目录 | 内容 |
| --- | --- |
| `App` | iPhone 界面、本机 CarPlay、亿连动态协商/触控回传与系统桥接 |
| `Sources` | 协议、加密、视频配置与媒体基础代码 |
| `Activity`、`Shared` | 实时活动扩展及共享模型 |
| `Tests`、`Tools` | 协议单测、宽屏转码/触控冒烟测试与构建校验工具 |
| `ThirdParty` | 第三方许可声明 |

内部 Xcode 工程名及 Bundle ID 沿用上游 `TDSCarKit` / `local.tds.carkit`。本地认证目录与构建产物均不纳入本公共仓库。

## 许可证与上游归属

本项目是 [shaoqilan/DashCast.Haojue](https://github.com/shaoqilan/DashCast.Haojue) 与 [thomasdye12/tds-car-kit](https://github.com/thomasdye12/tds-car-kit) 的衍生作品，继续遵循 **GPL-3.0-or-later**，完整保留原版权、SPDX 与来源标注。AirPlay/MFi 协议部分参考或改编自 PlayPort、DiPlay/xcertplay；内置 BigInt 按 MIT 许可保留；天气数据来自 Open-Meteo（CC BY 4.0）。详见 [NOTICE](NOTICE) 与 [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt)。

源码许可证不授予 Apple、Ford、豪爵、Carbit 商标使用权，也不授予 MFi 证书、私钥或厂商 SDK 授权材料的再分发权。请勿将任何私有证书、私钥或个人配置提交到公共仓库。
