import Foundation

@main
struct DepartureTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func main() throws {
        stopIDs()
        staleAndPast()
        directions()
        catchable()
        grouping()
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

    static func catchable() {
        let j = line("J", [home, next, market])
        let option = Departures.Option(line: j, destination: "", times: [60, 300, 900].map {
            now.addingTimeInterval($0)
        }, walkMinutes: 5)
        precondition(option.times.count == 3 && option.catchable(at: now) == now.addingTimeInterval(300))
        precondition(option.catchable(at: now.addingTimeInterval(1)) == now.addingTimeInterval(900))
        precondition(Departures.walkMinutes(0) == 1 && Departures.walkMinutes(400) == 8)
    }

    static func grouping() {
        let away = stop("103", 37.750, -122.427)
        let lines = [
            line("J", [home, next, market]),
            line("N", [home, next, market]),
            line("22", [home, away], back: [away, home, next]),
        ]
        let boards = Departures.boards(lat: home.lat, lon: home.lon, lines: lines, observations: [
            vehicle("j", "J", stop: "100", in: 900), vehicle("n", "N", stop: "100", in: 300),
        ], now: now)
        let downtown = boards.filter(\.downtown)
        precondition(downtown.count == 1 && downtown[0].options.map(\.line.id) == ["N", "J"])
        let others = boards.filter { !$0.downtown }
        precondition(others.allSatisfy { !$0.options.contains { $0.destination == "J in" } })
        precondition(others.contains { $0.options.contains { $0.line.id == "22" && $0.destination == "22 in" } })
        precondition(Departures.boards(lat: 37.72, lon: -122.5, lines: lines, observations: [], now: now).isEmpty)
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
        func run(_ id: String, _ direction: Int, _ station: String, _ seconds: Double) -> TrainRun {
            let time = now.addingTimeInterval(seconds)
            return TrainRun(id: id, line: "BART", directionIndex: direction, destination: "",
                            calls: [TrainRun.Call(station: station, arrival: time, departure: time)])
        }
        let boards = Departures.boards(lat: 37.765, lon: -122.4197, lines: lines, observations: [], runs: [
            run("a", 0, "M50", 300), run("b", 0, "M50", 120), run("past", 0, "M50", -5),
            run("elsewhere", 0, "M20", 60), run("south", 1, "M50", 240),
        ], now: now)
        precondition(boards.count == 2 && boards.allSatisfy { $0.options.count == 1 }, "BART is one service, each way")
        let downtown = boards.first(where: \.downtown)!.options[0], south = boards.first { !$0.downtown }!.options[0]
        precondition(downtown.times == [120, 300].map { now.addingTimeInterval($0) })
        precondition(south.destination == "Daly City" && south.times == [now.addingTimeInterval(240)],
                     "Trains can be boarded at the last stop on the map")
        precondition(Departures.displayName("San Francisco Caltrain Northbound") == "San Francisco")
    }

    /// Optional local check against a sanitized snapshot; origin is a public intersection.
    static func snapshot(network: String, feed: String) throws {
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(filePath: network)))
            .filter { ["J", "K", "L", "M", "N", "F", "22", "24"].contains($0.id) }
        let observations = try VehicleFeed.decode(Data(contentsOf: URL(filePath: feed)))
        let at = observations.map(\.timestamp).max()!
        for board in Departures.boards(lat: 37.7676, lon: -122.4270, lines: lines,
                                       observations: observations, now: at) {
            print(board.downtown ? "Downtown" : "Other", "|", board.name, "| walk", board.walkMinutes)
            for option in board.options {
                print("   ", option.line.id, option.destination,
                      option.times.map { Int($0.timeIntervalSince(at) / 60) })
            }
        }
    }
}
