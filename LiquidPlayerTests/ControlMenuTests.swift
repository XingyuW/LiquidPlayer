import UIKit
import XCTest
@testable import LiquidPlayer

/// An open control menu is replaced only when its signature changes, so the
/// signature must change with everything the menu shows, and only with that.
final class ControlMenuTests: XCTestCase {
    private func items(checked: String, disabled: Set<String> = [], subtitle: String? = nil) -> [UIMenuElement] {
        let scaling = ["Fit", "Fill"].map { title in
            ControlMenu.choice(title, isOn: title == checked, isEnabled: !disabled.contains(title)) {}
        }
        let extra = UIAction(title: "Track") { _ in }
        extra.subtitle = subtitle
        return [UIMenu(title: "Scaling", options: .displayInline, children: scaling), extra]
    }

    func testSameContentsGiveTheSameSignature() {
        // New UIAction objects with new handlers, as every redraw makes.
        XCTAssertEqual(ControlMenu.signature(of: items(checked: "Fit")),
                       ControlMenu.signature(of: items(checked: "Fit")))
    }

    func testCheckmarkDisabledItemAndSubtitleChangeTheSignature() {
        let base = ControlMenu.signature(of: items(checked: "Fit"))
        XCTAssertNotEqual(base, ControlMenu.signature(of: items(checked: "Fill")))
        XCTAssertNotEqual(base, ControlMenu.signature(of: items(checked: "Fit", disabled: ["Fill"])))
        XCTAssertNotEqual(base, ControlMenu.signature(of: items(checked: "Fit", subtitle: "5.1 · AAC")))
    }

    func testTitlesAndSectionsChangeTheSignature() {
        let one = [UIMenu(title: "A", options: .displayInline, children: [UIAction(title: "x") { _ in }])]
        let renamed = [UIMenu(title: "B", options: .displayInline, children: [UIAction(title: "x") { _ in }])]
        let flat: [UIMenuElement] = [UIAction(title: "x") { _ in }]
        XCTAssertNotEqual(ControlMenu.signature(of: one), ControlMenu.signature(of: renamed))
        XCTAssertNotEqual(ControlMenu.signature(of: one), ControlMenu.signature(of: flat))
    }
}
