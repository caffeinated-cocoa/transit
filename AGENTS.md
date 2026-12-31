# Transit

Build an iPhone-sized, playful transit diagram for riders who already know San Francisco. The first question the map should answer is “Where is everything right now?” Keep arrival times secondary. The owner's visual reference is the September 2024 Muni Metro diagram. Keep UI copy short and add changes to `COPY.md` for review.

## Working agreement

- Astra coordinates, reviews visual results and integrates. Balance delegated usage roughly evenly across OpenAI and Anthropic over the project. On OpenAI use Sol for difficult coding and Luna for other tasks. On Anthropic use Sonnet 5.6 for most coding and Haiku 5.5 for simple tasks. Verify the model versions in the catalog before using a moving alias. The whole project's cost target is $100. Avoid unbounded retries and ask before expanding the provider list.
- Give each worker exclusive ownership of a small set of files and explicit acceptance criteria. Keep only one owner for Xcode configuration and one simulator driver at a time. Use separate build directories for concurrent tests.
- Before changing shared interfaces, coordinate with their consumers. Report changed files, tests run and open questions. Check in with the owner on substantial design and architecture decisions.
- No hosted backend. The repository is meant to be publishable: keep personal addresses, secrets and raw feed downloads out of commits and screenshots. Use demo launches for visual testing.

## Interfaces

- `Tools/compile.py` compiles three local GTFS archives into `Transit/Resources/network.json`. Keep pattern zero in the same order as the schematic track. Stop IDs are strings; a Muni stop code may be the stop ID plus 10000.
- `Transit/Model/Network.swift` is the shared contract. Geographic points use latitude then longitude. Artwork points use x right, y down in a 660 × 700 space, with the wider bay drawn beyond it. Marker angles are clockwise radians from the positive x-axis.
- `Transit/Map/` owns geometry and Canvas drawing. Avoid work proportional to the whole network during animation. Preserve major turns, consistent lane order and stop order. Use the 22, 24, F, J, K, L, M and N together for visual review.
- `Transit/Map/Grid.swift` gives each street one coordinate. Lines on the same street share it exactly and draw as side-by-side stripes, easing into and out of their lanes. Buses sharing Market merge into one gray trunk. The Market Street Subway is one line whose color changes along it, never across, to match each line where it leaves. Scenery streets in `Geometry.swift` end at the water or another street; a test checks this.
- `Transit/Map/Routes/` holds the drawn lines, one file per area. `bash Tools/routes.sh <Area> <line…>` checks and renders them from a snapshot; delete `.build/Routes/map` and `.build/Routes/good` after changing other Map sources. Its "almost on top" notes are expected where stripes round a corner.
- Transfer markers (`Drawing.separated`) are level, upright or square across Market, one thickness, and at most `Drawing.longestBar` long. Line up stops so that they can be; a test checks this.
- `Transit/Map/Emblems.swift` holds neighborhood names and symbols. Each should show the neighborhood's real character. No car symbols. Keep the north from filling up while the south sits empty.
- `Tools/parks.py` compiles DataSF park outlines into `Transit/Resources/parks.json`. `Transit/Map/Surroundings.swift` holds scenery outside the city.
- BART (to Millbrae and West Oakland) and Caltrain (to Millbrae) are the only lines drawn beyond the city. The map opens on `MapView.city`, and pinching settles there.
- `Drawing.assemble` builds the map piece by piece: slowly before first choosing lines (`MapIntro`), and in under a second on each later launch (`MapOpening`, inside `MapView`). Keep the second under a second.
- `Drawing.Plan` places every name once for the whole map at stepped zoom levels, never by what is on screen, so panning can't move a label. `MapViewport` draws it in tiles inside a `UIScrollView`.
- `Transit/Views/VehicleLayer.swift` holds live vehicles as views inside the scrolled map. Minutes appear only on the focused line.
- `Drawing.RiderStop` is the stop a selected line’s times are for, from `Motion.stop`; it is drawn larger and named as in Nearby. Faded lines keep a faint marker and name at each end.
- Each line has its badge near both ends. End names come first, and no name may cross a line; `checkNames` fails when an end or transfer goes unnamed up close.
- A bus and its Rapid or express are one line in `Drawing.ribbons` while they run together.
- `Marker.isNext` marks the closest vehicle each way. A selected line shows only those. Lines over a third of a mile away fade and show none until selected.
- `HomePanel` must not recompute or lay out while its height changes; only `Reveal` and `AbovePanel` read `PanelState.height`. Otherwise dragging the sheet loops.
- `Transit/Realtime/` owns foreground requests, matching and motion. `LiveTransit` schedules every service and holds its failure state. Muni vehicles arrive as `VehicleObservation` positions; BART and Caltrain arrive as `TrainRun` station times. `TripTimes` gives the many Muni vehicles that report no times official ones, matched by the feed's own trip IDs. `LiveTransit.shouldSave` stretches 511's 60 requests an hour. `Estimates` fills in what is still missing, from stop-to-stop `TravelTimes` that all lines' vehicles share; never use one speed for a whole line. Don't match live trip IDs against bundled timetables: they change with each schedule. Never turn a failed request into simulated service. No live requests in automated tests.
- `Transit/Views/LineChooser.swift` picks lines, both in setup and from Edit Lines. Its map has no vehicles.
- `Transit/Views/` owns SwiftUI. The Xcode project synchronizes `Transit/`; keep command-line test entry points under `Tools/`.
