import SwiftUI

struct EqualizerPanel: View {
    @EnvironmentObject private var model: EqualizerModel
    @State private var editingBandID: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Equalizer")
                    .font(.headline)
                    .foregroundStyle(.white)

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
                        size: proxy.size
                    )

                    NativeFrequencySliders(
                        bands: model.bands,
                        minGain: model.minGain,
                        maxGain: model.maxGain,
                        editingBandID: $editingBandID,
                        gainBinding: gainBinding(for:)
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

    private func gainBinding(for band: EQBand) -> Binding<Double> {
        Binding(
            get: {
                model.bands.first(where: { $0.id == band.id })?.gain ?? band.gain
            },
            set: { gain in
                model.setGain(for: band.id, gain: gain)
            }
        )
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

private struct NativeFrequencySliders: View {
    let bands: [EQBand]
    let minGain: Double
    let maxGain: Double
    @Binding var editingBandID: Int?
    let gainBinding: (EQBand) -> Binding<Double>

    var body: some View {
        GeometryReader { proxy in
            let indexedBands = Array(bands.enumerated())
            let lastIndex = max(indexedBands.count - 1, 1)
            let sliderLength = max(44, proxy.size.height)
            let laneWidth = max(28, min(44, proxy.size.width / CGFloat(max(indexedBands.count, 1))))

            ZStack(alignment: .topLeading) {
                ForEach(indexedBands, id: \.element.id) { index, band in
                    let x = proxy.size.width * CGFloat(index) / CGFloat(lastIndex)
                    let binding = gainBinding(band)

                    Slider(
                        value: binding,
                        in: minGain...maxGain,
                        step: 0.1
                    ) {
                        EmptyView()
                    } onEditingChanged: { isEditing in
                        editingBandID = isEditing ? band.id : nil
                    }
                    .labelsHidden()
                    .frame(width: sliderLength, height: 36)
                    .rotationEffect(.degrees(-90))
                    .position(x: x, y: proxy.size.height * 0.5)
                    .opacity(0.001)
                    .contentShape(Rectangle())
                    .help("\(band.displayFrequency) Hz \(String(format: "%.1f", band.gain)) dB")

                    Rectangle()
                        .fill(Color.white.opacity(0.001))
                        .frame(width: laneWidth, height: proxy.size.height)
                        .position(x: x, y: proxy.size.height * 0.5)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    editingBandID = band.id
                                    binding.wrappedValue = gain(forY: value.location.y, height: proxy.size.height)
                                }
                                .onEnded { _ in
                                    editingBandID = nil
                                }
                        )
                        .help("\(band.displayFrequency) Hz \(String(format: "%.1f", band.gain)) dB")

                    EQCurveKnob(isActive: editingBandID == band.id)
                        .position(
                            x: x,
                            y: yPosition(for: band.gain, height: proxy.size.height)
                        )
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func yPosition(for gain: Double, height: CGFloat) -> CGFloat {
        let normalized = (gain - minGain) / (maxGain - minGain)
        return height * CGFloat(1 - normalized)
    }

    private func gain(forY y: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return 0 }
        let clampedY = min(max(y, 0), height)
        let normalized = 1 - Double(clampedY / height)
        return minGain + normalized * (maxGain - minGain)
    }
}

private struct EQCurveKnob: View {
    let isActive: Bool

    var body: some View {
        Circle()
            .fill(.white)
            .overlay(alignment: .topLeading) {
                Circle()
                    .fill(.white.opacity(0.78))
                    .frame(width: 3.5, height: 3.5)
                    .offset(x: 3, y: 3)
            }
            .frame(width: isActive ? 18 : 12, height: isActive ? 18 : 12)
            .shadow(color: .black.opacity(isActive ? 0.18 : 0.32), radius: isActive ? 3 : 4, y: 2)
            .nativeLiquidGlassWhenAvailable(isActive: isActive)
            .animation(.spring(response: 0.18, dampingFraction: 0.78), value: isActive)
    }
}

private extension View {
    @ViewBuilder
    func nativeLiquidGlassWhenAvailable(isActive: Bool) -> some View {
        if isActive {
            if #available(macOS 26.0, *) {
                self.glassEffect(.regular.interactive(true), in: Circle())
            } else {
                self.background(.ultraThinMaterial, in: Circle())
            }
        } else {
            self
        }
    }
}
