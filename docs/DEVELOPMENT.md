# 开发工具与可复现输入

普通 Xcode 构建和 Swift Core 测试不需要下载 fddm 或 npm 依赖。

重新构建校验器或运行跨语言互操作时，需 Node.js 22+、npm、Git，以及固定的公共 fddm 修订：

    git clone https://github.com/solar-42/fddm.git .dependencies/fddm
    git -C .dependencies/fddm checkout --detach cf1cc397d716365845d173e34d2df0ff978e4bc5
    npm ci --prefix .dependencies/fddm --ignore-scripts
    npm ci --prefix ios/NextTime/Tools --ignore-scripts

.dependencies 和 node_modules 被 Git 忽略；不要把另一个仓库的数据或历史提交进来。
也可以设 FDDM_DIR 为已有同修订 checkout 的绝对路径。

完整跨语言测试：

    zsh ios/NextTime/Tools/test-interoperability.zsh

工具在临时目录生成合成文件，运行 Swift 测试，再用 fddm 验证 Swift 导出文件。
默认 Swift 构建缓存位于 .build/core，可用 NEXTTIME_SWIFT_BUILD_DIR 覆盖。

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


## 公开快照验证（2026-12-06）

Xcode 27.2 无签名 iPhone 模拟器 Debug 构建成功。完整互操作脚本运行
39 项 Core 测试全部通过、无跳过，4 个 Swift 导出文件通过固定 fddm
校验器。校验器可独立重新生成；归一化依赖 checkout 路径后与随仓库
提供的 bundle 完全一致。此结果不是所有 iOS 版本、真机或完整 UI 的验收。
