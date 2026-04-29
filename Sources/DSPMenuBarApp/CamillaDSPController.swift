import Foundation

final class CamillaDSPController {
    static let shared = CamillaDSPController()

    private let queue = DispatchQueue(label: "com.local.dsp-menu.camilladsp")
    private var process: Process?

    private init() {}

    func startOrReload(configURL: URL) {
        queue.async { [weak self] in
            guard let self else { return }

            if self.isManagedProcessRunning || self.isExternalCamillaRunning {
                self.reloadRunningProcess()
                return
            }

            self.start(configURL: configURL)
        }
    }

    func reload() {
        queue.async { [weak self] in
            self?.reloadRunningProcess()
        }
    }

    private var isManagedProcessRunning: Bool {
        guard let process else { return false }
        return process.isRunning
    }

    private var isExternalCamillaRunning: Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "camilladsp"]

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func start(configURL: URL) {
        guard let executableURL = findCamillaDSPExecutable() else {
            NSLog("DSPMenuBarApp: camilladsp executable not found")
            return
        }

        let logURL =
            configURL
            .deletingLastPathComponent()
            .appendingPathComponent("camilladsp.log")

        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "-l", "info",
            "-o", logURL.path,
            configURL.path,
        ]

        do {
            try process.run()
            self.process = process
        } catch {
            NSLog("DSPMenuBarApp: failed to start camilladsp: \(error.localizedDescription)")
        }
    }

    private func reloadRunningProcess() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        process.arguments = ["-HUP", "-x", "camilladsp"]

        do {
            try process.run()
        } catch {
            NSLog("DSPMenuBarApp: failed to signal camilladsp: \(error.localizedDescription)")
        }
    }

    private func findCamillaDSPExecutable() -> URL? {
        let candidates = [
            ProcessInfo.processInfo.environment["CAMILLADSP_PATH"],
            "/opt/homebrew/bin/camilladsp",
            "/usr/local/bin/camilladsp",
            "/Users/simonbader/coding_local/DSP/camilladsp",
        ].compactMap { $0 }

        return
            candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
