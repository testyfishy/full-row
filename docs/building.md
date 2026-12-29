# Building the app

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 or newer.

```sh
cd app
flutter pub get
flutter test
```

## Android

```sh
flutter build apk --release --split-per-abi
```

The files are in `app/build/app/outputs/flutter-apk`. Most phones need the `arm64-v8a` one.

Without a signing key, the build uses a debug key. That is fine for your own phone. To share builds, make a key once and keep it safe, because updates must be signed with the same one:

```sh
keytool -genkey -v -keystore ~/personal-library.jks -keyalg RSA -keysize 2048 -validity 10000 -alias library
```

Then create `app/android/key.properties`, which Git ignores:

```properties
storeFile=/home/you/personal-library.jks
storePassword=...
keyAlias=library
keyPassword=...
```

## iPhone with a Mac

You need Xcode 27.1 or newer to fill the inner screen of iPhone Duo.

1. Open `app/ios/Runner.xcworkspace` in Xcode.
2. Under Signing & Capabilities, pick your team and change the bundle ID to one of your own.
3. Run `flutter run --release` with your iPhone connected.

## iPhone without a Mac

[Codemagic](https://codemagic.io) can build it and send it to TestFlight. This needs a paid Apple Developer account.

1. Fork this repository and add it in Codemagic.
2. In App Store Connect, create an app with your own bundle ID.
3. In Codemagic, add your App Store Connect key, a distribution certificate and an App Store provisioning profile for that bundle ID.
4. In `codemagic.yaml`, change the key name, the Apple ID number and the bundle ID. Change the bundle ID in `app/ios/Runner.xcodeproj/project.pbxproj` too.
5. Start the "Personal Library to TestFlight" build.
