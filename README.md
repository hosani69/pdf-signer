# PDF Signer

A simple PDF viewer for **Windows** and **Android** that lets you sign documents.

## Download
- **Android:** [PDF-Signer.apk](https://github.com/hosani69/pdf-signer/raw/main/download/PDF-Signer.apk) (version 1.1.0). Open it on your phone and tap Install; allow installing from unknown sources if asked.
- **Windows:** built automatically on every push. Open the **Actions** tab, click the latest *Build apps* run, and download **pdf-signer-windows** (signed-in GitHub users only).

## What it does
- **Open PDF**: pick any PDF and scroll through its pages (pinch or Ctrl+scroll to zoom).
- **Sign**: draw a new signature (finger, pen or mouse; black, blue or red ink), or pick one you saved before.
- **Load from image**: import an existing signature picture (PNG or JPG, a transparent PNG looks best).
- Saved signatures are kept on the device and listed every time you sign. Delete them from **My signatures**.
- **Place it**: after choosing a signature, tap the spot on the page. Drag to move, use the blue corner to resize, the red × to remove. You can add several signatures on any pages.
- **Save** or **Share**: choose a compression level first (Original, Compressed, Small file 150 DPI, Smallest file 100 DPI), then save a new `<original>_signed.pdf` or send it through the system share sheet (WhatsApp, email, Drive...). The original file is not changed.
- **Open from other apps**: on Android, PDF Signer appears in "Open with" and in the Share menu for PDFs. On Windows, double-clicking a PDF opens it once PDF Signer is the default app.
- **Set as default PDF viewer**: in the ⋮ menu. Opens the system Default apps settings (on Windows it registers the app for .pdf files first).

## Build it yourself
1. Install Flutter (stable, 3.50 or newer): https://docs.flutter.dev/get-started/install
2. In this folder run `flutter pub get`.
3. **Windows**: needs Visual Studio 2022 with the "Desktop development with C++" workload.
   Run `flutter build windows --release`. The app is in `build\windows\x64\runner\Release\` (run `pdf_signer.exe`; copy the whole folder to share it).
4. **Android**: needs Android Studio (Android SDK). Run `flutter build apk --release`.
   The installable file is `build/app/outputs/flutter-apk/app-release.apk`.
   To test on a phone right away: connect it with USB debugging on and run `flutter run`.

Or push this folder to a GitHub repository: the included workflow (`.github/workflows/build.yml`) builds the APK and the Windows app automatically and attaches them to the run.

## Tech
Flutter, `pdfrx` (PDF rendering, PDFium), `syncfusion_flutter_pdf` (writing the signature into the PDF), `signature` (drawing pad), `file_picker`, `path_provider`.
Note: `syncfusion_flutter_pdf` is free under Syncfusion's Community License for individuals and small companies; check their terms before selling the app.

## Tests
- `flutter test` checks the start screen and stamping an image into a PDF.
- `integration_test/app_test.dart` runs the full flow on a desktop: open, draw, place, save.
