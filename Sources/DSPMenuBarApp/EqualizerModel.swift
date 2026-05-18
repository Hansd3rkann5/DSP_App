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
    private static let savedStateKey = "DSPMenuBarApp.EqualizerState.v1"
    private static let defaultFrequencies: [Double] = [20, 50, 100, 200, 500, 1_000, 2_000, 5_000, 10_000, 15_000, 20_000]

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
        let savedState = Self.loadSavedState()
        let defaultBands = Self.defaultBands()
        self.outputDevices = outputs
        self.selectedPlaybackDevice =
            Self.savedPlaybackDevice(named: savedState?.playbackDeviceName, from: outputs)
            ?? Self.preferredPlaybackDevice(from: outputs)
            ?? outputs.first
            ?? AudioDevice(id: 0, name: "default")
        self.bands =
            Self.restoredBands(
                from: savedState,
                defaultBands: defaultBands,
                minGain: minGain,
                maxGain: maxGain
            )
        self.outputGainDB =
            Self.clamped(
                savedState?.outputGainDB ?? 0,
                min: minOutputGain,
                max: maxOutputGain
            )

        configManager.writeNow(configuration: currentConfiguration)
        saveState()
    }

    func setGain(for id: Int, gain: Double) {
        resetTask?.cancel()
        guard let index = bands.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(gain, minGain), maxGain)
        guard abs(bands[index].gain - clamped) >= 0.01 else { return }
        bands[index].gain = clamped
    }

    func setGainAnimated(for id: Int, gain: Double, duration: Double = 0.28) {
        resetTask?.cancel()
        guard let index = bands.firstIndex(where: { $0.id == id }) else { return }

        let startGain = bands[index].gain
        let targetGain = min(max(gain, minGain), maxGain)
        guard abs(startGain - targetGain) >= 0.01 else { return }

        let frameCount = max(1, Int((duration * 60).rounded()))
        resetTask = Task { @MainActor in
            for frame in 1...frameCount {
                guard !Task.isCancelled else { return }
                guard let currentIndex = bands.firstIndex(where: { $0.id == id }) else { return }

                let progress = Double(frame) / Double(frameCount)
                let eased = 0.5 - 0.5 * cos(progress * .pi)
                bands[currentIndex].gain = startGain + (targetGain - startGain) * eased

                try? await Task.sleep(nanoseconds: 16_666_667)
            }

            if let currentIndex = bands.firstIndex(where: { $0.id == id }) {
                bands[currentIndex].gain = targetGain
            }
            resetTask = nil
        }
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
        saveState()
        configManager.writeNow(configuration: currentConfiguration)
    }

    func refreshDSP() {
        CamillaDSPController.shared.reload()
    }

    func refreshOutputDevices() {
        outputDevices = AudioDeviceManager.playbackDevices()
        if !outputDevices.contains(selectedPlaybackDevice),
            let defaultOutput =
                Self.savedPlaybackDevice(named: Self.loadSavedState()?.playbackDeviceName, from: outputDevices)
                ?? Self.preferredPlaybackDevice(from: outputDevices)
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
        saveState()
        configManager.scheduleWrite(configuration: currentConfiguration)
    }

    private func saveState() {
        let state = PersistedEqualizerState(
            bands: bands.map { PersistedBand(frequency: $0.frequency, gain: $0.gain) },
            outputGainDB: outputGainDB,
            playbackDeviceName: selectedPlaybackDevice.name
        )

        do {
            let data = try JSONEncoder().encode(state)
            UserDefaults.standard.set(data, forKey: Self.savedStateKey)
        } catch {
            NSLog("DSPMenuBarApp: failed to save equalizer state: \(error.localizedDescription)")
        }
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

    private static func defaultBands() -> [EQBand] {
        defaultFrequencies
            .enumerated()
            .map { EQBand(id: $0.offset, frequency: $0.element, gain: 0) }
    }

    private static func loadSavedState() -> PersistedEqualizerState? {
        guard let data = UserDefaults.standard.data(forKey: savedStateKey) else {
            return nil
        }

        do {
            return try JSONDecoder().decode(PersistedEqualizerState.self, from: data)
        } catch {
            NSLog("DSPMenuBarApp: failed to load equalizer state: \(error.localizedDescription)")
            return nil
        }
    }

    private static func restoredBands(
        from state: PersistedEqualizerState?,
        defaultBands: [EQBand],
        minGain: Double,
        maxGain: Double
    ) -> [EQBand] {
        guard let state else { return defaultBands }
        let savedGains = Dictionary(uniqueKeysWithValues: state.bands.map { ($0.frequency, $0.gain) })

        return defaultBands.map { band in
            var restoredBand = band
            if let savedGain = savedGains[band.frequency] {
                restoredBand.gain = clamped(savedGain, min: minGain, max: maxGain)
            }
            return restoredBand
        }
    }

    private static func savedPlaybackDevice(named name: String?, from devices: [AudioDevice]) -> AudioDevice? {
        guard let name else { return nil }
        return devices.first { $0.name == name }
    }

    private static func clamped(_ value: Double, min: Double, max: Double) -> Double {
        Swift.min(Swift.max(value, min), max)
    }

    private static func preferredPlaybackDevice(from devices: [AudioDevice]) -> AudioDevice? {
        if let defaultOutput = AudioDeviceManager.defaultOutputDevice(),
            !defaultOutput.name.localizedCaseInsensitiveContains(AudioDeviceManager.blackHoleDeviceName),
            let device = devices.first(where: { $0.id == defaultOutput.id })
        {
            return device
        }

        if let systemOutput = AudioDeviceManager.defaultSystemOutputDevice(),
            !systemOutput.name.localizedCaseInsensitiveContains(AudioDeviceManager.blackHoleDeviceName),
            let device = devices.first(where: { $0.id == systemOutput.id })
        {
            return device
        }

        return devices.first
    }
}

private struct PersistedEqualizerState: Codable {
    let bands: [PersistedBand]
    let outputGainDB: Double
    let playbackDeviceName: String
}

private struct PersistedBand: Codable {
    let frequency: Double
    let gain: Double
}
