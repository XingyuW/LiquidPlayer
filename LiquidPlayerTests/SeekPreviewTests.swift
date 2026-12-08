import CoreGraphics
import Foundation
import Testing
@testable import LiquidPlayer

/// Holds each frame request until the test lets it finish.
@MainActor
private final class FrameSource {
    var asked: [Double] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    let image: CGImage = {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }()

    func load(_ time: Double) async -> CGImage? {
        asked.append(time)
        await withCheckedContinuation { waiting.append($0) }
        return image
    }

    var pending: Int { waiting.count }

    func finishOne() {
        if !waiting.isEmpty { waiting.removeFirst().resume() }
    }
}

@MainActor
private func settle(until condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { await Task.yield() }
}

@MainActor
@Suite("Seek preview")
struct SeekPreviewTests {
    @Test func onlyTheLatestPositionIsMadeNext() async {
        let source = FrameSource()
        let preview = SeekPreview { await source.load($0) }
        preview.request(1)
        await settle { source.pending == 1 }
        preview.request(2)
        preview.request(3.2)
        source.finishOne()
        await settle { source.pending == 1 && source.asked.count == 2 }
        #expect(source.asked == [1, 3])
        #expect(preview.imageTime == 1)
        source.finishOne()
        await settle { !preview.isLoading }
        #expect(preview.imageTime == 3)
        #expect(preview.image != nil)
    }

    @Test func theSameSecondIsNotAskedForAgain() async {
        let source = FrameSource()
        let preview = SeekPreview { await source.load($0) }
        preview.request(5.1)
        preview.request(4.9)
        await settle { source.pending == 1 }
        source.finishOne()
        await settle { !preview.isLoading }
        #expect(source.asked == [5])
    }

    @Test func clearDropsAFrameStillBeingMade() async {
        let source = FrameSource()
        let preview = SeekPreview { await source.load($0) }
        preview.request(8)
        await settle { source.pending == 1 }
        preview.clear()
        source.finishOne()
        await settle { !preview.isLoading }
        #expect(preview.image == nil)
        #expect(preview.imageTime == nil)
        // After clearing, the same position is asked for again.
        preview.request(8)
        await settle { source.pending == 1 }
        #expect(source.asked == [8, 8])
        source.finishOne()
        await settle { !preview.isLoading }
    }
}
