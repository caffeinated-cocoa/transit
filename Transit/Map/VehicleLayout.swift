import CoreGraphics

/// Screen-aware vehicle sizing and grouping, shared by drawing and hit testing.
/// `scale` is screen points per artwork unit, as passed to `Drawing.vehicles`.
enum VehicleLayout {
    struct Group: Identifiable {
        /// Ordered by marker ID. Never empty; every input marker is in exactly one group.
        var members: [Marker]
        /// True when members travel both ways along the track.
        var mixedDirections = false

        /// The lowest-ID member. The group is drawn at its true position, not an average,
        /// so it stays on the route centerline, including on bends.
        var anchor: Marker { members[0] }
        var id: String { anchor.id }
        var point: CGPoint { anchor.point }
        var angle: CGFloat { anchor.angle }
        var count: Int { members.count }
    }

    /// Zero at dashboard density, one once zoomed far enough for full detail.
    static func detail(scale: CGFloat) -> CGFloat {
        max(0, min(1, (scale - 1.15) / 1.25))
    }

    /// Length and width of one vehicle symbol in screen points.
    static func size(_ marker: Marker, scale: CGFloat) -> CGSize {
        let detail = detail(scale: scale), bus = marker.line.mode == "bus"
        if marker.role == .next {
            return CGSize(width: (bus ? 22 : 28) + 5 * detail, height: 11.5 + 1.5 * detail)
        }
        if isDot(marker, scale: scale) { return CGSize(width: 6, height: 6) }
        return bus
            ? CGSize(width: 13 + 6 * detail, height: 7.6 + 2.8 * detail)
            : CGSize(width: 16.5 + 7.5 * detail, height: 7.6 + 2.8 * detail)
    }

    /// Vehicles that are not the rider's next one stay dots until zoomed in.
    static func isDot(_ marker: Marker, scale: CGFloat) -> Bool {
        marker.role == .other && detail(scale: scale) < 0.45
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
