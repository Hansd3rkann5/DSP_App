import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
}

enum AudioDeviceManager {
    static let blackHoleDeviceName = "BlackHole 2ch"

    static func outputDevices() -> [AudioDevice] {
        allDevices().filter { hasStreams(deviceID: $0.id, scope: kAudioDevicePropertyScopeOutput) }
    }

    static func playbackDevices() -> [AudioDevice] {
        outputDevices().filter { !$0.name.localizedCaseInsensitiveContains(blackHoleDeviceName) }
    }

    static func inputDevice(named name: String) -> AudioDevice? {
        allDevices()
            .filter { hasStreams(deviceID: $0.id, scope: kAudioDevicePropertyScopeInput) }
            .first { $0.name.localizedCaseInsensitiveContains(name) }
    }

    static func defaultOutputDevice() -> AudioDevice? {
        defaultDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    static func defaultSystemOutputDevice() -> AudioDevice? {
        defaultDevice(selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
    }

    private static func defaultDevice(selector: AudioObjectPropertySelector) -> AudioDevice? {
        var deviceID = AudioDeviceID()
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )

        guard status == noErr, let name = deviceName(deviceID: deviceID) else {
            return nil
        }

        return AudioDevice(id: deviceID, name: name)
    }

    static func routeSystemOutputToBlackHole() -> Bool {
        guard
            let blackHole = outputDevices().first(where: {
                $0.name.localizedCaseInsensitiveContains(blackHoleDeviceName)
            })
        else {
            return false
        }

        var deviceID = blackHole.id
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &deviceID
        )

        return status == noErr
    }

    static func nominalSampleRate(for device: AudioDevice) -> Int? {
        var sampleRate = Float64()
        var size = UInt32(MemoryLayout<Float64>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            device.id,
            &address,
            0,
            nil,
            &size,
            &sampleRate
        )

        guard status == noErr, sampleRate > 0 else {
            return nil
        }

        return Int(sampleRate.rounded())
    }

    static func inputDeviceFormat(for device: AudioDevice) -> AVAudioFormat? {
        guard let streamID = firstStreamID(deviceID: device.id, scope: kAudioDevicePropertyScopeInput) else {
            return fallbackStereoInputFormat(for: device)
        }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyVirtualFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            streamID,
            &address,
            0,
            nil,
            &size,
            &format
        )

        guard status == noErr, format.mSampleRate > 0, format.mChannelsPerFrame > 0 else {
            return fallbackStereoInputFormat(for: device)
        }

        return AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: format.mSampleRate,
            channels: format.mChannelsPerFrame,
            interleaved: false
        )
    }

    static func isLikelyBluetoothDevice(_ device: AudioDevice) -> Bool {
        let lowercasedName = device.name.lowercased()
        if lowercasedName.contains("airpods")
            || lowercasedName.contains("bose")
            || lowercasedName.contains("beats")
            || lowercasedName.contains("sony")
            || lowercasedName.contains("jbl")
            || lowercasedName.contains("wh-")
            || lowercasedName.contains("qc")
        {
            return true
        }

        return outputDeviceTransportType(for: device) == kAudioDeviceTransportTypeBluetooth
    }

    private static func outputDeviceTransportType(for device: AudioDevice) -> UInt32? {
        var transportType = UInt32()
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            device.id,
            &address,
            0,
            nil,
            &size,
            &transportType
        )

        guard status == noErr else {
            return nil
        }

        return transportType
    }


    static func setBlackHoleVolumeToMaximum() -> Bool {
        guard
            let blackHole = outputDevices().first(where: {
                $0.name.localizedCaseInsensitiveContains(blackHoleDeviceName)
            })
        else {
            return false
        }

        return setDeviceVolume(deviceID: blackHole.id, volume: 1.0)
    }

    private static func setDeviceVolume(deviceID: AudioDeviceID, volume: Float32) -> Bool {
        let elements: [AudioObjectPropertyElement] = [
            kAudioObjectPropertyElementMain,
            1,
            2,
        ]

        var didSetAnyVolume = false
        for element in elements {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )

            guard AudioObjectHasProperty(deviceID, &address) else {
                continue
            }

            var isSettable: DarwinBoolean = false
            guard
                AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr,
                isSettable.boolValue
            else {
                continue
            }

            var volumeValue = volume
            let status = AudioObjectSetPropertyData(
                deviceID,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<Float32>.size),
                &volumeValue
            )

            if status == noErr {
                didSetAnyVolume = true
            } else {
                NSLog(
                    "DSPMenuBarApp: failed to set BlackHole output volume element \(element): \(status)"
                )
            }
        }

        return didSetAnyVolume
    }

    private static func allDevices() -> [AudioDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard
            AudioObjectGetPropertyDataSize(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &dataSize
            ) == noErr
        else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)

        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &dataSize,
                &deviceIDs
            ) == noErr
        else {
            return []
        }

        return deviceIDs.compactMap { deviceID in
            guard let name = deviceName(deviceID: deviceID) else { return nil }
            return AudioDevice(id: deviceID, name: name)
        }
    }

    private static func deviceName(deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)

        let status = withUnsafeMutablePointer(to: &name) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, pointer)
        }

        guard status == noErr else { return nil }
        return name as String
    }

    private static func hasStreams(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool
    {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        return AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr
            && dataSize > 0
    }

    private static func firstStreamID(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> AudioStreamID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0

        guard
            AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
            dataSize >= UInt32(MemoryLayout<AudioStreamID>.size)
        else {
            return nil
        }

        let count = Int(dataSize) / MemoryLayout<AudioStreamID>.size
        var streams = [AudioStreamID](repeating: 0, count: count)
        guard
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &streams) == noErr
        else {
            return nil
        }

        return streams.first
    }

    private static func fallbackStereoInputFormat(for device: AudioDevice) -> AVAudioFormat? {
        let sampleRate = Double(nominalSampleRate(for: device) ?? 44_100)
        return AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        )
    }
}
