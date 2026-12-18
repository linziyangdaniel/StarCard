import GameController
import UIKit

// Narrow fallback for iPad keyboards whose arrow presses are handled by focus
// navigation before reaching UIKeyCommand. Only the two arrow buttons are bound.
@MainActor
final class ArrowButtons {
    private var owned: [GCControllerButtonInput] = []
    private var generation = 0
    func detach() {
        generation &+= 1
        for button in owned { button.pressedChangedHandler = nil }
        owned.removeAll()
    }

    func attach(_ send: @escaping @MainActor (Int) -> Void) {
        detach()
        guard let input = GCKeyboard.coalesced?.keyboardInput else { return }
        let stamp = generation
        let arrows: [(GCKeyCode, Int)] = [(.leftArrow,-1),(.rightArrow,1)]
        for (key, direction) in arrows {
            guard let button = input.button(forKeyCode: key), button.pressedChangedHandler == nil else { continue }
            button.pressedChangedHandler = { [weak self] _,_,pressed in
                guard pressed else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == stamp,
                          let profile = GCKeyboard.coalesced?.keyboardInput else { return }
                    let modifiers: [GCKeyCode] = [.leftGUI,.rightGUI,.leftControl,.rightControl,
                                                  .leftShift,.rightShift,.leftAlt,.rightAlt]
                    guard !modifiers.contains(where: { profile.button(forKeyCode: $0)?.isPressed == true }) else { return }
                    send(direction)
                }
            }
            owned.append(button)
        }
    }
}
