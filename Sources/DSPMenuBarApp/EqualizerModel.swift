import Combine
import Foundation

struct EQBand: Identifiable, Equatable {
    let id: Int
    let frequency: Double
    var gain: Double

    var displayFrequency: String {
        if frequency >= 1000 {
            return "\(Int(frequency / 1000))k"
        }
        return "\(Int(frequency))"
    }
}

@MainActor
final class EqualizerModel: ObservableObject {
    @Published var bands: [EQBand] {
        didSet {
            scheduleWrite()
        }
    }

    @Published var outputDevices: [AudioDevice]
    @Published var selectedPlaybackDevice: AudioDevice {
        didSet {
            scheduleWrite()
        }
    }
    @Published var outputGainDB: Double = 0 {
        didSet {
            let clamped = min(max(outputGainDB, minOutputGain), maxOutputGain)
            if outputGainDB != clamped {
                outputGainDB = clamped
                return
            }
            scheduleWrite()
        }
    }

    let minGain = -8.0
    let maxGain = 8.0
    let minOutputGain = -24.0
    let maxOutputGain = 18.0
    let captureDeviceName = AudioDeviceManager.blackHoleDeviceName

    private let configManager: CamillaConfigManager
    private var resetTask: Task<Void, Never>?

    init(configManager: CamillaConfigManager = .default) {
        self.configManager = configManager
        let outputs = AudioDeviceManager.playbackDevices()
        self.outputDevices = outputs
        self.selectedPlaybackDevice =
            Self.preferredPlaybackDevice(from: outputs)
            ?? outputs.first
            ?? AudioDevice(id: 0, name: "default")
        self.bands = [20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 15_000, 20_000]
            .enumerated()
            .map { EQBand(id: $0.offset, frequency: Double($0.element), gain: 0) }

        configManager.writeNow(configuration: currentConfiguration)
    }

    func setGain(for id: Int, gain: Double) {
        resetTask?.cancel()
        guard let index = bands.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(gain, minGain), maxGain)
        guard abs(bands[index].gain - clamped) >= 0.01 else { return }
        bands[index].gain = clamped
    }

    func reset() {
        resetTask?.cancel()
        bands = bands.map { band in
            var resetBand = band
            resetBand.gain = 0
            return resetBand
        }
    }

    func resetAnimated(duration: Double = 0.28) {
        resetTask?.cancel()

        let startBands = bands
        let frameCount = max(1, Int((duration * 60).rounded()))

        resetTask = Task { @MainActor in
            for frame in 1...frameCount {
                guard !Task.isCancelled else { return }

                let progress = Double(frame) / Double(frameCount)
                let eased = 0.5 - 0.5 * cos(progress * .pi)
                bands = startBands.map { band in
                    var nextBand = band
                    nextBand.gain = band.gain * (1 - eased)
                    return nextBand
                }

                try? await Task.sleep(nanoseconds: 16_666_667)
            }

            bands = startBands.map { band in
                var nextBand = band
                nextBand.gain = 0
                return nextBand
            }
            resetTask = nil
        }
    }

    func writeCurrentConfiguration() {
        configManager.writeNow(configuration: currentConfiguration)
    }

    func refreshDSP() {
        CamillaDSPController.shared.reload()
    }

    func refreshOutputDevices() {
        outputDevices = AudioDeviceManager.playbackDevices()
        if !outputDevices.contains(selectedPlaybackDevice),
            let defaultOutput = Self.preferredPlaybackDevice(from: outputDevices)
                ?? outputDevices.first
        {
            selectedPlaybackDevice = defaultOutput
        }
    }

    func routeSystemAudioToBlackHole() {
        if !AudioDeviceManager.routeSystemOutputToBlackHole() {
            NSLog("DSPMenuBarApp: failed to route macOS system output to BlackHole 2ch")
        }

        if !AudioDeviceManager.setBlackHoleVolumeToMaximum() {
            NSLog("DSPMenuBarApp: failed to set BlackHole 2ch volume to maximum")
        }
    }

    private func scheduleWrite() {
        configManager.scheduleWrite(configuration: currentConfiguration)
    }

    private var currentConfiguration: CamillaConfiguration {
        CamillaConfiguration(
            captureDeviceName: captureDeviceName,
            playbackDeviceName: selectedPlaybackDevice.name,
            sampleRate: AudioDeviceManager.nominalSampleRate(for: selectedPlaybackDevice) ?? 48_000,
            outputGainDB: outputGainDB,
            bands: bands
        )
    }

    private static func preferredPlaybackDevice(from devices: [AudioDevice]) -> AudioDevice? {
        guard let defaultOutput = AudioDeviceManager.defaultOutputDevice(),
            !defaultOutput.name.localizedCaseInsensitiveContains(
                AudioDeviceManager.blackHoleDeviceName)
        else {
            return devices.first
        }

        return devices.first(where: { $0.id == defaultOutput.id }) ?? devices.first
    }
}
