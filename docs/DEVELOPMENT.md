# 开发工具与可复现输入

普通 Xcode 构建和 Swift Core 测试不需要下载 fddm 或 npm 依赖。

重新构建校验器或运行跨语言互操作时，需要 Node.js 22+、npm、Git。请在本仓库根目录执行以下命令，使用单独的依赖目录，不要在自己的 fddm 工作分支上应用补丁：

    git clone https://github.com/solar-42/fddm.git .dependencies/fddm
    git -C .dependencies/fddm checkout --detach c2f5fc85a6de6c47f2f330c797b8e3d68256d137
    git -C .dependencies/fddm apply "$PWD/ios/NextTime/Tools/fddm-v4.patch"
    npm ci --prefix .dependencies/fddm --ignore-scripts
    npm ci --prefix ios/NextTime/Tools --ignore-scripts

1.1.0 随附的校验器来自开发修订 `64bca2094152058e19891ccc31a236d8eb3e86c9`，无需从远端检出这个修订。上面的公开基线加上 [content v4 兼容补丁](../ios/NextTime/Tools/fddm-v4.patch) 提供校验器和互操作测试用到的脚本。补丁只用于本地工具，不改变演出数据；每个干净的基线只应用一次。

`.dependencies` 和 `node_modules` 被 Git 忽略。也可以将 `FDDM_DIR` 设为已应用补丁的依赖目录的绝对路径。

完整跨语言测试：

    zsh ios/NextTime/Tools/test-interoperability.zsh

工具在临时目录生成合成文件，运行 Swift 测试，再用 fddm 验证 Swift 导出文件。
默认 Swift 构建缓存位于 .build/core，可用 NEXTTIME_SWIFT_BUILD_DIR 覆盖。

## 本机品牌图片

若有原版图片，在 `ios/NextTime/App/Assets.xcassets/` 下另建 `PrivateNextTimeBrand.imageset`、`PrivateSolar42Avatar.imageset`、`PrivateAppIcon.appiconset`，分别复制对应原版图集的内容，保留内部文件名。前两组用于关于页，缺少时分别回退为占位图。要启用桌面图标，在 `ios/NextTime/PrivateBrand.xcconfig` 中写入 `ASSETCATALOG_COMPILER_APPICON_NAME = PrivateAppIcon`。这三组图片和本机配置均由 Git 忽略。移除本机配置即可恢复默认桌面图标。

## 1.1.0 离线演出资料与集成测试

普通源码构建不带真实目录。要让首次启动在无网络时也能浏览 r8，从 [catalog-r8](https://github.com/solar-42/fddm/releases/tag/catalog-r8) 下载 `latest.json`、`manifest.json` 和 `snapshot.ndjson.gz` 到同一目录，构建前执行以下命令（不要重压缩或重新格式化）：

    python3 ios/NextTime/Tools/stage-seed.py /absolute/release/r8

脚本先验证固定的 `latest.json` SHA-256，再逐级检查 `manifest.json`、`snapshot.ndjson.gz`。三个 `App/fddm-seed-*.bin` 仅供本机构建，被 Git 忽略；不要把演出数据提交到源码仓库。数据许可见 THIRD_PARTY_NOTICES.md。

以下命令在上一节跨语言测试的基础上验证 r6 → r7、r7 → r8、离线资源及真实镜像，路径请替换为本机绝对路径：

    NEXTTIME_RELEASES=/absolute/release \
    NEXTTIME_APP_BUNDLE=/absolute/build/NextTime.app \
    NEXTTIME_TEST_LIVE=1 zsh ios/NextTime/Tools/test-interoperability.zsh

`NEXTTIME_RELEASES` 下应有 `r6/`、`r7/`、`r8/`，均需上述三个原始文件。r7 另需 `delta-from-6.ndjson.gz`，r8 另需 `delta-from-7.ndjson.gz`。后两个选项可各自省略。联网测试以 r8 为当前版本，仅在显式启用时访问镜像；镜像升级后需先核对预期版本。默认不联网。

## 分享扩展与媒体导入验收

`NextTime` 与 `NextTimeShare` 共用 `NextTime.entitlements`。真机签名前，需要为主应用 `cc.solar42.nexttime` 和扩展 `cc.solar42.nexttime.share` 配好同一个 `group.cc.solar42.nexttime` App Group，并确认两份签名描述文件都授权该组。独立开发者如改用自有标识，请同时调整生成脚本、entitlements、`ShareInbox.shared` 和配置测试，重新生成工程。无签名构建只证明编译及扩展嵌入，不证明可以访问共享容器。

扩展只保存经规范化的链接、标题、系统生成的收件 ID 和时间，不读取主应用日记。主应用持久化后才清理对应收件文件。完整链接按 BV 号和分 P 比较；短链不联网展开。重置应用会清空共享收件箱。

在仓库根目录用带 libx264 的 ffmpeg 生成合成测试素材（25 张 JPEG、25 段无声 MOV），无需个人相册。目标子目录必须不存在：

    fixtures=$(mktemp -d)
    zsh ios/NextTime/Tools/make-intake-fixtures.zsh "$fixtures/media"
    NEXTTIME_MIXED_MEDIA="$fixtures/media" \
    NEXTTIME_RELEASES=/absolute/release \
    NEXTTIME_APP_BUNDLE=/absolute/build/NextTime.app \
    NEXTTIME_APP_INFO_PLIST=/absolute/build/NextTime.app/Info.plist \
    NEXTTIME_TEST_LIVE=1 zsh ios/NextTime/Tools/test-interoperability.zsh

上面的命令沿用前文的 `FDDM_DIR`。不设置 `NEXTTIME_MIXED_MEDIA` 会跳过实际文件的混合转码测试。测试范围包括无扩展名旧任务迁移、原始拍摄日、去重、持久化、批量关联和撤销；不模拟系统选取器。

真机另验：从系统分享表单分别发送链接和分享文案，验证取消、首次离线冷启动、回到前台和重复发送；确认点按粘贴前不读取剪贴板正文。在相册与文件中混选照片和视频，核对无日期、同日多场、失败重试、最近删除恢复及撤销后的文件可读性。仅在专用测试设备和测试数据上验证重置。

## 多场回忆包与本人恢复验收

使用上一节的完整命令。`Tools/test-interoperability.zsh` 先用 fddm 生成公共、单场、混合分区和 v4 多场格式的测试文件，由 Swift 读取；最后用 fddm 独立验证 Swift 写出的 `.nexttime` 文件。直接运行 `swift test` 没有互操作目录、r7 和混合媒体输入时会跳过相应用例，不能作为完整验收。

- `LibraryExportTests`：冻结清单后按实际条目估算文件大小；多场共用一个文件；匿名、关闭素材和备忘、仅有收件的转发；重复导入、逐条更新收到的完整副本、先接收再恢复、保留本人编辑和最近删除；限制、文件写入与链接回滚。
- `CatalogSyncTests.testLibraryBackupWithAllR7Shows`：用 r7 的 597 场生成测试回忆，构建清单并恢复到空白日记，逐场比对字段和档案引用。
- `IntakeTests.testMixedFilesThroughMediaProcessorAndUndo`：将 50 项合成媒体处理并关联后实际写包、解包，核对内容摘要、种类与引用，再验证撤销。`JournalExchangeTests` 同时验证单场 v3 和多场 v4 的资料图片、来源及关闭素材后的快照范围。

运行时入口为「回忆 → 更多操作 → 选择导出… / 导出全部回忆」。多场采用 NTIME002 / content v4 / `library_export`，不是完整设备备份。`exporterId` 是来源标签，不作身份认证。只有明确选择本人恢复才能创建可编辑回忆；其他作者的内容仍是收件。素材和个人备忘默认开，收到的回忆默认关；关闭备忘不移除片段文字和链接。回忆包没有加密。请勿提交临时测试文件或个人资料。

设备上另验：筛选切换时选集不丢失，取消和重试能清理临时文件，系统分享能存到「文件」，在单独测试设备上导入并重启、播放媒体、再次导出。核对旧版单场分享和 1.0.4 升级；不要用真实用户库做重置或破坏性测试。

## 工具

重新生成离线校验器：

    node ios/NextTime/Tools/build-validator.mjs

默认更新 Core/Sources/NextTimeReleaseCore/Resources/fddm-validator.js。
如需先比较，可设置 NEXTTIME_VALIDATOR_OUT 为临时文件绝对路径。
不同 checkout 布局或 esbuild 版本可改变打包注释和内部模块路径字符串；应检查差异、运行互操作测试并保留许可证。
升级 fddm 时同时更新固定修订与所有受影响依赖声明。

工程文件可由以下命令重建：

    python3 ios/NextTime/Tools/generate-project.py

可选图片算法 smoke checks（已启动的 Apple Silicon 模拟器）：

    zsh ios/NextTime/Tools/test-avatar-image.zsh SIMULATOR_UDID
    zsh ios/NextTime/Tools/test-banner-image.zsh SIMULATOR_UDID

这些脚本单独检查裁剪、方向及元数据剥离，不是完整 UI 测试。
没有将原工作区的临时 UI 测试工程、自动化失败记录或私人审核资料发布到本仓库。

## 1.1.0 公开源码验证

- Xcode 27.2：从待发布文件单独构建，无签名模拟器 Debug 构建通过，包含 `NextTimeShare`。默认构建没有私有品牌图和离线目录；另一次加入已校验的 r8 资源后也构建通过。
- 普通 `swift test`：73 项通过，12 项因未提供集成测试输入而跳过。使用上面的完整命令后，85 项通过、无跳过，包括 r6 → r7 → r8、在线镜像和 50 项合成媒体测试。6 个 Swift 导出包通过 JavaScript 校验（4 个 v3、2 个 v4）。
- 重新生成的工程和占位图与仓库一致。使用公开基线和补丁重建校验器，除首行修订说明和依赖目录路径外与随附文件一致。

## 1.0.4 公开快照验证（2026-12-06）

Xcode 27.2 无签名 iPhone 模拟器 Debug 构建成功。完整互操作脚本运行
39 项 Core 测试全部通过、无跳过，4 个 Swift 导出文件通过固定 fddm
校验器。校验器可独立重新生成；归一化依赖 checkout 路径后与随仓库
提供的 bundle 完全一致。此结果不是所有 iOS 版本、真机或完整 UI 的验收。
