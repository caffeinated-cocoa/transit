# Transit SF — copy for review

Working name: **Transit SF**. Brackets stand for changing values. Route, destination and stop names come from the transit data or the schematic.

## First launch and lines

- Choose Lines / Choose the lines you ride most frequently to see them on your personalized transit map. / Search Lines · ✓ (spoken: Next)
- See What’s Nearby / Transit SF uses your location to show nearby stops and the next buses and trains. / Your location stays on your iPhone. / Continue
- iOS permission: Your location is used to show nearby stops and the next buses and trains.
- Add Places / See home, work, and the places you visit most on your map. / Addresses are found using Apple Maps. Your places are saved on your iPhone and in its backups. / Continue · Set Up Later
- Home · Work · Add · Add Place · Add from Contacts…
- Finding Addresses… / [Home / Work / Home and Work] added.
- This contact doesn’t have a home or work address.
- The [Home / Work] address couldn’t be found.
- [Home / Work] wasn’t added because it’s outside San Francisco.
- Choose Lines / Your Lines / Search Lines · ✕ · ✓ (spoken: Close, Save)
- Muni Metro · BART · Caltrain · Streetcar · Cable Car · Bus
- [line name] + Rapid
- Peninsula ↔ East Bay · San Francisco ↔ Peninsula
- Legal Notices · Done / Legal notices aren’t available.

## Map

- Edit Lines · Edit Places · Legal Notices
- Focus on a Line / Tap a line on the map or in Nearby to see when it’s coming.
- [Balboa Park] [4] min · [Downtown] <1 min
- Spoken: Transit map · Current Location · Show All Lines · Expand · Collapse · Shows more · Shows less
- Transit Data: Updated [2:41 PM] · Updating… · Partially Available · Unavailable · Simulated / OK
- Vehicles are simulated. To see live service, add a 511 key in Xcode.
- Muni locations are provided by 511.
- BART and Caltrain locations are estimated from station times.
- [Muni / BART / Caltrain]: Live information isn’t available right now.
- [Muni / Caltrain]: The hourly 511 limit has been reached. Updates will resume automatically.
- Map Not Available

## Places

- Edit Places · Done, with the same rows and privacy text as setup
- Add Home · Add Work · Change Home · Change Work · Add Place · Change Address / Home Address · Work Address · Place or Address · Address · Cancel
- No Results (the system’s own) · Search Not Available / Check your internet connection and try again.
- This Place Is Outside San Francisco · This Place Couldn’t Be Found · OK
- Name and Icon · Edit Place · Name · Icon · Add · Save · Cancel · Edit · Delete · Delete Place
- Spoken: Pin · Heart · Star · Food · Coffee · Gym · School · Friends · Shopping · Health

- Development builds only: Clear Settings / Clear Settings? / This deletes your lines and places, and starts setup again.

## Location and departures

- At the bottom of the collapsed sheet and at the end of the open list, with live Muni or Caltrain: Data provided by 511.org (opens 511.org). Without a key: Demo
- Nearby · Near Home
- Collapsed: Inbound · Outbound · [4] min · <1 min · – (spoken: Inbound, Outbound, [4] minutes, less than 1 minute, loading, no times)
- Expanded: [Downtown] [4, 12] min. K, L and M get a line each when they part ways: K [Balboa Park] · L [SF Zoo]. Tapping them gives each a row of its own. BART and Caltrain get one for each place their trains end: Antioch · Bay Point · Berryessa · Daly City · Dublin · Millbrae · Richmond · SFO/Millbrae · San Jose · Gilroy
- Short destinations, inbound / outbound: BART East Bay / Daly City · Caltrain San Francisco / Peninsula · J, K, M Downtown / Balboa Park · L Downtown / SF Zoo · N Caltrain / Ocean Beach · T Chinatown / Sunnydale · F Wharf / Castro · 22 Marina / Mission Bay · 24 Pac Heights / Bayview · the rest are in `Destinations.swift`
- Use Current Location · Locating…
- Location Access Is Off / To see what’s nearby, allow location access in Settings. / Settings · Cancel
- Location Not Available / Your location couldn’t be determined, or it’s outside San Francisco. / OK

## Map names

- Neighborhoods, each with an emblem: CASTRO rainbow flag · SOMA leather pride flag · MISSION papel picado · TENDERLOIN transgender flag · CHINATOWN lantern · NORTH BEACH coffee · MARINA Palace of Fine Arts · PACIFIC HEIGHTS gem · JAPANTOWN Peace Pagoda · HAIGHT peace sign · RICHMOND onion dome · SUNSET fog · PRESIDIO tree · NOE VALLEY stroller · POTRERO HILL beer · DOGPATCH hammer · BAYVIEW theater masks · EXCELSIOR globe · PORTOLA flower · INGLESIDE sundial
- Sights: City Hall · Golden Gate Park · de Young · Windmills · Gay Beach · Alcatraz · Treasure Island · Ferry Building · Oracle Park · Lands End · Twin Peaks · Vermont St · Bernal Hill · Heron’s Head · McLaren Park · Candlestick · Cow Palace · Glen Canyon · Baker Beach · Stern Grove · Fort Funston · Sutro Tower · Skatepark · SF Zoo · Lake Merced
- Around the bay: MARIN · SAUSALITO · SAN RAFAEL · BERKELEY · OAKLAND · ALAMEDA · FREMONT · PACIFICA · SOUTH SAN FRANCISCO · SAN MATEO · PALO ALTO · SAN JOSE · Mt. Tamalpais · Muir Woods · Angel Island · San Bruno Mountain · Campanile · Lake Merritt · OAK · SFO · Mavericks · Stanford

## Android wording

- Onboarding privacy: Your location stays on your phone. / Addresses use your device’s address search. Your places are stored only on your phone.
- Address lookup uses the device’s geocoder rather than Apple Maps.
- Demo appears when launched in preview mode or built without a 511 key. No live requests are made.
