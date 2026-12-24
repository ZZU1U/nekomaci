import AppKit
import ServiceManagement

/// No stored preference and no registration at launch. macOS owns the true
/// state, including changes made in System Settings or pending approval.
@MainActor
final class LoginItem: NSObject {
    private let service = SMAppService.mainApp
    private weak var toggleItem: NSMenuItem?
    private weak var approvalItem: NSMenuItem?

    func add(to menu: NSMenu) {
        let toggle = menu.addItem(withTitle: "Launch at Login", action: #selector(toggle(_:)), keyEquivalent: "")
        toggle.target = self
        toggleItem = toggle
        let approval = menu.addItem(withTitle: "Open Login Items Settings…", action: #selector(openLoginSettings(_:)), keyEquivalent: "")
        approval.target = self
        approvalItem = approval
        refresh()
    }

    func refresh() {
        let status = service.status
        toggleItem?.state = status == .enabled ? .on : status == .requiresApproval ? .mixed : .off
        toggleItem?.title = status == .requiresApproval ? "Launch at Login (Approval Needed)" : "Launch at Login"
        approvalItem?.isHidden = status != .requiresApproval
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        let status = service.status
        do {
            if status == .enabled || status == .requiresApproval { try service.unregister() }
            else { try service.register() }
        } catch {
            NSApplication.shared.activate()
            let alert = NSAlert(error: error)
            alert.messageText = "Couldn’t change Launch at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can also manage Nekomaci in System Settings → General → Login Items. For regular use, keep one copy of the app at a stable location."
            alert.runModal()
        }
        refresh()
    }

    @objc private func openLoginSettings(_ sender: NSMenuItem) {
        SMAppService.openSystemSettingsLoginItems()
    }
}
