import SwiftUI

@main
struct DSPMenuBarApp: App {
    @StateObject private var eqModel = EqualizerModel()
    @StateObject private var fftMonitor = FFTAudioMonitor()

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(eqModel)
                .environmentObject(fftMonitor)
                .frame(width: 420, height: 620)
                .onAppear {
                    fftMonitor.start()
                    eqModel.writeCurrentConfiguration()
                }
                .onDisappear {
                    fftMonitor.stop()
                }
        } label: {
            Image(systemName: "waveform.path.ecg")
        }
        .menuBarExtraStyle(.window)
    }
}
