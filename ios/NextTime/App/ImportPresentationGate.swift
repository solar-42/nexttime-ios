import SwiftUI
import UIKit

/// Inspect this scene only; do not dismiss unrelated sheets to present an import.
@MainActor final class ImportPresentationGate {
    weak var anchor: UIViewController?
    var isBusy: Bool {
        guard let window = anchor?.viewIfLoaded?.window,
              window.windowScene?.activationState == .foregroundActive,
              let root = window.rootViewController else { return true }
        return hasPresentation(root)
    }

    private func hasPresentation(_ controller: UIViewController) -> Bool {
        if controller.presentedViewController != nil || controller.isBeingDismissed || controller.isBeingPresented { return true }
        return controller.children.contains { hasPresentation($0) }
    }
}

struct ImportPresentationAnchor: UIViewControllerRepresentable {
    let gate: ImportPresentationGate
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        gate.anchor = controller
        return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
