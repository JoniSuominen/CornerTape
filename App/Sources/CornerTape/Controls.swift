import CornerCore
import SwiftUI

/// Undo, + and Snap. 252 pt wide.
struct ControlRow: View {
    let ui: UIState
    let add, undo, toggleSnap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 32) {
            undoButton
            addButton
            snapButton
        }
    }

    private var addButton: some View {
        Button(action: add) {
            Image(systemName: "plus")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 76, height: 76)
                .background(.white, in: Circle())
        }
        .buttonStyle(PressStyle(reduceMotion: reduceMotion))
        .disabled(!ui.canAdd)
        .modifier(Dimmed(dimmed: !ui.canAdd, reduceMotion: reduceMotion))
        .accessibilityLabel(ui.addLabel)
        .accessibilityValue(pointName)
    }

    private var undoButton: some View {
        Button(action: undo) {
            Group {
                if ui.startsOver {
                    DiscText("Start\nover")
                } else {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 22, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 56, height: 56)
            .background(.black.opacity(0.6), in: Circle())
        }
        .buttonStyle(PressStyle(reduceMotion: reduceMotion))
        .disabled(!ui.canUndo)
        .modifier(Dimmed(dimmed: !ui.canUndo, reduceMotion: reduceMotion))
        .accessibilityLabel(ui.undoLabel)
    }

    private var snapButton: some View {
        Button(action: toggleSnap) {
            DiscText(ui.snapOn ? "Snap\non" : "Snap\noff")
                .foregroundStyle(ui.snapOn ? .black : .white)
                .frame(width: 56, height: 56)
                .background(ui.snapOn ? Color.yellow : Color.black.opacity(0.6), in: Circle())
        }
        .buttonStyle(PressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel("Snap")
        .accessibilityValue(ui.snapOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private var pointName: String {
        switch ui.kind {
        case .corner: "Corner"
        case .edge: "Edge"
        case .surface: "Surface"
        case nil: "No point"
        }
    }
}

/// The one line that says what to do or why nothing can be measured.
struct MessageCapsule: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            // A capsule on one line; on two, its round ends would cut into the text.
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, Layout.side)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// Two short words on one of the small discs.
private struct DiscText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption.bold())
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.5)
            // The disc does not grow with the text.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

private struct PressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
    }
}

private struct Dimmed: ViewModifier {
    let dimmed, reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(dimmed ? 0.35 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: dimmed)
    }
}
