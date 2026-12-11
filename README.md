# Charmera

An iOS app that imports photos and videos from the Kodak Charmera into the iPhone's Photos library, over a USB cable.

<p>
  <img src="screenshots/grid.png" width="260" alt="Grid of the card's photos and videos, grouped by day, with the photo and video filter and the Import button">
  <img src="screenshots/viewer.png" width="260" alt="A photo open full screen, with the date in the camera's stamp style">
  <img src="screenshots/dark.png" width="260" alt="The grid in dark mode, with an import in progress">
</p>

The screenshots use computer-generated test images, not photos from the camera.

## What it does

- Lists the photos and videos on the card, grouped by day, with a filter to show only photos or only videos.
- Imports everything that hasn't been imported yet into Photos, in one tap. Items already imported are marked and never imported twice. If you delete them from Photos, the menu can mark them as not imported again.
- Writes the capture date and the camera (KODAK CHARMERA) to each photo's EXIF without recompressing the image.
- Converts videos from AVI to `.mov` (HEVC with AAC audio), with the date and the camera written into the file.
- Opens photos and videos full screen, with zoom on photos.

Once imported, the photos and videos sit in the iPhone's library like any others. A backup app such as Google Photos uploads them with the right date.

## Why an app just for this

The Charmera connects as a plain USB drive, and its files have three quirks:

- **Photos sit loose in `DCIM/`**, without the `100XXXXX` subfolder that the camera file standard calls for. On a Mac, ImageCaptureCore recognizes the card as a camera but lists no files.
- **Photos have no EXIF.** The only date is the file's date on the card, and it doesn't travel with the photo through uploads and backups.
- **Videos are Motion JPEG AVI** with PCM audio. iOS can't read AVI and Photos doesn't accept it.

The app reads the card's folder directly, through the iOS folder picker, and fixes the other two on import.

### The camera, in numbers

| | |
|---|---|
| USB | Mass storage, Generalplus chip (`1b3f:8301`), USB 2.0 |
| Card | exFAT |
| Photos | 1440×1080 JPEG, at `DCIM/PICT0000.jpg`, `PICT0001.jpg`… |
| Videos | 1440×1080 Motion JPEG AVI at 30 fps, 16 kHz mono PCM audio, at `DCIM/MOVI0000.avi`… |

## How to use it

1. Plug the camera into the iPhone with a USB cable.
2. Open the app, tap **Choose Folder** and select the camera's card (the whole volume or the `DCIM` folder).
3. Tap **Import**.

The app saves the folder you chose. If it can't find it on the next connection, or after the card is formatted, it asks you to choose again.

Photos are imported with the date the camera recorded, so set the Charmera's clock before shooting.

## Building

You need Xcode 27 and an iPhone running iOS 26.5 or later.

1. Open `Charmera.xcodeproj`.
2. In the Charmera target, change the signing team and bundle identifier to your own.
3. Pick your iPhone and run.

The simulator can't see the camera. To test there, point the `CHARMERA_FOLDER` environment variable at a folder on the Mac laid out like the card.

## Code layout

- `Charmera/`: the screens (SwiftUI) and saving to Photos.
- `CharmeraKit/`: the card scan, the AVI reader, the video conversion and the EXIF writing. It's a Swift package and runs on the Mac.

To run the package tests:

```sh
cd CharmeraKit
swift test
```

## Disclaimer

A personal project, not affiliated with Kodak. Kodak and Charmera are trademarks of their respective owners.

## License

[MIT](LICENSE)
