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
        button.menu = button.menuBuiltWhenOpened()
        return button
    }

    func updateUIView(_ button: Button, context: Context) {
        // The player redraws several times a second while it plays. A closed
        // menu is never replaced: replacing it between a tap and the menu
        // appearing cancelled the menu, so on a stream that redraws often no
        // menu opened at all. Its items are built from the newest state as it
        // opens instead. Setting the menu of a button whose menu is open
        // replaces the visible menu, with an animation, so an open menu is
        // replaced only when what it shows has changed: otherwise it would
        // never sit still.
        button.makeItems = items
        if button.isShowingMenu {
            let children = items()
            let signature = Self.signature(of: children)
            if signature != button.menuSignature {
                button.menu = UIMenu(children: children)
                button.menuSignature = signature
            }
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
        /// The newest items, read each time the menu opens.
        var makeItems: () -> [UIMenuElement] = { [] }
        fileprivate(set) var isShowingMenu = false
        fileprivate var menuSignature = ""

        /// A menu whose items are built as it opens, from the newest state.
        func menuBuiltWhenOpened() -> UIMenu {
            UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                let children = self.makeItems()
                self.menuSignature = ControlMenu.signature(of: children)
                completion(children)
            }])
        }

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
            // An open menu may have been replaced by one built for that
            // moment; the next opening builds its items afresh.
            let reset = { [weak self] in
                guard let self, !self.isShowingMenu else { return }
                self.menu = self.menuBuiltWhenOpened()
            }
            if let animator { animator.addCompletion(reset) } else { reset() }
        }
    }
}
