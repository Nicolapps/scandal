# Scandal

A small, native Mac and iPhone/iPad app for the **ScanSnap iX1600**. It connects to the scanner over Wi‑Fi, scans, and gives you a PDF. Nothing else.

- **One button.** Put your pages in the feeder and press **Scan**, in the app or on the scanner's touchscreen.
- **Both sides, no blanks.** Every sheet is scanned on both sides, and blank pages are skipped automatically.
- **Clean pages.** Pages are cropped to the paper and turned upright.
- **Searchable PDFs.** Text is recognized on the device, so you can search and copy it in the PDF.
- **Scan more, then save.** Scanning again adds pages to the same document. Reorder, rotate, or delete pages, then save or share the PDF.

<p align="center">
  <img src="docs/screenshots/iphone-1-setup.jpg" width="160" alt="Setup: Scandal finds the scanner on the network">
  <img src="docs/screenshots/iphone-2-home.jpg" width="160" alt="The scanner, ready, with color and resolution">
  <img src="docs/screenshots/iphone-3-scanning.jpg" width="160" alt="Scanning, with the first pages in">
  <img src="docs/screenshots/iphone-4-pages.jpg" width="160" alt="The scanned pages, ready to save as a PDF">
  <img src="docs/screenshots/iphone-5-settings.jpg" width="160" alt="Settings">
</p>

## Building

Requirements: Xcode 16 or later, macOS 14+ / iOS 17+.

1. Open `Scandal.xcodeproj`.
2. The team is preset to the one Let It Go uses; to use another, change it under the **Scandal** target → **Signing & Capabilities**.
3. Run on **My Mac** or on your iPhone/iPad.

On iPhone and iPad, allow **Local Network** access when asked; Scandal needs it to talk to the scanner.

With [just](https://github.com/casey/just): `just run` builds and launches the Mac app, and `just build-ios` builds the iOS app for the simulator.

### Screenshots

The App Store screenshots come from Debug builds, with a made-up scanner and made-up pages (`-ReviewDemo`, see `Scandal/App/ReviewDemo.swift`). Every name, address and number on those pages is invented.

- `just build-ios`, then `scripts/screenshots-ios.sh <simulator UDID> <folder>`: sets the simulator's status bar to 9:41, Tuesday January 9, full signal and battery, then takes each screen. On iPhone Duo, set its posture first and pass `DISPLAY=1` (outer display) or `DISPLAY=3` (inner).
- `just build`, then `scripts/screenshots-mac.sh <folder>`: opens each screen in a window and puts it on a 2880 × 1800 backdrop. The terminal needs Screen Recording permission.

Every push to `main` is built by CI and uploaded to TestFlight for iPhone, iPad and Mac. See [docs/ci-cd.md](docs/ci-cd.md) to set that up once (`just setup-testflight`).

## First launch

1. Make sure the scanner is on and on the same Wi‑Fi network, and **quit ScanSnap Home** on your other devices (the scanner hides from other apps while one is connected).
2. Scandal finds the scanner. Select it. Scandal adds itself to the scanner as a user called “Scandal on Mac” (or iPhone/iPad).
3. On the scanner's touchscreen, switch the user to that name. Scandal connects as soon as you do.

If the scanner isn't found, select **Can’t Find Your Scanner?** for things to check and **Enter IP Address…**. There, **Which Wi-Fi Is This Mac On?** (or iPhone/iPad) shows your Wi-Fi network's name: the system only reveals it to apps with location access, so Scandal asks for that then (and never uses the location itself).

## Settings

Color or gray and the resolution (150/300/600 dpi) are on the main screen, next to the scanner. Settings also has skipping blank pages and the scanner's details. On the Mac it's in **Scandal → Settings** (⌘,); on iPhone and iPad it's the gear button. Text is always recognized, so every PDF is searchable.

Keyboard shortcuts on the Mac: **⌘↩** scans, **⌘S** saves.

## How it works

The ScanSnap's Wi‑Fi protocol is proprietary and unencrypted. Scandal implements it from two independent reverse-engineering efforts on the iX1500, which shares its platform with the iX1600:

- [elte0/scansnack](https://github.com/elte0/scansnack) (MIT): protocol write-up, packet captures of ScanSnap Home, and the reference for the scan sequence, parameter blocks, and page cropping.
- [appositeit/panelbeater](https://github.com/appositeit/panelbeater): an independent write-up of the same protocol, used to cross-check it. No code was taken from it.

Where the two disagree, Scandal follows the ScanSnap Home captures.

| Port | Protocol | Purpose |
|---|---|---|
| 52217 | UDP | discovery and heartbeat |
| 53218 | TCP | scan channel: SCSI commands, status polling, JPEG pages |
| 53219 | TCP | control channel: registration, users/profiles (JSON) |
| 55265 | UDP | the touch panel's Scan button |

The code is in `Scandal/ScanSnap/`:

- `Wire.swift`: framing (`u32 length | "ssNR" | …`).
- `Discovery.swift`: finding the scanner (broadcasts plus a unicast sweep of the subnet), the heartbeat, and the Scan button.
- `ControlChannel.swift`: registration, pairing, and profiles.
- `ScsiChannel.swift` and `ScanJob.swift`: the scan sequence (`D5 D8 E9 D4 … E0 28… D6`).
- `ScanSnapDevice.swift`: the session lifecycle, modeled on ScanSnap Home.

Image processing (cropping, rotation, blank-page detection) is in `Scandal/Document/PageProcessor.swift`. The PDF export with invisible OCR text is in `PDFExporter.swift`.

## Testing on the real scanner

This was written without access to the hardware, so the first runs are the real test. What to check, roughly in order of how likely it is to need adjusting:

1. **Discovery and pairing.** Does the scanner show up, and does “Scandal on Mac” appear in the user list on the touchscreen after you tap it?
2. **Connecting** once you've selected it on the panel. The window subtitle (Mac) or status screen shows the state.
3. **A first scan at the default settings** (color, 300 dpi, the combination confirmed on the iX1500).
4. **Page orientation and cropping.** On the iX1500, pages arrive upside down and with background around them. If pages come out wrong on the iX1600, look at `PageProcessor.process`.
5. **Other color/quality combinations.** Grayscale/150 and color/600 are byte-for-byte from captures; the others are derived.
6. **The Scan button on the touchscreen** while the app is open.

To see everything the scanner reports about itself (its discovery reply, INQUIRY and VPD pages, and device info), open **Settings → Scanner Diagnostics…** while connected, then copy or share the report. Comparing reports from two scanners is how undecoded details, such as the body color, can be found.

To see the raw protocol traffic, run a Debug build with the environment variable `SCANDAL_TRACE=1` (Product → Scheme → Edit Scheme → Run → Arguments). Frames are printed to the Xcode console.

Things that can get in the way:

- **ScanSnap Home** running on another device keeps the scanner busy. Quit it.
- **A USB cable** makes the scanner refuse Wi‑Fi connections. Unplug it.
- **Another user selected** on the touchscreen: Scandal waits until you switch to it.
