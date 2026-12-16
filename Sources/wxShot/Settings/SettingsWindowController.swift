import AppKit
import PermissionFlow

/// The whole settings surface: one short page, no tabs.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    var onMenuBarToggle: ((Bool) -> Void)?

    var onAndroidScreenshot: (() -> Void)?
    var onAndroidRecording: (() -> Void)?
    private let androidScreenshotButton = NSButton()
    private let androidRecordingButton = NSButton()
    private var androidRecordingTitle: String?
    private var androidScreenshotEnabled = true
    private var androidRecordingEnabled = true

    func refreshAndroidActions(screenshotEnabled: Bool, recordingEnabled: Bool, recordingTitle: String?) {
        androidScreenshotEnabled = screenshotEnabled
        androidRecordingEnabled = recordingEnabled
        androidRecordingTitle = recordingTitle
        androidScreenshotButton.title = PhoneShortcut.screenshot.title
        androidRecordingButton.title = recordingTitle ?? PhoneShortcut.recording.title
        androidScreenshotButton.isEnabled = screenshotEnabled
        androidRecordingButton.isEnabled = recordingEnabled
    }

    @objc private func takeAndroidScreenshot() { onAndroidScreenshot?() }
    @objc private func toggleAndroidRecording() { onAndroidRecording?() }

    private var preSettingsActivationPolicy: NSApplication.ActivationPolicy?
    private weak var settingsScrollView: NSScrollView?
    private let recorder = ShortcutRecorderView()
    private let shortcutSettings = ShortcutSettingsView()
    private let weChatStatusLabel = NSTextField(labelWithString: "")
    private let ownerLabel = NSTextField(labelWithString: "")
    private var policyButtons: [WeChatPolicy: NSButton] = [:]
    private let permissionLabel = NSTextField(labelWithString: "")
    private let permissionButton = NSButton()
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let menuBarCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let telemetryCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let languagePopup = NSPopUpButton()
    private var refreshTimer: Timer?

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
        refreshAll()

        NotificationCenter.default.addObserver(forName: .weChatStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWeChatSection()
        }
        NotificationCenter.default.addObserver(forName: .hotkeyDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refreshWeChatSection()
        }
        NotificationCenter.default.addObserver(forName: .languageDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.buildContent()
            self?.refreshAll()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showAsSettings() {
        // An LSUIElement app can only show its native menu while temporarily regular.
        // Restore its background behavior when Settings is closed.
        if preSettingsActivationPolicy == nil, NSApp.activationPolicy() != .regular {
            let original = NSApp.activationPolicy()
            if NSApp.setActivationPolicy(.regular) { preSettingsActivationPolicy = original }
        }
        refreshAll()
        window?.center()
        scrollToTop()
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        // The permission can change while the window is open; look again every couple of seconds.
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshPermission()
            WeChatMonitor.shared.refresh()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let original = preSettingsActivationPolicy {
            preSettingsActivationPolicy = nil
            NSApp.setActivationPolicy(original)
        }
        recorder.cancelRecording()
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - Building

    private func buildContent() {
        window?.title = "\(CaptureBrand.name) · \(L10n.settingsTitle)"

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)

        stack.addArrangedSubview(sectionTitle("Android"))
        androidScreenshotButton.target = self
        androidScreenshotButton.action = #selector(takeAndroidScreenshot)
        androidScreenshotButton.bezelStyle = .rounded
        androidScreenshotButton.identifier = NSUserInterfaceItemIdentifier("settings.android.screenshot")
        androidRecordingButton.target = self
        androidRecordingButton.action = #selector(toggleAndroidRecording)
        androidRecordingButton.bezelStyle = .rounded
        androidRecordingButton.identifier = NSUserInterfaceItemIdentifier("settings.android.recording")
        refreshAndroidActions(screenshotEnabled: androidScreenshotEnabled, recordingEnabled: androidRecordingEnabled,
                              recordingTitle: androidRecordingTitle)
        let androidActions = NSStackView(views: [androidScreenshotButton, androidRecordingButton])
        androidActions.spacing = 8
        stack.addArrangedSubview(androidActions)
        stack.addArrangedSubview(divider())

        stack.addArrangedSubview(sectionTitle(L10n.wxSectionShortcut))
        stack.addArrangedSubview(recorder)
        stack.addArrangedSubview(note(L10n.wxShortcutDefaultNote))

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(sectionTitle(L10n.settingsTabShortcuts))
        stack.addArrangedSubview(shortcutSettings)
        stack.addArrangedSubview(note(L10n.toolbarSettingsShortcutHint))
        stack.addArrangedSubview(note(L10n.clipboardShortcutHint))

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(sectionTitle(L10n.wxSectionWeChat))
        weChatStatusLabel.font = .systemFont(ofSize: 12)
        weChatStatusLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(weChatStatusLabel)
        policyButtons = [:]
        for (policy, title) in [(WeChatPolicy.auto, L10n.wxPolicyAuto),
                                (.alwaysUs, L10n.wxPolicyAlways),
                                (.yieldWhenRunning, L10n.wxPolicyYield)] {
            let button = NSButton(radioButtonWithTitle: title, target: self, action: #selector(policyChanged(_:)))
            policyButtons[policy] = button
            stack.addArrangedSubview(button)
        }
        ownerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        stack.addArrangedSubview(ownerLabel)
        stack.addArrangedSubview(note(L10n.wxPolicyHint))

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(sectionTitle(L10n.permissionsHeader))
        permissionLabel.font = .systemFont(ofSize: 13)
        permissionButton.title = L10n.wxOpenSystemSettings
        permissionButton.bezelStyle = .rounded
        permissionButton.target = self
        permissionButton.action = #selector(openPermissionSettings)
        let permissionRow = NSStackView(views: [permissionLabel, permissionButton])
        permissionRow.spacing = 12
        stack.addArrangedSubview(permissionRow)

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(sectionTitle(L10n.wxSectionGeneral))
        launchAtLoginCheckbox.title = L10n.launchAtLogin
        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(launchAtLoginChanged)
        menuBarCheckbox.title = L10n.showMenuBarIcon
        menuBarCheckbox.target = self
        menuBarCheckbox.action = #selector(menuBarChanged)
        telemetryCheckbox.title = L10n.wxTelemetryToggle
        telemetryCheckbox.target = self
        telemetryCheckbox.action = #selector(telemetryChanged)
        [launchAtLoginCheckbox, menuBarCheckbox].forEach(stack.addArrangedSubview)
        #if !ADB_FORK
        stack.addArrangedSubview(telemetryCheckbox)
        stack.addArrangedSubview(note(L10n.wxTelemetryHint))
        #endif

        languagePopup.removeAllItems()
        for language in AppLanguage.allCases { languagePopup.addItem(withTitle: language.displayName) }
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)
        stack.addArrangedSubview(languagePopup)

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(sectionTitle(L10n.wxSectionFeedback))
        stack.addArrangedSubview(note(Localizer.string("capture_feedback_hint")))
        let feedbackButton = NSButton(title: L10n.wxFeedbackButton, target: self, action: #selector(sendFeedback))
        feedbackButton.bezelStyle = .rounded
        stack.addArrangedSubview(feedbackButton)

        stack.addArrangedSubview(divider())
        stack.addArrangedSubview(footer())

        // The page now outgrows most screens, so let it scroll.
        let fitting = stack.fittingSize
        stack.translatesAutoresizingMaskIntoConstraints = true
        stack.frame = NSRect(x: 0, y: 0, width: 520, height: fitting.height)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = stack
        settingsScrollView = scroll

        // Keep Quit visible while the rest of Settings scrolls.
        let root = NSView()
        let toolbar = header()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(toolbar)
        root.addSubview(scroll)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            scroll.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        window?.contentView = root
        window?.setContentSize(NSSize(width: 520, height: min(fitting.height + 43, 680)))
        scrollToTop()
    }

    /// The stack is not flipped, so a fresh NSScrollView shows its bottom. Open at the top.
    private func scrollToTop() {
        guard let scroll = settingsScrollView,
              let document = scroll.documentView else { return }
        let y = max(0, document.frame.height - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func header() -> NSView {
        let name = NSTextField(labelWithString: CaptureBrand.name)
        name.font = .systemFont(ofSize: 22, weight: .semibold)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let versionLabel = NSTextField(labelWithString: "v\(version)")
        versionLabel.textColor = .secondaryLabelColor
        let quitButton = NSButton(title: L10n.quitApp, target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quitButton.identifier = NSUserInterfaceItemIdentifier("settings.quit")
        quitButton.bezelStyle = .rounded
        let otherApps = NSButton(title: Localizer.string("quit_other_button"), target: self,
                                 action: #selector(openApplicationQuitPicker))
        otherApps.bezelStyle = .rounded
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for control in [name, versionLabel, otherApps, quitButton] {
            control.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            control.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let row = NSStackView(views: [name, versionLabel, spacer, otherApps, quitButton])
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    @objc private func openApplicationQuitPicker() {
        ApplicationQuitPicker.show(from: window)
    }

    private func footer() -> NSView {
        let links = NSStackView()
        links.spacing = 14
        links.addArrangedSubview(linkButton(L10n.wxAboutWebsite, CaptureBrand.preferredWebsite.absoluteString))
        links.addArrangedSubview(linkButton(L10n.wxAboutSource, CaptureBrand.source.absoluteString))
        links.addArrangedSubview(linkButton(Localizer.string("capture_downloads"), CaptureBrand.releases.absoluteString))
        #if !MAS && !ADB_FORK
        let update = NSButton(title: L10n.checkForUpdatesMenu, target: self, action: #selector(checkForUpdates))
        update.bezelStyle = .rounded
        links.addArrangedSubview(update)
        #endif
        return links
    }

    private func sectionTitle(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = 470
        return label
    }

    private func divider() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 472).isActive = true
        return box
    }

    private func linkButton(_ title: String, _ url: String) -> NSButton {
        let button = NSButton(title: title, target: self, action: #selector(openLink(_:)))
        button.isBordered = false
        button.contentTintColor = .linkColor
        button.identifier = NSUserInterfaceItemIdentifier(url)
        return button
    }

    // MARK: - Refresh

    private func refreshAll() {
        refreshWeChatSection()
        refreshPermission()
        launchAtLoginCheckbox.state = LaunchAtLogin.isEnabled ? .on : .off
        menuBarCheckbox.state = Defaults.showMenuBar ? .on : .off
        telemetryCheckbox.state = Defaults.telemetryEnabled ? .on : .off
        if let index = AppLanguage.allCases.firstIndex(of: Defaults.language) { languagePopup.selectItem(at: index) }
    }

    private func refreshWeChatSection() {
        let state = WeChatMonitor.shared.state
        switch state {
        case .notRunning: weChatStatusLabel.stringValue = L10n.wxWeChatStatusNotRunning
        case .loginScreen: weChatStatusLabel.stringValue = L10n.wxWeChatStatusLoginScreen
        case .loggedIn: weChatStatusLabel.stringValue = L10n.wxWeChatStatusLoggedIn
        }
        for (policy, button) in policyButtons { button.state = policy == Defaults.weChatPolicy ? .on : .off }
        let owner = WeChatMonitor.shared.shouldOwnShortcut() ? CaptureBrand.name : L10n.wxOwnerWeChat
        ownerLabel.stringValue = L10n.wxShortcutOwner(owner)
    }

    private func refreshPermission() {
        let granted = AppPermissions.screenRecordingGranted
        permissionLabel.stringValue = (granted ? "✓ " : "⚠︎ ") + (granted ? L10n.wxPermissionStatusGranted : L10n.wxPermissionStatusMissing)
        permissionLabel.textColor = granted ? .labelColor : .systemOrange
        permissionButton.isHidden = granted
    }

    // MARK: - Actions

    @objc private func policyChanged(_ sender: NSButton) {
        guard let policy = policyButtons.first(where: { $0.value === sender })?.key else { return }
        Defaults.weChatPolicy = policy
        refreshWeChatSection()
        NotificationCenter.default.post(name: .hotkeyDidChange, object: nil)
    }

    @objc private func openPermissionSettings() {
        OnboardingWindowController.shared.show()
    }

    @objc private func launchAtLoginChanged() {
        let desired = launchAtLoginCheckbox.state == .on
        if !LaunchAtLogin.setEnabled(desired) {
            launchAtLoginCheckbox.state = LaunchAtLogin.isEnabled ? .on : .off
        }
    }

    @objc private func menuBarChanged() {
        Defaults.showMenuBar = menuBarCheckbox.state == .on
        onMenuBarToggle?(Defaults.showMenuBar)
    }

    @objc private func telemetryChanged() {
        Defaults.telemetryEnabled = telemetryCheckbox.state == .on
    }

    @objc private func languageChanged() {
        let index = languagePopup.indexOfSelectedItem
        guard AppLanguage.allCases.indices.contains(index) else { return }
        Defaults.language = AppLanguage.allCases[index]
    }

    /// Collects free-form feedback and hands it to the user's mail app (no server, nothing is uploaded by wxShot).
    @objc private func sendFeedback() {
        NSWorkspace.shared.open(CaptureBrand.help)
    }

    @objc private func openLink(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    #if !MAS && !ADB_FORK
    @objc private func checkForUpdates() {
        UpdateChecker.shared.check(manual: true) { state in
            StatusBarController.presentManualCheckResult(state)
        }
    }
    #endif
}
