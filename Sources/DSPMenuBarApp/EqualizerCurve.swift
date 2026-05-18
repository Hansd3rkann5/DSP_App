import SwiftUI

struct EqualizerCurve: View {
    @State private var activeBandID: Int?
    @State private var didDrag = false

    let bands: [EQBand]
    let minGain: Double
    let maxGain: Double
    let size: CGSize
    let onGainChange: (Int, Double) -> Void
    let onGainChangeAnimated: (Int, Double) -> Void

    var body: some View {
        let points = bandPoints(in: size)
        let indexedBands = Array(zip(bands, points))

        ZStack {
            filledCurvePath(points: points, size: size)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0x38BDF8).opacity(0.3), location: 0.0),
                            .init(color: Color(hex: 0x4F46E5).opacity(0.4), location: 0.30),
                            .init(color: Color(hex: 0xC546E5).opacity(0.5), location: 0.50),
                            .init(color: Color(hex: 0xFF0099).opacity(0.6), location: 1.0)
                        ],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                )

            curvePath(points: points)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0x38BDF8), location: 0.0),
                            .init(color: Color(hex: 0x4F46E5), location: 0.30),
                            .init(color: Color(hex: 0xC546E5), location: 0.50),
                            .init(color: Color(hex: 0xFF0099), location: 1.0)
                        ],
                        startPoint: .bottom,
                        endPoint: .top
                    ),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
                )

            ForEach(indexedBands, id: \.0.id) { band, point in
                EQCurveKnob(isActive: activeBandID == band.id)
                    .position(point)
                    .allowsHitTesting(false)
                    .help("\(band.displayFrequency) Hz \(String(format: "%.1f", band.gain)) dB")
            }

            Rectangle()
                .fill(Color.white.opacity(0.001))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("equalizerCurve"))
                        .onChanged { value in
                            guard let band = activeBand(for: value.location.x, points: points) else {
                                return
                            }
                            activeBandID = band.id
                            let distance = hypot(value.translation.width, value.translation.height)
                            guard distance > 3 else { return }

                            didDrag = true
                            onGainChange(band.id, gain(forY: value.location.y, height: size.height))
                        }
                        .onEnded { value in
                            if let band = activeBand(for: value.location.x, points: points) {
                                let targetGain = gain(forY: value.location.y, height: size.height)
                                if didDrag {
                                    onGainChange(band.id, targetGain)
                                } else {
                                    onGainChangeAnimated(band.id, targetGain)
                                }
                            }

                            activeBandID = nil
                            didDrag = false
                        }
                )
        }
        .contentShape(Rectangle())
        .coordinateSpace(name: "equalizerCurve")
    }

    private func activeBand(for x: CGFloat, points: [CGPoint]) -> EQBand? {
        if let activeBandID,
           let activeBand = bands.first(where: { $0.id == activeBandID }) {
            return activeBand
        }

        guard let nearest = Array(zip(bands, points)).min(by: {
            abs($0.1.x - x) < abs($1.1.x - x)
        }) else {
            return nil
        }

        return nearest.0
    }

    private func bandPoints(in size: CGSize) -> [CGPoint] {
        guard bands.count > 1 else { return [] }

        return bands.enumerated().map { index, band in
            let x = CGFloat(index) / CGFloat(bands.count - 1) * size.width
            let y = y(forGain: band.gain, height: size.height)
            return CGPoint(x: x, y: y)
        }
    }

    private func y(forGain gain: Double, height: CGFloat) -> CGFloat {
        let normalized = (gain - minGain) / (maxGain - minGain)
        return height * CGFloat(1 - normalized)
    }

    private func gain(forY y: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return 0 }
        let clampedY = min(max(y, 0), height)
        let normalized = 1 - Double(clampedY / height)
        return minGain + normalized * (maxGain - minGain)
    }

    private func curvePath(points: [CGPoint]) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)

            for index in 0..<(points.count - 1) {
                let current = points[index]
                let next = points[index + 1]
                let previous = index > 0 ? points[index - 1] : current
                let following = index < points.count - 2 ? points[index + 2] : next

                let controlDistance: CGFloat = 0.18
                let firstControl = CGPoint(
                    x: current.x + (next.x - previous.x) * controlDistance,
                    y: current.y + (next.y - previous.y) * controlDistance
                )
                let secondControl = CGPoint(
                    x: next.x - (following.x - current.x) * controlDistance,
                    y: next.y - (following.y - current.y) * controlDistance
                )

                path.addCurve(to: next, control1: firstControl, control2: secondControl)
            }
        }
    }

    private func filledCurvePath(points: [CGPoint], size: CGSize) -> Path {
        var path = curvePath(points: points)
        guard let first = points.first, let last = points.last else { return path }

        path.addLine(to: CGPoint(x: last.x, y: size.height))
        path.addLine(to: CGPoint(x: first.x, y: size.height))
        path.closeSubpath()
        return path
    }
}

private struct EQCurveKnob: View {
    let isActive: Bool

    var body: some View {
        Circle()
            .fill(.white)
            .frame(width: isActive ? 18 : 12, height: isActive ? 18 : 12)
            .animation(.spring(response: 0.18, dampingFraction: 0.78), value: isActive)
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
