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

MP4, M4V and MOV play natively. MKV, AVI and WebM are not supported by AVFoundation and show an error.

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

## Keyboard (with a hardware keyboard)

Space plays or pauses, the left and right arrows skip 10 seconds, and Escape closes the player.
