import Foundation

@main
struct AddressTests {
    static func main() {
        for (typed, wanted) in [
            ("1 Dr Carlton B Goodlett Pl, San Francisco, CA 94102", "1 Dr Carlton B Goodlett Pl"),
            ("100 Larkin St Apt 4\nSan Francisco CA 94102\nUnited States", "100 Larkin St"),
            ("100 Larkin Street #12", "100 Larkin Street"),
            ("200 Buena Vista Ave E, Unit 3, San Francisco", "200 Buena Vista Ave E"),
            ("300 St Francis Blvd San Francisco", "300 St Francis Blvd"),
            ("1000 Broadway Apt 5, San Francisco, CA", "1000 Broadway"),
            ("1000 The Embarcadero # 5", "1000 The Embarcadero"),
            ("100 Lar", "100 Lar"), ("100 Larkin S", "100 Larkin S"),
            ("Dolores Park", "Dolores Park"), ("Ferry Building, San Francisco", "Ferry Building, San Francisco"),
        ] {
            precondition(streetAddress(typed) == wanted, "\(typed) became \(streetAddress(typed))")
        }
        print("Address tests passed")
    }
}
