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

    /// The heading spans a few units of track, so it turns through a bend
    /// instead of snapping at each vertex.
    func pose(at distance: Double, forward: Bool) -> (CGPoint, CGFloat) {
        let distance = min(length, max(0, distance))
        let before = point(at: distance - 6)
        let after = point(at: distance + 6)
        let sign: CGFloat = forward ? 1 : -1
        return (point(at: distance), atan2(sign * (after.y - before.y), sign * (after.x - before.x)))
    }
}

/// How a marker travels after an update, worked out once so that each frame
/// only reads it. It never reverses, its speed changes gradually, and it closes
/// on the estimate from wherever the marker was.
struct MotionTrajectory {
    private let start: Date
    /// Seconds after `start` of the first sample.
    private let lead: TimeInterval
    /// Position and speed each second. Speed is linear between samples.
    private let samples: [SIMD2<Double>]

    /// `target` gives the estimated position and the place not to run past,
    /// or nil while the vehicle is off the map. A marker more than `forward`
    /// behind or `backward` ahead of it changes place once instead.
    init?(from start: Date, duration: TimeInterval, previous: (meters: Double, speed: Double)?,
          forward: Double, backward: Double, speedLimit: Double, deadband: Double,
          target: (TimeInterval) -> (meters: Double, limit: Double)?) {
        var first = 0
        let last = max(0, Int(duration.rounded(.up))) + 1
        var current = target(0)
        while current == nil, first < last {
            first += 1
            current = target(Double(first))
        }
        guard var current else { return nil }
        var next = target(Double(first + 1))
        var meters = current.meters
        var speed = min(speedLimit, max(0, (next?.meters ?? meters) - meters))
        if first == 0, let previous {
            let error = current.meters - previous.meters
            if error <= forward, error >= -backward {
                meters = previous.meters
                speed = previous.speed
            }
        }
        var samples = [SIMD2(meters, speed)]
        samples.reserveCapacity(last - first + 1)
        for second in first..<last {
            guard let goal = next else { break }
            let pace = max(0, goal.meters - current.meters)
            let error = goal.meters - (meters + pace)
            var wanted = pace + 0.2 * error
            if error < 0 {
                // Ahead: crawl while the estimate catches up.
                wanted = max(wanted, min(pace, 1))
            }
            if abs(goal.meters - meters) < deadband { wanted = 0 }
            let gain = 1.0 + min(2, abs(error) / 150)
            var following = min(speedLimit, min(speed + gain, max(speed - 1.5, wanted)))
            // Ease to a halt at the stop.
            let room = goal.limit - meters - speed / 2
            let braking = (0.36 + 2.4 * max(0, room)).squareRoot() - 0.6
            following = max(0, max(speed - 3, min(following, braking)))
            if following < 0.1, wanted < 0.1 || room < 0.1 { following = 0 }
            meters += (speed + following) / 2
            speed = following
            samples.append(SIMD2(meters, speed))
            current = goal
            next = target(Double(second + 2))
        }
        self.start = start
        self.lead = Double(first)
        self.samples = samples
    }

    /// Nil before the vehicle reaches the map and after it leaves.
    func position(at date: Date) -> Double? { state(at: date)?.meters }

    func state(at date: Date) -> (meters: Double, speed: Double)? {
        var time = date.timeIntervalSince(start) - lead
        // A frame can be stamped just before the update it draws.
        if time < 0 {
            guard lead == 0 || time > -0.5 else { return nil }
            time = 0
        }
        let index = Int(time)
        guard index < samples.count - 1 else {
            return time <= Double(samples.count) ? (samples[samples.count - 1].x, 0) : nil
        }
        let a = samples[index], b = samples[index + 1]
        let fraction = time - Double(index)
        let change = b.y - a.y
        return (a.x + fraction * (a.y + fraction * change / 2), a.y + fraction * change)
    }
}

struct MotionAlignment {
    struct Anchor {
        let meters: Double
        let artwork: Double
    }

    let anchors: [Anchor]
    /// Artwork per meter at each anchor, chosen so the curve through them stays
    /// monotone and changes pace smoothly (Fritsch–Carlson).
    private let slopes: [Double]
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
        let points = anchors
        let widths = zip(points, points.dropFirst()).map { $1.meters - $0.meters }
        let secants = zip(points, points.dropFirst()).map { ($1.artwork - $0.artwork) / ($1.meters - $0.meters) }
        slopes = points.indices.map { i in
            if i == 0 { return secants[0] }
            if i == secants.count { return secants[i - 1] }
            let a = secants[i - 1], b = secants[i]
            guard a * b > 0 else { return 0 }
            let first = 2 * widths[i] + widths[i - 1], second = widths[i] + 2 * widths[i - 1]
            return (first + second) / (first / a + second / b)
        }
    }

    func artwork(at meters: Double) -> Double {
        guard meters > range.lowerBound else { return anchors[0].artwork }
        guard meters < range.upperBound else { return anchors[anchors.count - 1].artwork }
        var low = 0, high = anchors.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if anchors[mid].meters <= meters { low = mid } else { high = mid }
        }
        return value(at: meters, from: low)
    }

    private func value(at meters: Double, from low: Int) -> Double {
        let a = anchors[low], b = anchors[low + 1]
        let width = b.meters - a.meters
        let t = (meters - a.meters) / width
        let rise = b.artwork - a.artwork
        let m0 = slopes[low] * width, m1 = slopes[low + 1] * width
        return a.artwork + t * (m0 + t * (3 * rise - 2 * m0 - m1 + t * (m0 + m1 - 2 * rise)))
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
        var near = anchors[low].meters, far = anchors[high].meters
        for _ in 0..<20 {
            let middle = (near + far) / 2
            if sign * self.value(at: middle, from: low) < sign * artwork { near = middle } else { far = middle }
        }
        return (near + far) / 2
    }
}
