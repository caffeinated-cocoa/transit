import Foundation

@main
struct DepartureTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func main() throws {
        stopIDs()
        staleAndPast()
        directions()
        grouping()
        estimates()
        try! destinations()
        rail()
        if CommandLine.arguments.count > 2 {
            try snapshot(network: CommandLine.arguments[1], feed: CommandLine.arguments[2])
        }
        print("Departure tests passed")
    }

    static func stop(_ id: String, _ lat: Double, _ lon: Double) -> Stop {
        Stop(id: id, name: "Stop \(id)", lat: lat, lon: lon)
    }

    static let home = stop("100", 37.767, -122.427)
    static let next = stop("101", 37.770, -122.422)
    static let market = stop("102", 37.789, -122.401)

    static func line(_ id: String, _ stops: [Stop], back: [Stop]? = nil) -> Line {
        Line(id: id, name: id, mode: "metro", patterns: [
            Pattern(destination: "\(id) out", stops: back ?? stops.reversed(), shape: []),
            Pattern(destination: "\(id) in", stops: stops, shape: []),
        ])
    }

    static func vehicle(_ id: String, _ line: String, stop: String, in seconds: Double,
                        direction: Int? = 1, age: Double = 0) -> VehicleObservation {
        VehicleObservation(id: id, line: line, lat: 0, lon: 0, destination: "", bearing: nil,
                           timestamp: now.addingTimeInterval(-age),
                           predictions: [stop: now.addingTimeInterval(seconds)], directionIndex: direction)
    }

    static func times(_ line: Line, _ vehicles: [VehicleObservation], stop: Stop = home) -> [Date] {
        Departures.times(line: line, direction: 1, stop: stop, observations: vehicles, now: now)
    }

    static func stopIDs() {
        let j = line("J", [home, next, market])
        precondition(times(j, [vehicle("a", "J", stop: "100", in: 60)]).count == 1)
        precondition(times(j, [vehicle("a", "J", stop: "10100", in: 60)]).count == 1)
        precondition(times(j, [vehicle("a", "J", stop: "20100", in: 60)]).isEmpty)
        precondition(times(j, [vehicle("a", "K", stop: "100", in: 60)]).isEmpty)
    }

    static func staleAndPast() {
        let j = line("J", [home, next, market])
        precondition(times(j, [vehicle("a", "J", stop: "100", in: 600, age: 181)]).isEmpty)
        precondition(times(j, [vehicle("a", "J", stop: "100", in: 600, age: -31)]).isEmpty)
        precondition(times(j, [vehicle("a", "J", stop: "100", in: -1)]).isEmpty)
        precondition(times(j, [vehicle("a", "J", stop: "100", in: 600, age: 180)]).count == 1)
    }

    static func directions() {
        let split = line("J", [home, next, market], back: [market, next, stop("200", 37.767, -122.427)])
        precondition(times(split, [vehicle("a", "J", stop: "100", in: 60, direction: 0)]).isEmpty)
        precondition(times(split, [vehicle("a", "J", stop: "100", in: 60, direction: nil)]).count == 1)
        let shared = line("J", [home, next, market]) // same ID in both patterns
        precondition(times(shared, [vehicle("a", "J", stop: "100", in: 60, direction: nil)]).isEmpty)
    }

    static func estimates() {
        let j = line("J", [home, next, market])
        func silent(_ stop: Stop, direction: Int? = 1) -> VehicleObservation {
            VehicleObservation(id: "silent", line: "J", lat: stop.lat, lon: stop.lon, destination: "", bearing: nil,
                               timestamp: now, predictions: [:], directionIndex: direction)
        }
        let timed = VehicleObservation(id: "timed", line: "J", lat: home.lat, lon: home.lon, destination: "", bearing: nil, timestamp: now,
                                       predictions: ["100": now, "101": now.addingTimeInterval(300)], directionIndex: 1)
        var travel = TravelTimes()
        let filled = Estimates.fill([timed, silent(home), silent(home, direction: nil)], lines: [j], times: &travel)
        precondition(filled[0].estimates.isEmpty && filled[2].estimates.isEmpty, "Only a silent vehicle with a direction needs one")
        let expected = filled[1].estimates["101"]!.timeIntervalSince(now)
        precondition(abs(expected - 300) < 1, "Take as long as the line's other vehicles")
        precondition(times(j, [filled[1]], stop: next) == [filled[1].estimates["101"]!], "Departures use the estimate")
        let later = Estimates.fill([silent(home)], lines: [j], times: &travel)[0]
        precondition(abs(later.estimates["101"]!.timeIntervalSince(now) - 300) < 1, "Remember times once nobody is there")
        // The N runs fast in the subway, whatever the J does on the street.
        var shared = TravelTimes()
        let n = line("N", [home, next, market])
        let fast = VehicleObservation(id: "fast", line: "N", lat: home.lat, lon: home.lon, destination: "", bearing: nil, timestamp: now,
                                      predictions: ["10101": now, "10102": now.addingTimeInterval(120)], directionIndex: 1)
        let through = Estimates.fill([timed, fast, silent(home)], lines: [j, n], times: &shared)[2]
        precondition(abs(through.estimates["102"]!.timeIntervalSince(through.estimates["101"]!) - 120) < 1, "Lines share travel times")
        let late = Estimates.fill([silent(next)], lines: [j], times: &travel)[0]
        precondition(late.estimates["100"] == nil && late.estimates["102"]! > now, "Stops behind it get none")
    }

    /// A street corner means that a line is missing from the list.
    static func destinations() throws {
        let network = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: "Transit/Resources/network.json")))
        for line in network {
            for inbound in [true, false] {
                let name = line.shortDestination(inbound: inbound)
                precondition(name.count <= 15 && !name.contains("&") && !name.contains("/"), "\(line.id) needs a short destination, not \(name)")
            }
        }
    }

    static func grouping() {
        let away = stop("103", 37.750, -122.427)
        let lines = [
            line("J", [home, next, market]), line("N", [home, next, market]),
            line("22", [home, away], back: [away, home, next]),
        ]
        let rows = Departures.rows(lat: home.lat, lon: home.lon, lines: lines, observations: [
            vehicle("j", "J", stop: "100", in: 900), vehicle("n", "N", stop: "100", in: 300),
            vehicle("j2", "J", stop: "101", in: 60, direction: 0), vehicle("j3", "J", stop: "101", in: 90, direction: 0),
            vehicle("n2", "N", stop: "101", in: 30, direction: 0),
        ], now: now)
        precondition(Set(rows.map(\.id)) == ["J+N", "22"], "Lines sharing a Metro platform share a row")
        let metro = rows.first { $0.id == "J+N" }!
        precondition(metro.inbound.map(\.line) == ["N", "J"], "Any inbound train will do, soonest first")
        let outbound = metro.branches(inbound: false, after: now)
        precondition(outbound.map(\.line) == ["J", "N"] && outbound.map(\.departures.count) == [2, 1], "Outbound, each line is listed apart")
        precondition(metro.split.map(\.id) == ["J", "N"] && metro.split.map(\.inbound.count) == [1, 1] && metro.split[1].outbound.count == 1)
        precondition(metro.branches(inbound: true, after: now).map(\.destination) == ["Downtown"])
        precondition(lines[0].shortDestination(inbound: false) == "Balboa Park")
        func row(_ id: String, _ metres: Double) -> Departures.Row {
            Departures.Row(lines: [line(id, [home, next])], stop: "", metres: metres, inbound: [], outbound: [])
        }
        let ordered = Departures.roughlyByDistance([row("24", 700), row("N", 40), row("J", 390), row("22", 900), row("K", 200), row("F", 440)])
        precondition(ordered.map(\.id) == ["F", "J", "K", "N", "22", "24"], "Similar distances go by name")
        precondition(Departures.rows(lat: 37.72, lon: -122.5, lines: lines, observations: [], now: now).count == 2,
                     "A line far away still has a closest stop")
    }

    static func rail() {
        let ids = ["M50", "M20"], places = [(37.765, -122.4197), (37.789, -122.401)]
        let stops = zip(ids, places).map { stop("\($0)-2", $1.0, $1.1) }
        let lines = ["B-Y", "B-R"].map { id in
            Line(id: id, name: id, mode: "bart", patterns: [
                Pattern(destination: "Embarcadero", stops: stops, shape: []),
                Pattern(destination: "Daly City", stops: stops.reversed(), shape: []),
            ])
        }
        func run(_ id: String, _ direction: Int, _ station: String, _ seconds: Double, to destination: String = "") -> TrainRun {
            let time = now.addingTimeInterval(seconds)
            return TrainRun(id: id, line: "BART", directionIndex: direction, destination: destination,
                            calls: [TrainRun.Call(station: station, arrival: time, departure: time)])
        }
        let rows = Departures.rows(lat: 37.765, lon: -122.4197, lines: lines, observations: [], runs: [
            run("a", 0, "M50", 300, to: "Dublin/Pleasanton"), run("b", 0, "M50", 120, to: "Antioch"), run("past", 0, "M50", -5),
            run("elsewhere", 0, "M20", 60), run("south", 1, "M50", 240),
        ], now: now)
        precondition(rows.count == 1, "BART is one service")
        precondition(rows[0].inbound.map(\.time) == [120, 300].map { now.addingTimeInterval($0) })
        precondition(rows[0].branches(inbound: true, after: now).map(\.destination) == ["Antioch", "Dublin"], "Trains are listed by where they end")
        precondition(rows[0].branches(inbound: false, after: now).map(\.destination) == ["Daly City"])
        precondition(rows[0].outbound.map(\.time) == [now.addingTimeInterval(240)], "Trains can be boarded at the last stop on the map")
        precondition(Departures.displayName("San Francisco Caltrain Northbound") == "San Francisco")
        precondition(Departures.displayName("Duboce Ave & Church St") == "Duboce & Church")
        precondition(Departures.displayName("16th Street / Mission") == "16th St Mission")
    }

    /// Optional local check against a sanitized snapshot; origin is a public intersection.
    static func snapshot(network: String, feed: String) throws {
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(filePath: network)))
            .filter { ["J", "K", "L", "M", "N", "F", "22", "24"].contains($0.id) }
        let observations = try VehicleFeed.decode(Data(contentsOf: URL(filePath: feed)))
        let at = observations.map(\.timestamp).max()!
        for row in Departures.rows(lat: 37.7676, lon: -122.4270, lines: lines, observations: observations, now: at) {
            func minutes(_ list: [Departures.Departure]) -> String {
                list.map { "\($0.line) \(Int($0.time.timeIntervalSince(at) / 60))" }.joined(separator: ", ")
            }
            print(row.id, "|", row.stop, "| IB", minutes(row.inbound), "| OB", minutes(row.outbound))
        }
    }
}
