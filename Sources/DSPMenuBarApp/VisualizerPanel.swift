import SwiftUI

struct VisualizerPanel: View {
    @Environment(\.displayScale) private var displayScale

    let levels: [Float]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Visualizer")
                    .font(.headline)
                    .foregroundStyle(.white)

                Spacer()

                Image(systemName: "waveform")
                    .foregroundStyle(Color(red: 0.38, green: 0.72, blue: 1.0))
            }

            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.02, green: 0.05, blue: 0.11).opacity(0.72),
                        Color(red: 0.03, green: 0.015, blue: 0.07).opacity(0.82),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(0.18)

                LinearGradient(
                    colors: [
                        .white.opacity(0.16),
                        .clear,
                        Color(hex: 0x38BDF8).opacity(0.08),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Canvas { context, size in
                    drawBars(context: &context, size: size)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.24), .white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
        }
        .padding(18)
        .background {
            LinearGradient(
                colors: [.white.opacity(0.08), .white.opacity(0.025)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func drawBars(context: inout GraphicsContext, size: CGSize) {
        guard !levels.isEmpty, size.width > 0, size.height > 0 else { return }

        let scale = max(displayScale, 1)
        let count = levels.count
        let totalPixels = max(count, Int((size.width * scale).rounded(.down)))
        let preferredGapPixels = count > 1 ? max(1, Int(scale.rounded())) : 0
        let maxGapPixels = count > 1 ? max(0, (totalPixels - count) / (count - 1)) : 0
        let gapPixels = min(preferredGapPixels, maxGapPixels)
        let totalBarPixels = max(0, totalPixels - gapPixels * (count - 1))
        let gradient = Gradient(stops: [
            .init(color: Color(hex: 0x38BDF8), location: 0.0),
            .init(color: Color(hex: 0x4F46E5), location: 0.30),
            .init(color: Color(hex: 0xC546E5), location: 0.50),
            .init(color: Color(hex: 0xFF0099), location: 1.0),
        ])

        for index in levels.indices {
            let x0Pixels = index * gapPixels + index * totalBarPixels / count
            let x1Pixels = index * gapPixels + (index + 1) * totalBarPixels / count
            let widthPixels = max(1, x1Pixels - x0Pixels)
            let x = CGFloat(x0Pixels) / scale
            let width = CGFloat(widthPixels) / scale
            let level = min(max(CGFloat(levels[index]), 0), 1)
            let height = max(2, size.height * level)
            let rect = CGRect(
                x: x,
                y: size.height - height,
                width: width,
                height: height
            )
            let path = Path(roundedRect: rect, cornerRadius: min(2, width / 2))

            context.fill(
                path,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: rect.midX, y: rect.maxY),
                    endPoint: CGPoint(x: rect.midX, y: rect.minY)
                )
            )
        }
    }
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
