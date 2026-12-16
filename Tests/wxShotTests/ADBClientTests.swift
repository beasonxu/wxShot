import XCTest
import AppKit
import Carbon
import AVFoundation
@testable import wxShot

final class ADBClientTests: XCTestCase {
    @MainActor
    func testSettingsUseTheCurrentProductName() {
        _ = NSApplication.shared
        let title = SettingsWindowController.shared.window?.title
        XCTAssertEqual(title, "\(CaptureBrand.name) · \(L10n.settings)")
        XCTAssertTrue(L10n.wxPolicyAlways.contains(CaptureBrand.name))
        XCTAssertFalse(L10n.wxPolicyHint.localizedCaseInsensitiveContains("wxShot"))
    }

    @MainActor
    func testCameraStatusMenuContainsBothAndroidActions() {
        _ = NSApplication.shared
        let camera = StatusBarController(onTakeScreenshot: {}, onTakeFullScreenScreenshot: {}, onOpenSettings: {})
        let android = PhoneCaptureController(onScreenshot: { _ in }, onSettings: {})
        camera.phoneCapture = android
        let actions = camera.captureMenu?.items.filter { $0.target === android } ?? []
        XCTAssertEqual(actions.map(\.title), [PhoneShortcut.screenshot.title, PhoneShortcut.recording.title])
        XCTAssertEqual(actions.map(\.action), [#selector(PhoneCaptureController.capture), #selector(PhoneCaptureController.toggleRecording)])
        XCTAssertTrue(actions.allSatisfy(\.isEnabled))
        XCTAssertEqual(camera.captureMenu?.items.first?.title, L10n.takeScreenshot)
    }

    func testDeviceDiscoveryExcludesUnauthorizedAndOffline() {
        let output = """
        List of devices attached
        emulator-5574 device product:sdk model:Pixel_8 transport_id:1
        blocked unauthorized transport_id:2
        offline offline transport_id:3
        192.168.1.50:5555 device
        """
        XCTAssertEqual(ADBClient.parseDevices(output), [
            ADBDevice(serial: "emulator-5574", label: "Pixel 8 (emulator-5574)"),
            ADBDevice(serial: "192.168.1.50:5555", label: "192.168.1.50:5555")
        ])
    }

    @MainActor
    func testDevicePickerForSingleAndMultipleDevices() {
        _ = NSApplication.shared
        let one = ADBDevice(serial: "phone", label: "Samsung (phone)")
        let two = ADBDevice(serial: "emulator-5574", label: "Pixel (emulator-5574)")
        for shortcut in PhoneShortcut.allCases {
            let (alert, single) = PhoneCaptureController.devicePicker([one], shortcut: shortcut)
            XCTAssertEqual(alert.buttons.count, 2)
            XCTAssertEqual(alert.buttons.first?.title, shortcut.title)
            XCTAssertEqual(single.titleOfSelectedItem, one.label)
            let (_, multiple) = PhoneCaptureController.devicePicker([one, two], shortcut: shortcut)
            multiple.selectItem(at: 1)
            XCTAssertEqual(multiple.titleOfSelectedItem, two.label)
        }
    }

    func testPhoneShortcutCustomizationPersistsAndRestores() throws {
        let domain = "wxshot.adb.tests.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let screenshot = PhoneShortcut.screenshot
        XCTAssertEqual(screenshot.current(in: prefs).keyCode, UInt32(kVK_ANSI_S))
        screenshot.store(UInt32(kVK_ANSI_9), UInt32(cmdKey | shiftKey), in: prefs)
        let reloaded = try XCTUnwrap(UserDefaults(suiteName: domain))
        XCTAssertTrue(screenshot.hasCustom(in: reloaded))
        XCTAssertEqual(screenshot.current(in: reloaded).keyCode, UInt32(kVK_ANSI_9))
        XCTAssertEqual(screenshot.current(in: reloaded).modifiers, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(PhoneShortcut.recording.current(in: reloaded).keyCode, UInt32(kVK_ANSI_R))
        screenshot.clear(in: reloaded)
        XCTAssertFalse(screenshot.hasCustom(in: reloaded))
        XCTAssertEqual(screenshot.current(in: reloaded).keyCode, UInt32(kVK_ANSI_S))
    }

    func testAndroidPreviewFitsTallAndWideCapturesWithoutCropping() {
        let display = NSSize(width: 1280, height: 720)
        for size in [NSSize(width: 1440, height: 3088), NSSize(width: 3088, height: 1440)] {
            let fit = OverlayWindowController.displayMetrics(
                for: size, visibleSize: display, fitWholeImage: true
            )
            XCTAssertEqual(fit.viewportSize, fit.canvasSize)
            XCTAssertLessThanOrEqual(fit.viewportSize.width, 896)
            XCTAssertLessThanOrEqual(fit.viewportSize.height, 600)
            XCTAssertEqual(fit.viewportSize.width / fit.viewportSize.height, size.width / size.height, accuracy: 0.0001)
        }
        let old = OverlayWindowController.displayMetrics(
            for: NSSize(width: 1440, height: 3088), visibleSize: display, fitWholeImage: false
        )
        XCTAssertGreaterThan(old.canvasSize.height, old.viewportSize.height)
    }

    @MainActor
    func testPreviewFitLeavesFullResolutionImageAvailableForExport() throws {
        let size = NSSize(width: 1080, height: 2340)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1080, pixelsHigh: 2340,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let original = NSImage(size: size)
        original.addRepresentation(rep)
        let fit = OverlayWindowController.displayMetrics(
            for: size, visibleSize: NSSize(width: 1280, height: 720), fitWholeImage: true
        )
        let canvas = EditCanvasView(frame: NSRect(origin: .zero, size: fit.canvasSize))
        canvas.overrideBaseImage = original
        let exported = try XCTUnwrap(canvas.compositeImage(fallbackBaseImage: original)?.cgImagePreservingBacking())
        XCTAssertEqual(exported.width, 1080)
        XCTAssertEqual(exported.height, 2340)
    }

    func testRecordingFolderRemembersSelectionAndHandlesMissingDirectory() throws {
        let domain = "wxshot.recording.tests.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { prefs.removePersistentDomain(forName: domain) }
        let initial = PhoneCaptureController.recordingFolderStart(in: prefs)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        PhoneCaptureController.rememberRecordingFolder(folder, in: prefs)
        XCTAssertEqual(PhoneCaptureController.recordingFolderStart(in: prefs).path, folder.path)
        try FileManager.default.removeItem(at: folder)
        XCTAssertEqual(PhoneCaptureController.recordingFolderStart(in: prefs), initial)
    }

    func testRecordingCountdownWaitsForThreeTicksAndStartsOnce() {
        var queue: [() -> Void] = []
        var counts: [Int] = []
        var ready = 0
        let countdown = RecordingCountdown(scheduleTick: { queue.append($0) })
        countdown.start(show: { counts.append($0) }, ready: { ready += 1 })
        XCTAssertEqual(counts, [3])
        for expected in [2, 1] {
            let tick = queue.removeFirst()
            tick()
            XCTAssertEqual(counts.last, expected)
            XCTAssertEqual(ready, 0)
        }
        let tick = queue.removeFirst()
        tick()
        tick() // A stale tick cannot start twice.
        XCTAssertEqual(counts, [3, 2, 1])
        XCTAssertEqual(ready, 1)
    }

    func testCanceledCountdownDoesNotRecordWhenRestarted() {
        var queue: [() -> Void] = []
        var firstStarts = 0
        var secondStarts = 0
        let countdown = RecordingCountdown(scheduleTick: { queue.append($0) })
        countdown.start(show: { _ in }, ready: { firstStarts += 1 })
        countdown.cancel()
        countdown.start(show: { _ in }, ready: { secondStarts += 1 })
        while !queue.isEmpty {
            let tick = queue.removeFirst()
            tick()
        }
        XCTAssertEqual(firstStarts, 0)
        XCTAssertEqual(secondStarts, 1)
    }

    @MainActor
    func testSettingsQuitButtonIsOutsideScrollViewAndUsesNormalTermination() throws {
        _ = NSApplication.shared
        let root = try XCTUnwrap(SettingsWindowController.shared.window?.contentView)
        root.layoutSubtreeIfNeeded()
        let toolbar = try XCTUnwrap(root.subviews.compactMap { $0 as? NSStackView }.first)
        let quit = try XCTUnwrap(toolbar.arrangedSubviews.compactMap { $0 as? NSButton }.first {
            $0.identifier?.rawValue == "settings.quit"
        })
        XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
        XCTAssertTrue(quit.target === NSApp)
        XCTAssertEqual(quit.title, L10n.quitApp)
        XCTAssertTrue(root.subviews.contains { $0 is NSScrollView })
        XCTAssertGreaterThan(quit.frame.midX, toolbar.bounds.midX)
    }

    func testQuitPickerIncludesMenuBarAppsButExcludesSelfAndHelpers() {
        func eligible(_ path: String, _ id: String, _ policy: NSApplication.ActivationPolicy, _ pid: pid_t = 2) -> Bool {
            ApplicationQuitPicker.isEligible(path: URL(fileURLWithPath: path), bundleID: id,
                                             policy: policy, pid: pid, ownPID: 1)
        }
        XCTAssertTrue(eligible("/Applications/wxShot.app", "com.ntfstool.wxshot", .accessory))
        XCTAssertTrue(eligible("/System/Applications/Notes.app", "com.apple.Notes", .regular))
        XCTAssertFalse(eligible("/Applications/Example.app", "example.app", .regular, 1))
        XCTAssertFalse(eligible("/Applications/Example.app", "dev.beason.wxshot.adb", .accessory))
        XCTAssertFalse(eligible("/System/Library/CoreServices/Finder.app", "com.apple.finder", .regular))
        XCTAssertFalse(eligible("/Applications/Main.app/Contents/Helpers/Shadow.app", "example.helper", .accessory))
        XCTAssertFalse(eligible("/Applications/Service.app", "example.service", .prohibited))
        XCTAssertFalse(eligible("/System/Library/CoreServices/Service.app", "com.apple.service", .accessory))
    }

    @MainActor
    func testSettingsExposeAndroidScreenshotAndRecordingActions() throws {
        _ = NSApplication.shared
        let settings = SettingsWindowController.shared
        let root = try XCTUnwrap(settings.window?.contentView)
        let scroll = try XCTUnwrap(root.subviews.compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        func allButtons(_ view: NSView) -> [NSButton] {
            (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(allButtons)
        }
        let buttons = allButtons(document)
        let screenshot = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == "settings.android.screenshot" })
        let recording = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == "settings.android.recording" })
        settings.refreshAndroidActions(screenshotEnabled: false, recordingEnabled: true, recordingTitle: "Stop")
        XCTAssertFalse(screenshot.isEnabled)
        XCTAssertTrue(recording.isEnabled)
        XCTAssertEqual(recording.title, "Stop")
        settings.refreshAndroidActions(screenshotEnabled: true, recordingEnabled: true, recordingTitle: nil)
        XCTAssertEqual(screenshot.title, PhoneShortcut.screenshot.title)
        XCTAssertEqual(recording.title, PhoneShortcut.recording.title)
    }

    func testAndroidEmulatorScreenshotAndRecording() async throws {
        guard let serial = ProcessInfo.processInfo.environment["WXSHOT_ADB_TEST_DEVICE"],
              serial.hasPrefix("emulator-") else { throw XCTSkip("Opt in with an emulator serial") }
        let adb = try ADBClient.locate()
        let device = try XCTUnwrap(adb.devices().first { $0.serial == serial })
        let image = try adb.screenshot(device)
        XCTAssertGreaterThan(image.count, 1_024)
        let recording = ADBClient.Recording(device: device)
        let exited = expectation(description: "Recorder finalized")
        let process = try adb.start(recording) { _ in exited.fulfill() }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(recording.id)
        defer {
            if process.isRunning { try? adb.stop(recording) }
            adb.cleanup(recording, keepVideo: false)
            try? FileManager.default.removeItem(at: temp)
        }
        try await Task.sleep(nanoseconds: 4_000_000_000)
        XCTAssertTrue(process.isRunning)
        try adb.stop(recording)
        await fulfillment(of: [exited], timeout: 12)
        let mp4 = try await adb.save(recording, in: temp)
        let video = AVURLAsset(url: mp4)
        let duration = try await video.load(.duration)
        let tracks = try await video.loadTracks(withMediaType: .video)
        XCTAssertGreaterThan(duration.seconds, 0.5)
        XCTAssertFalse(tracks.isEmpty)
    }
}
