import SwiftUI

/// The keyboard as it is drawn: a line that says what happened, two large keys, and the
/// row every keyboard needs.
///
/// It has no letters. It is for what was said, and the person's own keyboard is one press
/// of the globe away.
struct KeyboardView: View {
    let model: KeyboardModel

    var body: some View {
        VStack(spacing: 8) {
            Text(model.status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
            HStack(spacing: 8) {
                Key(action: model.pasteWaiting) {
                    Label("貼上剛才那句", systemImage: "text.insert")
                }
                Key(action: model.probe) {
                    if model.isProbing {
                        ProgressView()
                    } else {
                        Label("試鍵盤錄音", systemImage: "mic")
                    }
                }
                .disabled(model.isProbing)
            }
            .frame(height: 72)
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
