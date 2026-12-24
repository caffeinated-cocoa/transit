import Foundation

struct MotionPath {
    struct Projection {
        let distance: Double
        let error: Double
        let score: Double
    }

    private struct Segment {
        let start: CGPoint
        let dx: Double
        let dy: Double
        let offset: Double
        let length: Double
    }

    private let segments: [Segment]
    let length: Double
    let first: CGPoint
    let last: CGPoint

    init?(_ points: [CGPoint]) {
        let points = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard let first = points.first, let last = points.last else { return nil }
        var segments: [Segment] = []
        var offset = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
            let length = hypot(dx, dy)
            guard length > 0.000001 else { continue }
            segments.append(Segment(start: a, dx: dx, dy: dy, offset: offset, length: length))
            offset += length
        }
        guard offset.isFinite, offset > 0 else { return nil }
        self.segments = segments
        self.length = offset
        self.first = first
        self.last = last
    }

    func project(
        _ point: CGPoint, heading: CGPoint? = nil, headingWeight: Double = 48,
        near previous: Double? = nil, reach: Double = 0,
        within range: ClosedRange<Double>? = nil, tolerance: Double = .infinity
    ) -> Projection? {
        var best: Projection?
        for segment in segments {
            let x = Double(point.x - segment.start.x), y = Double(point.y - segment.start.y)
            let lower = max(0, ((range?.lowerBound ?? 0) - segment.offset) / segment.length)
            let upper = min(1, ((range?.upperBound ?? length) - segment.offset) / segment.length)
            guard lower <= upper else { continue }
            let t = min(upper, max(lower, (x * segment.dx + y * segment.dy) / (segment.length * segment.length)))
            let distance = segment.offset + t * segment.length
            let error = hypot(x - t * segment.dx, y - t * segment.dy)
            guard error <= tolerance else { continue }
            var score = error
            if let heading {
                let alignment = (Double(heading.x) * segment.dx + Double(heading.y) * segment.dy) / segment.length
                score += headingWeight * (1 - alignment)
            }
            if let previous {
                score += min(140, max(0, abs(previous - distance) - reach) * 0.25)
            }
            if score < (best?.score ?? .infinity) {
                best = Projection(distance: distance, error: error, score: score)
            }
        }
        return best
    }

    func point(at distance: Double) -> CGPoint {
        let distance = min(length, max(0, distance))
        var low = 0, high = segments.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if segments[mid].offset <= distance { low = mid } else { high = mid - 1 }
        }
        let segment = segments[low]
        let fraction = (distance - segment.offset) / segment.length
        return CGPoint(x: segment.start.x + segment.dx * fraction, y: segment.start.y + segment.dy * fraction)
    }

    func pose(at distance: Double, forward: Bool) -> (CGPoint, CGFloat) {
        let distance = min(length, max(0, distance))
        let before = point(at: distance - 2)
        let after = point(at: distance + 2)
        let sign: CGFloat = forward ? 1 : -1
        return (point(at: distance), atan2(sign * (after.y - before.y), sign * (after.x - before.x)))
    }
}

struct MotionAlignment {
    struct Anchor {
        let meters: Double
        let artwork: Double
    }

    let anchors: [Anchor]
    var range: ClosedRange<Double> { anchors[0].meters...anchors[anchors.count - 1].meters }
    var forward: Bool { anchors[0].artwork < anchors[anchors.count - 1].artwork }

    init(start: Anchor, end: Anchor, stops: [Anchor]) {
        let sign = start.artwork < end.artwork ? 1.0 : -1.0
        let candidates = stops.filter {
            $0.meters > start.meters + 1 && $0.meters < end.meters - 1 &&
            sign * $0.artwork > sign * start.artwork + 0.5 &&
            sign * $0.artwork < sign * end.artwork - 0.5
        }.sorted { $0.meters < $1.meters }

        // Select the longest in-order chain. One ambiguously named stop or
        // crossing should not make the later, unambiguous stops unusable.
        var counts = Array(repeating: 1, count: candidates.count)
        var predecessors = Array(repeating: -1, count: candidates.count)
        var best = -1
        for i in candidates.indices {
            for j in 0..<i where candidates[i].meters - candidates[j].meters > 1 &&
                sign * (candidates[i].artwork - candidates[j].artwork) > 0.5 {
                if counts[j] + 1 > counts[i] {
                    counts[i] = counts[j] + 1
                    predecessors[i] = j
                }
            }
            if best < 0 || counts[i] > counts[best] { best = i }
        }
        var chain = [end]
        while best >= 0 {
            chain.append(candidates[best])
            best = predecessors[best]
        }
        chain.append(start)
        anchors = chain.reversed()
    }

    func artwork(at meters: Double) -> Double {
        guard meters > range.lowerBound else { return anchors[0].artwork }
        guard meters < range.upperBound else { return anchors[anchors.count - 1].artwork }
        var low = 0, high = anchors.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if anchors[mid].meters <= meters { low = mid } else { high = mid }
        }
        let a = anchors[low], b = anchors[high]
        let fraction = (meters - a.meters) / (b.meters - a.meters)
        return a.artwork + fraction * (b.artwork - a.artwork)
    }

    /// Inverse alignment for deterministic demo vehicles, using the same
    /// geographic-distance comparisons as live next-vehicle selection.
    func meters(atArtwork artwork: Double) -> Double {
        let sign = forward ? 1.0 : -1.0
        let value = sign * artwork
        guard value > sign * anchors[0].artwork else { return range.lowerBound }
        guard value < sign * anchors[anchors.count - 1].artwork else { return range.upperBound }
        var low = 0, high = anchors.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if sign * anchors[mid].artwork <= value { low = mid } else { high = mid }
        }
        let a = anchors[low], b = anchors[high]
        return a.meters + (artwork - a.artwork) / (b.artwork - a.artwork) * (b.meters - a.meters)
    }
}
