# Liquid Player

An iPhone and iPad video player for local files and network streams, written in SwiftUI for iOS 26 and iPadOS 26 with Liquid Glass controls. AVFoundation plays the formats the system supports and VLCKit (libVLC) plays the rest. Videos can be sent to a Chromecast or Google TV with Google Cast.

## Requirements

Xcode 26 or later on a Mac, and an iPhone or iPad (or a simulator) running iOS 26 or iPadOS 26 or later.

## Run it

1. Open `LiquidPlayer.xcodeproj` in Xcode.
2. Select the **LiquidPlayer** target, open **Signing & Capabilities**, choose your Team, and change the bundle identifier if Xcode reports that it is unavailable.
3. Pick an iPhone or iPad simulator, or your connected device, and press Run.

## Adding videos

Videos can be imported from the Files app or from Photos with the **+** button, dragged onto the library from another app (in Split View on iPad), or copied in with Finder (select the iPhone or iPad in Finder, open the Files tab, and drop videos onto Liquid Player). Imported files live in the app's Documents folder, which also appears in the Files app under On My iPhone or On My iPad.

## Folders

The library lists every video in Documents and in the folders under it, however deep, by name as Finder sorts them: numbers by their value ("Episode 2" before "Episode 10", "S01E09" before "S01E10"), upper and lower case alike, and a title before a longer one that starts with it ("Episode 1" before "Episode 1 Part 2"). Folders show first, also by name, as cards with the first frame of a video in them and how many videos they hold ("Season 1, 3 videos"); tapping one opens it, with its own folders and videos, and Back returns. Before, only the top level of Documents was read, so a folder copied in with Finder or the Files app was not shown at all.

- **Import Folder from Files** in the **+** menu copies a whole folder in, with its subfolders, the videos in it and the subtitle files beside them. Other files are left out (`.txt` and `.xml` count as subtitles only when named after a video), and a folder with no videos in it is not kept. Import from Files and Import from Photos, and dropped files, go into the folder on screen.
- **New Folder…** in the **+** menu makes a folder in the one on screen. A name cannot be empty, contain "/" or ":", start with ".", or be taken.
- Touching and holding a folder offers **Rename…** and **Delete** (which asks first, saying how many videos go with it). Touching and holding a video offers **Move to**, listing Videos (the top level) and every folder. A moved video takes its subtitle files with it, renamed to match if it had to be renamed to fit in.
- Search, at the top level or in a folder, looks through everything under it.
- Videos opened from inside a folder have that folder's videos as their playlist.

Saved positions are stored by the video's path inside Documents ("Season 1/Episode 1.mkv"), so two videos with the same name in different folders keep their own. A video at the top level has the same key as before (its name), so positions saved by earlier versions are kept. Renaming, moving or deleting a folder or a video moves or removes its positions too (`Library/VideoLibrary.swift`).

## On iPhone

The app is universal (`TARGETED_DEVICE_FAMILY = "1,2"`). On iPhone it turns to portrait and both landscapes, not upside down (`UISupportedInterfaceOrientations~iphone`). The library and the video page needed no changes: the grid falls to one column and the page's details to two by two. The player and the subtitle timing panel adapt to the width they have, not to the kind of device:

- **Top bar.** `PlayerView` adds up the width its buttons need (Close, the title, every menu, Cast and AirPlay). When that is more than the controls have, as on an iPhone in portrait, the bar takes two rows: Close, the title, Cast and AirPlay on the first; Playback Speed, Subtitles, Picture in Picture and **More** on the second. More holds Picture Size, Playback Order, Chapters, Quality, Audio and Screenshot as submenus, each subtitled with its current choice ("Picture Size, Fit, Original"). The volume and brightness readout, the toasts and the subtitles at the top move down to clear the second row.
- **Transport.** Under 556 points of width (348 without a playlist) the five buttons shrink from 60, 76 and 108 points to 44, 56 and 80, and sit closer together, with the glass container's spacing reduced so they stay separate shapes.
- **Margins.** Under 600 points the controls and the scrubber use narrower margins.
- **Subtitle timing.** Where a track's row of steps and Reset does not fit (an iPhone in portrait), Reset moves up beside the track's name and the steps narrow (`ViewThatFits`). Before, Reset was squeezed to nothing at the edge and could not be tapped.

`testPlayerControlsFitOnTheScreen` and `testPlayerControlsFitInLandscape` check that the controls are on the screen in both orientations, that More works where the bar has two rows, and that Pause and Close respond in landscape; `testSubtitleTimingMovesTheCues` checks that the timing panel is on the screen and that Reset has room. Simulator-tool taps did not reach the player's buttons in landscape on the iPhone simulator, as with its menus (see "Not done, and not verified"), so landscape was checked through these UI tests and through screenshots they took.

MP4, M4V, MOV and 3GP play with AVFoundation. MKV, AVI, WebM and other containers play with VLCKit (see below). A file neither engine can open shows "Can't Play This Video".

iPadOS has no built-in type for many of the containers VLCKit plays, so `Info.plist` declares them under `UTImportedTypeDeclarations`, each conforming to `public.movie`: MKV and MK3D, WebM, AVI and DivX, FLV and F4V, WMV, MPEG transport streams (TS, M2TS, MTS), Ogg video, RealMedia, VOB, M2V, MXF, WTV and DVR-MS, NSV, AMV and EVO. Without them those files would not be listed and the Files picker would grey them out. An imported declaration is ignored when iPadOS already declares that identifier, so each one has its own identifier rather than adding extensions to a system type. ASF is the exception: iPadOS declares it (`com.microsoft.advanced-systems-format`) but not as a movie, so `VideoFiles` lists it beside `public.movie`. The subtitle formats get declared types too, so the subtitle picker offers them.

`CFBundleDocumentTypes` lists Liquid Player as a viewer for movies, so other apps' share sheets and the Files app's Open In offer it. A video opened that way is copied into the library and played; one already in the library's folder plays where it is. Something that is not a video shows an error instead.

## Video page

Tapping a card opens the video's page instead of playing it. The video's first frame fills the page and fades into the page background towards the bottom (white, or black in Dark Mode). Over the faded part sit the file name; its length, format (the container, such as "MPEG-4 (MP4)" or "Matroska (MKV)"), video codec and size (such as "HEVC, 3840 × 2160") and file size, as captions and values straight on the page (in one row, or two by two where the row doesn't fit); and a wide Liquid Glass **Play** button. With Resume Where I Left Off, a started video's Play button is shaded grey from the left as far as it has been played (VoiceOver reads it as a percentage); with the other two resume settings it is not. Play starts the video by the resume setting, so Ask Each Time still asks first, and closing the player returns to the page. Until the first frame has loaded the page shows the card's frame; a file with no frame gets a plain grey wash.

The details come from the engine that would play the file (`VideoDetailsLoader`, like the card's `VideoMetadataLoader`): AVFoundation reads the exact first frame and the track's format, and VLCKit does the same for everything else. Codec names come from the track's four-character code; one not in the list is shown as VLCKit names it, or as the code itself. Playing from a card's context menu, or a video opened from another app, still starts playing straight away.

## Network streams

**+ > Open Network Stream…** plays an address instead of a file: an HLS playlist (`.m3u8`), a video file on the web, or an RTSP, RTMP, UDP, SRT, MMS, SMB, FTP or SFTP address. An address without a scheme is taken as https. `NetworkStream` (`Player/Streams.swift`) checks the address. http and https go to AVFoundation first (with VLCKit as the fallback) when the name ends in nothing, a native extension or `.m3u8`; every other scheme and extension goes to VLCKit.

- **Quality.** For an HLS stream played by AVFoundation, the player reads the multivariant playlist (`HLSPlaylist`) and, when it offers two or more picture heights, shows a Quality menu: Auto, or a height such as 720p with the best bit rate offered at that height. Choosing a height sets AVPlayer's `preferredMaximumResolution` and `preferredPeakBitRate`; AVPlayer then switches variants by itself. The menu's value says what is playing now ("Auto · 1080p"). VLCKit streams get no Quality menu.
- **Subtitles.** The stream's own subtitle and caption renditions (WebVTT, CEA-608) are listed in the Subtitles menu, and AVPlayer draws them. They do not follow the subtitle style or timing settings, and only one shows at a time. Subtitle files cannot be added to a stream.
- Streams are not added to the library and their position is not saved. A live stream has no length, so it cannot be scrubbed.
- Screenshots of an AVFoundation stream come from its decoded frames (`AVPlayerItemVideoOutput`), because the image generator reads only files. Seek previews are not available for streams.

## AirPlay and external displays

AVFoundation playback allows external playback: choosing an Apple TV in the AirPlay menu, or connecting a display with HDMI or USB-C, is meant to send the video itself to that screen (`allowsExternalPlayback`, `usesExternalPlaybackWhileExternalScreenIsActive`) while the iPad shows "Playing on Another Screen" in place of the picture. VLCKit has no separate external output, so for VLCKit playback the display shows what iPadOS mirrors from the iPad. Neither has been checked with real hardware; the simulator has no AirPlay receivers or external screens.

Library cards get their thumbnail and duration from the same engine that plays the file (`VideoMetadataLoader`): AVFoundation for the native containers, with VLCKit as the fallback if AVFoundation cannot read one, and VLCKit for the rest. The card frame is 3 s in, or 10% in for videos shorter than 30 s. VLCKit reads at most two files at a time, so a large library does not start dozens of libVLC decoders at once.

## Google Cast

The Cast button in the player's top bar, beside AirPlay, lists the Chromecasts and Google TVs on the network (Google's `GCKUICastButton` and device dialog). Choosing one sends the open video there, from the same position and at the same speed, and the iPad shows "Playing on <name>" in place of the picture. The player's own controls then drive the receiver: play and pause, the scrubber, skipping, speed (0.5× to 2× on the receiver), chapters and the playlist; the next video in the playlist is cast as well. Ending the session from the Cast button brings the video back to the iPad, paused where the receiver was. With a session already on, a video opened from the library goes straight to the receiver.

- **Receiver.** Google's Default Media Receiver, so no receiver app has to be registered. It is sent MP4, M4V and MOV files (H.264 or HEVC video with AAC audio) and WebM, and http and https streams, including HLS and DASH (`CastMedia`). MKV, AVI and the other containers only VLCKit plays, and RTSP, SMB and the other stream schemes, stay on the iPad with "Can't Cast This Video". A supported container holding codecs the receiver can't decode gets the receiver's error instead.
- **Videos stored on the iPad.** A receiver fetches the video itself and cannot read the iPad's files, so `CastMediaServer` serves the one being cast over the local network: plain HTTP with byte ranges (for seeking), read from the file 256 KB at a time, on a random port, from the iPad's Wi-Fi address. Only the video being cast and its subtitles are served, each under a random path, and only while casting: the server stops when casting ends or the player closes. The iPad and the receiver have to be on the same network, and iPadOS asks for Local Network access the first time the Cast button is tapped (`NSLocalNetworkUsageDescription`, with `_googlecast._tcp` in `NSBonjourServices`). Devices are not looked for before that tap.
- **Subtitles.** The main subtitle track, with its timing offset, is sent with the video as a WebVTT text track (`WebVTTWriter`: bold, italic and underline are kept) and the receiver draws it in its own style. The subtitle style settings and the second subtitle line are not applied on the TV. Choosing another track, or closing the timing panel after a change, sends the video again from the same position.
- **The Cast button** is Google's own, and Google hides it while casting isn't possible: with no Wi-Fi, and for some seconds after launch while it checks the network. The player then leaves no gap for it in the top bar (`CastButton` reports when Google shows or hides it). The first tap after installing shows Google's note on Local Network access; once it is dismissed, devices are looked for and later taps open Google's device list.
- **While casting** the menus that belong to the iPad's own picture are hidden: Picture Size, Quality, Audio and Video tracks, Screenshot, Picture in Picture and AirPlay. The iPad's engine stays open, paused, so the video can come back.

### Google Cast SDK dependency

The Google Cast iOS SDK comes from Google's Swift package, `https://github.com/googlecast/google-cast-ios-sdk`, pinned to exactly **4.8.6**, product `GoogleCastDynamic`; it brings in `gtm-session-fetcher` 3.5.0. Its `Package.swift` downloads the prebuilt `GoogleCast.xcframework` from dl.google.com and checks it against a SHA-256 checksum; like VLCKit it is kept in DerivedData (or `build/SourcePackages`), not in this repository. The framework adds about 18 MB to the app. The package repository is Apache 2.0 licensed; using the SDK is also subject to Google's Cast terms of service, so check them before shipping.

Google's package has a flaw: `GoogleCast.framework` already contains GTMSessionFetcher, and its `Package.swift` also links the `GTMSessionFetcher` package into the app, so at launch the Objective-C runtime warns that classes such as `GTMSessionFetcher` "are implemented in both" and that this "may cause spurious casting failures". Google's framework does not export its copy, so its own code calls its own copy; Liquid Player never uses GTMSessionFetcher itself. The static product (`GoogleCastStatic`) avoids the duplicate but needs Google's resource bundles added to the project by hand, so the dynamic one is used. Whether the duplicate affects casting has not been checked with a receiver.

Nothing here has been seen working with a real receiver. On the simulator, the Cast button showed in the top bar, the first tap showed Google's Local Network note, and later taps opened Google's device list, which said "No devices available": there was no Chromecast or Google TV to cast to, so no video was ever sent to one. The parts that can run without a receiver are covered by unit tests: which videos are sent and as what type, the WebVTT file, the file server (byte ranges, nothing outside what was published, nothing after stopping), and the hand-over between the iPad's engine and the receiver's against a fake engine.

## Settings

The gear button in the library opens Settings (`Settings/SettingsView.swift`, stored with `@AppStorage`):

- **Skip Back** and **Skip Forward**: 5, 10, 15, 30, 45, 60, 75 or 90 s each (default 10). The player's skip buttons show the length, and the arrow keys and the Lock Screen's skip commands use it.
- **Videos You Have Started**: Resume Where I Left Off (the default), Always Start from the Beginning, or Ask Each Time, which offers "Resume from m:ss" or "Start from the Beginning" when a started video is opened. Only Resume Where I Left Off shows how far a video was watched (the bar along the bottom of its card and "Resume at m:ss"); positions are saved whatever the choice, so switching back still finds your place and shows it again.

- **Play Next Video Automatically** (off by default): when a video ends, open the next one in the playlist.
- **Skip Intros Automatically** and **Skip Credits Automatically** (both off by default): see below.
- **Gestures** (all on by default): Swipe Sideways to Seek, Swipe Up or Down on the Left for Brightness, Swipe Up or Down on the Right for Volume, and Double-Tap the Sides to Skip. See below.
- **Audio**: Preferred Language (File's Default, Device Language, or one of 16 languages) and Spatialize Stereo (on by default). See below.
- **Subtitles**, **Show Subtitle Files Automatically** and **Subtitle Style**: see Subtitles below.

The resume position is saved when the player closes and also when the app goes to the background, so a video left in the background keeps its place if the system ends the app.

## Picture size and zoom

The player's Picture Size button (the aspect-ratio icon next to the speed) sets how the video fills the screen:

- **Scaling**: Fit shows the whole picture with black bars, Fill covers the screen and crops the edges, and Stretch fills the screen exactly, distorting the picture.
- **Aspect Ratio**: Original uses the video's own shape (including non-square pixels). 16:9, 4:3, 1.85:1, 2.39:1 and 1:1 force a shape, for files with wrong or missing aspect information. The forced shape is fitted inside the screen with Fit, or made to cover it with Fill. Stretch always takes the screen's shape, so the ratios are greyed out.
- **Pinch** zooms from 1× to 5× about the middle of the screen, and one finger pans the zoomed picture, which stops at the picture's edges. A pinch that ends near 1× snaps back. Reset Zoom appears in the menu while zoomed, and choosing a new scaling or ratio starts unzoomed.

Both engines support all of it. The geometry lives in `VideoFraming` and `VideoZoom` and is unit tested. The choices apply to the open video and reset when the player closes.

The speed and Picture Size menus are UIKit menu buttons laid over the glass labels (`ControlMenu`): SwiftUI's `Menu` does not report when it opens or closes, so the controls' 3 s auto-hide used to fade them, and the open menu with them, while a choice was being made. The controls now stay up while a menu is open and the timer restarts when it closes. A closed menu is never replaced while the player redraws: its items are built from the current state as it opens (`UIDeferredMenuElement.uncached`), and an open menu is replaced only when what it shows changes.

## Background playback

Playback keeps going with the app in the background, the screen locked, or another app in front, as for a podcast: the app declares the `audio` background mode, and the audio session is already `.playback`. AVPlayer pauses a video that draws into a layer once the app leaves the screen, so `AVFoundationEngine` takes the player off its layer on entering the background and puts it back on returning. libVLC keeps playing by itself. Checked on the simulator with both engines: a clip sent to the Home Screen for 11 to 12 s had moved on as far on return, and the picture was drawn again.

While a video is open it also appears on the Lock Screen, in Control Center and to headphones, cars and other remote controls (`NowPlayingSession`): title, length, position and speed, with play, pause, skip 10 s back and forward, and dragging the position. Only the published information and the seek clamping are unit tested: the simulator's Control Center draws no Now Playing card, so the Lock Screen controls have not been seen working yet.

## Picture in Picture

The Picture in Picture button (between Picture Size and AirPlay) moves the video into a floating window, and pressing it again brings it back. It appears once the engine says Picture in Picture can start. Going to the Home Screen while a video plays starts it by itself. Closing the player ends it.

- AVFoundation: `LayerPictureInPicture` wraps `AVPictureInPictureController` around the player layer. Because Picture in Picture draws from that layer, the background detach above is skipped while it shows.
- VLCKit: the view libVLC draws into (`VLCVideoView`) conforms to `VLCPictureInPictureDrawable`, so libVLC draws through a layer Picture in Picture can take over and hands back a controller to start and stop it. The window's play, pause and skip buttons drive libVLC directly.

### Subtitles in Picture in Picture

Picture in Picture shows the video layer alone, not the subtitles the player draws over it, so before this the window showed none. For AVFoundation videos (MP4, MOV, M4V), while the window shows and subtitles are on, they are drawn into the video's own frames instead:

- `PictureInPictureSubtitles` (`Subtitles/`) draws the subtitles of the next 20 seconds as pictures, each change once, with the same `SubtitleLayer` and style as the player and screenshots, at the video's own size and cut down to the text. It keeps them filled every second, with the timing panel's delays.
- `SubtitleCompositor` (`Player/Engine/`), a custom `AVVideoCompositing` on the item's video composition, copies each frame and draws the picture for its time over it with Core Graphics. It works on the CPU because an app in Picture in Picture is usually in the background, where it may not use the GPU. A frame with no subtitles goes through untouched.
- The composition goes on the item only after the window has finished opening, since one put on while it opens makes AVKit close it again, and only after a muted player of its own has shown a frame through it (`compositionPlays`). An item whose composition AVPlayer cannot run fails for good and stops playing; with the check, the worst case is the window without subtitles, as before. It comes off when the window closes. Videos that the file rotates are left without.

For VLCKit videos (MKV, AVI and the rest), libVLC's Picture in Picture shows frames it puts in a sample-buffer layer of its own, and while the window shows it blends the subtitles *it* draws into those frames (its `VLCSubpictureCompositor`). The player draws text subtitles itself, so for as long as the window shows, `VLCKitEngine.drawSubtitlesInPictureInPicture` has libVLC draw the ones showing instead: a track inside the file is selected in libVLC, and a subtitle file is added to it once as a playback slave, whose libVLC track is kept out of the track list (the player lists the file already). The first subtitles' delay applies, since libVLC has one for both. When the window closes, libVLC goes back to the tracks only it can draw. In the window they have libVLC's own look (white with an outline, its size from the Size setting) rather than the subtitle style settings. libVLC is created with `--secondary-sub-alignment=4`, so second subtitles go at the top instead of over the first; it chooses by its own track order which of the two is first, so in the window the two can be the other way round from the player (seen with a file beside the video first and a track inside it second).

Seen working on the iPad simulator: `Subtitled 20s.mkv` with a subtitle file beside it as the first subtitles and its English track as the second, both drawn in the Picture in Picture window on the Home Screen, changing with the video.

**Not seen working:** the simulator runs no video composition through AVPlayer at all (Apple's own `videoComposition(withPropertiesOf:)` on an Apple movie fails there with -11800 / -12784), so subtitles in the window could only be checked in parts: the compositor's frames, through an image generator, have the subtitles in them at the right times; the check turns the composition down in the simulator, and the window then stays open and plays as before. Seeing them in the window needs a device.

Checked on the simulator with both engines: started from the button and by going Home, still playing on the Home Screen, and stopped from the button with the picture back in the player. The system window's own restore button did not respond to simulated taps, so restoring from it has not been checked.

## Playlist, repeat and shuffle

Opening a video makes the videos beside it (the library's order, or the search results if you searched) its playlist; a video opened from its page gets the other videos in its folder. With more than one video the player shows **Previous Video** and **Next Video** around the skip buttons (also Command-Left and Command-Right, and the Lock Screen's track buttons). Previous in the first 3 seconds opens the previous video; later it goes back to the start of this one.

The **Playback Order** menu in the top bar has Repeat Off, All or One, Shuffle, and Play Next Automatically; all three are remembered. When a video ends:

- Repeat One plays it again.
- Play Next Automatically or Repeat All opens the next video; Repeat All goes round from the last to the first.
- Otherwise the player stops at the end.

Shuffle keeps the current video and plays the rest in a random order; turning it off goes back to the library order from the same video. Changing video saves the old one's place, opens the new one at its saved place when the resume setting is Resume Where I Left Off (from the start otherwise), and keeps the playback speed. The playlist logic is `Player/PlaybackQueue.swift`.

## Chapters, intros and credits

A file with chapters (an MP4 or MOV chapter track, read by AVFoundation; MKV and the other libVLC formats, read by libVLC once the file is playing) gets a **Chapters** menu in the top bar. It lists each chapter with its start time, ticks the one playing, and jumps to the one chosen.

A chapter whose name marks it as an intro (Intro, Introduction, Opening, OP, Recap, Previously, Prologue) or as end credits (Credits, Ending, ED, Outro, Epilogue, Closing) gets a **Skip Intro** or **Skip Credits** button at the bottom right while it plays, whether or not the other controls are showing (the S key does the same). Skipping credits that run to the end counts as the video ending, so Repeat and Play Next carry on as usual. With the Settings for automatic skipping on, each intro or credits segment is skipped as it starts, once: going back into it plays it.

There is no detection from the picture or the sound, so a file without chapters, or with chapters named otherwise, gets no skip button. The rules are in `Player/Chapters.swift`.

## Playback engines

`PlayerController` keeps the player's rules (resume position, restart at the end, skip limits, scrubbing) and drives a `PlaybackEngine`:

- `AVFoundationEngine` (AVPlayer) for `.mp4`, `.m4v`, `.mov`, `.3gp` and `.3g2`. This keeps hardware decoding, HDR and AirPlay video for the formats iPadOS supports.
- `VLCKitEngine` (libVLC) for every other extension, and as the fallback when AVFoundation cannot play one of the native containers. AVFoundation's own answer (`isPlayable`) looks only at the container and codec names, so for a local file `NativeDecoding` also checks what it really plays, and the file goes to VLCKit when:
  - AVFoundation cannot open it at all ("Cannot Open", -11829): often an MKV or AVI file named `.mp4`;
  - its first video frames do not decode on the device (decoded with `AVAssetReader`, a few milliseconds): MPEG-4 Part 2 video (Xvid, DivX, shown as "MPEG-4 Visual"), whose decoder fails at once, and H.264 in 10-bit or 4:4:4, which played sound over a black picture;
  - the file declares sound tracks (read from its `moov` box by `MP4Boxes`) and AVFoundation lists none, as with DTS or MP3 in MP4, which played silent.
  
  `scripts/make-codec-clips.sh` makes a clip of each kind with ffmpeg (into the ignored `TestMedia/MP4 Codecs`), and an opt-in test plays each in the app's player (see Tests).
- For network streams, http and https addresses with no extension, a native one or `.m3u8` go to AVFoundation (VLCKit as the fallback); everything else goes to VLCKit, which plays them without reading them first (its parser reads only local files).

`PlaybackRouting` makes that choice. When the fallback takes over, the player view swaps in the new engine's video view.

libVLC opens its video output at the size its view has when playback starts. A view that gets its size a few milliseconds after that is never noticed: libVLC goes on drawing the video small in the top-left corner (160 × 90 in an 800 × 450 view in the test), and resizing the view afterwards only makes it smaller. The swap above lays out the new view just about when VLCKit starts, so this showed up now and then with MP4s that fall back to it. So `VLCKitEngine.play()` starts the first time only once its view is in a window with a size that has held for 50 ms (half a second at most, for no view on screen).

When another app takes the sound (a call, music) and later gives it back, libVLC plays the video on without sound until the next pause and play: its audio output (`avsamplebuffer`) starts its renderer again only when told to unpause. So once libVLC plays again after an interruption, the engine pauses and plays once.

### VLCKit dependency

VLCKit comes from VideoLAN's own Swift package, `https://code.videolan.org/videolan/VLCKit.git`, pinned to exactly **4.0.0-a27**. That is a 4.0 **alpha**, chosen over the stable 3.x line because 4.x has the newer track API, Picture in Picture and dual subtitles. Its `Package.swift` downloads a prebuilt `VLCKit.xcframework` (about 946 MB zipped, 2.8 GB unpacked, every Apple platform) from download.videolan.org and checks it against a SHA-256 checksum. Xcode keeps it in DerivedData (or `build/SourcePackages` with the command line below), never in this repository. The first build after cloning resolves it, which takes a while. `Package.resolved` is committed so everyone gets the same revision.

VLCKit is a dynamic framework of about 47 MB per device architecture, so it makes the app that much larger. It is licensed under the **LGPL 2.1** (libVLC's plugins are LGPL or GPL), which has obligations if the app is distributed. Check them before shipping, in particular for the App Store.

Known differences from the AVFoundation engine:

- AirPlay video is not wired up yet.
- When a file ends, libVLC clears the picture instead of keeping the last frame.
- libVLC cannot draw a new position while paused, so a seek while paused steps one frame forward to show it.
- The media parser's time-out is documented in milliseconds but applied in microseconds (measured: 81 parses with "time-outs" of 500 to 50,000 took 0.23 s in all, and the shorter ones still timed out). `VLCParseRequest.libVLCTimeout` converts a `Duration` with that unit. Check it again after upgrading VLCKit: if the unit is fixed, the time-outs become 1000 times longer.
- libVLC's thumbnailer does not keep the aspect ratio by itself, so the card's height is worked out from the video track's size and pixel shape.
- libVLC has no stretch mode, so Stretch and forced ratios tell it the picture has the shape of the view it draws in. That shape comes from the player's layout, not the view's bounds: SwiftUI updates the view before resizing it, and libVLC, given the old shape and then the new one while paused, kept the first. A new shape only applies from the next decoded frame, so changing it while paused steps one frame forward, as a seek does.

## Seek previews and gestures

A drag that starts anywhere on the seek bar seeks: on the thumb, on the track, or on the time labels. The video moves by the part of the track the finger crosses, so the thumb stays under a finger that started on it, and a drag that starts elsewhere does not jump first (`SeekBarDrag` in `Player/SwipeControl.swift`). The slider by itself follows only drags that start on its thumb, and any other drag on the bar went on to the player's zoom transition, which took it as a swipe to close the player.

While the slider is being dragged, a bubble above its thumb shows the frame at that point and its time. Frames come from a second reader of the file, so playback is not disturbed: AVFoundation's image generator (within a second of the point, which is much faster than an exact frame) or libVLC's thumbnailer. Requests are coalesced, one at a time and then the latest, rounded to the second (`Player/SeekPreview.swift`).

On the unzoomed video (a zoomed one pans instead), one finger:

- **Swipe sideways** to seek, showing the same preview and how far the swipe has moved. The whole width of the screen is 90 s, or the whole video if it is shorter.
- **Swipe up or down on the left half** to set the screen brightness, and **on the right half** the volume. Two thirds of the screen's height covers the whole range.
- **Double-tap the left or right third** to skip back or forward by the Skip lengths, or the middle to play or pause.

A swipe's direction is decided once, after 16 points of movement, and kept until the finger lifts; a pinch that starts during a swipe undoes it (`Player/SwipeControl.swift`). Each gesture can be turned off in Settings, and with Double-Tap off a single tap shows or hides the controls without waiting for a second one.

iOS lets apps set the volume only through the slider of an `MPVolumeView`, so the player keeps a nearly invisible one while the volume swipe is on. While it is there iOS does not show its own volume indicator, so the player shows its own for the volume buttons too (`Player/GestureFeedback.swift`).

## Audio and video tracks

When a video has audio tracks, the speaker button in the player lists them by language (and by the file's title for the track, when it has one), with their channels and codec, such as "5.1 · Dolby Digital"; choosing one switches to it while the video plays. A file with more than one video track lists those too (`Player/MediaTracks.swift`).

- **AVFoundation** (MP4, MOV, M4V): alternate audio tracks, as multi-language files group them, are switched through the media selection group; other tracks are switched on and off directly. Some tools write a file's audio tracks without grouping them and mark every one enabled, and AVPlayer then plays them all at once, mixed. For those the player keeps only one on as the video opens (the first the file enables), turning the others off as AVPlayer loads them, so one track plays and one is ticked in the menu.
- **libVLC** (MKV and the rest): the track libVLC reports is selected exclusively. libVLC finds tracks while it plays, so the menu fills in a moment after a video starts. For AAC in an MP4 that falls back to libVLC, libVLC reports the channel count the container declares, which is 2 even for 5.1 (measured with VLCKit 4.0.0-a27), so the menu can say Stereo for a 5.1 track there; in MKV the count is right.

**Preferred Language** in Settings chooses the audio track when a video opens: the first track in that language, or for Device Language the first of the device's preferred languages that a track has. Languages are matched whatever form the file stores them in: ISO 639-1 and 639-2 codes (including the bibliographic ones such as "ger" and "fre"), BCP 47 tags such as "en-US", or a language name. With no match, or File's Default, the file's own default track plays. The choice is made once per video, so a track picked from the menu stays.

Multichannel audio (5.1, 7.1) is passed to outputs that take it, and spatialized with Spatial Audio headphones. **Spatialize Stereo** also spatializes mono and stereo in AVFoundation videos; libVLC leaves stereo as it is. Neither the channel output nor Spatial Audio can be heard in the simulator.

## Subtitles

The Subtitles button (the speech bubble in the top bar) lists every subtitle track: the ones inside the file, and subtitle files in the same folder that go with it (below). Each is named by language, with its format and "File" for one beside the video. **Second Subtitles** shows a second track at the same time, by default above the video, for two languages at once. **Adjust Timing…** moves each of the two later or earlier, independently, by 0.1 or 0.5 s steps, and **Add Subtitle File…** copies one in from Files next to the video, so it is found again next time.

### Subtitle files found by themselves

When a video opens, the app looks in its folder for subtitle files that go with it, in this order, and stops at the first rule that finds any (`SubtitleFiles.sidecars` in `Subtitles/SubtitleTrack.swift`):

1. Files with the video's name, with or without a language and "forced" (`Movie.srt`, `Movie.en.srt`, `Movie.forced.eng.ass`).
2. Files with the same episode number in their name (`S01E02` or `1x02`), so `Show.S01E02.1080p.mkv` finds `Show S01E02 English.ass`.
3. If the video is the only one in its folder, every subtitle file there.

Rules 2 and 3 leave out `.txt` and `.xml`, which are too often notes or other files. A file not named after the video is named in the menu by its last part if that is a language (`Show S01E02.ja.ass` is Japanese), else by its file name.

With **Show Subtitle Files Automatically** on (the default), one of these files is shown as soon as the video opens, with no menu to visit: one in the device's language if there is one, else the first. When a Language is set under Subtitles, that choice comes first; a file still shows by itself when nothing matched and its name gives no language (a file named as another language is taken to be one you did not ask for). Tracks inside the video are only ever shown by the Language setting. Turn the setting off to have subtitles show only by Language or from the menu.

### Subtitle settings

Settings has **Subtitles** (Language, Off by default, or Device Language, or one of 16 languages; a Second Language; and Show Subtitle Files Automatically) and **Subtitle Style** (Font, Size, Color, Background, Shadow, Position from the bottom, where the second subtitles go, and Override File Styles), with a live preview. The languages are matched as audio languages are (above), once per video, so a track chosen from the menu stays.

Formats:

| Where | Formats | Drawn by |
| --- | --- | --- |
| Files beside the video | SRT, WebVTT, ASS, SSA, MicroDVD (`.sub`, `.txt`), SubViewer (`.sub`), MPL2, SAMI (`.smi`), TMPlayer (`.tmp`, `.txt`), Timed Text (TTML, DFXP, `.xml`). `.txt` is told apart by its content, and text is read as UTF-8 or UTF-16, or else in the common Western, Central European, Cyrillic, Japanese, Chinese and Korean encodings. | the app |
| Inside MP4, MOV, M4V | 3GPP Timed Text (tx3g) and WebVTT tracks, read with AVAssetReader | the app |
| Inside MKV, WebM | SubRip, ASS, SSA and WebVTT tracks, read by the app's own Matroska reader (zlib and header-stripped blocks included) | the app |
| Files beside the video | PGS (`.sup`), VobSub (`.idx` with `.sub`), handed to libVLC (VLC videos only) | libVLC |
| Inside other files | PGS, VobSub (DVD), DVB, XSUB and other picture formats, and text in containers the app does not read | libVLC |

The app draws the subtitles it reads itself (`Subtitles/SubtitleStyle.swift`), so these get every style setting, dual subtitles, independent timing and screenshots. A file's own styling is kept: italic, bold and underline, colour, and top or bottom placement from ASS styles and override tags, WebVTT `line:` settings and Timed Text style records. Override File Styles replaces all but italics with the chosen style. AVPlayer's own subtitle drawing is turned off. libVLC's is turned off whenever the app has the track's cues.

Tracks libVLC draws itself follow only the Size and the timing. Known limits there, all with VLCKit 4.0.0-a27:

- libVLC logs "no matching alpha blending routine (chroma: YUVA -> CVPN)" for hardware-decoded video, and its subtitles were not seen drawn on it in the simulator. This is why MKV text tracks are drawn by the app. **Picture-based subtitles (PGS, VobSub, DVB, XSUB) have not been seen on screen**: there was no sample file to check with, and they may not show on hardware-decoded video.
- libVLC draws at the bottom of its view, under the player's scrubber while the controls show, and has no margin setting.
- Its frame snapshots leave out what it draws, so a screenshot with subtitles has only the app-drawn ones.
- libVLC turns a file's default track on by itself whenever it opens the file (again when played after the end), so the player reapplies its own choice each time.

The Matroska reader goes through the whole file once when a track is chosen (it is memory-mapped, and skips clusters that hold no subtitles only when it can), so choosing a track in a large MKV can take a moment.

## Screenshots

The camera button takes a **Screenshot**, or a **Screenshot with Subtitles** drawn on it in the current style, of the frame on screen at the video's own size (`Player/Screenshot.swift`), and adds it to Photos. The first one asks for permission to add to Photos. AVFoundation reads the exact frame at the current time with an image generator; libVLC takes a snapshot of its output. A toast says when it is saved, or why it was not.

## App icon

`Assets.xcassets/AppIcon.appiconset/AppIcon.png` is a single 1024 × 1024 opaque PNG (iPadOS rounds the corners and makes the smaller sizes). It was cut from a 1536 × 1024 mock-up of the icon: the square inside the rounded tile (760 px, so neither the tile's rim nor the background around it shows), with its soft background extended 40 px on each side so the X keeps the proportion it has in the mock-up, then scaled up to 1024. The mock-up was small, so the icon is slightly soft at full size; a larger original would make a sharper one. There are no separate dark or tinted versions: iPadOS makes those from this one.

## App Store

What is ready for submission:

- **Privacy manifest.** `LiquidPlayer/PrivacyInfo.xcprivacy` covers the app's own code: no tracking, no data collected. It names two APIs with required reasons: UserDefaults (CA92.1, the settings and saved positions) and file timestamps (C617.1 and DDA9.1, the creation dates the library sorts by and shows on each card). The Google Cast SDK comes with its own manifest, which declares Device ID, Diagnostics and Product Interaction as collected, not linked to the user and not used for tracking. App Store Connect's App Privacy answers have to include those.
- **Export compliance.** `Info.plist` sets `ITSAppUsesNonExemptEncryption` to `NO`. The app has no encryption of its own; HTTPS streams use standard TLS (the system's, or the one built into libVLC), which Apple's export rules treat as exempt. With the key set, App Store Connect doesn't ask about encryption on each upload. Whether that answer fits is the account holder's call.
- **Release build.** A Release archive builds and signs with the WE-Sensing team (57 MB: VLCKit about 45 MB, Google Cast about 10 MB). The DEBUG-only test hooks are not in it, and the archive carries the privacy manifest and the encryption key.
- **Screenshots.** Three 13-inch iPad screenshots, 2752 × 2064 landscape, and three 6.9-inch iPhone screenshots, 1320 × 2868 portrait, all opaque PNG (App Store Connect refuses screenshots with an alpha channel): the library, a video page with its played shade, and the player paused with its controls showing. They are in `AppStore/Screenshots/iPad/` and `AppStore/Screenshots/iPhone/`, which git ignores like the other media. They were taken on the iPad Pro 13-inch (M5) and iPhone 18 Pro Max simulators with the status bar set to 9:41, full battery and full Wi-Fi (`xcrun simctl status_bar … override`). The videos in them are original clips generated with ffmpeg (gradients, a Mandelbrot zoom, Game of Life and similar), so they show nobody else's content.

In App Store Connect the app record for `com.wesensing.liquidplayer` exists and build 1 (iPad only) was uploaded and tried through TestFlight. The listing text, keywords and review notes are in `AppStore/Listing.md`, and the privacy policy is `AppStore/PrivacyPolicy.md`. Build 2 adds iPhone, so the version page needs the iPhone screenshots as well; once a version with iPhone support is released, later versions cannot drop it.

Open questions before shipping: the licences of VLCKit (LGPL 2.1, with some GPL plugins) and the Google Cast terms (see their sections above), and Cast has never been tried with a real receiver.

## Structure

| File | Role |
| --- | --- |
| `App/LiquidPlayerApp.swift` | App entry, audio session |
| `Library/VideoLibrary.swift` | File storage and folders, import (files, folders, Photos), move, rename, delete, resume positions |
| `Library/LibraryView.swift` | Grid, folders, search, import menu, Move to, empty state |
| `Library/FolderCard.swift` | A folder's card: a video's frame, the name and how many videos |
| `Library/VideoItem.swift` | A library video or a stream, and the file types the library lists |
| `Library/VideoCard.swift` | Thumbnail card with glass duration badge |
| `Library/VideoMetadata.swift` | Card thumbnail and duration from AVFoundation or VLCKit |
| `Library/VideoDetailView.swift` | A video's page: first frame as the background, file name, length, format, Play shaded as far as played |
| `Library/VideoDetails.swift` | The page's details from AVFoundation or VLCKit, codec and container names, the played percentage |
| `Player/PlayerController.swift` | Player state and rules (resume, skip, scrubbing, fallback) |
| `Player/PlayerView.swift` | Full screen player with glass controls, pinch zoom and pan |
| `Player/VideoFraming.swift` | Scaling, forced aspect ratio and zoom geometry |
| `Player/PlaybackQueue.swift` | The playlist: Previous and Next, Repeat, Shuffle and what happens at the end |
| `Player/Chapters.swift` | Chapters, and the intros and credits found from their names |
| `Player/SeekPreview.swift` | Coalesced requests for the seek preview frame |
| `Player/SwipeControl.swift` | What a swipe or a drag on the seek bar controls, and how far it moves |
| `Player/GestureFeedback.swift` | The gesture indicator, screen brightness and system volume |
| `Player/ControlMenu.swift` | UIKit menu button that reports opening and closing, builds its items as it opens, and keeps an open menu still while the player redraws |
| `Player/Streams.swift` | Network stream addresses, HLS multivariant playlists and the Quality choices |
| `Player/MediaTracks.swift` | Audio and video tracks, their titles, and matching languages |
| `Player/Screenshot.swift` | Draws subtitles onto a frame and adds it to Photos |
| `Subtitles/SubtitleCue.swift` | A cue: its time, styled text runs and placement |
| `Subtitles/SubtitleParser.swift` | Reads subtitle files: format detection, text encodings, every text format but Timed Text |
| `Subtitles/TTMLReader.swift` | Reads Timed Text (TTML, DFXP) |
| `Subtitles/EmbeddedSubtitleReader.swift` | Reads Timed Text and WebVTT tracks inside MP4 and MOV |
| `Subtitles/MatroskaSubtitleReader.swift` | Reads SubRip, ASS, SSA and WebVTT tracks inside MKV and WebM |
| `Subtitles/SubtitleTrack.swift` | Subtitle tracks, and finding and naming subtitle files beside a video |
| `Subtitles/SubtitleController.swift` | The two subtitle slots: choosing tracks, preferred languages, timing, the cues showing now |
| `Subtitles/SubtitleStyle.swift` | The style settings and the view that draws subtitles |
| `Subtitles/SubtitleTimingPanel.swift` | The Adjust Timing panel |
| `Settings/PlayerSettings.swift` | Setting keys, skip lengths, resume behaviour and the start decision |
| `Settings/SettingsView.swift` | The Settings screen |
| `Player/NowPlayingSession.swift` | Lock Screen and Control Center information and remote commands |
| `Player/PlayerSurface.swift` | Hosts the engine's video view; AirPlay button |
| `Player/Engine/PlaybackEngine.swift` | The engine protocol and its events |
| `Player/Engine/PlaybackRouting.swift` | Chooses the engine (and fallback) for a file |
| `Player/Engine/AVFoundationEngine.swift` | AVPlayer engine |
| `Player/Engine/VLCKitEngine.swift` | libVLC engine |
| `Player/Engine/LayerPictureInPicture.swift` | Picture in Picture for the AVPlayer layer |
| `Player/Engine/NativeDecoding.swift` | Whether AVFoundation really plays a local MP4 or MOV, and an MP4 box reader |
| `Player/Engine/SubtitleCompositor.swift` | Draws subtitles into video frames for Picture in Picture |
| `Subtitles/PictureInPictureSubtitles.swift` | The subtitle pictures for the next stretch of video, for Picture in Picture |
| `Player/Engine/VLCVideoView.swift` | libVLC's video view, with Picture in Picture |
| `Player/Engine/VLCRequests.swift` | async wrappers for libVLC's parser and thumbnailer |
| `Cast/CastSessions.swift` | The Google Cast setup and session, and the Cast button |
| `Cast/CastEngine.swift` | Plays the video on the Cast receiver through Google's remote media client |
| `Cast/CastMedia.swift` | What a receiver is sent and as what type; subtitles written as WebVTT |
| `Cast/CastMediaServer.swift` | Serves a video on the iPad, and its subtitles, to the receiver over HTTP |

## Tests

There are two test targets, both in the shared **LiquidPlayer** scheme:

- `LiquidPlayerTests` (Swift Testing, hosted in the app): `formatTime`, `VideoLibrary.uniqueDestination`, resume progress rules, `reload` and `ingest`; folders (listing them and the videos in them, in name and number order, positions kept by path, making, renaming and deleting folders, moving a video with its subtitle files and position, importing a folder with its subtitles, importing into the folder on screen, opening a video in a folder from another app); `PlayerController` against a fake engine (resume window, restart at the end, skip clamping, scrubbing, the fallback engine); `PlaybackRouting`; `VLCKitEngine` running real libVLC on short H.264 clips generated during the test (duration, progress, resume before play, seeking, the end, playing again after the end, and rejecting a file that is not media); `VideoMetadataLoader` reading a card's duration and frame through AVFoundation and through VLCKit (including an MP4 renamed `.mkv`, the thumbnail's shape, a file that is not video, and the two-at-a-time limit); the video page's details (the played percentage, container and codec names, both byte orders of a four-character code, and both engines reading a generated clip's first frame, length, codec and size); which resume setting shows a saved position; `VideoFraming` and `VideoZoom` (view size for each scaling and ratio in both orientations, zoom limits, and how far a zoomed picture can pan); how each engine is told to draw Fit, Fill and Stretch; and `PlaybackQueue` (moving through the playlist, wrapping with Repeat All, a seeded shuffle, and the end-of-video choice); chapters and intro and credit segments (finding them from names, the current chapter, skipping, automatic skipping once, credits that finish the video), AVFoundation reading the chapter track of a generated MP4; the seek preview's request coalescing, and preview frames from both engines; how swipes are decided and how far they move; when an open control menu is replaced; track titles, channel names and language matching, applying the preferred language once per video; and both engines reading and switching audio tracks in generated files (English stereo and Japanese 5.1 AAC in MP4 and MKV, ALAC in MOV, 7.1, and two ungrouped stereo tracks in an MP4 of which only one plays); subtitles in Picture in Picture (the pictures for the next stretch and their timing, the compositor drawing them into a generated clip's frames, the engine using the composition only where AVPlayer runs it, the player handing the subtitles showing to the engine, and libVLC drawing a file and a track inside the file for the window and giving them back); libVLC filling a view sized just after playback starts, and the sound restarted after an interruption only when it should; MP4s AVFoundation cannot play going to VLCKit (a file it cannot open, a video whose frames do not decode, sound tracks counted from the file); every subtitle file format (styles, placement, encodings, format detection, sidecar names, finding files by episode number or as the only video in a folder, naming loose files); the subtitle controller (preferred and second languages, a file beside the video showing by itself and giving way to the preferred language, timing, which cues show, tracks libVLC draws); both engines listing and reading Timed Text tracks in a generated MP4, libVLC keeping the chosen track after the file ends and scaling its text; and MKV subtitle tracks written byte by byte (SubRip, ASS styles, compressed blocks, clusters of unknown size, picture tracks); stream addresses, titles and routing, HLS playlist reading and the Quality choices; every declared video and subtitle file type, and the document types; opening a video from another app (copied in, or played where it is); and both engines playing a local HLS stream (`DebugHLSServer`), AVFoundation limiting it to 180p and taking a screenshot from its frames; and casting: the types sent to a receiver, the WebVTT file, `CastMediaServer` serving a file with byte ranges and nothing else, and the hand-over to the receiver's engine and back.
- `LiquidPlayerUITests` (XCTest UI tests): empty state, seeded library and search, the video page (its details, Play, and the played percentage only with Resume Where I Left Off), player transport and speed, picture size and pinch zoom, resume, the skip-length and resume settings (including the card hiding its saved position with the other two), Previous and Next through the library, Play Next and Repeat One at the end of a video, the Chapters menu with Skip Intro and Skip Credits, automatic intro skipping, swiping to seek and double-tapping to skip (and both turned off), the Audio menu and the Preferred Language setting, the Subtitles menu with a second language, subtitle timing, saving a screenshot to Photos, opening a network stream (a bad address, then a local HLS stream with the Quality menu), the Cast button opening Google's device list (with Google's Local Network note on the first tap after installing) and closing it without casting, the unsupported-file error, delete from the context menu, a folder opening and its subtitle file showing by itself, making a folder, moving a video into it, renaming and deleting it, and the player's controls fitting on the screen in portrait and landscape, with More where the top bar takes two rows.

Run them from the command line (replace `<UDID>` with an iOS 26+ iPhone or iPadOS 26+ iPad simulator from `xcrun simctl list devices available`):

```
xcodebuild -project LiquidPlayer.xcodeproj -scheme LiquidPlayer \
  -destination 'platform=iOS Simulator,id=<UDID>' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO test
```

The unit tests empty the app's Documents folder and its saved resume positions in the simulator they run on.

One test needs clips ffmpeg makes and is skipped without them: run `scripts/make-codec-clips.sh`, then add `TEST_RUNNER_LIQUID_CODEC_CLIPS="$PWD/TestMedia/MP4 Codecs"` in front of the command above. It plays fifteen MP4s (H.264 with AAC, AC-3, FLAC or Opus, and HEVC, in AVFoundation; MPEG-4 Part 2, Xvid with MP3, H.264 10-bit and 4:4:4, H.264 with DTS, MKV and AVI named `.mp4`, HEVC tagged `hev1`, VP9 and AV1, in VLCKit) and checks each plays for a second in the engine it should.

On an iPhone, the UI tests that use a top-bar menu through its own button (Picture Size, Playback Order, Chapters, Quality, Audio, Screenshot, and the Cast test, which looks for Picture Size) turn the simulator to landscape first, where the bar has one row (`useOneRowTopBar`); on an iPad they run as they are. One unit test, `backgroundKeepsTheLayerWhilePictureInPictureShows`, runs only where `AVPictureInPictureController.isPictureInPictureSupported()`: the iPad simulator, not the iPhone simulator. The suite was run on the iPad Pro 13-inch (M5) and iPhone 18 Pro Max simulators.

### DEBUG-only test hooks

`Support/DebugTestHooks.swift` and `Support/DebugHLSServer.swift` are wrapped in `#if DEBUG`, and the two places that call it (`LiquidPlayerApp.init` and `PlayerView`'s `onAppear`) are too, so a Release build contains none of it and behaves exactly as before. The UI tests pass these launch arguments:

| Argument | Effect (DEBUG builds only) |
| --- | --- |
| `-UITestResetLibrary` | Deletes every file in Documents and clears saved resume positions and settings before the library loads. |
| `-UITestSeedVideos` | If Documents is empty, adds three small generated H.264 videos (`Sample Alpha.mp4`, `Sample Beta.mov`, `Sample Gamma.mp4`) and two fake files (`Unsupported Clip.avi`, `Broken Clip.mkv`). Sample Alpha has four chapters: Intro (0:00), Part One (0:10), Part Two (0:30) and End Credits (0:50). Sample Gamma has two audio tracks, English stereo (the default) and Japanese 5.1, two Timed Text subtitle tracks (English and French, a cue every 10 s) and a Spanish subtitle file beside it, `Sample Gamma.es.srt`. The videos are generated once and cached in `Library/Caches/UITestSeed-4`, so the first seeded launch is slow. |
| `-UITestSeedFolder` | With `-UITestSeedVideos`, also adds a folder `Season 1` holding `Episode 1.mp4` (a copy of Sample Alpha) and `Episode 1.ass`, whose one cue, "Folder subtitle", runs from 0:00 to 1:00. |
| `-UITestNoAutoplay` | The player opens paused at the resume position instead of starting playback. |
| `-UITestServeHLS` | Serves a 12 s HLS stream at `http://127.0.0.1:8765/master.m3u8` with `DebugHLSServer`: two variants (640×360 at 900 kbps and 320×180 at 250 kbps) in 2 s fragmented MP4 segments, written with AVAssetWriter and served with Network.framework, so nothing is installed. |

To check that Release is unaffected, build with `-configuration Release` and confirm that `strings` on the app binary finds no `UITest` text.

## Not done, and not verified

Not done:

- **OpenSubtitles** search was left out (it would need an API key from opensubtitles.com). Subtitle files can still be added from Files or found beside a video.

Built but not seen working, because the simulator cannot show it (each is described in its section above):

- AirPlay video and external displays (HDMI, USB-C), and the "Playing on Another Screen" state.
- The Lock Screen and Control Center Now Playing controls (only the published information is tested).
- Restoring from the Picture in Picture window's own button.
- Hardware decoding, HDR and Dolby Vision, multichannel output and Spatial Audio.
- The system volume and screen brightness swipes on a real device.
- Picture-based subtitles drawn by libVLC (PGS, VobSub, DVB, XSUB): no sample file, and libVLC may not draw them on hardware-decoded video.
- Opening a video from Files or another app (Open In): the library side is unit tested, the system hand-off is not.
- Google Cast with a real Chromecast or Google TV: finding devices, playing, seeking, subtitles on the TV, and the Local Network prompt. Only the parts that run without a receiver are tested.

Known limits:

- Picture Size choices (scaling, aspect ratio, zoom) apply to the open video only and are not saved.
- On an iPhone in landscape the Picture Size menu is taller than the screen and scrolls; Reset Zoom, its last item, is below the fold until it is scrolled to.
- Keeping the playback speed when the playlist moves to the next video is not covered by a test, for either engine.
- libVLC reports 2 channels for 5.1 AAC in an MP4 that falls back to it.
- The MP4 check decodes only the first frames. A file whose later frames AVFoundation cannot decode, or that fails during playback, still shows the error rather than moving to VLCKit. It was tried with ffmpeg clips of each kind on the simulator, not with your own files or on a device (where the hardware decoder may accept some of them, which the check then lets AVFoundation play).
- The sound coming back after an interruption is not heard in the simulator: no other app can take the sound there, and libVLC took no notice of interruption notifications posted by a test, so only the engine's own part (pausing and playing once after the interruption, not when paused) is tested. libVLC's side is read from its source (VLC master's `avsamplebuffer.m`), not from VLCKit 4.0.0-a27's.
- A sound track AVFoundation drops is noticed only when it drops all of them: an MP4 with AAC and DTS tracks stays with AVFoundation, without the DTS one.
- Stream subtitles drawn by AVPlayer ignore the subtitle style and timing settings; VLCKit streams have no Quality menu; streams have no seek preview, no saved position and no subtitle files.
- The player's menu buttons opened reliably from XCUITest taps, but not from taps sent by the simulator tool used for hand checks (on local files as well as streams), so hand checks of menus were done through the UI tests.
- `LiquidPlayer.xcodeproj/project.pbxproj` may show a diff after Xcode opens the project: Xcode re-sorts its sections, with no change in content.

## Keyboard (with a hardware keyboard)

Space plays or pauses, the left and right arrows skip back and forward (10 seconds unless changed in Settings), Command-Left and Command-Right go to the previous and next video, S skips an intro or credits, and Escape closes the player.
