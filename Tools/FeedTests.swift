import Foundation

@main
struct FeedTests {
    static func main() async throws {
        try decodeFleet()
        try decodeEmptyAndFailure()
        try await missingKey()
        try await rollingBudget()
        try tripTimes()
        print("Feed tests passed")
    }

    static func decodeFleet() throws {
        let fixture = """
        {
          "Siri": {
            "ServiceDelivery": {
              "ResponseTimestamp": "2026-12-24T18:03:43Z",
              "ProducerRef": "511",
              "Status": true,
              "VehicleMonitoringDelivery": [
                {
                  "ResponseTimestamp": "2026-12-24T18:03:42Z",
                  "VehicleActivity": [
                    {
                      "RecordedAtTime": "2026-12-24T10:03:41.125-08:00",
                      "MonitoredVehicleJourney": {
                        "LineRef": "38R",
                        "DirectionRef": "OB",
                        "PublishedLineName": "Geary Rapid",
                        "DestinationName": "Point Lobos",
                        "VehicleRef": "031234",
                        "FramedVehicleJourneyRef": {"DataFrameRef": "2026-12-24", "DatedVehicleJourneyRef": "123_M31"},
                        "VehicleLocation": {"Latitude": 37.7805, "Longitude": "-122.4269"},
                        "Bearing": "271.5",
                        "MonitoredCall": {
                          "StopPointRef": 15419,
                          "ExpectedArrivalTime": "2026-12-24T10:04:30-08:00"
                        },
                        "OnwardCalls": {
                          "OnwardCall": [
                            {
                              "StopPointRef": "15419",
                              "ExpectedArrivalTime": "2026-12-24T18:30:00Z"
                            },
                            {
                              "StopPointRef": "15422",
                              "ExpectedArrivalTime": "2026-12-24T18:06:30Z"
                            },
                            {
                              "StopPointRef": "15423",
                              "AimedArrivalTime": "2026-12-24T18:07:30Z",
                              "ExpectedDepartureTime": "2026-12-24T18:08:30Z"
                            },
                            {"StopPointRef": "15424", "ExpectedArrivalTime": "bad time"}
                          ]
                        }
                      }
                    },
                    {
                      "VehicleMonitoringRef": 1403,
                      "MonitoredVehicleJourney": {
                        "LineRef": 1,
                        "DestinationName": null,
                        "VehicleLocation": {"Latitude": "37.7941", "Longitude": -122.4182},
                        "Bearing": -1,
                        "OnwardCalls": {
                          "OnwardCall": {
                            "StopPointRef": 14508,
                            "ExpectedArrivalTime": "2026-12-24T18:11:22Z"
                          }
                        }
                      }
                    },
                    {
                      "MonitoredVehicleJourney": {
                        "VehicleRef": "01235",
                        "LineRef": "90",
                        "VehicleLocation": {"Latitude": true, "Longitude": -122.417}
                      }
                    },
                    null
                  ]
                },
                {
                  "VehicleActivity": {
                    "RecordedAtTime": null,
                    "MonitoredVehicleJourney": {
                      "PublishedLineName": {"value": "N"},
                        "DestinationName": "Ocean Beach",
                        "DirectionRef": "IB",
                      "VehicleRef": 1550,
                      "VehicleLocation": {"Latitude": 37.7651, "Longitude": -122.4751}
                    }
                  }
                }
              ]
            }
          }
        }
        """
        let vehicles = try VehicleFeed.decode(Data([0xEF, 0xBB, 0xBF]) + Data(fixture.utf8))
        precondition(vehicles.count == 3)
        let bus = vehicles[0]
        precondition(bus.id == "031234" && bus.line == "38R" && bus.destination == "Point Lobos")
        precondition(bus.lat == 37.7805 && bus.lon == -122.4269 && bus.bearing == 271.5 && bus.directionIndex == 0 && bus.trip == "123_M31")
        precondition(bus.timestamp == date("2026-12-24T18:03:41Z").addingTimeInterval(0.125))
        precondition(bus.predictions == [
            "15419": date("2026-12-24T18:04:30Z"),
            "15422": date("2026-12-24T18:06:30Z"),
            "15423": date("2026-12-24T18:08:30Z"),
        ])

        let trolley = vehicles[1]
        precondition(trolley.id == "1403" && trolley.line == "1" && trolley.destination.isEmpty)
        precondition(trolley.bearing == nil && trolley.timestamp == date("2026-12-24T18:03:42Z"))
        precondition(trolley.predictions == ["14508": date("2026-12-24T18:11:22Z")])

        let train = vehicles[2]
        precondition(train.id == "1550" && train.line == "N" && train.destination == "Ocean Beach")
        precondition(train.bearing == nil && train.timestamp == date("2026-12-24T18:03:43Z"))
        precondition(train.predictions.isEmpty && train.directionIndex == 1)
    }

    static func decodeEmptyAndFailure() throws {
        let empty = """
        {"Siri":{"ServiceDelivery":{"VehicleMonitoringDelivery":{"VehicleActivity":[]}}}}
        """
        let vehicles = try VehicleFeed.decode(Data(empty.utf8))
        precondition(vehicles.isEmpty)

        let rejected = """
        {"Siri":{"ServiceDelivery":{"VehicleMonitoringDelivery":{
          "Status":"false","ErrorCondition":{"Description":"Service unavailable"}
        }}}}
        """
        do {
            _ = try VehicleFeed.decode(Data(rejected.utf8))
            preconditionFailure("Expected a SIRI service error")
        } catch VehicleFeed.Failure.serviceRejected {}

        do {
            _ = try VehicleFeed.decode(Data(#"{"message":"Invalid API key"}"#.utf8))
            preconditionFailure("Expected an invalid payload error")
        } catch VehicleFeed.Failure.invalidPayload {}
    }

    static func missingKey() async throws {
        do {
            _ = try await VehicleFeed().fetch(key: " \n ")
            preconditionFailure("Expected a missing key error")
        } catch VehicleFeed.Failure.missingKey {}
    }

    static func rollingBudget() async throws {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "TransitFeedTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        let start = date("2026-12-24T18:00:00Z")
        let boundary = start.addingTimeInterval(3_600)
        let budget = VehicleFeed.RequestBudget(fileURL: file)
        try await budget.reserve(at: start)
        // Reserve concurrently to exercise serialization within an app process.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<59 {
                group.addTask { try await budget.reserve(at: start.addingTimeInterval(300)) }
            }
            try await group.waitForAll()
        }

        let reopened = VehicleFeed.RequestBudget(fileURL: file)
        let allowance = await reopened.allowance(at: boundary.addingTimeInterval(-60))
        precondition(allowance == (0, 60), "None are left until the oldest is an hour old")
        do {
            try await reopened.reserve(at: boundary.addingTimeInterval(-1))
            preconditionFailure("The 61st call was admitted")
        } catch VehicleFeed.Failure.rateLimited(let retryAt) {
            precondition(retryAt == boundary)
        }
        try await reopened.reserve(at: boundary)
        do {
            try await reopened.reserve(at: boundary)
            preconditionFailure("More than one slot was released at the boundary")
        } catch VehicleFeed.Failure.rateLimited(let retryAt) {
            precondition(retryAt == boundary.addingTimeInterval(300))
        }
    }

    static func tripTimes() throws {
        func varint(_ value: Int) -> [UInt8] { value < 128 ? [UInt8(value)] : [UInt8(value & 127) | 128] + varint(value >> 7) }
        func field(_ number: Int, _ bytes: [UInt8]) -> [UInt8] { [UInt8(number << 3 | 2)] + varint(bytes.count) + bytes }
        func number(_ number: Int, _ value: Int) -> [UInt8] { [UInt8(number << 3)] + varint(value) }
        func call(_ stop: String, _ event: Int, _ time: Int, relationship: Int = 0) -> [UInt8] {
            field(2, number(1, 5) + field(event, number(1, 60) + number(2, time)) + field(4, Array(stop.utf8)) + number(5, relationship))
        }
        let trip = field(1, field(1, Array("trip".utf8)) + field(5, Array("N".utf8)))
        let update = trip + call("15417", 2, 1_000_300) + call("14447", 3, 1_000_600) + call("15731", 2, 1_000_400, relationship: 1)
        let data = field(1, field(1, Array("1.0".utf8)) + number(3, 1_000_000)) + field(2, field(1, [65]) + field(3, update))
        let now = Date(timeIntervalSince1970: 1_000_010)
        let times = try TripTimes(Data(data))
        precondition(times.trips == ["trip": ["15417": Date(timeIntervalSince1970: 1_000_300), "14447": Date(timeIntervalSince1970: 1_000_600)]],
                     "Read arrivals and departures, but not skipped stops")
        func vehicle(_ trip: String?, _ predictions: [String: Date] = [:]) -> VehicleObservation {
            VehicleObservation(id: "1", line: "N", lat: 0, lon: 0, destination: "", bearing: nil, timestamp: now, predictions: predictions, trip: trip)
        }
        let filled = times.fill([vehicle("trip"), vehicle("trip", ["14447": now]), vehicle("other"), vehicle(nil)], at: now)
        precondition(filled.map(\.predictions.count) == [2, 1, 0, 0] && filled[1].predictions["14447"] == now, "A vehicle's own times are fresher")
        precondition(times.fill([vehicle("trip")], at: now.addingTimeInterval(400))[0].predictions.isEmpty, "Old times aren't used")
        for bad in [Data("<html>".utf8), Data(data.dropLast(2)), Data()] { precondition((try? TripTimes(bad)) == nil) }
    }

    private static func date(_ value: String) -> Date {
        try! Date.ISO8601FormatStyle().parse(value)
    }
}
