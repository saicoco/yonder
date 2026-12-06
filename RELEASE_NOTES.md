# Yonder 1.0.0

Yonder is a native macOS utility for browsing, filtering, and transferring
photos and videos from a connected iPhone.

## Highlights

- Browse iPhone photos and videos over USB with ImageCaptureCore.
- Filter by media type, file name, capture date, and file size.
- Select multiple files and copy them to any destination folder.
- Display transfer speed, transferred bytes, and remaining time.
- Resume interrupted transfers after stopping, disconnecting, or quitting.
- Skip destination files with the same name and size.
- Preserve original HEIC and HEVC media without on-device transcoding.
- Native SwiftUI interface with keyboard and VoiceOver support.

## Requirements

- macOS 15 or later
- Apple Silicon Mac
- A data-capable USB cable
- iPhone unlocked and trusted by the Mac

## Installation

1. Download `Yonder-1.0.0-arm64.dmg`.
2. Open the DMG.
3. Drag `Yonder.app` to the Applications folder.
4. On first launch, Control-click the app and choose **Open** if Gatekeeper
   warns that the app is from an unidentified developer.

## Signing

This build is ad-hoc signed but not notarized because it was produced without
an Apple Developer ID certificate. Verify the downloaded DMG with the included
SHA-256 file before opening it.

## Privacy

Yonder does not use analytics, does not contact a remote service, and does not
upload media. All processing stays on the Mac.
