import AppKit

final class PhoneCaptureController: NSObject {
    private enum Action { case snapshot, record }
    private enum Phase { case idle, working, countingDown, recording, stopping, saving }
    private let countdown = RecordingCountdown()
    private let queue = DispatchQueue(label: "dev.beason.wxshot.adb")
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var phase: Phase = .idle { didSet { updateMenu(); onStateChange?() } }
    private var active: (ADBClient, ADBClient.Recording, Process, URL)?
    private var lastRecording: URL?
    private let onScreenshot: (NSImage) -> Void

    var onStateChange: (() -> Void)?
    var canTakeScreenshot: Bool { phase == .idle }
    var canToggleRecording: Bool { phase == .idle || phase == .countingDown || phase == .recording }
    var recordingMenuTitle: String {
        switch phase {
        case .recording: return Localizer.string("phone_stop_recording")
        case .countingDown: return PhoneShortcut.string("phone_recording_countdown_cancel")
        default: return PhoneShortcut.recording.title
        }
    }

    var hasActiveRecording: Bool { phase == .recording || phase == .stopping || phase == .saving }

    private let onSettings: () -> Void

    init(onScreenshot: @escaping (NSImage) -> Void, onSettings: @escaping () -> Void) {
        self.onScreenshot = onScreenshot
        self.onSettings = onSettings
        super.init()
        for event in [Notification.Name.hotkeyDidChange, .languageDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateMenu), name: event, object: nil)
        }
        updateMenu()
    }

    private func label(_ english: String, _ chinese: String) -> String {
        let lang = Locale.preferredLanguages.first ?? "en"
        return lang.hasPrefix("zh") ? chinese : english
    }

    @objc func capture() { begin(.snapshot) }

    @objc func toggleRecording() {
        switch phase {
        case .recording: stop()
        case .countingDown:
            cancelCountdown()
            ToastWindow.show(message: PhoneShortcut.string("phone_recording_countdown_cancelled"))
        default: begin(.record)
        }
    }

    @objc private func openSettings() { onSettings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func revealRecording() {
        if let lastRecording { NSWorkspace.shared.activateFileViewerSelecting([lastRecording]) }
    }

    func captureMenuItems() -> [NSMenuItem] {
        [makeCaptureMenuItem(.screenshot, title: PhoneShortcut.screenshot.title,
                             action: #selector(capture), enabled: canTakeScreenshot, symbol: "iphone"),
         makeCaptureMenuItem(.recording, title: recordingMenuTitle,
                             action: #selector(toggleRecording), enabled: canToggleRecording,
                             symbol: hasActiveRecording ? "stop.circle" : "record.circle")]
    }

    private func makeCaptureMenuItem(_ shortcut: PhoneShortcut, title: String,
                                     action: Selector, enabled: Bool, symbol: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.isEnabled = enabled
        entry.image = StatusBarController.menuIcon(systemName: symbol)
        let (keyCode, modifiers) = shortcut.current()
        HotkeyManager.apply(keyCode: keyCode, modifiers: modifiers, to: entry)
        return entry
    }

    @objc private func updateMenu() {
        let symbol = hasActiveRecording ? "record.circle.fill" : (phase == .countingDown ? "timer" : "iphone")
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Android ADB")
        item.button?.contentTintColor = hasActiveRecording ? .systemRed : nil
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ selector: Selector, _ enabled: Bool) {
            let entry = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
        }
        captureMenuItems().forEach(menu.addItem)
        if let _ = lastRecording {
            add(label("Show Last Recording in Finder", "在 Finder 显示上次录屏"), #selector(revealRecording), true)
        }
        menu.addItem(.separator())
        add("\(CaptureBrand.name) · \(L10n.settingsTitle)…", #selector(openSettings), true)
        add(L10n.quitApp, #selector(quit), true)
        item.menu = menu
    }

    private func begin(_ action: Action) {
        guard phase == .idle else { return }
        phase = .working
        queue.async { [weak self] in
            let result = Result { () -> (ADBClient, [ADBDevice]) in
                let adb = try ADBClient.locate()
                return (adb, try adb.devices())
            }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let error): self.finish(error)
                case .success(let (adb, devices)):
                    guard let device = self.choose(devices, action: action) else { self.phase = .idle; return }
                    switch action {
                    case .snapshot: self.takeSnapshot(adb, device)
                    case .record:
                        guard let folder = Self.chooseRecordingFolder() else {
                            self.phase = .idle
                            return
                        }
                        self.startCountdown(adb, device, folder: folder)
                    }
                }
            }
        }
    }

    private func choose(_ devices: [ADBDevice], action: Action) -> ADBDevice? {
        guard !devices.isEmpty else { return nil }
        let (alert, picker) = Self.devicePicker(devices, shortcut: action == .snapshot ? .screenshot : .recording)
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn,
              devices.indices.contains(picker.indexOfSelectedItem) else { return nil }
        return devices[picker.indexOfSelectedItem]
    }

    static func devicePicker(_ devices: [ADBDevice], shortcut: PhoneShortcut) -> (NSAlert, NSPopUpButton) {
        let alert = NSAlert()
        alert.messageText = PhoneShortcut.string("phone_choose_device")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        picker.addItems(withTitles: devices.map(\.label))
        alert.accessoryView = picker
        alert.addButton(withTitle: shortcut.title)
        alert.addButton(withTitle: PhoneShortcut.string("phone_cancel"))
        return (alert, picker)
    }

    private static let recordingFolderPreference = "phoneRecordingFolder"

    static func recordingFolderStart(in defaults: UserDefaults = .standard) -> URL {
        if let saved = defaults.url(forKey: recordingFolderPreference),
           (try? saved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return saved
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies", isDirectory: true)
    }

    static func rememberRecordingFolder(_ folder: URL, in defaults: UserDefaults = .standard) {
        defaults.set(folder, forKey: recordingFolderPreference)
    }

    private static func chooseRecordingFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = recordingFolderStart()
        panel.title = PhoneShortcut.string("phone_recording_folder")
        panel.prompt = PhoneShortcut.string("phone_recording_folder_confirm")
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        rememberRecordingFolder(folder)
        return folder
    }

    private func takeSnapshot(_ adb: ADBClient, _ device: ADBDevice) {
        queue.async { [weak self] in
            let result = Result { try adb.screenshot(device) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.phase = .idle
                switch result {
                case .success(let png):
                    guard let image = NSImage.imagePreservingPixelDimensions(from: png)
                    else { self.finish(ADBFailure.invalidImage); return }
                    self.onScreenshot(image)
                case .failure(let error): self.finish(error)
                }
            }
        }
    }

    private func startCountdown(_ adb: ADBClient, _ device: ADBDevice, folder: URL) {
        phase = .countingDown
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(cursor) } ?? NSScreen.main
        countdown.start(show: { remaining in
            let message = String(format: PhoneShortcut.string("phone_recording_countdown_format"), remaining)
            ToastWindow.show(message: message, on: screen, duration: 1.05)
        }, ready: { [weak self] in
            guard let self, self.phase == .countingDown else { return }
            ToastWindow.dismiss()
            self.record(adb, device, folder: folder)
        })
    }

    private func cancelCountdown() {
        guard phase == .countingDown else { return }
        countdown.cancel()
        ToastWindow.dismiss()
        phase = .idle
    }

    private func record(_ adb: ADBClient, _ device: ADBDevice, folder: URL) {
        let recording = ADBClient.Recording(device: device)
        do {
            let process = try adb.start(recording) { [weak self] _ in
                DispatchQueue.main.async { self?.recordingEnded(recording.id) }
            }
            active = (adb, recording, process, folder)
            phase = .recording
            let key = PhoneShortcut.recording.display
            ToastWindow.show(message: label("Android recording · \(key) to stop · 3 min max", "Android 正在录屏 · \(key) 停止 · 最长 3 分钟"))
        } catch { finish(error) }
    }

    private func stop() {
        guard let (adb, recording, _, _) = active else { return }
        phase = .stopping
        queue.async { [weak self] in
            var stopped = false
            for _ in 0..<5 {
                if (try? adb.stop(recording)) != nil { stopped = true; break }
                Thread.sleep(forTimeInterval: 0.15)
            }
            DispatchQueue.main.async {
                guard let self, self.phase == .stopping, self.active?.1.id == recording.id else { return }
                if !stopped {
                    self.phase = .recording
                    ToastWindow.show(message: self.label("Couldn’t stop yet. Reconnect the device and retry.", "暂时无法停止，请确认设备连接后重试。"))
                }
            }
        }
    }

    private func recordingEnded(_ id: String) {
        guard let (adb, recording, _, folder) = active, recording.id == id else { return }
        active = nil
        phase = .saving
        Task.detached { [weak self] in
            let result: Result<URL, Error>
            do { result = .success(try await adb.save(recording, in: folder)) }
            catch { result = .failure(error) }
            switch result {
            case .success: adb.cleanup(recording, keepVideo: false)
            case .failure: adb.cleanup(recording, keepVideo: true)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.phase = .idle
                switch result {
                case .success(let url):
                    self.lastRecording = url
                    self.updateMenu()
                    ToastWindow.show(message: self.label("MP4 saved to \(folder.lastPathComponent)", "MP4 已存到「\(folder.lastPathComponent)」"))
                case .failure:
                    ToastWindow.show(message: self.label("Recording could not be saved. If it finished, recover it on the device at: \(recording.remote)", "录屏未能保存。若手机已录完，可从此路径取回：\(recording.remote)"), duration: 8)
                }
            }
        }
    }

    func canQuit() -> Bool {
        cancelCountdown()
        guard hasActiveRecording else { return true }
        if phase == .recording { stop() }
        ToastWindow.show(message: label("Finishing Android recording. Quit again after it saves.", "正在结束 Android 录屏，保存后再退出。"))
        return false
    }

    private func finish(_ error: Error) {
        phase = .idle
        let message: String
        switch error as? ADBFailure {
        case .missing: message = label("ADB not found. Install Android SDK Platform-Tools.", "找不到 ADB，请安装 Android SDK Platform-Tools。")
        case .unauthorized: message = label("Allow USB debugging on your phone, then retry.", "请在手机上允许 USB 调试，再试一次。")
        case .disconnected: message = label("No Android device connected. Connect USB or wireless debugging.", "未连接 Android 设备，请连接 USB 或无线调试。")
        case .timeout: message = label("ADB timed out. Check your device connection.", "ADB 超时，请检查手机连接。")
        default: message = label("Android capture failed. Check your device and try again.", "Android 截取失败，请检查设备后重试。")
        }
        ToastWindow.show(message: message, duration: 4)
    }
}
