import SwiftUI

struct EqualizerPanel: View {
    @EnvironmentObject private var model: EqualizerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Equalizer")
                    .font(.headline)
                    .foregroundStyle(.white)

                Button {
                    model.resetAnimated()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.white.opacity(0.72))
                .help("Reset EQ")

                Spacer()

                Text("Peaking Q 1.41")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
            }

            GeometryReader { proxy in
                ZStack {
                    EqualizerGrid()
                    EqualizerCurve(
                        bands: model.bands,
                        minGain: model.minGain,
                        maxGain: model.maxGain,
                        size: proxy.size,
                        onGainChange: { id, gain in
                            model.setGain(for: id, gain: gain)
                        },
                        onGainChangeAnimated: { id, gain in
                            model.setGainAnimated(for: id, gain: gain)
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            GeometryReader { proxy in
                let bands = Array(model.bands.enumerated())
                let lastIndex = max(bands.count - 1, 1)

                ZStack(alignment: .topLeading) {
                    ForEach(bands, id: \.element.id) { index, band in
                        Text(band.displayFrequency)
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .position(
                                x: proxy.size.width * CGFloat(index) / CGFloat(lastIndex),
                                y: 6
                            )
                    }
                }
            }
            .frame(height: 12)
        }
        .padding(18)
    }
}

private struct EqualizerGrid: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let rows = 4
                for index in 0...rows {
                    let y = proxy.size.height * CGFloat(index) / CGFloat(rows)
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.08), lineWidth: 1)

            Path { path in
                let columns = 10
                for index in 0...columns {
                    let x = proxy.size.width * CGFloat(index) / CGFloat(columns)
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                }
            }
            .stroke(Color.white.opacity(0.05), lineWidth: 1)

            Rectangle()
                .fill(Color.clear)
                .overlay(alignment: .topLeading) {
                    Text("+8")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.42))
                }
                .overlay(alignment: .leading) {
                    Text("0")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.42))
                }
                .overlay(alignment: .bottomLeading) {
                    Text("-8")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.42))
                }
        }
    }
}
