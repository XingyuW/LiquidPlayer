import SwiftUI
import UIKit

/// A transparent menu button laid over a player control's glass label.
///
/// SwiftUI's `Menu` does not say when it opens or closes, so the player's
/// auto-hide timer faded the controls, and the open menu with them, while a
/// choice was being made. A UIKit menu button reports both, including a menu
/// dismissed without a choice.
struct ControlMenu: UIViewRepresentable {
    let accessibilityLabel: String
    /// False while the controls are hidden.
    var isEnabled = true
    var accessibilityValue: String?
    let onOpen: () -> Void
    let onClose: () -> Void
    /// The menu's items, rebuilt whenever the player's state changes.
    let items: () -> [UIMenuElement]

    func makeUIView(context: Context) -> Button {
        let button = Button()
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = accessibilityLabel
        return button
    }

    func updateUIView(_ button: Button, context: Context) {
        button.menu = UIMenu(children: items())
        button.accessibilityValue = accessibilityValue
        button.isUserInteractionEnabled = isEnabled
        button.onOpen = onOpen
        button.onClose = onClose
    }

    /// A checkmark item that runs `action` when chosen.
    static func choice(_ title: String, isOn: Bool, isEnabled: Bool = true,
                       action: @escaping () -> Void) -> UIAction {
        UIAction(title: title,
                 attributes: isEnabled ? [] : .disabled,
                 state: isOn ? .on : .off) { _ in action() }
    }

    final class Button: UIButton {
        var onOpen: (() -> Void)?
        var onClose: (() -> Void)?

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            onOpen?()
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willEndFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            onClose?()
        }
    }
}
