import AppKit

/// A non-activating overlay panel that only becomes key while an editor is open.
@MainActor
final class HUDPanel: NSPanel {
    var moveEndedHandler: (() -> Void)?

    private var frameBeforeMouseInteraction: NSRect?

    var acceptsKeyInput = false {
        didSet {
            becomesKeyOnlyIfNeeded = !acceptsKeyInput

            if !acceptsKeyInput, isKeyWindow {
                makeFirstResponder(nil)
                resignKey()
            }
        }
    }

    override var canBecomeKey: Bool {
        acceptsKeyInput
    }

    override var canBecomeMain: Bool {
        false
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            let initialFrame = frame
            frameBeforeMouseInteraction = initialFrame
            super.sendEvent(event)

            // Background window dragging may run a tracking loop that consumes
            // mouse-up before this method returns.
            if frame.origin != initialFrame.origin {
                frameBeforeMouseInteraction = nil
                moveEndedHandler?()
            }
        case .leftMouseUp:
            let initialFrame = frameBeforeMouseInteraction
            self.frameBeforeMouseInteraction = nil
            super.sendEvent(event)

            if let initialFrame,
               frame.origin != initialFrame.origin {
                moveEndedHandler?()
            }
        default:
            super.sendEvent(event)
        }
    }
}
