import AppKit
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
            WindowBlurBackground(alpha: 0.7)
                .ignoresSafeArea()
        }
        .background(WindowChromeConfigurator())
        .onChange(of: eqModel.bands) { bands in
            fftMonitor.updateEQBands(bands)
        }
        .onChange(of: eqModel.outputGainDB) { gain in
            fftMonitor.updateOutputGain(gain)
        }
        .onChange(of: eqModel.selectedPlaybackDevice) { device in
            fftMonitor.updatePlaybackDevice(device)
        }
        .onAppear {
            fftMonitor.start()
            eqModel.writeCurrentConfiguration()
            eqModel.refreshOutputDevices()
            fftMonitor.updateEQBands(eqModel.bands)
            fftMonitor.updateOutputGain(eqModel.outputGainDB)
            fftMonitor.updatePlaybackDevice(eqModel.selectedPlaybackDevice)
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
        .background(Color.white.opacity(0.055))
    }
}

private struct WindowBlurBackground: NSViewRepresentable {
    let alpha: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        // .underWindowBackground ist die moderne Basis für das Liquid-Glass-System
        view.material = .underWindowBackground 
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.alphaValue = alpha
    }
}

private struct WindowChromeConfigurator: NSViewRepresentable {
    final class Coordinator {
        private var observers: [NSObjectProtocol] = []

        func startObserving(from view: NSView) {
            guard observers.isEmpty else { return }

            let center = NotificationCenter.default
            observers = [
                center.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    Self.configureAllAppWindows()
                },
                center.addObserver(
                    forName: NSWindow.didUpdateNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    Self.configureAllAppWindows()
                },
            ]

            Self.configureWindow(from: view)
            Self.configureAllAppWindows()
        }

        deinit {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        static func configureWindow(from view: NSView) {
            DispatchQueue.main.async {
                guard let window = view.window else {
                    configureAllAppWindows()
                    return
                }
                configure(window)
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if let window = view.window {
                    configure(window)
                } else {
                    configureAllAppWindows()
                }
            }
        }

        static func configureAllAppWindows() {
            NSApplication.shared.windows.forEach(configure)
        }

        private static func configure(_ window: NSWindow) {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView?.wantsLayer = true
            window.contentView?.layer?.backgroundColor = NSColor.clear.cgColor

            if let frameView = window.contentView?.superview {
                makeViewTreeTransparent(frameView)
            } else if let contentView = window.contentView {
                makeViewTreeTransparent(contentView)
            }
        }

        private static func makeViewTreeTransparent(_ view: NSView) {
            if !(view is NSVisualEffectView) {
                view.wantsLayer = true
                view.layer?.backgroundColor = NSColor.clear.cgColor
            }

            view.subviews.forEach(makeViewTreeTransparent)
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.startObserving(from: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.startObserving(from: nsView)
        Coordinator.configureWindow(from: nsView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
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
