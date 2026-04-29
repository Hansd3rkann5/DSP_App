import Accelerate
import AudioToolbox
import AVFoundation
import Combine
import Foundation

private enum VisualizerConfig {
    static let fftSize = 2048
    static let bandCount = 72*2
}

@MainActor
final class FFTAudioMonitor: ObservableObject {
    @Published var bands = Array(repeating: Float(0.02), count: VisualizerConfig.bandCount)

    private let engine = AVAudioEngine()
    private let processor = FFTProcessor(size: VisualizerConfig.fftSize, bandCount: VisualizerConfig.bandCount)
    private var eqBands: [EQBand] = []
    private var outputGainDB: Double = 0
    private var isRunning = false

    func start() {
        guard !isRunning else { return }

        let input = engine.inputNode
        if let blackHole = AudioDeviceManager.inputDevice(named: AudioDeviceManager.blackHoleDeviceName) {
            setInputDevice(blackHole.id, on: input)
        } else {
            NSLog("DSPMenuBarApp: BlackHole 2ch input device was not found; visualizer cannot monitor loopback audio.")
        }

        let format = input.outputFormat(forBus: 0)

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(VisualizerConfig.fftSize), format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let levels = self.processor.process(
                buffer: buffer,
                eqBands: self.eqBands,
                outputGainDB: self.outputGainDB
            )
            Task { @MainActor in
                self.bands = levels
            }
        }

        do {
            try engine.start()
            isRunning = true
        } catch {
            NSLog("DSPMenuBarApp: failed to start FFT monitor: \(error.localizedDescription)")
        }
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
    }

    func updateEQBands(_ bands: [EQBand]) {
        eqBands = bands
    }

    func updateOutputGain(_ gain: Double) {
        outputGainDB = gain
    }

    private func setInputDevice(_ deviceID: AudioDeviceID, on inputNode: AVAudioInputNode) {
        guard let audioUnit = inputNode.audioUnit else { return }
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
        }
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
        guard let channel = buffer.floatChannelData?[0] else {
            return previousLevels
        }

        let frameCount = min(Int(buffer.frameLength), size)
        samples.withUnsafeMutableBufferPointer { destination in
            destination.initialize(repeating: 0)
            destination.baseAddress?.update(from: channel, count: frameCount)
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
            let compensatedDB = db - lowFrequencyCompensation(at: frequency)
            let normalized = normalizedLevel(fromDB: compensatedDB)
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
        let minFrequency: Float = 32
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

    private func lowFrequencyCompensation(at frequency: Float) -> Float {
        guard frequency < 260 else { return 0 }
        let ratio = max(frequency, 20) / 260
        return min(16, 16 * (1 - ratio))
    }
}
