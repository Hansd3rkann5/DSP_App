import Foundation

struct CamillaConfiguration {
    let captureDeviceName: String
    let playbackDeviceName: String
    let sampleRate: Int
    let outputGainDB: Double
    let bands: [EQBand]

    var routeKey: String {
        "\(captureDeviceName)|\(playbackDeviceName)|\(sampleRate)"
    }
}

final class CamillaConfigManager {
    static let `default` = CamillaConfigManager(
        directory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/camilladsp", isDirectory: true)
    )

    private let directory: URL
    private let fileName: String
    private let queue = DispatchQueue(label: "com.local.dsp-menu.config-writer")
    private var pendingWriteWorkItem: DispatchWorkItem?
    private var pendingReloadWorkItem: DispatchWorkItem?
    private var lastRouteKey: String?

    private let writeDebounce: TimeInterval = 0.12
    private let reloadDebounce: TimeInterval = 0.65

    init(directory: URL, fileName: String = "camilladsp.yml") {
        self.directory = directory
        self.fileName = fileName
    }

    func scheduleWrite(configuration: CamillaConfiguration) {
        let snapshot = configuration
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingWriteWorkItem?.cancel()

            let item = DispatchWorkItem { [weak self] in
                self?.write(configuration: snapshot, reloadImmediatelyOnRouteChange: true)
            }

            self.pendingWriteWorkItem = item
            self.queue.asyncAfter(deadline: .now() + self.writeDebounce, execute: item)
        }
    }

    func writeNow(configuration: CamillaConfiguration) {
        let snapshot = configuration
        queue.async { [weak self] in
            self?.pendingWriteWorkItem?.cancel()
            self?.pendingReloadWorkItem?.cancel()
            self?.write(configuration: snapshot, reloadImmediatelyOnRouteChange: true, forceImmediateReload: true)
        }
    }

    private func write(
        configuration: CamillaConfiguration,
        reloadImmediatelyOnRouteChange: Bool,
        forceImmediateReload: Bool = false
    ) {
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )

            let url = directory.appendingPathComponent(fileName)
            let yaml = Self.makeYAML(configuration: configuration)
            try yaml.writeAtomically(to: url)

            let routeKey = configuration.routeKey
            let routeChanged = routeKey != lastRouteKey
            lastRouteKey = routeKey

            if forceImmediateReload || (reloadImmediatelyOnRouteChange && routeChanged) {
                pendingReloadWorkItem?.cancel()
                CamillaDSPController.shared.startOrReload(configURL: url)
            } else {
                scheduleDebouncedReload(configURL: url)
            }
        } catch {
            NSLog("DSPMenuBarApp: failed to write CamillaDSP config: \(error.localizedDescription)")
        }
    }

    private func scheduleDebouncedReload(configURL: URL) {
        pendingReloadWorkItem?.cancel()

        let item = DispatchWorkItem {
            CamillaDSPController.shared.startOrReload(configURL: configURL)
        }

        pendingReloadWorkItem = item
        queue.asyncAfter(deadline: .now() + reloadDebounce, execute: item)
    }

    static func makeYAML(configuration: CamillaConfiguration) -> String {
        let sortedBands = configuration.bands.sorted { $0.frequency < $1.frequency }
        let filterNames = sortedBands.map { filterName(for: $0) } + ["output_gain"]
        let filters = sortedBands.map { band -> String in
            let name = filterName(for: band)
            return """
              \(name):
                type: Biquad
                parameters:
                  type: Peaking
                  freq: \(format(band.frequency))
                  q: 1.41
                  gain: \(format(band.gain))
            """
        }.joined(separator: "\n")
        let outputGain = """
          output_gain:
            type: Gain
            parameters:
              gain: \(format(configuration.outputGainDB))
        """

        return """
        ---
        devices:
          samplerate: \(configuration.sampleRate)
          chunksize: 1024
          capture:
            type: CoreAudio
            device: "\(escape(configuration.captureDeviceName))"
            channels: 2
            format: F32
          playback:
            type: CoreAudio
            device: "\(escape(configuration.playbackDeviceName))"
            channels: 2
            format: F32

        filters:
        \(filters)
        \(outputGain)

        pipeline:
          - type: Filter
            channels: [0, 1]
            names: [\(filterNames.joined(separator: ", "))]
        """
    }

    private static func filterName(for band: EQBand) -> String {
        "eq_\(Int(band.frequency.rounded()))"
    }

    private static func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.2f", rounded)
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

private extension String {
    func writeAtomically(to url: URL) throws {
        let temporaryURL = url
            .deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")

        guard let data = data(using: .utf8) else { return }
        try data.write(to: temporaryURL, options: .atomic)

        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
        } else {
            try FileManager.default.moveItem(at: temporaryURL, to: url)
        }
    }
}
