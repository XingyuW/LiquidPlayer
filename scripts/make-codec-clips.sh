#!/bin/bash
# Writes 4-second MP4 clips in the codecs and containers that AVFoundation
# turns down or plays badly, for the opt-in "MP4 codecs" test
# (NativeDecodingTests.codecClipsPlayInTheRightEngine). Needs ffmpeg with
# libx264, libx265, libvpx, libopus, libmp3lame and libsvtav1.
#
#   scripts/make-codec-clips.sh [folder]     (default: TestMedia/MP4 Codecs)
#
# The clips stay out of git (TestMedia/ is ignored).
set -euo pipefail
out="${1:-$(dirname "$0")/../TestMedia/MP4 Codecs}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
cd "$out"
src=(-f lavfi -i testsrc2=size=640x360:rate=24:duration=4 -f lavfi -i sine=frequency=440:duration=4)
clip() { local name=$1; shift; ffmpeg -v error -y "${src[@]}" "$@" -shortest "$name"; }

# AVFoundation plays these.
clip h264_aac.mp4 -c:v libx264 -pix_fmt yuv420p -c:a aac
clip h264_ac3.mp4 -c:v libx264 -pix_fmt yuv420p -c:a ac3
clip h264_flac.mp4 -c:v libx264 -pix_fmt yuv420p -c:a flac -strict -2
clip h264_opus.mp4 -c:v libx264 -pix_fmt yuv420p -c:a libopus
clip hevc_hvc1.mp4 -c:v libx265 -tag:v hvc1 -x265-params log-level=error -pix_fmt yuv420p -c:a aac
# AVFoundation says these are playable, then fails on them.
clip mpeg4asp_aac.mp4 -c:v mpeg4 -vtag mp4v -bf 2 -q:v 4 -c:a aac           # "MPEG-4 Visual"
clip xvid_mp3.mp4 -c:v mpeg4 -bf 2 -q:v 4 -c:a libmp3lame                     # no picture, no sound
clip h264_hi10.mp4 -c:v libx264 -pix_fmt yuv420p10le -c:a aac                 # black picture
clip h264_444.mp4 -c:v libx264 -pix_fmt yuv444p -c:a aac                      # black picture
clip h264_dts.mp4 -c:v libx264 -pix_fmt yuv420p -c:a dca -strict -2           # no sound
# AVFoundation cannot open these.
clip mkv_named.mp4 -c:v libx264 -pix_fmt yuv420p -c:a aac -f matroska
clip avi_named.mp4 -c:v mpeg4 -vtag XVID -c:a libmp3lame -f avi
# AVFoundation says these are not playable (VLCKit already took them).
clip hevc_hev1.mp4 -c:v libx265 -tag:v hev1 -x265-params log-level=error -pix_fmt yuv420p -c:a aac
clip vp9_opus.mp4 -c:v libvpx-vp9 -deadline realtime -c:a libopus
SVT_LOG=1 clip av1_aac.mp4 -c:v libsvtav1 -c:a aac
ls -1 "$out"
