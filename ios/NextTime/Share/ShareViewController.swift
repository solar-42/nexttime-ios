import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let message = UILabel()
    private let save = UIButton(type: .system)
    private var video: VideoLink?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let heading = UILabel()
        heading.text = "保存到 NextTime"; heading.font = .preferredFont(forTextStyle: .title2)
        heading.adjustsFontForContentSizeCategory = true; heading.numberOfLines = 0
        message.numberOfLines = 0; message.text = "正在识别链接…"
        message.font = .preferredFont(forTextStyle: .body); message.adjustsFontForContentSizeCategory = true
        let cancel = UIButton(type: .system)
        cancel.setTitle("取消", for: .normal); cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
        save.configuration = .filled(); save.setTitle("保存链接", for: .normal); save.isEnabled = false
        save.addTarget(self, action: #selector(commit), for: .touchUpInside)
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(scroll)
        let stack = UIStackView(arrangedSubviews: [heading, message, save, cancel])
        stack.axis = .vertical; stack.spacing = 20; stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 26),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48)
        ])
        Task { await recognize() }
    }

    private func recognize() async {
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        var values = items.compactMap { $0.attributedContentText?.string }
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            for type in [UTType.plainText, .url] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                let value: String? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { @Sendable object, _ in
                        let text = (object as? URL)?.absoluteString ?? (object as? String) ?? (object as? Data).flatMap { String(data:$0, encoding:.utf8) }
                        continuation.resume(returning:text)
                    }
                }
                if let value { values.append(value) }
            }
        }
        let titles = items.compactMap { $0.attributedTitle?.string }
        guard let link = VideoLink.shared(values, titles: titles) else {
            message.text = "请分享一条 B 站视频链接或包含链接的分享文字。"; return
        }
        video = link
        message.text = "\(link.title)\n\(link.url)\n\n仅在本机保存标题和链接。下次打开 NextTime 时匹配演出，不下载视频。"
        save.isEnabled = true
    }

    @objc private func commit() {
        guard let video, let inbox = ShareInbox.shared else { message.text = "暂时无法使用共享收件箱。请在 NextTime 中粘贴链接。"; return }
        do {
            try inbox.save(video); save.isEnabled = false
            extensionContext?.completeRequest(returningItems:nil)
        } catch { message.text = "保存失败，请重试或在 NextTime 中粘贴链接。" }
    }
    @objc private func close() { extensionContext?.cancelRequest(withError:CocoaError(.userCancelled)) }
}
