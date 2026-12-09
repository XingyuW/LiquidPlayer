# App Store listing: Liquid Player 1.0

Text to paste into App Store Connect (App Information and the 1.0 version page). Each field's limit is in its heading.

## Subtitle (30 characters)

```
Your videos, in Liquid Glass
```

## Category

Primary: **Photo & Video**. Secondary (optional): **Entertainment**.

## Promotional Text (170 characters)

Can be changed at any time without a new review.

```
Play MKV, AVI, WebM, MP4 and more on iPhone and iPad, with two subtitles at once, Picture in Picture and Liquid Glass controls. No account, no ads, no tracking.
```

## Description (4000 characters)

```
Liquid Player is a video player for iPhone and iPad, made for iOS 26 and iPadOS 26. It plays the files you bring to it, in nearly any format, behind clear Liquid Glass controls that stay out of the way of the picture.

PLAYS YOUR FILES
• MP4, MOV and M4V through Apple's own player, with hardware decoding and HDR
• MKV, AVI, WebM, WMV, FLV, MPEG transport streams (TS, M2TS), Ogg, VOB and many more
• Import from Files or Photos, drag videos in from another app, or copy them over from your Mac in Finder
• Open videos from other apps with Open In
• Your library shows each video's frame, length and how far you've watched, with search
• Keep videos in folders: import whole folders, make new ones, and move, rename or delete them

A PAGE FOR EVERY VIDEO
• Tap a video to see its first frame across the whole screen, with its length, format, resolution and file size
• The Play button fills in as far as you've watched, and playback picks up where you left off

SUBTITLES YOUR WAY
• SRT, ASS/SSA, WebVTT, Timed Text, MicroDVD, SAMI and more, from inside the video or from a file beside it
• Subtitle files in the same folder are found and shown by themselves, even when their names differ from the video's, by episode number
• Show two subtitle tracks at once: great for learning a language
• Move each track earlier or later, independently, in steps of a tenth of a second
• Choose the font, size, colour, background, shadow and position, with a live preview
• Set your subtitle and audio languages once, and every video opens with the right tracks

WATCH YOUR WAY
• Swipe sideways to seek with a frame preview, swipe up or down for brightness and volume, double-tap to skip
• Skip lengths from 5 to 90 seconds, and speeds from 0.5× to 2×
• Fit, Fill or Stretch, forced aspect ratios, and pinch to zoom up to 5×
• Picture in Picture, and playback that keeps going in the background or with the screen locked
• Chapters, with Skip Intro and Skip Credits when the chapters are named that way
• Playlists with repeat, shuffle and play next automatically
• Switch between audio tracks and languages
• Save the current frame to Photos, with or without its subtitles
• Keyboard shortcuts with a hardware keyboard

NETWORK STREAMS
• Open HLS, RTSP, SMB, FTP, SFTP and other network addresses
• Choose the picture quality of HLS streams

ON THE BIG SCREEN
• AirPlay to Apple TV
• Cast to Chromecast and Google TV, with subtitles

PRIVATE BY DESIGN
No account, no ads, no tracking. Your videos stay on your iPhone or iPad and are never uploaded.

Liquid Player uses libVLC from the VideoLAN project, licensed under the GNU LGPL.
```

## Keywords (100 characters, comma-separated)

The app name and the category are already searched, so "Liquid", "Player", "Photo" and "Video" are left out. Other apps' names (VLC, Infuse and so on) are not allowed.

```
mkv,avi,webm,subtitles,srt,dual subtitle,movie,media,pip,smb,hls,stream,codec,offline,files,mp4
```

## App Review notes (4000 characters)

Goes in the version page's App Review Information → Notes. Only Apple's reviewers see it.

```
Liquid Player plays the user's own video files and network streams. It ships with no content and needs no account or sign-in.

To try it without any videos on the device:
1. In the library, tap + and choose Open Network Stream…
2. Enter Apple's public HLS example: https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8
3. The stream plays with the Liquid Glass controls. The Quality menu and the Subtitles menu list its variants and caption tracks.

To try local files: tap + and choose Import from Files or Import from Photos, then tap the video's card to open its page, and Play.

Google Cast needs a Chromecast or Google TV on the same Wi-Fi network; the Local Network permission is requested only when the Cast button is first tapped. AirPlay uses the system AirPlay menu.
```

## Before pasting

- **AirPlay and Cast** have not been tried with a real Apple TV or Chromecast (see the README). Try them from the TestFlight build first, or delete the "ON THE BIG SCREEN" section until they have been.
- **The libVLC line** names the library and its licence. Keep it, or move it to an acknowledgements page, as part of settling the LGPL question in the README.
- **iPhone.** From build 2 the app runs on iPhone as well, so the version page needs iPhone screenshots too: three 6.9-inch ones (1320 × 2868, portrait) are in `AppStore/Screenshots/iPhone/`. Once a version with iPhone support is on the App Store, later versions cannot drop it.
- **Mac availability.** iPhone and iPad apps are offered on Apple silicon Macs unless "Make this app available" is turned off under Pricing and Availability → Mac. The app has not been tried on a Mac.
