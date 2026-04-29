import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var eqModel: EqualizerModel
    @EnvironmentObject private var fftMonitor: FFTAudioMonitor

    var body: some View {
        VStack(spacing: 0) {
            RoutingPanel()
                .environmentObject(eqModel)

            Divider()
                .overlay(Color.white.opacity(0.08))

            EqualizerPanel()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .overlay(Color.white.opacity(0.08))

            VisualizerPanel(levels: fftMonitor.bands)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.035, blue: 0.07),
                        Color(red: 0.04, green: 0.015, blue: 0.08),
                        Color(red: 0.01, green: 0.055, blue: 0.09),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.72)

                LinearGradient(
                    colors: [
                        .white.opacity(0.14),
                        .clear,
                        Color(hex: 0x38BDF8).opacity(0.08),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .onChange(of: eqModel.bands) { bands in
            fftMonitor.updateEQBands(bands)
        }
        .onChange(of: eqModel.outputGainDB) { gain in
            fftMonitor.updateOutputGain(gain)
        }
        .onAppear {
            eqModel.refreshOutputDevices()
            fftMonitor.updateEQBands(eqModel.bands)
            fftMonitor.updateOutputGain(eqModel.outputGainDB)
        }
    }
}

private struct RoutingPanel: View {
    @EnvironmentObject private var eqModel: EqualizerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(eqModel.captureDeviceName, systemImage: "arrow.down.forward.circle")
                    .foregroundStyle(.white.opacity(0.82))

                Button {
                    eqModel.routeSystemAudioToBlackHole()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color(red: 0.35, green: 0.72, blue: 1.0))
                .help("Route macOS system output to BlackHole")

                Spacer()

                Image(systemName: "arrow.right")
                    .foregroundStyle(Color(red: 0.35, green: 0.72, blue: 1.0))

                Picker("", selection: $eqModel.selectedPlaybackDevice) {
                    ForEach(eqModel.outputDevices) { device in
                        Text(device.name).tag(device)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
                .help("CamillaDSP playback device")
            }

            Text("System audio -> BlackHole -> CamillaDSP -> selected output")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))

            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(Color(red: 0.35, green: 0.72, blue: 1.0))
                    .frame(width: 18)

                Slider(
                    value: $eqModel.outputGainDB,
                    in: eqModel.minOutputGain...eqModel.maxOutputGain,
                    step: 0.5
                )
                .tint(Color(hex: 0xC546E5))
                .help("Post-EQ CamillaDSP output gain")

                Text("\(eqModel.outputGainDB, specifier: "%+.1f") dB")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 62, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background {
            LinearGradient(
                colors: [.white.opacity(0.11), .white.opacity(0.035)],
                startPoint: .top,
                endPoint: .bottom
            )
            .overlay(.ultraThinMaterial.opacity(0.32))
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
