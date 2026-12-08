import CoreGraphics
import Testing
@testable import LiquidPlayer

/// Subtitles drawn onto a captured frame.
@MainActor
@Suite("Screenshots")
struct ScreenshotTests {
    /// A solid blue frame of the given size.
    private func frame(width: Int, height: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    /// RGBA bytes of `image`, rows from the top.
    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    /// How many pixels in rows `rows` are no longer the frame's blue.
    private func changed(_ bytes: [UInt8], width: Int, rows: Range<Int>) -> Int {
        var count = 0
        for row in rows {
            for column in 0..<width {
                let index = (row * width + column) * 4
                if bytes[index] > 60 || bytes[index + 1] > 60 || bytes[index + 2] < 200 { count += 1 }
            }
        }
        return count
    }

    @Test func noCuesGiveTheFrameItself() throws {
        let image = try frame(width: 320, height: 180)
        #expect(Screenshot.compose(frame: image, primary: [], secondary: [], style: SubtitleStyle()) === image)
    }

    @Test func cuesAreDrawnAtTheFramesOwnSize() throws {
        let image = try frame(width: 640, height: 360)
        let cue = SubtitleCue(start: 0, end: 5, text: "Bottom line")
        let top = SubtitleCue(start: 0, end: 5, text: "Second language")
        let shot = Screenshot.compose(frame: image, primary: [cue], secondary: [top], style: SubtitleStyle())
        #expect(shot.width == 640 && shot.height == 360)

        let bytes = try pixels(shot)
        // The first subtitles sit in the bottom third and the second (above
        // the video by default) in the top third; the middle stays blue.
        #expect(changed(bytes, width: 640, rows: 240..<360) > 200, "no subtitle drawn at the bottom")
        #expect(changed(bytes, width: 640, rows: 0..<120) > 200, "no second subtitle drawn at the top")
        #expect(changed(bytes, width: 640, rows: 150..<210) == 0, "the middle of the frame was changed")
    }
}
