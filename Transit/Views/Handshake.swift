import SwiftUI

/// Two people shaking hands, for privacy text. The system's own symbol isn't available to apps.
struct Handshake: Shape {
    func path(in rect: CGRect) -> Path {
        var person = Path(ellipseIn: CGRect(x: 4.1, y: 0.6, width: 6.4, height: 6.4))
        func limb(_ points: [CGPoint], _ width: CGFloat) {
            var line = Path()
            line.addLines(points)
            person = person.union(line.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)))
        }
        limb([CGPoint(x: 5.4, y: 11.4), CGPoint(x: 5.4, y: 18.4)], 6.4)
        limb([CGPoint(x: 6.6, y: 9.9), CGPoint(x: 10.4, y: 13.7), CGPoint(x: 15, y: 13.7)], 2.9)
        let both = person.union(person.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 30, ty: 0)))
        let scale = min(rect.width / 30, rect.height / 22)
        return both.applying(CGAffineTransform(translationX: rect.midX - 15 * scale, y: rect.midY - 11 * scale).scaledBy(x: scale, y: scale))
    }
}
