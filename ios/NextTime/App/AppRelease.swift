import SwiftUI

enum AppRelease {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    static var displayVersion: String { "\(version)（构建 \(build)）" }
}

struct ReleaseNotesView: View {
    var body: some View {
        List {
            Section("当前安装版本") { Text(AppRelease.displayVersion).font(.headline) }
            Section("1.1.0 · 构建 6") {
                Label("把有明确日期的演出标为「想去」，就能在回忆首页看到下一场的倒计时。轻点票根可打开回忆。", systemImage: "calendar")
                Text("新建和编辑演出时，可以从日历选择日期，只记得年份或月份也能保存。城市和场馆可以从以前的回忆中选。")
                Label("多选或导出全部回忆，分享前可核对文件大小，选择是否带上照片、视频和个人备忘。", systemImage: "square.and.arrow.up")
                Text("打开回忆包时默认存入「收到的回忆」。换机时请选择「恢复我的备份」，已有和最近删除的回忆不会被覆盖。")
                Label("从 B 站分享或粘贴视频链接，也可以从相册和文件批量添加照片、视频。", systemImage: "square.and.arrow.down")
                Text("在待整理中确认演出，关联错了可以撤销。媒体库按演出收好照片和视频。")
                Label("按歌手、年份、城市和收藏筛选演出。足迹只统计你标记为线下看过的演出。", systemImage: "ticket")
                Label("演出资料可自动更新，离线时仍可查看已保存的版本。", systemImage: "arrow.triangle.2.circlepath")
                Text("在设置中查看资料来源、检查更新或恢复上一版。你的回忆不会随资料更新上传。")
            }
            Section("1.0.4 · 构建 5") {
                Label("公开源码版本使用可重建的占位图标与开发者头像。", systemImage: "person.crop.circle")
                Text("公开源码版本不包含商店品牌图或原开发者头像。不新增联网、权限或数据处理，不改变已有回忆、照片、横幅与个人设置。")
            }
            Section("1.0.3 · 构建 4") {
                Label("接通支持网站与完整隐私政策，使用帮助中展示支持邮箱。", systemImage: "questionmark.circle")
                Label("补充可离线阅读的数据处理、备份与支持邮件说明。", systemImage: "hand.raised")
                Text("网页仅在你主动点击后打开。不新增后台联网、上传或权限申请，不改变现有资料。")
            }
            Section("1.0.2 · 构建 3") {
                Label("补充外观、配色和地图样式等本地偏好设置的隐私用途声明。", systemImage: "checkmark.shield")
                Text("仅完善隐私清单，不新增联网、数据上传或权限申请，也不改变已有资料和设置。")
            }
            Section("1.0.1 · 构建 2") {
                Label("统一主屏幕与“关于 NextTime”的猫咪图标。", systemImage: "pawprint")
                Label("新增重置应用：醒目警告、输入确认与最终确认，仅清除 NextTime 应用数据并恢复默认设置，不影响系统相册或其他应用。", systemImage: "exclamationmark.triangle")
                Label("重置前等待照片与文件处理完成；重置中断后可在下次启动继续清理。", systemImage: "lock.shield")
                Label("关于卡片显示版本号、构建号及更新说明。", systemImage: "info.circle")
            }
            Section("1.0 · 构建 1") {
                Text("首版开发基线：回忆、足迹、演出与设置，本机文件导入、系统分享和独立页面横幅。")
            }
        }
        .navigationTitle("更新说明").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
