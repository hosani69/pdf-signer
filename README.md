# PDF Signer

A simple PDF viewer for **Windows** and **Android** that lets you sign documents.

## Download
- **Android:** [PDF-Signer.apk](https://github.com/hosani69/pdf-signer/raw/main/download/PDF-Signer.apk) (version 1.2.1). Open it on your phone and tap Install; allow installing from unknown sources if asked. Coming from version 1.1.0 or older? Uninstall the old app first: 1.2.0 is signed with a new key, so Android refuses to install it over the old one (re-draw or re-load your saved signatures afterwards).
- **Windows:** [PDF-Signer-Setup.exe](https://github.com/hosani69/pdf-signer/releases/latest/download/PDF-Signer-Setup.exe) (Windows 10 or 11, 64-bit). Run it and click through; no administrator rights are needed, and it adds PDF Signer to the Start menu and to "Open with" for PDF files. If Windows SmartScreen says "Windows protected your PC", click **More info → Run anyway** (the installer is not code-signed). No installer wanted? Use the [portable zip](https://github.com/hosani69/pdf-signer/releases/latest/download/PDF-Signer-Windows-portable.zip): unzip it anywhere and run `pdf_signer.exe`. A new release is published automatically each time `main` changes.

## What it does
- **Open PDF**: pick any PDF and scroll through its pages.
- **Zoom and scroll**: smooth pinch zoom (pages re-render sharply at any zoom), double-tap to zoom in and double-tap again to fit the width, the − / % / + buttons at the bottom left (tap the % to fit the width), Ctrl+scroll on Windows. Pan freely when zoomed in. Drag the page tab on the right edge to jump through long documents, or tap "Page 3 of 12" at the top to go to a page.
- **Password-protected PDFs and the password manager**: when you open a locked PDF, every saved password is tried automatically first (the one saved for that file, then the rest, most recently used first). You are only asked if none of them works; tick "Remember password on this device" and that password joins the list. In **⋮ → Password manager** you can add passwords by hand (for example a bank's statement password, with a name), show, rename or change them, and remove one (with Undo) or all. Passwords are stored encrypted (Android Keystore / Windows DPAPI). Signing and saving a protected PDF keeps its password.
- **Sign**: draw a new signature (finger, pen or mouse; black, blue or red ink), or pick one you saved before.
- **Load from image**: import an existing signature picture (PNG or JPG, a transparent PNG looks best).
- Saved signatures are kept on the device and listed every time you sign. Delete them from **My signatures**.
- **Place it**: after choosing a signature, tap the spot on the page. Drag to move, use the blue corner to resize, the red × to remove. You can add several signatures on any pages.
- **Save** or **Share**: choose a compression level first (Original, Compressed, Small file 150 DPI, Smallest file 100 DPI), then save a new `<original>_signed.pdf` or send it through the system share sheet (WhatsApp, email, Drive...). The original file is not changed.
- **Open from other apps**: on Android, PDF Signer appears in "Open with" and in the Share menu for PDFs. On Windows, double-clicking a PDF opens it once PDF Signer is the default app.
- **Images to PDF** (⋮ menu, or the start screen): pick one or more pictures (JPG, PNG, WEBP, GIF, BMP or TIFF), drag to reorder, choose A4 pages or "same as picture", and the new PDF opens ready to sign, save or share. Phone photos are turned upright automatically.
- **PDF to images** (⋮ menu): turn every page into a JPG or PNG at 150 or 300 DPI. Save them (Android: the gallery, in Pictures/PDF Signer; Windows: a folder you choose) or share them. Signatures you placed are included.
- **Set as default PDF viewer**: in the ⋮ menu. Opens the system Default apps settings (on Windows it registers the app for .pdf files first).

## Build it yourself
1. Install Flutter (stable, 3.50 or newer): https://docs.flutter.dev/get-started/install
2. In this folder run `flutter pub get`.
3. **Windows**: needs Visual Studio 2022 with the "Desktop development with C++" workload.
   Run `flutter build windows --release`. The app is in `build\windows\x64\runner\Release\` (run `pdf_signer.exe`; copy the whole folder to share it).
4. **Android**: needs Android Studio (Android SDK). Run `flutter build apk --release`.
   The installable file is `build/app/outputs/flutter-apk/app-release.apk`.
   To test on a phone right away: connect it with USB debugging on and run `flutter run`.

Or push this folder to a GitHub repository: the included workflow (`.github/workflows/build.yml`) builds the APK and the Windows app automatically and attaches them to the run. On `main` it also publishes the Windows installer and portable zip as a GitHub release (`v<version>`, from `pubspec.yaml`); other branches update a `preview` pre-release.

## Tech
Flutter, `pdfrx` (PDF viewer and rendering, PDFium), `flutter_secure_storage` (saved passwords), `image` (picture conversion), `syncfusion_flutter_pdf` (writing the signature into the PDF), `signature` (drawing pad), `file_picker`, `path_provider`.
Note: `syncfusion_flutter_pdf` is free under Syncfusion's Community License for individuals and small companies; check their terms before selling the app.

## Tests
- `flutter test` checks the start screen, stamping an image into a PDF, saved passwords, signing a protected PDF, and both image conversions.
- `integration_test/app_test.dart` runs the full flow on a desktop: open, zoom, scroll, draw, place, save, PDF to images, images to PDF, and opening a protected PDF with a remembered password.
