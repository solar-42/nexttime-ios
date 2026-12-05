# NextTime iOS

本机保存的个人观演日记：回忆、足迹、演出资料和设置。SwiftUI 原生 iPhone 应用，最低 iOS 18。

本仓库是从 1.0.4（构建 5）整理出的独立公开源码版本。正式商店图标和开发者头像以可重建的几何占位图替代；不包含签名、账号、真实回忆或发布后台资料。

## 功能

- 文字、照片和视频副本组成的个人记录；想去、线上／线下看过和整理状态。
- 用户主动导入 .nexttime 文件，按年份、地区和类型筛选演出资料。
- 系统分享面板导出文件或图片；收到的回忆保留来源，不自动计入本人足迹。
- Apple MapKit 展示本地场馆图钉，标准／卫星／混合地图；不读取实时位置。
- 独立页面横幅、昵称头像、外观设置及仅清除本应用数据的重置功能。

无应用账号、自建云同步、在线资料流、广告或行为分析。MapKit 底图、主动外链和系统云端文件取回可能联网；这不是完全断网应用。

## 构建

需要 macOS、Xcode（Swift 6 与 iOS 18 SDK 或更新版本）。当前公开快照在 Xcode 27.2 验证；不声称已测试所有较旧 Xcode。

打开 ios/NextTime/NextTime.xcodeproj，选择 NextTime scheme 和 iPhone 模拟器。无需 Node、fddm 数据仓库或签名证书即可构建：本地校验器已随源码提供。

命令行构建：

    xcodebuild -project ios/NextTime/NextTime.xcodeproj -scheme NextTime       -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator'       -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build

真机安装须使用你自己的开发者 Team 和唯一 Bundle ID；发行自己的版本前还应调整名称、支持链接及隐私说明，按实际功能完成平台与当地合规手续。不要使用他人的签名材料。

## 测试

在仓库根目录运行：

    swift test --package-path ios/NextTime/Core --scratch-path .build/core

该命令测试 Core、归档校验、存储／分享、重置隔离、隐私清单和测试样例。两项跨语言导入测试需要下述互操作夹具；普通 swift test 会明确跳过它们。

完整 fddm 互操作与重新生成校验器见 [开发工具说明](docs/DEVELOPMENT.md)。Python 可重建占位图：

    python3 scripts/generate-placeholder-assets.py

## 文件格式与数据

.nexttime 协议和校验逻辑来源为 [solar-42/fddm](https://github.com/solar-42/fddm)。本仓库固定校验器来源修订，不在运行时联网获取协议或数据。
测试夹具见 [docs/test-fixtures](docs/test-fixtures/README.md)；真实公共演出目录仍独立维护，私人内容不应提交到 Git。

## 公开范围

- ios/NextTime/App：界面和本地应用状态。
- ios/NextTime/Core：可测试的存储、导入导出和媒体处理代码。
- ios/NextTime/Tools：工程生成、校验器生成、互操作及可选模拟器算法验证工具。
- docs/test-fixtures：原创虚构测试文件。
- 不包含 PWA、旧实验应用、真实目录数据、设计参考图、内部审核／备案材料、证书、密钥、模拟器录像或构建缓存。

UI 自动化探索脚本依赖原工作区和临时模拟器环境，未作为可直接运行的测试套件发布。核心测试与构建命令在公开目录单独验证。

## License

原创源码、工具、文档、测试和占位图采用 [Apache License 2.0](LICENSE)。
它允许按条款修改、再分发和商业使用，并包含明确的专利许可条款；保留许可及相应通知。
字体仍采用 SIL OFL-1.1，文件校验器的依赖保留各自许可，详见 [第三方声明](THIRD_PARTY_NOTICES.md)。
名称不授予商标或背书权利，用户导入内容也不由本许可证授权。

公开源码问题请提交 GitHub issue；官方 App 使用支持见 https://nexttime.solar42.cc/。
