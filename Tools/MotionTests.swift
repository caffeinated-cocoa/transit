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
        stopTimes()
        reportedDirection()
        trains()
        nextVehicles()
        sharedMetroBoarding()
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
        let last = motion.markers(at: next.addingTimeInterval(90), demo: false)[0]
        precondition(settled.point.x > 60 && settled.point.x < 95, "Continue at the recent pace")
        precondition(later.point.x <= 101 && later.point.y < 6, "Wait at the second stop without new data")
        precondition(later.point == last.point, "Stop extrapolating after the horizon")
    }

    private static func stopTimes() {
        // The first report alone is enough to start moving. Middle is 55 m away.
        var motion = Motion(tracks: [track()])
        func report(_ arrival: TimeInterval) -> VehicleObservation {
            VehicleObservation(id: "vehicle", line: "14", lat: 0, lon: 0.0005, destination: "", bearing: 90,
                               timestamp: start, predictions: ["middle": start.addingTimeInterval(arrival)])
        }
        motion.update([report(20)], at: start)
        let xs = [0.0, 10, 20, 60].map { motion.markers(at: start.addingTimeInterval($0), demo: false)[0].point.x }
        precondition(xs[0] < xs[1] && xs[1] < xs[2], "Move toward a predicted stop")
        precondition(abs(xs[2] - 60) < 1.5 && abs(xs[3] - 60) < 1.5, "Arrive on time and wait there")

        var layover = Motion(tracks: [track()])
        layover.update([report(600)], at: start)
        precondition(layover.markers(at: start, demo: false)[0].point
                     == layover.markers(at: start.addingTimeInterval(60), demo: false)[0].point, "Do not creep in a layover")
    }

    private static func reportedDirection() {
        var motion = Motion(tracks: [track()])
        var report = fix("vehicle", bearing: 90)
        report.directionIndex = 1
        motion.update([report], at: start)
        precondition(motion.markers(at: start, demo: false)[0].destination == "West End",
                     "Trust the feed's direction over a compass reading")
    }

    private static func trains() {
        // Three stations 1.1 km apart on a straight northbound track.
        let stops = (0..<3).map { Stop(id: "M\($0)0-2", name: "Station \($0)", lat: Double($0) * 0.01, lon: 0) }
        let shape = stops.map { [$0.lat, $0.lon] }
        let line = Line(id: "B-Y", name: "Yellow", mode: "bart", patterns: [
            Pattern(destination: "North", stops: stops, shape: shape),
            Pattern(destination: "South", stops: stops.reversed(), shape: shape.reversed()),
        ])
        let points = [CGPoint(x: 0, y: 200), CGPoint(x: 0, y: 100), CGPoint.zero]
        let track = Track(line: line, vertices: points,
                          stops: zip(stops, points).map { MapStop(name: $0.name, point: $1, kind: .station) })
        func run(_ id: String, _ direction: Int, _ calls: [(String, Double)]) -> TrainRun {
            TrainRun(id: id, line: "BART", directionIndex: direction, destination: id, calls: calls.map {
                TrainRun.Call(station: $0.0, arrival: start.addingTimeInterval($0.1), departure: start.addingTimeInterval($0.1 + 20))
            })
        }
        var motion = Motion(tracks: [track])
        motion.update([
            run("north", 0, [("M10", 0), ("M20", 120), ("X", 400)]), run("south", 1, [("M10", 0), ("M00", 120)]),
            run("first", 0, [("M10", 30)]), run("later", 0, [("M00", 900), ("M10", 1_000)]),
            run("away", 0, [("X", 50)]),
        ], line: "BART", at: start)
        func y(_ id: String, _ time: Double) -> CGFloat? {
            motion.markers(at: start.addingTimeInterval(time), demo: false).first { $0.destination == id }?.point.y
        }
        precondition(abs(y("north", 10)! - 100) < 1, "Dwell at the station")
        precondition(abs(y("north", 70)! - 50) < 2 && abs(y("south", 70)! - 150) < 2, "Travel between stations, each way")
        precondition(y("north", 200) == nil, "Leave past the edge of the map")
        precondition((101...199).contains(y("first", 0)!), "Work back from the first listed arrival")
        precondition(y("later", 0) == nil && y("later", 850) == nil && y("away", 0) == nil, "Hide trains not on the map")
        let before = y("north", 70)!
        motion.update([run("north", 0, [("M20", 160)])], line: "BART", at: start.addingTimeInterval(70))
        precondition(abs(y("north", 70)! - before) < 0.1, "Do not jump when times change")
        precondition(y("south", 70) == nil, "Drop trains missing from a new response")

        var ending = Motion(tracks: [track])
        ending.update([run("last", 0, [("M10", 0)])], line: "BART", at: start)
        ending.update([], line: "BART", at: start.addingTimeInterval(50))
        let finishing = ending.markers(at: start.addingTimeInterval(50), demo: false)
        precondition((1...99).contains(finishing.first!.point.y), "Finish the trip after the last listed station")
        precondition(ending.markers(at: start.addingTimeInterval(130), demo: false).isEmpty)
        ending.update([], line: "BART", at: start.addingTimeInterval(421))
        precondition(ending.retainedTrainCountForTesting == 0, "Discard a completed run after it leaves the map")

        var stale = Motion(tracks: [track])
        stale.update([run("stale", 0, [("M10", 0), ("M20", 120)])], line: "BART", at: start)
        let restoredAt = start.addingTimeInterval(421)
        stale.update([run("stale", 0, [("M10", 0), ("M20", 120)])], line: "BART", at: start)
        precondition(stale.markers(at: restoredAt, demo: false).isEmpty,
                     "Restoring runs with their original receipt time must not show stale markers")
        stale.update([], line: "BART", at: restoredAt)
        precondition(stale.retainedTrainCountForTesting == 0, "Discard expired runs during restoration")
    }

    private static func nextVehicles() {
        var motion = Motion(tracks: [track()])
        motion.update([
            fix("far", lon: 0.0002), fix("near", lon: 0.0008), fix("passed", lon: 0.0014),
            fix("back", lon: 0.0016, bearing: 270), fix("gone", lon: 0.0004, bearing: 270),
        ], at: start)
        func roles(_ focus: Motion.Focus?, selected: String? = nil) -> [String: Marker.Role] {
            Dictionary(uniqueKeysWithValues: motion.markers(at: start, demo: false, focus: focus, selected: selected)
                .map { (String($0.id.dropFirst(3)), $0.role) })
        }
        precondition(roles(motion.focus(lat: 0, lon: 0.001)) ==
                     ["near": .next, "back": .next],
                     "Show only the closest vehicle still approaching, once per direction")
        precondition(roles(motion.focus(lat: 0, lon: 0.001), selected: "14") ==
                     ["far": .normal, "near": .next, "passed": .normal, "back": .next, "gone": .normal],
                     "Show a whole line once it is selected")
        precondition(roles(motion.focus(lat: 0, lon: 0.001), selected: "22").isEmpty)
        let distant = motion.focus(lat: 1, lon: 1)
        precondition(distant.near.isEmpty && roles(distant).count == 5 && roles(distant).values.allSatisfy { $0 == .other },
                     "Show every vehicle when no line is near")
        var pair = Motion(tracks: [track(), distantTrack()])
        pair.update([fix("near", lon: 0.0008), fix("away", line: "99", lat: 0.05, lon: 0.0008)], at: start)
        let here = pair.focus(lat: 0, lon: 0.001)
        precondition(here.near == ["14"])
        precondition(pair.markers(at: start, demo: false, focus: here).map(\.line.id) == ["14"],
                     "Leave distant lines empty while another line is near")
        precondition(pair.markers(at: start, demo: false, focus: here, selected: "99").map(\.line.id) == ["99"],
                     "Show a distant line's vehicles once it is selected")
        // About 1.3 km north of the line: too far to become near, close enough to stay near.
        precondition(motion.focus(lat: 0.0117, lon: 0.001).near.isEmpty)
        precondition(motion.focus(lat: 0.0117, lon: 0.001, keeping: ["14"]).near == ["14"])
        precondition(roles(nil).count == 5 && roles(nil).values.allSatisfy { $0 == .other })

        var timed = Motion(tracks: [track()])
        timed.update([
            VehicleObservation(id: "due", line: "14", lat: 0, lon: 0.0005, destination: "", bearing: 90, timestamp: start,
                               predictions: ["middle": start.addingTimeInterval(200)]),
            fix("guess", lon: 0.002, bearing: 180),
        ], at: start)
        let arrivals = timed.markers(at: start, demo: false, focus: timed.focus(lat: 0, lon: 0.001)).compactMap(\.arrival)
        precondition(arrivals.contains(.init(minutes: 3, estimated: false)), "Use the predicted time at the rider's stop")
        precondition(arrivals.contains { $0.estimated }, "Fall back to distance, and say so")
    }

    /// About 5.5 km north of `track()`.
    private static func distantTrack() -> Track {
        let stops = [0.0, 0.002].map { Stop(id: "away\($0)", name: "Away \($0)", lat: 0.05, lon: $0) }
        let shape = [[0.05, 0], [0.05, 0.002]]
        let line = Line(id: "99", name: "99", mode: "bus", patterns: [
            Pattern(destination: "East", stops: stops, shape: shape),
            Pattern(destination: "West", stops: stops.reversed(), shape: shape.reversed()),
        ])
        return Track(line: line, vertices: [.zero, CGPoint(x: 100, y: 0)], stops: [
            MapStop(name: stops[0].name, point: .zero, kind: .terminal),
            MapStop(name: stops[1].name, point: CGPoint(x: 100, y: 0), kind: .terminal),
        ])
    }

    private static func metroTrack(_ id: String, mode: String, firstID: String) -> Track {
        let first = Stop(id: firstID, name: "Shared Station", lat: 0, lon: 0.002)
        let last = Stop(id: "\(id)-last", name: "Outer Station", lat: 0, lon: 0.004)
        let shape: [[Double]] = [[0, 0], [0, 0.002], [0, 0.004]]
        let line = Line(id: id, name: id, mode: mode, patterns: [
            Pattern(destination: "Outer", stops: [first, last], shape: shape),
            Pattern(destination: "Inner", stops: [last, first], shape: shape.reversed()),
        ])
        return Track(line: line, vertices: [.zero, CGPoint(x: 100, y: 0)], stops: [
            MapStop(name: first.name, point: CGPoint(x: 50, y: 0), kind: .station),
            MapStop(name: last.name, point: CGPoint(x: 100, y: 0), kind: .station),
        ])
    }

    private static func sharedMetroBoarding() {
        func make(_ jStop: String, _ kStop: String) -> Motion {
            Motion(tracks: [
                metroTrack("J", mode: "metro", firstID: jStop),
                metroTrack("K", mode: "metro", firstID: kStop),
                metroTrack("F", mode: "muni", firstID: jStop),
                metroTrack("B-Y", mode: "bart", firstID: jStop),
                metroTrack("14", mode: "bus", firstID: jStop),
            ])
        }
        func check(_ sharedID: String, expectedNext: Int, label: String) {
            let jStop = sharedID == "different" ? "J-\(sharedID)" : sharedID
            let kStop = sharedID == "different" ? "K-\(sharedID)" : sharedID
            var motion = make(jStop, kStop)
            motion.update([
                fix("j", line: "J", lon: 0.001), fix("k", line: "K", lon: 0.0015),
                fix("f", line: "F", lon: 0.0015), fix("bart", line: "B-Y", lon: 0.0015),
                fix("bus", line: "14", lon: 0.0015),
            ], at: start)
            let markers = motion.markers(at: start, demo: false, focus: motion.focus(lat: 0, lon: 0.0023))
            let nextLines = markers.filter { $0.role == .next }.map { $0.line.id }
            precondition(nextLines.count == expectedNext, "\(label): \(nextLines)")
            precondition(markers.filter { $0.role == .next && ["F", "B-Y", "14"].contains($0.line.id) }.count == 3,
                         "F, BART and buses keep independent route emphasis")
        }
        check("shared", expectedNext: 4, label: "Shared Metro boarding stop gets one next vehicle across J/K")
        check("different", expectedNext: 5, label: "Distinct Metro stop IDs keep independent next vehicles")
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
