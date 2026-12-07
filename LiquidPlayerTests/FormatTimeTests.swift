import Testing
@testable import LiquidPlayer

@Suite("formatTime")
struct FormatTimeTests {
    @Test("Formats seconds as m:ss or h:mm:ss", arguments: [
        (0.0, "0:00"),
        (59.9, "0:59"),      // rounds down, never up to 1:00
        (60.0, "1:00"),
        (3599.0, "59:59"),
        (3600.0, "1:00:00"),
        (3661.5, "1:01:01"),
    ])
    func formats(_ seconds: Double, _ expected: String) {
        #expect(formatTime(seconds) == expected)
    }

    @Test("Invalid input falls back to 0:00", arguments: [
        -1.0, -0.5, -3600.0, Double.nan, Double.infinity, -Double.infinity,
    ])
    func invalid(_ seconds: Double) {
        #expect(formatTime(seconds) == "0:00")
    }
}
