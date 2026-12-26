import SayingTypePhone
import SwiftUI

/// The keyboard as it is drawn: one large key for the microphone, the row every keyboard
/// needs, and above them a line that is empty unless there is something to be told.
///
/// It has no letters. It is for what is said, and the person's own keyboard is one press
/// of the globe away.
///
/// **The key says what it is and not what is happening**: a microphone, and a stop while
/// the app is asked or listening. Standing by, listening and recognising are said by the
/// app's small window, which is on the screen whenever the key does anything.
struct KeyboardView: View {
    let model: KeyboardModel

    var body: some View {
        VStack(spacing: 8) {
            Text(model.line ?? "")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
            Key(action: model.pressMicrophone) { face }
                .frame(height: 72)
                // Pale when a press would do nothing. Not disabled: a press then makes
                // the line say why.
                .opacity(model.dictation.answersPress ? 1 : 0.45)
                .accessibilityLabel(model.dictation.face == .stop ? "停止" : "麥克風")
            HStack(spacing: 8) {
                if model.needsGlobe {
                    Key(action: model.nextKeyboard) { Image(systemName: "globe") }
                        .frame(width: 52)
                        .accessibilityLabel("下一個鍵盤")
                }
                Key(action: { model.insert(" ") }) { Text("空白") }
                Key(action: model.deleteBackward) { Image(systemName: "delete.left") }
                    .frame(width: 60)
                    .accessibilityLabel("刪除")
                Key(action: { model.insert("\n") }) { Image(systemName: "return") }
                    .frame(width: 60)
                    .accessibilityLabel("換行")
            }
            .frame(height: 46)
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var face: some View {
        switch model.dictation.face {
        case .microphone:
            Label("麥克風", systemImage: "mic.fill")
                .font(.title3)
        case .stop:
            Image(systemName: "stop.fill")
                .font(.title2)
                .foregroundStyle(.red)
        }
    }
}

/// One key: the shape and the press of the system's own, near enough.
private struct Key<Face: View>: View {
    let action: () -> Void
    @ViewBuilder let face: Face

    var body: some View {
        Button(action: action) {
            face
                .font(.callout)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyStyle())
    }
}

private struct KeyStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(fill(pressed: configuration.isPressed))
                    .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
            )
    }

    private func fill(pressed: Bool) -> Color {
        switch (scheme, pressed) {
        case (.dark, false): Color(white: 0.42)
        case (.dark, true): Color(white: 0.3)
        case (_, false): .white
        case (_, true): Color(white: 0.78)
        }
    }
}
