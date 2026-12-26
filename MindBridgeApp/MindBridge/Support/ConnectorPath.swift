import MindBridgeCore
import SwiftUI

extension Path {
    /// The connector's line, with map points put on screen by `transform`.
    init(_ connector: Connector, transform: (LayoutPoint) -> CGPoint) {
        self.init()
        for element in connector.pathElements {
            switch element {
            case .move(let point): move(to: transform(point))
            case .line(let point): addLine(to: transform(point))
            case .curve(let point, let control1, let control2):
                addCurve(to: transform(point), control1: transform(control1),
                         control2: transform(control2))
            }
        }
    }
}
