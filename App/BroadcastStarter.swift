import ReplayKit
import SwiftUI

/// iOS only lets a screen broadcast start from the system's picker button, which is a small icon.
/// This presses that button for the big one in the app. The icon also stays visible as a fallback,
/// because pressing it from code relies on the picker containing a normal UIControl.
/// Do not stretch the icon invisibly over another view: on iPadOS 27 it then ignores every tap.
@MainActor
final class BroadcastStarter {
    var onEvent: (String) -> Void = { _ in }

    let picker: RPSystemBroadcastPickerView = {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
        picker.showsMicrophoneButton = false
        picker.preferredExtension = extensionID
        picker.tintColor = .white
        return picker
    }()

    func press() {
        onEvent("start button: tapped, extension \(Self.extensionID == nil ? "missing" : "installed")")
        guard let control = Self.firstControl(in: picker) else {
            onEvent("start button: no control inside the picker\n\(Self.tree(picker))")
            return
        }
        control.sendActions(for: .touchUpInside)
        onEvent("start button: pressed \(type(of: control)), targets \(control.allTargets.count)")
        Task {
            // The system dialog takes over the screen, so the app should no longer be active.
            try? await Task.sleep(for: .seconds(1))
            let opened = UIApplication.shared.applicationState != .active || picker.window?.rootViewController?.presentedViewController != nil
            onEvent("start button: dialog \(opened ? "opened" : "not seen")\(opened ? "" : "\n" + Self.tree(picker))")
        }
    }

    private static func firstControl(in view: UIView) -> UIControl? {
        for child in view.subviews {
            if let control = child as? UIControl { return control }
            if let control = firstControl(in: child) { return control }
        }
        return nil
    }

    private static func tree(_ view: UIView, depth: Int = 0) -> String {
        let line = String(repeating: "  ", count: depth) + "\(type(of: view)) \(view.frame) touch \(view.isUserInteractionEnabled)"
        return ([line] + view.subviews.map { tree($0, depth: depth + 1) }).joined(separator: "\n")
    }

    /// Read at run time because sideloading tools change bundle identifiers.
    private static let extensionID: String? = {
        guard let folder = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        return items.first { $0.pathExtension == "appex" }.flatMap { Bundle(url: $0)?.bundleIdentifier }
    }()
}

/// The system's own button, shown as it is.
struct SystemBroadcastButton: UIViewRepresentable {
    let starter: BroadcastStarter
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView { starter.picker }
    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {}
}
