import SwiftUI
import Synchronization

/// Vehicle sizing, grouping and callout placement, shared by drawing and hit testing.
/// `scale` is screen points per artwork unit, as passed to `Drawing.vehicles`. "Screen space"
/// below means artwork coordinates times `scale`: screen points, but unaffected by panning.
enum VehicleLayout {
    struct Group: Identifiable {
        /// Ordered by marker ID. Never empty.
        var members: [Marker]
        /// True when members travel both ways along the track.
        var mixedDirections = false

        /// The lowest-ID member.
        var anchor: Marker { members[0] }
        var id: String { anchor.id }
        var point: CGPoint { anchor.point }
        var angle: CGFloat { anchor.angle }
        var count: Int { members.count }
    }

    /// The bubble above one of the rider's next vehicles, in screen space.
    struct Callout {
        let marker: Marker
        let rect: CGRect
        let badgeWidth: CGFloat
        /// Nil when there is no arrival, or only the badge fits.
        let time: String?
    }

    static let bubbleHeight: CGFloat = 21
    private static let margin: CGFloat = 8
    /// Placement only sees positions rounded to this many screen points.
    private static let grid: CGFloat = 6
    private static let tapRadius: CGFloat = 22
    private static let samePlace: CGFloat = 12
    /// Where each bubble went last, so that it stays put while that spot is still free.
    private static let lastSpots = Mutex<[String: Int]>([:])

    /// Zero at dashboard density, one once zoomed far enough for full detail.
    static func detail(scale: CGFloat) -> CGFloat {
        max(0, min(1, (scale - 1.15) / 1.25))
    }

    /// Length and width of one vehicle symbol in screen points.
    static func size(_ marker: Marker, scale: CGFloat) -> CGSize {
        if isDot(marker, scale: scale) { return CGSize(width: 6, height: 6) }
        // The diameter of the marker; its point reaches half a radius farther.
        let side = 27 + 3 * detail(scale: scale)
        let full = CGSize(width: side, height: side)
        if marker.role == .next { return full }
        return CGSize(width: full.width * 0.6, height: full.height * 0.6)
    }

    /// Without a rider or a selected line, vehicles stay dots until zoomed in.
    static func isDot(_ marker: Marker, scale: CGFloat) -> Bool {
        marker.role == .other && detail(scale: scale) < 0.45
    }

    static func time(_ marker: Marker) -> String? {
        guard let arrival = marker.arrival else { return nil }
        return arrival.minutes < 1 ? "Now" : "\(arrival.minutes) min"
    }

    /// A deterministic stand-in for text measurement, so that hit testing needs no canvas.
    static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        text.reduce(0) { width, character in
            let em: CGFloat = switch character {
            case " ": 0.26
            case "i", "1": 0.42
            case "m", "M", "w", "W": 0.95
            case "A"..."Z": 0.72
            default: 0.64
            }
            return width + em * size
        }
    }

    /// Screen-space bounds of a vehicle at `center`: its disc plus the point, which leads
    /// along the track with its heading rounded to 22.5°.
    static func bounds(_ marker: Marker, at center: CGPoint, scale: CGFloat) -> CGRect {
        let radius = size(marker, scale: scale).width / 2
        let angle = (marker.angle / (.pi / 8)).rounded() * (.pi / 8)
        let tip = CGPoint(x: center.x + cos(angle) * radius * 1.5, y: center.y + sin(angle) * radius * 1.5)
        return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            .union(CGRect(origin: tip, size: .zero))
    }

    /// The uncovered part of the screen, in screen space.
    static func safeArea(scale: CGFloat, visible: CGRect, insets: EdgeInsets) -> CGRect {
        CGRect(
            x: visible.minX * scale + insets.leading, y: visible.minY * scale + insets.top,
            width: max(0, visible.width * scale - insets.leading - insets.trailing),
            height: max(0, visible.height * scale - insets.top - insets.bottom)
        )
    }

    /// Places one bubble for each `.next` vehicle on screen. No two bubbles overlap, and none
    /// covers a `.next` vehicle. The result depends only on the marker set, the screen, and
    /// positions rounded to a coarse grid, never on earlier frames: a creeping vehicle changes
    /// nothing until it crosses into the next cell, and then its bubble moves one cell.
    /// The one exception to "never on earlier frames" is deliberate: each bubble first retries
    /// its previous spot, so two vehicles creeping past each other can't make it flip back and forth.
    /// It returns to the closest spot, above, once that is free with room to spare.
    /// `rider` is the rider's position in artwork coordinates, kept uncovered.
    static func callouts(
        _ markers: [Marker], scale: CGFloat, visible: CGRect, insets: EdgeInsets = EdgeInsets(),
        rider: CGPoint? = nil
    ) -> [Callout] {
        let scale = max(scale, 0.08)
        let area = safeArea(scale: scale, visible: visible, insets: insets)
        let inner = area.insetBy(dx: margin, dy: margin)
        guard !inner.isNull else { return [] }
        func snapped(_ point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x * scale / grid).rounded() * grid, y: (point.y * scale / grid).rounded() * grid)
        }
        let next = markers.filter { $0.role == .next }.sorted { $0.id < $1.id }
        let vehicles = next.map { bounds($0, at: snapped($0.point), scale: scale) }
        var taken = vehicles.map { $0.insetBy(dx: -1, dy: -1) }
        var callouts: [Callout] = []
        if let rider {
            let center = snapped(rider)
            taken.append(CGRect(x: center.x - 11, y: center.y - 11, width: 22, height: 22))
        }
        var spotsUsed = lastSpots.withLock { $0 }
        defer { lastSpots.withLock { [spotsUsed] in $0 = spotsUsed } }

        for (marker, vehicle) in zip(next, vehicles) {
            let center = snapped(marker.point)
            guard area.contains(center) else { continue }
            let badgeWidth = max(17, (textWidth(marker.line.serviceBadge, size: 11.5) + 7).rounded(.up))
            let text = time(marker)
            // The badge alone is the last resort in a crowd.
            let choices: [String?] = text == nil ? [nil] : [text, nil]
            let reaches: [CGFloat] = [7, 18, 32, 50, 72, 98]
            /// Candidate `index` counts through directions, then distances, then badge-only.
            func candidate(_ index: Int) -> (rect: CGRect, time: String?) {
                let choice = choices[index / (reaches.count * 8)]
                let reach = reaches[index / 8 % reaches.count]
                let width = badgeWidth + 6 + (choice.map { (textWidth($0, size: 12) + 7).rounded(.up) } ?? 0)
                let above = vehicle.minY - reach - bubbleHeight, below = vehicle.maxY + reach
                let right = vehicle.maxX + reach, left = vehicle.minX - reach - width
                let middle = center.y - bubbleHeight / 2, centered = center.x - width / 2
                let spot = switch index % 8 {
                case 0: CGPoint(x: centered, y: above)
                case 1: CGPoint(x: center.x - 12, y: above)
                case 2: CGPoint(x: center.x + 12 - width, y: above)
                case 3: CGPoint(x: right, y: middle)
                case 4: CGPoint(x: left, y: middle)
                case 5: CGPoint(x: centered, y: below)
                case 6: CGPoint(x: center.x - 12, y: below)
                default: CGPoint(x: center.x + 12 - width, y: below)
                }
                // Slide back on screen; the overlap test rejects a slide onto a vehicle.
                let rect = CGRect(
                    x: min(max(spot.x, inner.minX), max(inner.minX, inner.maxX - width)),
                    y: min(max(spot.y, inner.minY), max(inner.minY, inner.maxY - bubbleHeight)),
                    width: width, height: bubbleHeight
                )
                return (rect, choice)
            }
            func free(_ index: Int, room: CGFloat = 0) -> Bool {
                let rect = candidate(index).rect.insetBy(dx: -room, dy: -room)
                return !taken.contains { $0.intersects(rect) }
            }
            let count = choices.count * reaches.count * 8
            var chosen: Int?
            if let last = spotsUsed[marker.id], last < count {
                if last != 0, free(0, room: 5) { chosen = 0 } else if free(last) { chosen = last }
            }
            guard let index = chosen ?? (0..<count).first(where: { free($0) }) else { continue }
            spotsUsed[marker.id] = index
            let (rect, time) = candidate(index)
            taken.append(rect.insetBy(dx: -2, dy: -2))
            callouts.append(Callout(marker: marker, rect: rect, badgeWidth: badgeWidth, time: time))
        }
        return callouts
    }

    /// The vehicles under a tap on a bubble or on a vehicle, including every other one in the
    /// same spot. `point` and `visible` are in artwork coordinates.
    static func hit(
        _ markers: [Marker], at point: CGPoint, scale: CGFloat, visible: CGRect,
        insets: EdgeInsets = EdgeInsets(), rider: CGPoint? = nil
    ) -> Group? {
        let scale = max(scale, 0.08)
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) * scale }
        let tap = CGPoint(x: point.x * scale, y: point.y * scale)
        let bubble = callouts(markers, scale: scale, visible: visible, insets: insets, rider: rider)
            .first { $0.rect.insetBy(dx: -3, dy: -3).contains(tap) }
        // The rider's next vehicles win near ties, as they are drawn on top.
        func score(_ marker: Marker) -> CGFloat { distance(marker.point, point) - (marker.role == .next ? 6 : 0) }
        guard let target = bubble?.marker ?? markers
            .filter({ distance($0.point, point) <= tapRadius })
            .min(by: { score($0) == score($1) ? $0.id < $1.id : score($0) < score($1) })
        else { return nil }
        let members = markers.filter { distance($0.point, target.point) <= samePlace }.sorted { $0.id < $1.id }
        return Group(
            members: members,
            mixedDirections: members.contains { cos($0.angle - members[0].angle) < 0 }
        )
    }

    /// Merges vehicles of one route whose symbols would mostly cover each other.
    /// Zooming shrinks the merge distance in artwork units, which splits bunches.
    /// Results are independent of input order and sorted by group ID.
    static func groups(_ markers: [Marker], scale: CGFloat) -> [Group] {
        var groups: [Group] = []
        var routes: [String: [Int]] = [:]
        let unit = 1 / max(scale, 0.08)
        for marker in markers.sorted(by: { $0.id < $1.id }) {
            // The next vehicle always stands alone.
            if marker.role == .next {
                groups.append(Group(members: [marker]))
                continue
            }
            let reach = size(marker, scale: scale).width * 0.8 * unit
            var nearest: (index: Int, distance: CGFloat)?
            for index in routes[marker.line.id] ?? [] {
                let point = groups[index].point
                let distance = hypot(point.x - marker.point.x, point.y - marker.point.y)
                if distance < min(reach, nearest?.distance ?? .infinity) {
                    nearest = (index, distance)
                }
            }
            if let index = nearest?.index {
                if cos(marker.angle - groups[index].angle) < 0 {
                    groups[index].mixedDirections = true
                }
                groups[index].members.append(marker)
            } else {
                routes[marker.line.id, default: []].append(groups.count)
                groups.append(Group(members: [marker]))
            }
        }
        return groups
    }
}
