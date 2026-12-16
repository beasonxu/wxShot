import AppKit

enum ApplicationQuitPicker {
    private static let blocked = Set(["com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
                                      "com.apple.systemuiserver", "com.apple.controlcenter",
                                      "com.apple.WindowManager", "com.apple.Spotlight",
                                      "dev.beason.wxshot.adb"])

    static func isEligible(
        path: URL?, bundleID: String?, policy: NSApplication.ActivationPolicy, pid: pid_t, ownPID: pid_t
    ) -> Bool {
        guard pid > 0, pid != ownPID, policy != .prohibited,
              let bundleID, !blocked.contains(bundleID),
              let path, path.pathExtension.lowercased() == "app" else { return false }

        // Include menu-bar-only apps but not nested helper services or core system agents.
        let clean = path.standardizedFileURL
        if clean.deletingLastPathComponent().pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) {
            return false
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path + "/"
        if policy == .accessory {
            return clean.path.hasPrefix("/Applications/") || clean.path.hasPrefix(root)
        }
        return true
    }

    private static func eligible(_ app: NSRunningApplication) -> Bool {
        !app.isTerminated && isEligible(path: app.bundleURL, bundleID: app.bundleIdentifier,
                                       policy: app.activationPolicy, pid: app.processIdentifier,
                                       ownPID: NSRunningApplication.current.processIdentifier)
    }

    static func show(from window: NSWindow?) {
        let apps = NSWorkspace.shared.runningApplications.filter(eligible).sorted {
            ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending
        }
        guard !apps.isEmpty else {
            ToastWindow.show(message: Localizer.string("quit_other_none"))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = Localizer.string("quit_other_title")
        prompt.informativeText = Localizer.string("quit_other_explanation")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        popup.addItem(withTitle: Localizer.string("quit_other_placeholder"))
        popup.item(at: 0)?.isEnabled = false
        for app in apps {
            let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? app.bundleIdentifier ?? ""
            popup.addItem(withTitle: "\(name) · \(app.processIdentifier)")
            popup.itemArray.last?.toolTip = app.bundleURL?.path
        }
        popup.selectItem(at: 0)
        prompt.accessoryView = popup
        prompt.addButton(withTitle: Localizer.string("quit_other_action"))
        prompt.addButton(withTitle: Localizer.string("phone_cancel"))

        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn, popup.indexOfSelectedItem > 0 else { return }
            let app = apps[popup.indexOfSelectedItem - 1]
            guard eligible(app) else {
                ToastWindow.show(message: Localizer.string("quit_other_unavailable"))
                return
            }
            guard app.terminate() else {
                ToastWindow.show(message: Localizer.string("quit_other_failed"), duration: 3)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                ToastWindow.show(message: Localizer.string(app.isTerminated ? "quit_other_closed" : "quit_other_requested"), duration: 3)
            }
        }

        if let window { prompt.beginSheetModal(for: window, completionHandler: complete) }
        else { complete(prompt.runModal()) }
    }
}
