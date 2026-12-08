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
        // The player redraws several times a second while it plays. Setting
        // the menu of a button whose menu is open replaces the visible menu,
        // with an animation, so an open menu is replaced only when what it
        // shows has changed: otherwise it would never sit still, and a tap
        // could land on a menu that is being swapped out.
        let children = items()
        let signature = Self.signature(of: children)
        if !button.isShowingMenu || signature != button.menuSignature {
            button.menu = UIMenu(children: children)
            button.menuSignature = signature
        }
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

    /// What a menu shows: titles, checkmarks and which items are disabled.
    static func signature(of elements: [UIMenuElement]) -> String {
        elements.map { element in
            if let menu = element as? UIMenu {
                return "[\(menu.title)|\(menu.options.rawValue)|\(signature(of: menu.children))]"
            }
            if let action = element as? UIAction {
                return "\(action.title)|\(action.subtitle ?? "")|\(action.state.rawValue)|\(action.attributes.rawValue)"
            }
            return "\(element.title)|\(element.subtitle ?? "")"
        }
        .joined(separator: "\n")
    }

    final class Button: UIButton {
        var onOpen: (() -> Void)?
        var onClose: (() -> Void)?
        fileprivate(set) var isShowingMenu = false
        fileprivate var menuSignature = ""

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            isShowingMenu = true
            onOpen?()
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willEndFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            isShowingMenu = false
            onClose?()
        }
    }
}
