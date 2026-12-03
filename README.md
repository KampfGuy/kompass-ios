# Kompass for iPhone

The Kompass browser — tabs, Kugel search, the ⚡ KampfScript editor, Learn, the Kugel Store games, the Game Designer —
as a real iOS app. Same KampfScript runtime and `browser.ks` as Kompass for Windows and Android
([KampfGuy/kompass](https://github.com/KampfGuy/kompass), folder `mobile/`); web pages open in native WKWebViews.

This repo is just the iOS shell (Swift, `Kompass/`) and the GitHub Actions build. The web bundle is generated at build
time from KampfGuy/kompass (`node mobile/build-web.js www --platform=ios`).

Requires **iOS 16 or newer** (an iPhone 12 can run iOS 16 up to 18+: Settings → General → Software Update).

## Install on an iPhone (no Mac needed, free Apple ID)
Apple does not allow installing apps from files like Android APKs. You "sideload" it with a tool that signs the app
with your own Apple ID. **Free Apple IDs: the app runs for 7 days, then you refresh it** (AltStore/SideStore can do that
over Wi-Fi), max 3 sideloaded apps.

**With Windows + AltStore (recommended)**
1. On the PC install **iTunes** and **iCloud** from apple.com (the downloads from Apple's website, *not* the Microsoft
   Store versions), then **AltServer for Windows** from https://altstore.io.
2. Connect the iPhone by USB, unlock it, tap **Trust**. In iTunes, tick **Sync with this iPhone over Wi-Fi** and Apply.
3. Click the AltServer icon in the tray → **Install AltStore** → pick your iPhone → sign in with your Apple ID.
4. On the iPhone: **Settings → General → VPN & Device Management** → trust your Apple ID.
   On iOS 16+ also turn on **Settings → Privacy & Security → Developer Mode** (restart when asked).
5. On the iPhone, download `Kompass-iOS-….ipa` from the [Releases](https://github.com/KampfGuy/kompass-ios/releases)
   page in Safari (it lands in Files → Downloads).
6. Open **AltStore → My Apps → +** and pick the `.ipa`. Kompass appears on the home screen.
7. Every few days open AltStore → **Refresh All** (PC with AltServer on the same Wi-Fi) so it doesn't expire.

**Alternatives**: Sideloadly (Windows/Mac: drag the .ipa in, enter Apple ID, Start) or SideStore (refreshes on the
phone itself after a one-time setup from a computer).

**No sideloading at all**: use the web app — open https://kampfguy.github.io/kompass-mobile-web/ in Safari →
Share → **Add to Home Screen**. It runs KampfScript, the Store, Learn and the editor; some big websites refuse to open
inside it ("⋮ → Open in Safari").

**App Store / TestFlight** would need a paid Apple Developer account ($99/year) and Apple's review.

## Build
Actions → **Build Kompass for iPhone** → Run workflow (inputs: the KampfGuy/kompass branch, and whether to publish a
release). The job builds for the simulator, starts the app there and takes screenshots, then builds the unsigned
`.ipa` (`Payload/Kompass.app` zipped). Locally on a Mac: `brew install xcodegen && xcodegen generate`, after
`node ../kompass/mobile/build-web.js www --platform=ios`.

## What's not in the iPhone build yet
Password vault, opening files from KampfScript (`file_open`), in-app downloads (they open in Safari), Kugel Mail (Windows app).
