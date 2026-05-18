import Accelerate
import AudioToolbox
import AVFoundation
import Combine
import Foundation

private enum VisualizerConfig {
    static let fftSize = 4096
    static let bandCount = 100
    static let bluetoothVisualDelay: TimeInterval = 0.22
}

@MainActor
final class FFTAudioMonitor: ObservableObject {
    @Published var bands = Array(repeating: Float(0.02), count: VisualizerConfig.bandCount)

    private let engine = AVAudioEngine()
    private let processor = FFTProcessor(size: VisualizerConfig.fftSize, bandCount: VisualizerConfig.bandCount)
    private let delayLine = VisualizerDelayLine(defaultLevels: Array(repeating: Float(0.02), count: VisualizerConfig.bandCount))
    private let stateLock = NSLock()
    private var eqBands: [EQBand] = []
    private var outputGainDB: Double = 0
    private var isRunning = false
    private var isRequestingAudioAccess = false
    private var restartTask: Task<Void, Never>?
    private var playbackDeviceID: AudioDeviceID?

    func start() {
        guard !isRunning else { return }
        guard canAccessAudioInput() else { return }
        startEngine()
    }

    private func startEngine() {
        guard !isRunning else { return }

        let input = engine.inputNode
        guard let blackHole = AudioDeviceManager.inputDevice(named: AudioDeviceManager.blackHoleDeviceName) else {
            NSLog("DSPMenuBarApp: BlackHole 2ch input device was not found; visualizer cannot monitor loopback audio.")
            return
        }

        guard setInputDevice(blackHole.id, on: input) else {
            return
        }

        let format = AudioDeviceManager.inputDeviceFormat(for: blackHole)
            ?? input.outputFormat(forBus: 0)

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(VisualizerConfig.fftSize), format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let state = self.audioStateSnapshot()
            let levels = self.processor.process(
                buffer: buffer,
                eqBands: state.eqBands,
                outputGainDB: state.outputGainDB
            )
            let delayedLevels = self.delayLine.push(levels)
            Task { @MainActor in
                self.bands = delayedLevels
            }
        }

        do {
            try engine.start()
            isRunning = true
        } catch {
            NSLog("DSPMenuBarApp: failed to start FFT monitor: \(error.localizedDescription)")
        }
    }

    private func canAccessAudioInput() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            guard !isRequestingAudioAccess else { return false }
            isRequestingAudioAccess = true
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    self.isRequestingAudioAccess = false
                    if granted {
                        self.start()
                    } else {
                        NSLog("DSPMenuBarApp: microphone permission was denied; the BlackHole visualizer is disabled.")
                    }
                }
            }
            return false
        case .denied, .restricted:
            NSLog("DSPMenuBarApp: microphone permission is not available; the BlackHole visualizer is disabled.")
            return false
        @unknown default:
            NSLog("DSPMenuBarApp: unknown microphone permission state; the BlackHole visualizer is disabled.")
            return false
        }
    }

    func stop() {
        restartTask?.cancel()
        restartTask = nil
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
    }

    func updateEQBands(_ bands: [EQBand]) {
        stateLock.lock()
        eqBands = bands
        stateLock.unlock()
    }

    func updateOutputGain(_ gain: Double) {
        stateLock.lock()
        outputGainDB = gain
        stateLock.unlock()
    }

    func updatePlaybackDevice(_ device: AudioDevice) {
        delayLine.setDelay(AudioDeviceManager.isLikelyBluetoothDevice(device) ? VisualizerConfig.bluetoothVisualDelay : 0)

        let previousDeviceID = playbackDeviceID
        playbackDeviceID = device.id

        guard let previousDeviceID, previousDeviceID != device.id else {
            return
        }

        scheduleRestartAfterRouteChange()
    }

    private func scheduleRestartAfterRouteChange() {
        restartTask?.cancel()

        if isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            isRunning = false
        }

        restartTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            self.restartTask = nil
            self.start()
        }
    }

    private func audioStateSnapshot() -> (eqBands: [EQBand], outputGainDB: Double) {
        stateLock.lock()
        let snapshot = (eqBands, outputGainDB)
        stateLock.unlock()
        return snapshot
    }

    private func setInputDevice(_ deviceID: AudioDeviceID, on inputNode: AVAudioInputNode) -> Bool {
        guard let audioUnit = inputNode.audioUnit else { return false }
        var mutableDeviceID = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )

        if status != noErr {
            NSLog("DSPMenuBarApp: failed to set visualizer input device to BlackHole 2ch: \(status)")
            return false
        }

        return true
    }
}

private final class VisualizerDelayLine {
    private let defaultLevels: [Float]
    private let lock = NSLock()
    private var delay: TimeInterval = 0
    private var queue: [(timestamp: CFTimeInterval, levels: [Float])] = []

    init(defaultLevels: [Float]) {
        self.defaultLevels = defaultLevels
    }

    func setDelay(_ newDelay: TimeInterval) {
        lock.lock()
        if delay != newDelay {
            delay = newDelay
            queue.removeAll(keepingCapacity: true)
        }
        lock.unlock()
    }

    func push(_ levels: [Float]) -> [Float] {
        lock.lock()
        defer { lock.unlock() }

        guard delay > 0 else {
            queue.removeAll(keepingCapacity: true)
            return levels
        }

        let now = CACurrentMediaTime()
        queue.append((timestamp: now, levels: levels))

        let targetTime = now - delay
        var delayedLevels: [Float]?

        while queue.count > 1, queue[1].timestamp <= targetTime {
            delayedLevels = queue.removeFirst().levels
        }

        if let first = queue.first, first.timestamp <= targetTime {
            delayedLevels = first.levels
        }

        let staleCutoff = now - max(delay * 2.5, 1.0)
        while queue.count > 2, queue.first?.timestamp ?? now < staleCutoff {
            queue.removeFirst()
        }

        return delayedLevels ?? defaultLevels
    }
}

private final class FFTProcessor {
    private let size: Int
    private let bandCount: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var previousLevels: [Float]
    private var samples: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var magnitudes: [Float]
    private var bandRanges: [(start: Int, end: Int)] = []
    private var cachedSampleRate: Float = 0
    private var cachedMagnitudeCount: Int = 0

    init(size: Int, bandCount: Int) {
        self.size = size
        self.bandCount = bandCount
        self.log2n = vDSP_Length(log2(Float(size)))
        self.setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        self.window = [Float](repeating: 0, count: size)
        self.previousLevels = [Float](repeating: 0.02, count: bandCount)
        self.samples = [Float](repeating: 0, count: size)
        self.real = [Float](repeating: 0, count: size / 2)
        self.imaginary = [Float](repeating: 0, count: size / 2)
        self.magnitudes = [Float](repeating: 0, count: size / 2)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    func process(buffer: AVAudioPCMBuffer, eqBands: [EQBand], outputGainDB: Double) -> [Float] {
        let frameCount = min(Int(buffer.frameLength), size)
        guard frameCount > 0 else { return previousLevels }

        samples.withUnsafeMutableBufferPointer { sampleBuffer in
            sampleBuffer.initialize(repeating: 0)
            copySamples(from: buffer, into: sampleBuffer, frameCount: frameCount)
        }

        vDSP_vmul(samples, 1, window, 1, &samples, 1, vDSP_Length(size))

        real.withUnsafeMutableBufferPointer { realBuffer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryBuffer in
                samples.withUnsafeBufferPointer { sampleBuffer in
                    sampleBuffer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) { complexPointer in
                        var split = DSPSplitComplex(
                            realp: realBuffer.baseAddress!,
                            imagp: imaginaryBuffer.baseAddress!
                        )
                        vDSP_ctoz(complexPointer, 2, &split, 1, vDSP_Length(size / 2))
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    }
                }
            }
        }

        real.withUnsafeMutableBufferPointer { realBuffer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryBuffer in
                var split = DSPSplitComplex(realp: realBuffer.baseAddress!, imagp: imaginaryBuffer.baseAddress!)
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(size / 2))
            }
        }

        return makeBands(
            from: magnitudes,
            sampleRate: Float(buffer.format.sampleRate),
            eqBands: eqBands,
            outputGainDB: Float(outputGainDB)
        )
    }

    private func copySamples(
        from buffer: AVAudioPCMBuffer,
        into samples: UnsafeMutableBufferPointer<Float>,
        frameCount: Int
    ) {
        let channelCount = max(Int(buffer.format.channelCount), 1)

        switch buffer.format.commonFormat {
        case .pcmFormatFloat32:
            guard let channel = buffer.floatChannelData?[0] else { return }
            if buffer.format.isInterleaved {
                for frame in 0..<frameCount {
                    samples[frame] = channel[frame * channelCount]
                }
            } else {
                samples.baseAddress?.update(from: channel, count: frameCount)
            }

        case .pcmFormatInt16:
            guard let channel = buffer.int16ChannelData?[0] else { return }
            if buffer.format.isInterleaved {
                for frame in 0..<frameCount {
                    samples[frame] = Float(channel[frame * channelCount]) / Float(Int16.max)
                }
            } else {
                for frame in 0..<frameCount {
                    samples[frame] = Float(channel[frame]) / Float(Int16.max)
                }
            }

        case .pcmFormatInt32:
            guard let channel = buffer.int32ChannelData?[0] else { return }
            if buffer.format.isInterleaved {
                for frame in 0..<frameCount {
                    samples[frame] = Float(channel[frame * channelCount]) / Float(Int32.max)
                }
            } else {
                for frame in 0..<frameCount {
                    samples[frame] = Float(channel[frame]) / Float(Int32.max)
                }
            }

        default:
            return
        }
    }

    private func makeBands(
        from magnitudes: [Float],
        sampleRate: Float,
        eqBands: [EQBand],
        outputGainDB: Float
    ) -> [Float] {
        updateBandRangesIfNeeded(sampleRate: sampleRate, magnitudeCount: magnitudes.count)

        var nextLevels = previousLevels

        for band in 0..<bandCount {
            let range = bandRanges[band]
            let slice = magnitudes[range.start..<range.end]
            let average = slice.reduce(Float(0), +) / Float(max(slice.count, 1))
            let normalizedAverage = average / Float(size)
            let frequency = binFrequency(start: range.start, end: range.end, sampleRate: sampleRate, binCount: magnitudes.count)
            let shapedAverage = normalizedAverage * linearGain(at: frequency, bands: eqBands, outputGainDB: outputGainDB)
            let db = 20 * log10(max(shapedAverage, 0.000_001))
            let balancedDB = db + visualBalanceGainDB(at: frequency)
            let normalized = normalizedLevel(fromDB: balancedDB)
            let attack: Float = 0.42
            let release: Float = 0.18
            let blend = normalized > previousLevels[band] ? attack : release
            nextLevels[band] = previousLevels[band] * (1 - blend) + normalized * blend
        }

        previousLevels = nextLevels
        return nextLevels
    }

    private func updateBandRangesIfNeeded(sampleRate: Float, magnitudeCount: Int) {
        guard bandRanges.count != bandCount || cachedSampleRate != sampleRate || cachedMagnitudeCount != magnitudeCount else { return }

        let nyquist = sampleRate * 0.5
        let minFrequency: Float = 10
        let maxFrequency = min(nyquist * 0.92, 18_000)
        let binFrequency = sampleRate / Float(size)
        let maxUsableBin = max(2, magnitudeCount - 1)

        var ranges: [(start: Int, end: Int)] = []
        ranges.reserveCapacity(bandCount)

        var previousEnd = 1

        for band in 0..<bandCount {
            let startT = Float(band) / Float(bandCount)
            let endT = Float(band + 1) / Float(bandCount)
            let startFrequency = minFrequency * pow(maxFrequency / minFrequency, startT)
            let endFrequency = minFrequency * pow(maxFrequency / minFrequency, endT)

            var start = max(1, Int(floor(startFrequency / binFrequency)))
            var end = max(start + 1, Int(ceil(endFrequency / binFrequency)))

            start = max(start, previousEnd)
            end = max(end, start + 1)

            if band == bandCount - 1 {
                end = maxUsableBin
            }

            start = min(start, maxUsableBin - 1)
            end = min(max(end, start + 1), maxUsableBin)

            ranges.append((start: start, end: end))
            previousEnd = end
        }

        bandRanges = ranges
        cachedSampleRate = sampleRate
        cachedMagnitudeCount = magnitudeCount
    }

    private func binFrequency(start: Int, end: Int, sampleRate: Float, binCount: Int) -> Float {
        let midpoint = Float(start + end) * 0.5
        return midpoint * sampleRate / Float(binCount * 2)
    }

    private func linearGain(at frequency: Float, bands: [EQBand], outputGainDB: Float) -> Float {
        guard frequency > 0 else { return pow(10, outputGainDB / 20) }

        var gainDB = outputGainDB
        for band in bands {
            let center = Float(band.frequency)
            let distance = abs(log2(max(frequency, 1) / center))
            let influence = exp(-pow(distance / 0.55, 2))
            gainDB += Float(band.gain) * influence
        }

        return pow(10, gainDB / 20)
    }

    private func normalizedLevel(fromDB db: Float) -> Float {
        let floorDB: Float = -100
        let ceilingDB: Float = -24
        let linear = min(max((db - floorDB) / (ceilingDB - floorDB), 0.02), 1)
        return pow(linear, 1.45) * 0.88
    }

    private func visualBalanceGainDB(at frequency: Float) -> Float {
        let clampedFrequency = min(max(frequency, 32), 18_000)

        let lowEnd: Float = 32
        let lowFlat: Float = 360
        let lowProgress = min(max(log2(clampedFrequency / lowEnd) / log2(lowFlat / lowEnd), 0), 1)
        let lowGainDB = -22 * pow(1 - lowProgress, 1.15)

        let highStart: Float = 1_000
        let highEnd: Float = 16_000
        let highProgress = min(max(log2(clampedFrequency / highStart) / log2(highEnd / highStart), 0), 1)
        let highGainDB = 12 * pow(highProgress, 0.9)

        return lowGainDB + highGainDB
    }
}
