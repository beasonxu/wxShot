import XCTest
import AVFoundation
@testable import wxShot

final class ADBClientTests: XCTestCase {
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
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertTrue(process.isRunning)
        try adb.stop(recording)
        await fulfillment(of: [exited], timeout: 12)
        let mp4 = try adb.save(recording, in: temp)
        let video = AVURLAsset(url: mp4)
        let duration = try await video.load(.duration)
        let tracks = try await video.loadTracks(withMediaType: .video)
        XCTAssertGreaterThan(duration.seconds, 0.5)
        XCTAssertFalse(tracks.isEmpty)
    }
}
