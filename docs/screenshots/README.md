# Simulator screenshots

Captured with `xcrun simctl io <UDID> screenshot` on an iPad Pro 13-inch (M5) simulator (iOS 27.2), Debug build, on 2026-12-07. Test media came from ffmpeg and is not in the repository (see `TestMedia/`, which git ignores).

| File | What it shows |
| --- | --- |
| 01-library.png | Library grid with the ffmpeg test set: thumbnails, glass duration badges, size and date |
| 02-player-controls-light-frame.png | Player paused in Fill Screen mode over a pure-white frame (`Pure White 20s.mp4`), after the scrim fix: white text measures 5.4–5.6:1 (title, speed, time labels) |
| 03-player-controls-dark-frame.png | Same controls over a near-black frame (0:20) |
| 04-speed-menu.png | Playback Speed menu open |
| 05-player-controls-hidden.png | Playback after the 3 s auto-hide; controls and status bar hidden |
| 06-error-unsupported-avi.png | "Can’t Play This Video" for `Legacy Clip.avi`; the transport buttons are left out in the error state so the message is fully readable |
| 07-library-resume-at.png | Card subtitle "Resume at 5:40" after closing the 12-minute video mid-way |
| 08-resumed-after-relaunch.png | After terminating and relaunching, the video reopens at 5:41 (frame timecode 00:05:41.625) |
| 09-photos-import-name-clash.png | Photos import of a second `Same Name.mp4` arrives as "Same Name 2" |
| 10-files-import-name-clash.png | Files import of a third `Same Name.mp4` (copy) arrives as "Same Name 3" |
| 11-portrait-mov-playing.png | 1080x1920 MOV playing, pillarboxed |
| 12-hevc-mov-playing.png | HEVC (hvc1) MOV playing |
| 13-unicode-name-playing.png | File named `Café déjà vu 日本語 🎬 clip.mp4` playing, title rendered correctly |
| 14-mkv-listed.png | A real Matroska file (`Matroska Clip.mkv`, 1.7 MB) listed in the library after the app declared the `org.matroska.mkv` type |
| 15-player-controls-white-frame-landscape.png | Same pure-white frame in landscape: white text measures 5.4–5.5:1 |
| 16-vlc-mkv-fill-paused.png | `Matroska Opus 20s.mkv` (H.264 + Opus) playing through VLCKit, paused after Forward 10 s (frame timecode 00:00:09.967, scrubber 0:09), in Fill mode |
| 17-vlc-webm-playing.png | `WebM VP9 20s.webm` (VP9 + Opus) playing through VLCKit at 0:01 of 0:20 |
| 18-vlc-avi-playing.png | `Legacy Clip.avi` (MPEG-4 Part 2) playing through VLCKit at 0:01 of 0:05. (Its parse timed out when this was taken because the time-out was passed in the wrong unit; see the README. The engine let playback decide, so it played anyway.) |
| 19-vlc-card-thumbnails.png | Library after a cold launch: thumbnails and durations for the MKV, WebM and AVI cards come from VLCKit (`Legacy Clip` 0:05, `Matroska Clip` 0:05, `Matroska Opus 20s` 0:20, `WebM VP9 20s` 0:20); the MP4 and MOV cards from AVFoundation. `Landscape 1080p 30s` is off-white at 3 s, which ffmpeg confirms is the video's own frame |
| 20-picture-menu-zoomed.png | Picture Size menu on `Matroska Opus 20s.mkv` (VLCKit), paused and pinched to about 2×: Scaling and Aspect Ratio sections with checkmarks, and Reset Zoom while zoomed |
| 21-vlc-stretch-paused.png | The same file with Stretch chosen while paused: the 16:9 picture fills the 3:4 portrait screen |
| 22-vlc-forced-4-3-paused.png | The same file forced to 4:3 with Fit while paused: the picture is 1032×774 points, and libVLC stepped exactly one frame (timecode .100 to .133) to draw it |
| 23-avfoundation-forced-1-1.png | `Portrait 1080x1920.mov` (AVFoundation) forced to 1:1 with Fit while paused: a 1032×1032-point square |
| 24-avfoundation-picture-in-picture.png | `Long Resume 12min.mp4` (AVFoundation) in Picture in Picture, started from the player's button: the floating window plays and the player shows the system's placeholder |
| 25-vlc-picture-in-picture-home.png | A 12-minute MKV (VLCKit) in Picture in Picture on the Home Screen, still playing after the app went to the background |
| 26-settings.png | Settings over the library, with Skip Back set to 5 s and Skip Forward to 30 s, and the three resume choices |
