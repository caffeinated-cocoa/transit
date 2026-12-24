// Standalone offline tests (from the repository root):
// swiftc -swift-version 5 Transit/Model/Network.swift Transit/Realtime/{Feed,MotionGeometry,Motion}.swift Tools/MotionTests.swift -o /path/to/motion-tests
import Foundation

@main
struct MotionTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 0)

    static func main() {
        directionAndAnchors()
        correctionAndStaleness()
        prediction()
        demoAndSharedTrack()
        print("Motion tests passed")
    }

    private static func track() -> Track {
        let corner = Stop(id: "curve", name: "Curve Station", lat: 0, lon: 0.002)
        let middle = Stop(id: "middle", name: "Main Street And First Avenue", lat: 0, lon: 0.001)
        let shape: [[Double]] = [[0, 0], [0, 0.002], [0.006, 0.002]]
        let forward = Pattern(destination: "North End", stops: [middle, corner], shape: shape)
        let reverse = Pattern(destination: "West End", stops: [corner, middle], shape: shape.reversed())
        let line = Line(id: "14", name: "Mission", mode: "bus", patterns: [forward, reverse])
        return Track(line: line, vertices: [.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)],
                     stops: [
                        MapStop(name: "First & Main", point: CGPoint(x: 60, y: 0), kind: .local),
                        MapStop(name: "Curve Station", point: CGPoint(x: 100, y: 0), kind: .station),
                     ])
    }

    private static func fix(_ id: String, line: String = "14", lat: Double = 0, lon: Double = 0.001,
                            bearing: Double? = 90, time: TimeInterval = 0) -> VehicleObservation {
        VehicleObservation(id: id, line: line, lat: lat, lon: lon, destination: "",
                           bearing: bearing, timestamp: start.addingTimeInterval(time), predictions: [:])
    }

    private static func directionAndAnchors() {
        var motion = Motion(tracks: [track()])
        motion.update([
            fix("east"), fix("west", bearing: 270),
            fix("bend", lon: 0.002, bearing: 45),
            fix("north", lat: 0.003, lon: 0.002, bearing: 0),
        ], at: start)
        let markers = motion.markers(at: start, demo: false)
        precondition(markers.count == 4)
        let east = markers.first { $0.destination == "North End" && $0.point.y < 1 }!
        let west = markers.first { $0.destination == "West End" }!
        precondition(abs(east.point.x - 60) < 1 && abs(west.point.x - 60) < 1, "Use the named artwork anchor")
        precondition(cos(east.angle) > 0.99 && cos(west.angle) < -0.99, "Disambiguate reciprocal bearings")
        let bend = markers.first { (1..<10).contains($0.point.y) }!
        precondition(bend.point.x > 90 && bend.point.x < 100 && sin(bend.angle) > 0.4 && cos(bend.angle) > 0.4,
                     "The rounded corner should have an interpolated point and a diagonal tangent")
        let north = markers.first { $0.point.y > 40 }!
        precondition(abs(north.point.x - 100) < 1 && abs(north.point.y - 50) < 5 && sin(north.angle) > 0.99,
                     "Measure distance along each path instead of along an endpoint chord")
    }

    private static func correctionAndStaleness() {
        var motion = Motion(tracks: [track()])
        motion.update([
            fix("vehicle", lon: 0.0011),
            fix("old", time: -121), fix("future", time: 16),
            fix("irrelevant", line: "99"), fix("off-route", lat: 0.02),
        ], at: start)
        let initial = motion.markers(at: start, demo: false)
        precondition(initial.count == 1, "Reject old, future, unrepresented and off-route fixes")
        let next = start.addingTimeInterval(8)
        motion.update([fix("vehicle", lon: 0.00095, time: 8)], at: next)
        let firstFrame = motion.markers(at: next, demo: false)[0]
        precondition(abs(initial[0].point.x - firstFrame.point.x) < 0.001, "Avoid jumping on a new fix")
        let settled = motion.markers(at: next.addingTimeInterval(4), demo: false)[0]
        precondition(settled.point.x < initial[0].point.x, "Allow a backward position correction")
        motion.update([fix("vehicle", lon: 0.0015, time: 7)], at: next.addingTimeInterval(4))
        precondition(motion.markers(at: next.addingTimeInterval(5), demo: false)[0].point == settled.point,
                     "Ignore older packets")
        precondition(motion.markers(at: next.addingTimeInterval(121), demo: false).isEmpty,
                     "Expire live markers even without another update")
    }

    private static func prediction() {
        var motion = Motion(tracks: [track()])
        motion.update([fix("vehicle", lon: 0.0005)], at: start)
        let next = start.addingTimeInterval(10)
        motion.update([fix("vehicle", lon: 0.0008, time: 10)], at: next)
        let settled = motion.markers(at: next.addingTimeInterval(25), demo: false)[0]
        let later = motion.markers(at: next.addingTimeInterval(60), demo: false)[0]
        precondition(settled.point.x > 48 && settled.point.x < 70, "Extrapolate a short distance beyond the fix")
        precondition(settled.point == later.point, "Stop extrapolating after the horizon")
    }

    private static func demoAndSharedTrack() {
        var motion = Motion(tracks: [track()])
        let demo = motion.markers(at: start, demo: true)
        let repeatDemo = Motion(tracks: [track()]).markers(at: start, demo: true)
        precondition((3...6).contains(demo.count) && Set(demo.map(\.destination)).count == 2)
        precondition(demo.map(\.point) == repeatDemo.map(\.point))
        precondition(demo.map(\.point) != motion.markers(at: start.addingTimeInterval(1), demo: true).map(\.point))
        precondition(motion.markers(at: start, demo: false).isEmpty)
        motion.update([fix("local"), fix("rapid", line: "14R")], at: start)
        let vehicles = motion.markers(at: start, demo: false)
        precondition(vehicles.count == 2 && vehicles.allSatisfy { $0.line.id == "14" },
                     "A rendered local track can also carry its Rapid counterpart")
    }
}
