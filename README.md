# Liquid Player

A minimal iPad video player for local files, written in SwiftUI for iPadOS 26 with Liquid Glass controls.

## Requirements

Xcode 26 or later on a Mac, and an iPad (or the iPad simulator) running iPadOS 26 or later.

## Run it

1. Open `LiquidPlayer.xcodeproj` in Xcode.
2. Select the **LiquidPlayer** target, open **Signing & Capabilities**, choose your Team, and change the bundle identifier if Xcode reports that it is unavailable.
3. Pick an iPad simulator or your connected iPad and press Run.

## Adding videos

Videos can be imported from the Files app or from Photos with the **+** button, dragged onto the library from another app in Split View, or copied in with Finder (select the iPad in Finder, open the Files tab, and drop videos onto Liquid Player). Imported files live in the app's Documents folder, which also appears in the Files app under On My iPad.

MP4, M4V and MOV play natively. MKV, AVI and WebM are not supported by AVFoundation. They are listed in the library and show "Can't Play This Video" when opened. iPadOS has no built-in type for `.mkv`, so `Info.plist` declares one (`org.matroska.mkv`, conforming to `public.movie`, under `UTImportedTypeDeclarations`). Without it, MKV files would not be listed and the Files picker would grey them out.

## Structure

| File | Role |
| --- | --- |
| `App/LiquidPlayerApp.swift` | App entry, audio session |
| `Library/VideoLibrary.swift` | File storage, import, delete, resume positions |
| `Library/LibraryView.swift` | Grid, search, import menu, empty state |
| `Library/VideoCard.swift` | Thumbnail card with glass duration badge |
| `Player/PlayerController.swift` | AVPlayer wrapper (time, rate, seeking) |
| `Player/PlayerView.swift` | Full screen player with glass controls |
| `Player/PlayerSurface.swift` | AVPlayerLayer host and AirPlay button |

## Tests

There are two test targets, both in the shared **LiquidPlayer** scheme:

- `LiquidPlayerTests` (Swift Testing, hosted in the app): `formatTime`, `VideoLibrary.uniqueDestination`, resume progress rules, `reload` and `ingest`.
- `LiquidPlayerUITests` (XCTest UI tests): empty state, seeded library and search, player transport and speed, resume, the unsupported-file error, and delete from the context menu.

Run them from the command line (replace `<UDID>` with an iPadOS 26+ iPad simulator from `xcrun simctl list devices available`):

```
xcodebuild -project LiquidPlayer.xcodeproj -scheme LiquidPlayer \
  -destination 'platform=iOS Simulator,id=<UDID>' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO test
```

The unit tests empty the app's Documents folder and its saved resume positions in the simulator they run on.

### DEBUG-only test hooks

`Support/DebugTestHooks.swift` is wrapped in `#if DEBUG`, and the two places that call it (`LiquidPlayerApp.init` and `PlayerView`'s `onAppear`) are too, so a Release build contains none of it and behaves exactly as before. The UI tests pass these launch arguments:

| Argument | Effect (DEBUG builds only) |
| --- | --- |
| `-UITestResetLibrary` | Deletes every file in Documents and clears saved resume positions before the library loads. |
| `-UITestSeedVideos` | If Documents is empty, adds three small generated H.264 videos (`Sample Alpha.mp4`, `Sample Beta.mov`, `Sample Gamma.mp4`) and two fake files (`Unsupported Clip.avi`, `Broken Clip.mkv`). The videos are generated once and cached in `Library/Caches/UITestSeed`, so the first seeded launch is slow. |
| `-UITestNoAutoplay` | The player opens paused at the resume position instead of starting playback. |

To check that Release is unaffected, build with `-configuration Release` and confirm that `strings` on the app binary finds no `UITest` text.

## Keyboard (with a hardware keyboard)

Space plays or pauses, the left and right arrows skip 10 seconds, and Escape closes the player.
