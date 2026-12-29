# NextTime iOS

本机保存的个人观演日记：回忆、足迹、演出资料和设置。SwiftUI 原生 iPhone 应用，最低 iOS 18。

本仓库提供 **1.1.0（构建 6）** 的独立公开源码。正式商店图标和开发者头像以可重建的几何占位图替代；不包含签名、账号、真实演出目录、个人回忆或发布后台资料。详见[更新记录](ios/NextTime/CHANGELOG.md)和[公开范围](docs/PUBLICATION_SCOPE.md)。

## 功能

- 回忆首页用票根倒数下一场「想去」的演出。日期可以留空，或只记到年、月。
- 按歌手、年份、城市和收藏筛选演出。公共资料支持增量更新、完整下载和回退，手动导入的档案独立保留。
- 从系统分享面板或粘贴入口接收 B 站链接。按 BV 号和分 P 匹配演出，无法唯一匹配的链接留在「待整理」。
- 从相册或文件批量添加照片和视频，按拍摄日期整理、关联演出，也可撤销最近一批关联。
- 线下足迹按演出去重，线上场次单列。用 Apple MapKit 查看场馆，不读取实时位置。
- 分享单场回忆，或跨筛选多选、导出全部回忆。导入时默认存为收到的回忆；选择「恢复我的备份」可恢复本人的可编辑记录。

个人日记保存在本机，不需要应用账号，没有自建云同步、广告或行为分析。公共资料自动更新默认开启，可在「设置 → 演出资料更新」中关闭。更新会访问 `fddm.pyln.fun`，不会上传个人回忆或媒体。MapKit 底图、主动外链和系统云端文件取回也可能联网。

## 构建

需要 macOS、Xcode（Swift 6 与 iOS 18 SDK 或更新版本）。当前公开快照在 Xcode 27.2 验证；不声称已测试所有较旧 Xcode。

打开 `ios/NextTime/NextTime.xcodeproj`，选择 `NextTime` scheme 和 iPhone 模拟器。无需 Node、fddm 数据仓库或签名证书即可构建：本地校验器已随源码提供。

命令行构建：

```sh
xcodebuild -project ios/NextTime/NextTime.xcodeproj -scheme NextTime \
  -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

真机安装须为主应用和分享扩展配置自己的开发者 Team、不同的 Bundle ID 和同一个 App Group，详见[开发工具说明](docs/DEVELOPMENT.md#分享扩展与媒体导入验收)。发行自己的版本前还应调整名称、支持链接及隐私说明，按实际功能完成平台与当地合规手续。不要使用他人的签名材料。

## 测试

在仓库根目录运行：

    swift test --package-path ios/NextTime/Core --scratch-path .build/core

该命令测试 Core、归档校验、存储／分享、重置隔离、隐私清单和测试样例。普通 `swift test` 会跳过需要外部资料、合成媒体、跨语言夹具、带离线资料的应用包或在线镜像的集成测试。

完整 fddm 互操作与重新生成校验器见 [开发工具说明](docs/DEVELOPMENT.md)。Python 可重建占位图：

    python3 scripts/generate-placeholder-assets.py

## 文件格式与数据

`.nexttime` 协议和校验逻辑来源为 [solar-42/fddm](https://github.com/solar-42/fddm)。单场分享沿用 content v3，多场回忆包使用 content v4。校验器随应用提供，不在线加载代码。回忆包未加密，分享前请核对包含的照片、视频和个人备忘。

商店版 1.1.0 内置 [fddm r8](https://github.com/solar-42/fddm/releases/tag/catalog-r8) 的 597 场演出。公开源码默认不带这份数据，可在运行时联网获取公共资料，或按[开发工具说明](docs/DEVELOPMENT.md)在构建前校验并加入 r8 离线资源。

测试夹具见 [docs/test-fixtures](docs/test-fixtures/README.md)；真实公共演出目录仍独立维护，私人内容不应提交到 Git。

## 公开范围

- ios/NextTime/App：界面和本地应用状态。
- ios/NextTime/Share：接收链接和文本的系统分享扩展。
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

公开源码问题请提交 GitHub issue；官方 App 请参阅[使用帮助](https://fddm.pyln.fun/support/)和[隐私政策](https://fddm.pyln.fun/privacy/)。
