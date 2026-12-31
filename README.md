# Transit · San Francisco

<p>
  <img src="docs/map.png" width="24%" alt="A personal map of a few favorite lines, with home and work pinned">
  <img src="docs/line.png" width="24%" alt="The N in focus, with the next train each way">
  <img src="docs/nearby.png" width="24%" alt="Departures from the closest stop on each line">
  <img src="docs/dark.png" width="24%" alt="The same map in dark mode">
</p>

*iPhone, with sample vehicles and times. [Watch the demo video](docs/demo.mp4) (1080p, 60 fps).*

A personal transit map for iPhone and Android. For iPhone, open `Transit.xcodeproj` in Xcode 27 and run the **Transit** scheme. For a physical phone, set your signing team in `Config/Secrets.xcconfig` (see the example file). No hosted backend.

On first launch, choose lines, then allow your location and add places if you like. The map opens on the whole city. Pinch or double-tap to zoom and drag to explore. The location button moves in to where you are.

Lines with a stop within a third of a mile stand out, and the rest fade. Tap a line, on the map or in **Nearby**, to see your closest stop and the next vehicle each way. **Nearby** lists departures from the closest stop on each line. Drag it up for **Edit Lines** and **Edit Places**.

J, K, L, M and N share one line under Market Street, which changes to each line's color where that line leaves. A bus and its Rapid are one line while they run together. F and BART remain separate.

## Vehicle data

Without a key the app runs in **Demo**, with simulated vehicles. For live service, copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig`, replace the placeholder with your [511 token](https://511.org/open-data/token), and rebuild. The key is embedded in the built app. Use separate keys for friends: 511's default 60 requests/hour is shared by all devices using a token, while the app can only count attempts on this device.

The app requests the Muni fleet directly from [511 Vehicle Monitoring](https://511.org/open-data/transit) while active, about once a minute (roughly 200 KB each time). Many vehicles report no arrival times there, so theirs come from 511's GTFS-Realtime trip updates (roughly 800 KB), also once a minute. Movement between observations is estimated from upcoming stop times.

Together these allow 20 to 24 minutes at full pace in any hour. After that the app only gets positions, every 100 seconds, for about 20 more, and estimates any missing times. Then live updates pause until requests are given back.

BART and Caltrain are placed between stations from their predicted station times, not GPS. BART comes from its public [GTFS Realtime feed](https://www.bart.gov/schedules/developers/gtfs-realtime) every 30 seconds and needs no key. Caltrain comes from 511 every five minutes and counts toward the same hourly limit. The map draws BART from Millbrae to West Oakland, and Caltrain from Millbrae to 4th & King.

BART is one selectable SF corridor, showing all services on that segment rather than filtering by line color. Train positions are approximate; they are not GPS fixes.

Line choices and places are saved on the device; on iPhone, they are included in its backups. Address search uses Apple Maps. Optional location is held in memory. The map is a diagram; it intentionally simplifies route variations, distances and the positions of saved places.

If you release an app that uses 511 data, their [agreement](https://511.org/media/6658/show) asks you to show "Data provided by 511.org" with a link, as this app does, and to send them documentation within 30 days of launch.

## Development

Run `bash Tools/check.sh` for offline feed, motion, departure and schematic tests. These compile as standalone programs on macOS.

```sh
xcodebuild -project Transit.xcodeproj -scheme Transit -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath .build build
xcrun simctl install 'iPhone 17' .build/Build/Products/Debug-iphonesimulator/Transit.app
python3 Tools/gallery.py --device 'iPhone 17'
```

The last two commands require a booted simulator. The gallery writes `Gallery/index.html`, which stays out of git, and shows `Gallery/demo.mp4` if there is one. Use launch arguments `-picker` or `-map 22,24,F,J,K,L,M,N` to preview without touching your saved map or using the live feed.

The bundled data is sufficient to build. To refresh it, put the [Muni](https://www.sfmta.com/reports/gtfs-transit-data), [BART](https://www.bart.gov/schedules/developers/gtfs) and [Caltrain](https://data.trilliumtransit.com/gtfs/caltrain-ca-us/caltrain-ca-us.zip) GTFS ZIPs in `Data/Raw/` as `muni.zip`, `bart.zip` and `caltrain.zip`. Run `python3 Tools/compile.py` and review the gallery before adopting changed route shapes. See `Transit/Resources/Notices.txt` for source information.

## Android

The native Android project is in `Android/`. It uses the same bundled network, park outlines and exported schematic artwork as the iPhone app. Android SDK 35, JDK 17 and the Pixel 9a emulator setup are documented in [`Android/ENVIRONMENT.md`](Android/ENVIRONMENT.md). No physical Android phone is needed to run the demo:

```sh
cd Android
./gradlew :app:assembleDebug :app:testDebugUnitTest
adb install -r app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n com.local.transitsf/.MainActivity --ez demo true
```

For live service, the Android build reads the local, gitignored `Config/Secrets.xcconfig` or the `TRANSIT_511_KEY` environment variable. As with iPhone, the key is embedded in the APK; do not share a keyed APK publicly. Without a key, the app uses clearly labeled Demo vehicles and makes no live requests. Keep the app in the foreground for live updates. The two platforms using one token **share** 511’s 60-request hourly limit.

Android has locally saved line choices and places, permission-based location, address search through the device’s geocoder, map pan/zoom, Nearby and line focus. Screens and visual behavior should be checked on the emulator against `Gallery/`; differences from the iPhone edition remain possible, particularly Android-native typography and system controls. This port has not been tested on a physical phone.

## License

The code is under the [MIT License](LICENSE), except for the Gradle wrapper (`Android/gradlew`, `Android/gradlew.bat` and `Android/gradle/wrapper/`), which is Gradle's and under the Apache License 2.0. Transit, park and address data belong to their providers and keep their own terms; see [`Transit/Resources/Notices.txt`](Transit/Resources/Notices.txt).
