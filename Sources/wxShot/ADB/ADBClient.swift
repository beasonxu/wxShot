import Foundation
import Darwin
import AVFoundation

struct ADBDevice: Equatable {
    let serial: String
    let label: String
}

enum ADBFailure: Error {
    case missing, unauthorized, disconnected, command, timeout, invalidImage, invalidVideo
}

struct ADBClient {
    let executable: URL

    static func locate() throws -> Self {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").filter { $0.hasPrefix("/") }.map { String($0) + "/adb" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            home + "/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb", "/usr/local/bin/adb"
        ] + paths
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else { throw ADBFailure.missing }
        return Self(executable: URL(fileURLWithPath: path))
    }

    static func parseDevices(_ output: String) -> [ADBDevice] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, fields[1] == "device" else { return nil }
            let serial = String(fields[0])
            let model = fields.dropFirst(2).first(where: { $0.hasPrefix("model:") })
                .map { String($0.dropFirst(6)).replacingOccurrences(of: "_", with: " ") }
            return ADBDevice(serial: serial, label: model.map { "\($0) (\(serial))" } ?? serial)
        }
    }

    func devices() throws -> [ADBDevice] {
        let output = String(decoding: try run(["devices", "-l"], timeout: 8), as: UTF8.self)
        let devices = Self.parseDevices(output)
        guard !devices.isEmpty else {
            if output.split(whereSeparator: \.isNewline).contains(where: {
                $0.split(whereSeparator: \.isWhitespace).dropFirst().first == "unauthorized"
            }) { throw ADBFailure.unauthorized }
            throw ADBFailure.disconnected
        }
        return devices
    }

    func screenshot(_ device: ADBDevice) throws -> Data {
        let png = try run(["-s", device.serial, "exec-out", "screencap", "-p"], timeout: 15)
        guard png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw ADBFailure.invalidImage }
        return png
    }

    /// Unique app-owned path: no command incorporates a path or shell text supplied by the user or phone.
    struct Recording {
        let device: ADBDevice
        let id = UUID().uuidString.lowercased()
        var remote: String { "/data/local/tmp/wxshot-adb-\(id).mp4" }
        var pidfile: String { remote + ".pid" }
    }

    func start(_ recording: Recording, onExit: @escaping (Int32) -> Void) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = ["-s", recording.device.serial, "shell", "-T",
            "echo $$ > '\(recording.pidfile)' && exec screenrecord --time-limit 180 '\(recording.remote)'"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { onExit($0.terminationStatus) }
        try process.run()
        return process
    }

    func stop(_ recording: Recording) throws {
        // Only signal the recorder we started, never an unrelated screenrecord process.
        let stopCommand = "p=$(cat '\(recording.pidfile)') && case \"$p\" in ''|*[!0-9]*) exit 1;; esac; "
            + "tr '\\000' ' ' < /proc/$p/cmdline | grep -Fq 'screenrecord --time-limit 180 \(recording.remote)' && kill -INT \"$p\""
        _ = try run(["-s", recording.device.serial, "shell", "-T", stopCommand], timeout: 5)
    }

    func save(_ recording: Recording, in folder: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let name = "Android-\(date)-\(recording.id.prefix(8)).mp4"
        let output = folder.appendingPathComponent(name)
        let partial = folder.appendingPathComponent(".partial-\(name)")
        defer { try? fm.removeItem(at: partial) }
        _ = try run(["-s", recording.device.serial, "pull", recording.remote, partial.path], timeout: 90)
        let handle = try FileHandle(forReadingFrom: partial)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 12) ?? Data()
        guard header.count >= 12, header.dropFirst(4).prefix(4) == Data("ftyp".utf8) else {
            throw ADBFailure.invalidVideo
        }
        let video = AVURLAsset(url: partial)
        let duration = try await video.load(.duration)
        let tracks = try await video.loadTracks(withMediaType: .video)
        guard duration.seconds.isFinite, duration.seconds > 0, !tracks.isEmpty else {
            throw ADBFailure.invalidVideo
        }
        try fm.moveItem(at: partial, to: output)
        return output
    }

    func cleanup(_ recording: Recording, keepVideo: Bool) {
        var args = ["-s", recording.device.serial, "shell", "rm", "-f", recording.pidfile]
        if !keepVideo { args.append(recording.remote) }
        _ = try? run(args, timeout: 5)
    }

    /// Spool stdout rather than waiting with a full pipe; bound USB/network waits.
    private func run(_ arguments: [String], timeout: TimeInterval) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wxshot-adb-\(UUID()).output")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        guard done.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { process.terminate() }
            if done.wait(timeout: .now() + 1) != .success, process.isRunning {
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
            throw ADBFailure.timeout
        }
        guard process.terminationStatus == 0 else { throw ADBFailure.command }
        return try Data(contentsOf: url)
    }
}
