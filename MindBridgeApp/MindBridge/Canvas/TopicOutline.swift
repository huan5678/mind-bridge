import MindBridgeCore
import SwiftUI

/// The outline of a topic for every shape in `TopicShape`.
struct TopicOutline: Shape {
    var shape: TopicShape
    var isHandDrawn = false
    var seed = 0
    /// Corner radius for the plain rounded rectangle.
    var radius: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let path = outline(in: rect)
        return isHandDrawn ? path.handDrawn(seed: seed, amplitude: 1.4) : path
    }

    private func outline(in r: CGRect) -> Path {
        func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
            Path { path in
                path.addLines(points.map { CGPoint(x: r.minX + $0.0 * r.width,
                                                   y: r.minY + $0.1 * r.height) })
                path.closeSubpath()
            }
        }
        // A slant of the same angle whatever the topic's width.
        let slant = min(r.height * 0.35 / max(r.width, 1), 0.3)
        switch shape {
        case .roundedRect: return Path(roundedRect: r, cornerRadius: radius)
        case .rect, .none, .underline, .doubleUnderline: return Path(r)
        // Of one or two lines a capsule; round ends on a tall topic would
        // cut into what it holds.
        case .capsule: return Path(roundedRect: r, cornerRadius: min(r.height / 2, radius * 3))
        case .ellipse, .circle: return Path(ellipseIn: r)
        case .diamond: return polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
        case .hexagon:
            return polygon([(slant, 0), (1 - slant, 0), (1, 0.5), (1 - slant, 1),
                            (slant, 1), (0, 0.5)])
        case .tallHexagon:
            return polygon([(0.5, 0), (1, 0.18), (1, 0.82), (0.5, 1), (0, 0.82), (0, 0.18)])
        case .squareBracket, .roundBracket, .curlyBracket, .angleBracket:
            return brackets(in: r)
        case .parallelogram: return polygon([(slant, 0), (1, 0), (1 - slant, 1), (0, 1)])
        case .trapezoid: return polygon([(slant, 0), (1 - slant, 0), (1, 1), (0, 1)])
        case .leftArrow:
            let head = min(r.height * 0.6 / max(r.width, 1), 0.4)
            return polygon([(0, 0.5), (head, 0), (head, 0.12), (1, 0.12), (1, 0.88),
                            (head, 0.88), (head, 1)])
        case .rightArrow:
            let head = 1 - min(r.height * 0.6 / max(r.width, 1), 0.4)
            return polygon([(1, 0.5), (head, 0), (head, 0.12), (0, 0.12), (0, 0.88),
                            (head, 0.88), (head, 1)])
        case .bookmark:
            let notch = 1 - min(r.height * 0.4 / max(r.width, 1), 0.3)
            return polygon([(0, 0), (1, 0), (notch, 0.5), (1, 1), (0, 1)])
        case .stack:
            var path = Path(roundedRect: CGRect(x: r.minX, y: r.minY + 4,
                                                width: r.width - 4, height: r.height - 4),
                            cornerRadius: radius)
            path.move(to: CGPoint(x: r.minX + 6, y: r.minY + 4))
            path.addLine(to: CGPoint(x: r.minX + 6, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 6))
            path.addLine(to: CGPoint(x: r.maxX - 4, y: r.maxY - 6))
            path.addLine(to: CGPoint(x: r.maxX - 4, y: r.minY + 4))
            path.closeSubpath()
            return path
        case .star:
            return polygon((0..<10).map { index in
                let angle = Double(index) * .pi / 5 - .pi / 2
                let distance = index.isMultiple(of: 2) ? 0.5 : 0.27
                return (0.5 + cos(angle) * distance, 0.53 + sin(angle) * distance)
            })
        case .heart:
            return Path { path in
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
                }
                path.move(to: point(0.5, 1))
                path.addCurve(to: point(0, 0.3), control1: point(0.2, 0.78), control2: point(0, 0.55))
                path.addCurve(to: point(0.5, 0.2), control1: point(0, -0.08), control2: point(0.4, -0.08))
                path.addCurve(to: point(1, 0.3), control1: point(0.6, -0.08), control2: point(1, -0.08))
                path.addCurve(to: point(0.5, 1), control1: point(1, 0.55), control2: point(0.8, 0.78))
                path.closeSubpath()
            }
        case .cloud:
            return Path { path in
                // Bumps along an ellipse; more of them on wide topics.
                let inner = r.insetBy(dx: r.width * 0.07, dy: r.height * 0.14)
                let count = max(8, Int((r.width + r.height) / 34))
                func point(_ step: Int) -> CGPoint {
                    let angle = Double(step) / Double(count) * 2 * .pi
                    return CGPoint(x: inner.midX + cos(angle) * inner.width / 2,
                                   y: inner.midY + sin(angle) * inner.height / 2)
                }
                path.move(to: point(0))
                for step in 0..<count {
                    let a = point(step), b = point(step + 1)
                    let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                    path.addQuadCurve(to: b, control: CGPoint(
                        x: middle.x + (middle.x - inner.midX) * 0.55 * inner.height / inner.width.clamped(1, .infinity),
                        y: middle.y + (middle.y - inner.midY) * 0.55))
                }
                path.closeSubpath()
            }
        }
    }
}

extension TopicOutline {
    /// Both brackets as open lines; the right one mirrors the left.
    private func brackets(in r: CGRect) -> Path {
        let depth = min(radius * 1.2, r.width / 4)
        var left = Path()
        switch shape {
        case .squareBracket:
            left.addLines([CGPoint(x: depth, y: 0), .zero, CGPoint(x: 0, y: r.height),
                           CGPoint(x: depth, y: r.height)])
        case .roundBracket:
            left.move(to: CGPoint(x: depth, y: 0))
            left.addQuadCurve(to: CGPoint(x: depth, y: r.height), control: CGPoint(x: -depth, y: r.height / 2))
        case .curlyBracket:
            let half = depth / 2, middle = r.height / 2
            left.move(to: CGPoint(x: depth, y: 0))
            left.addQuadCurve(to: CGPoint(x: half, y: half), control: CGPoint(x: half, y: 0))
            left.addLine(to: CGPoint(x: half, y: middle - half))
            left.addQuadCurve(to: CGPoint(x: 0, y: middle), control: CGPoint(x: half, y: middle))
            left.addQuadCurve(to: CGPoint(x: half, y: middle + half), control: CGPoint(x: half, y: middle))
            left.addLine(to: CGPoint(x: half, y: r.height - half))
            left.addQuadCurve(to: CGPoint(x: depth, y: r.height), control: CGPoint(x: half, y: r.height))
        default:
            left.addLines([CGPoint(x: depth, y: 0), CGPoint(x: 0, y: r.height / 2),
                           CGPoint(x: depth, y: r.height)])
        }
        var both = left
        both.addPath(left, transform: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: r.width, ty: 0))
        return both.offsetBy(dx: r.minX, dy: r.minY)
    }
}

extension String {
    /// Same in every launch, unlike `hashValue`: a sketched map must not
    /// change its lines each time it is opened.
    var stableSeed: Int { unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF } }
}

extension CGFloat {
    func clamped(_ low: CGFloat, _ high: CGFloat) -> CGFloat { Swift.min(Swift.max(self, low), high) }
}

extension Path {
    /// Redraw the path with a slight, repeatable wobble.
    func handDrawn(seed: Int, amplitude: CGFloat) -> Path {
        var state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 | 1
        func noise() -> CGFloat {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return (CGFloat(state % 1000) / 500 - 1) * amplitude
        }
        var result = Path()
        // Dashing cuts the outline into pieces of even length.
        var points: [CGPoint] = []
        func flush() {
            guard points.count > 1 else { points = []; return }
            result.move(to: points[0])
            for index in 1..<points.count {
                let previous = points[index - 1], point = points[index]
                let middle = CGPoint(x: (previous.x + point.x) / 2 + noise(),
                                     y: (previous.y + point.y) / 2 + noise())
                result.addQuadCurve(to: point, control: middle)
            }
            points = []
        }
        cgPath.copy(dashingWithPhase: 0, lengths: [16, 0.01]).applyWithBlock { element in
            let element = element.pointee
            switch element.type {
            case .moveToPoint:
                let point = element.points[0]
                if let last = points.last, hypot(last.x - point.x, last.y - point.y) > 1 { flush() }
                points.append(point)
            case .addLineToPoint: points.append(element.points[0])
            case .addQuadCurveToPoint: points.append(element.points[1])
            case .addCurveToPoint: points.append(element.points[2])
            default: break
            }
        }
        flush()
        return result
    }

    /// Points along the path, for tapering, arrows and hit testing.
    func sampled(every step: CGFloat = 6) -> [CGPoint] {
        var points: [CGPoint] = []
        cgPath.copy(dashingWithPhase: 0, lengths: [step, 0.01]).applyWithBlock { element in
            let element = element.pointee
            switch element.type {
            case .moveToPoint, .addLineToPoint: points.append(element.points[0])
            case .addQuadCurveToPoint: points.append(element.points[1])
            case .addCurveToPoint: points.append(element.points[2])
            default: break
            }
        }
        return points
    }
}
