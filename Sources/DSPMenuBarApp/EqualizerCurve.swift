import SwiftUI

struct EqualizerCurve: View {
    let bands: [EQBand]
    let minGain: Double
    let maxGain: Double
    let size: CGSize

    var body: some View {
        let points = bandPoints(in: size)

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
                .shadow(color: Color(hex: 0x38BDF8).opacity(0.55), radius: 8, y: 2)
                .shadow(color: Color(hex: 0xFF0099).opacity(0.24), radius: 14, y: 4)
        }
        .contentShape(Rectangle())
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

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
