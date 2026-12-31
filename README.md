# Transit

A playful map of San Francisco transit, with just the lines you ride, for iPhone and Android.

<p>
  <img src="docs/map.png" width="24%" alt="A personal map of a few favorite lines, with home and work pinned">
  <img src="docs/line.png" width="24%" alt="The N in focus, with the next train each way">
  <img src="docs/nearby.png" width="24%" alt="Departures from the closest stop on each line">
  <img src="docs/dark.png" width="24%" alt="The same map in dark mode">
</p>

[Watch the demo video](docs/demo.mp4).

- See where your Muni, BART and Caltrain lines are right now.
- Tap a line to see your closest stop and what's coming each way.
- Pull up the sheet for departures nearby.
- Add home, work and other places to your map.

Your lines and places are saved on your phone, and there's no server of its own.

## Running it

Open `Transit.xcodeproj` in Xcode 27 and run the **Transit** scheme. Without an API key the app runs in **Demo**, with made-up vehicles.

For live data, copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` and add your [511 token](https://511.org/open-data/token). To run on an iPhone, add your Apple developer team ID there too, and change the bundle identifier to your own.

The token is built into the app, so don't share a build publicly. It's good for 60 requests an hour, which is about 40 minutes of use.

For Android, you'll need JDK 17 and Android SDK 35:

```sh
cd Android
./gradlew :app:assembleDebug
```

## Tests

```sh
bash Tools/check.sh
```

## License

[MIT](LICENSE), except for the Gradle wrapper, which is Apache 2.0. Transit and park data keep their providers' [terms](Transit/Resources/Notices.txt). Live data is provided by [511.org](https://www.511.org).
