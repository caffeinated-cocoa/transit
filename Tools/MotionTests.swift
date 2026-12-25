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
        leastSpeed()
        reportedDirection()
        trains()
        nextVehicles()
        sharedMetroBoarding()
        demoAndSharedTrack()
        selectedLine()
        noBackwardMotionAndContinuity()
        headingContinuity()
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
        precondition(abs(north.point.x - 100) < 1 && abs(north.point.y - 50) < 10 && sin(north.angle) > 0.99,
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
        precondition(settled.point.x >= initial[0].point.x - 0.001, "Wait for the estimate rather than back up")
        let undisturbed = motion.markers(at: next.addingTimeInterval(5), demo: false)[0]
        motion.update([fix("vehicle", lon: 0.0015, time: 7)], at: next.addingTimeInterval(4))
        precondition(motion.markers(at: next.addingTimeInterval(5), demo: false)[0].point == undisturbed.point,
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

    private static func leastSpeed() {
        // With nothing to say how fast it goes, it still moves, but only as far as its next stop.
        var motion = Motion(tracks: [track()])
        motion.update([fix("vehicle", lon: 0.0016)], at: start)
        let xs = [0.0, 8, 60, 110].map { motion.markers(at: start.addingTimeInterval($0), demo: false)[0].point.x }
        precondition(xs[1] > xs[0] + 5 && xs[2] <= 101 && abs(xs[2] - xs[3]) < 0.5, "Move at the usual pace and wait at the next stop")
        var first = Motion(tracks: [track()])
        first.update([fix("vehicle", lon: 0.0005)], at: start)
        precondition(first.markers(at: start, demo: false)[0].point == first.markers(at: start.addingTimeInterval(60), demo: false)[0].point,
                     "Stay at the first stop until it leaves")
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
        func roles(_ focus: Motion.Focus?, selected: String? = nil) -> [String: Bool] {
            Dictionary(uniqueKeysWithValues: motion.markers(at: start, demo: false, focus: focus, selected: selected)
                .map { (String($0.id.dropFirst(3)), $0.isNext) })
        }
        precondition(roles(motion.focus(lat: 0, lon: 0.001)) ==
                     ["near": true, "back": true],
                     "Show only the closest vehicle still approaching, once per direction")
        precondition(roles(motion.focus(lat: 0, lon: 0.001), selected: "14") == ["near": true, "back": true],
                     "A selected line shows only its next vehicle each way")
        precondition(roles(nil, selected: "14") ==
                     ["far": false, "near": false, "passed": false, "back": false, "gone": false],
                     "Without a rider, show the whole selected line")
        precondition(roles(motion.focus(lat: 0, lon: 0.001), selected: "22").isEmpty)
        let distant = motion.focus(lat: 1, lon: 1)
        precondition(distant.near.isEmpty && roles(distant).isEmpty,
                     "Show no vehicles when the rider is known but no line is near")
        precondition(roles(distant, selected: "14").count == 2,
                     "A faraway line still shows its next vehicle each way when selected")
        var pair = Motion(tracks: [track(), distantTrack()])
        pair.update([fix("near", lon: 0.0008), fix("away", line: "99", lat: 0.05, lon: 0.0008)], at: start)
        let here = pair.focus(lat: 0, lon: 0.001)
        precondition(here.near == ["14"])
        precondition(pair.markers(at: start, demo: false, focus: here).map(\.line.id) == ["14"],
                     "Leave distant lines empty while another line is near")
        precondition(pair.markers(at: start, demo: false, focus: here, selected: "99").map(\.line.id) == ["99"],
                     "Show a distant line's vehicles once it is selected")
        // About 600 m north of the line: too far to become near, close enough to stay near.
        precondition(motion.focus(lat: 0.0054, lon: 0.001).near.isEmpty)
        precondition(motion.focus(lat: 0.0054, lon: 0.001, keeping: ["14"]).near == ["14"])
        precondition(roles(nil).count == 5 && roles(nil).values.allSatisfy { !$0 })

        var timed = Motion(tracks: [track()])
        timed.update([
            VehicleObservation(id: "due", line: "14", lat: 0, lon: 0.0005, destination: "", bearing: 90, timestamp: start,
                               predictions: ["middle": start.addingTimeInterval(200)]),
            fix("guess", lon: 0.002, bearing: 180),
        ], at: start)
        let arrivals = timed.markers(at: start, demo: false, focus: timed.focus(lat: 0, lon: 0.001)).compactMap(\.minutes)
        precondition(arrivals.contains(3), "Use the predicted time at the rider's stop")
        precondition(arrivals.count == 2, "Fall back to distance")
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

    /// Eastbound is inbound: Embarcadero lies past the shared station.
    private static func metroTrack(_ id: String, mode: String, firstID: String) -> Track {
        let outer = Stop(id: "\(id)-outer", name: "Outer Station", lat: 0, lon: 0)
        let first = Stop(id: firstID, name: "Shared Station", lat: 0, lon: 0.002)
        let last = Stop(id: "\(id)-last", name: "Embarcadero", lat: 0, lon: 0.004)
        let shape: [[Double]] = [[0, 0], [0, 0.002], [0, 0.004]]
        let line = Line(id: id, name: id, mode: mode, patterns: [
            Pattern(destination: "Downtown", stops: [outer, first, last], shape: shape),
            Pattern(destination: "Outer", stops: [last, first, outer], shape: shape.reversed()),
        ])
        return Track(line: line, vertices: [.zero, CGPoint(x: 100, y: 0)], stops: [
            MapStop(name: outer.name, point: .zero, kind: .station),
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
        func next(_ motion: Motion, lon: Double, riderLon: Double, bearing: Double) -> [String] {
            var motion = motion
            motion.update(["J", "K", "F", "B-Y", "14"].map {
                fix($0, line: $0, lon: $0 == "J" ? lon : lon + (bearing == 90 ? 0.0002 : -0.0002), bearing: bearing)
            }, at: start)
            return motion.markers(at: start, demo: false, focus: motion.focus(lat: 0, lon: riderLon))
                .filter { $0.isNext }.map(\.line.id).sorted()
        }
        let shared = make("shared", "shared")
        precondition(next(shared, lon: 0.001, riderLon: 0.0022, bearing: 90) == ["14", "B-Y", "F", "K"],
                     "One inbound Metro vehicle serves a shared boarding stop")
        precondition(next(shared, lon: 0.003, riderLon: 0.0022, bearing: 270) == ["14", "B-Y", "F", "J", "K"],
                     "Outbound lines branch, so each keeps its next vehicle")
        precondition(next(make("J-stop", "K-stop"), lon: 0.001, riderLon: 0.0022, bearing: 90).count == 5,
                     "Distinct Metro stop IDs keep independent next vehicles")
        precondition(next(shared, lon: 0.003, riderLon: 0.004, bearing: 90) == ["14", "B-Y", "F", "J", "K"],
                     "Nothing is inbound for a rider already at Embarcadero")
    }

    private static func selectedLine() {
        var motion = Motion(tracks: [track()])
        motion.update([fix("passed", lon: 0.0014), fix("further", lon: 0.0018),
                       fix("back", lon: 0.0016, bearing: 270)], at: start)
        let far = motion.focus(lat: 1, lon: 1)
        precondition(motion.markers(at: start, demo: false, focus: far, selected: "14").count == 2,
                     "A selected line has no walking limit")
        let here = motion.markers(at: start, demo: false, focus: motion.focus(lat: 0, lon: 0.001), selected: "14")
        let passed = here.first { $0.destination == "North End" }
        precondition(here.count == 2 && passed?.id == "14:passed" && passed?.isNext == true && passed?.minutes == nil,
                     "With nothing approaching, show the nearest one without a time")

        var close = Motion(tracks: [track()])
        func pick(_ a: Double, _ b: Double, time: Double) -> String {
            close.update([fix("a", lon: a, time: time), fix("b", lon: b, time: time)], at: start.addingTimeInterval(time))
            return close.markers(at: start.addingTimeInterval(time + 30), demo: false,
                                 focus: close.focus(lat: 0, lon: 0.001), selected: "14")[0].id
        }
        precondition(pick(0.0006, 0.0005, time: 0) == "14:a")
        precondition(pick(0.0006, 0.0007, time: 0.5) == "14:a", "Do not trade places between close vehicles")
    }

    /// Reports that disagree with each other, sampled far faster than a frame.
    private static func noBackwardMotionAndContinuity() {
        var motion = Motion(tracks: [track()])
        let reports: [(Double, Double)] = [(0, 0.0001), (30, 0.0009), (60, 0.0007), (90, 0.0016), (120, 0.00158)]
        var previous: (x: CGFloat, speed: CGFloat)?
        var time = 0.0
        for (index, report) in reports.enumerated() {
            motion.update([fix("vehicle", lon: report.1, time: report.0)], at: start.addingTimeInterval(report.0))
            let end = index + 1 < reports.count ? reports[index + 1].0 : 200
            while time < end - 0.001 {
                let point = motion.markers(at: start.addingTimeInterval(time), demo: false)[0].point
                let x = point.x + point.y
                if let last = previous {
                    let speed = (x - last.x) * 20
                    precondition(speed > -0.001, "Never move backward: \(speed) at \(time)")
                    precondition(abs(speed - last.speed) < 0.5, "Speed jumps at \(time)")
                    previous = (x, speed)
                } else {
                    previous = (x, 0)
                }
                time += 0.05
            }
        }
        precondition(previous!.x > 60, "Still follow the reports")

        var far = Motion(tracks: [track()])
        far.update([fix("vehicle", lat: 0.005, lon: 0.002, bearing: 0)], at: start)
        far.update([fix("vehicle", lat: 0.001, lon: 0.002, bearing: 0, time: 30)], at: start.addingTimeInterval(30))
        let places = [30.0, 31, 60].map { far.markers(at: start.addingTimeInterval($0), demo: false)[0].point }
        precondition(places[0].y < 30 && places[1].y - places[0].y < 1 && places[2].y - places[0].y < 20, "A large correction changes place only once")
    }

    private static func headingContinuity() {
        var motion = Motion(tracks: [track()])
        motion.update([fix("vehicle", lon: 0.0012)], at: start)
        motion.update([fix("vehicle", lat: 0.001, lon: 0.002, bearing: 0, time: 30)], at: start.addingTimeInterval(30))
        var previous: CGFloat?
        var turned: CGFloat = 0
        for step in 0..<4_000 {
            let angle = motion.markers(at: start.addingTimeInterval(30 + Double(step) / 60), demo: false)[0].angle
            if let previous {
                let turn = abs(atan2(sin(angle - previous), cos(angle - previous)))
                precondition(turn < 0.12, "Heading snaps by \(turn)")
                turned += turn
            }
            previous = angle
        }
        precondition(turned > 1, "The samples should include the bend")
    }

    private static func demoAndSharedTrack() {
        var motion = Motion(tracks: [track()])
        let demo = motion.markers(at: start, demo: true)
        let repeatDemo = Motion(tracks: [track()]).markers(at: start, demo: true)
        precondition((3...6).contains(demo.count) && Set(demo.map(\.destination)).count == 2)
        precondition(demo.map(\.point) == repeatDemo.map(\.point))
        let later = motion.markers(at: start.addingTimeInterval(1), demo: true)
        precondition(demo.map(\.point) != later.map(\.point))
        precondition(zip(demo, later).allSatisfy { first, second in
            hypot(first.point.x - second.point.x, first.point.y - second.point.y) <= 1.16
        }, "Demo vehicles should not race across the schematic")
        // With a rider, something is always still on its way, so nothing is shown leaving the stop.
        var ridden = Motion(tracks: [track()])
        let rider = ridden.focus(lat: 0, lon: 0.001)
        for second in 0..<600 {
            let next = ridden.markers(at: start.addingTimeInterval(Double(second)), demo: true, focus: rider, selected: "14")
            precondition(next.count == 2 && next.allSatisfy { $0.minutes != nil },
                         "Demo vehicles that have passed the rider should not count as next")
        }
        precondition(motion.markers(at: start, demo: false).isEmpty)
        motion.update([fix("local"), fix("rapid", line: "14R")], at: start)
        let vehicles = motion.markers(at: start, demo: false)
        precondition(vehicles.count == 2 && vehicles.allSatisfy { $0.line.id == "14" },
                     "A rendered local track can also carry its Rapid counterpart")
    }
}
