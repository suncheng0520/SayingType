import SayingTypePhone
import SwiftUI

/// The keyboard as it is drawn: a round button in the middle, the app's own, and a
/// column of keys either side of it. The user chose this of two drawings on 2026-12-27
/// and asked for the app's colours.
///
/// It has no letters. It is for what is said, and the person's own keyboard is one press
/// of the globe away. Left of the button are the three marks a dictated sentence is most
/// often missing, and under them the globe on a phone where the system draws none;
/// right of it a delete, a space and a return.
///
/// **The button is `RoundFace`, the view the app's button is**, at 112 points where the
/// app's is 84, and which face it shows is `KeyDictation.face`. It is red only while the
/// app says the microphone is open, and then a pale ring stands round it. It carries no
/// word.
///
/// **The ring moves with the person's voice**, which they asked for on 2026-12-28 so as
/// to see that they are heard: out when they speak and back when they do not. How far
/// is `VoiceRing`'s to say, from the loudness the app says, and this draws it. The
/// button's place keeps its size whatever the ring does, so nothing else moves, and the
/// ring at its widest reaches neither the keys nor the clock.
///
/// **Under the button is one place for two things**: while the app listens, how long it
/// has, in the app's own form; otherwise what a person must be told, in two short lines
/// at the most, `KeyWords`. The place keeps its height when it is empty, so that the
/// button never moves.
///
/// Sizes are stated and do not follow the text size a person has chosen: the keyboard is
/// 216 points high whatever that is, as the system's own keys are the size they are.
struct KeyboardView: View {
    let model: KeyboardModel

    private static let gap = CGFloat(KeyboardRoom.gap)
    private static let button = CGFloat(VoiceRing.button)
    /// The button's place, which is also what takes the press. The ring is drawn in it
    /// and, at its widest, a little over its edge.
    private static let place: CGFloat = 138

    var body: some View {
        GeometryReader { space in
            // Narrower columns on a display 320 points across, where the ring would
            // otherwise have no room between them.
            let column = CGFloat(KeyboardRoom.column(width: space.size.width))
            HStack(spacing: Self.gap) {
                VStack(spacing: Self.gap) {
                    mark("，", called: "逗號")
                    mark("。", called: "句號")
                    mark("？", called: "問號")
                    if model.needsGlobe {
                        Key(action: model.nextKeyboard) { Image(systemName: "globe") }
                            .accessibilityLabel("下一個鍵盤")
                    }
                }
                .frame(width: column)
                middle
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: Self.gap) {
                    HeldKey(down: model.deleteDown, up: model.deleteUp) {
                        Image(systemName: "delete.left")
                    }
                    .accessibilityLabel("刪除")
                    Key(action: { model.insert(" ") }) { Text("空白").font(.system(size: 17)) }
                    Key(action: { model.insert("\n") }) { Image(systemName: "return") }
                        .accessibilityLabel("換行")
                }
                .frame(width: column)
            }
            .padding(.horizontal, CGFloat(KeyboardRoom.edge))
            .padding(.top, 16)
            .padding(.bottom, 8)
        }
        .font(.system(size: 20))
        // The marks as Taiwan's type draws them, in the middle of their square, whatever
        // language the phone is set to.
        .typesettingLanguage(Locale.Language(identifier: "zh-Hant"))
    }

    private func mark(_ mark: String, called name: String) -> some View {
        Key(action: { model.insert(mark) }) { Text(mark).font(.system(size: 24)) }
            .accessibilityLabel(name)
    }

    private var middle: some View {
        let face = model.dictation.face
        return VStack(spacing: 2) {
            Button(action: model.pressMicrophone) {
                ZStack {
                    if face == .listening { Halo(model: model) }
                    RoundFace(face: face, diameter: Self.button)
                }
                .frame(width: Self.place, height: Self.place)
                .contentShape(Circle())
            }
            // Never disabled: with the app not standing by, a press makes the line
            // under it say where to switch that on.
            .buttonStyle(RoundStyle())
            .accessibilityLabel(KeyWords.button(model.dictation))
            .accessibilityValue(spoken)
            under
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                // Said with the button, as its value.
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var under: some View {
        switch model.under {
        case .nothing:
            Color.clear
        case .clock(let since):
            TimelineView(.periodic(from: since, by: 1)) { moment in
                Text(model.clock(at: moment.date, since: since))
                    .font(.system(size: 17, weight: .medium).monospacedDigit())
                    .foregroundStyle(.red)
            }
        case .words(let words):
            Text(words)
                .font(.system(size: 13))
                // Darker than a secondary label: over the keyboard's glass that was
                // too pale to read, and this is what a person has to read.
                .foregroundStyle(.primary.opacity(0.75))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
        }
    }

    /// What stands under the button, for a screen reader.
    private var spoken: String {
        switch model.under {
        case .nothing: ""
        case .clock(let since): model.clock(at: Date(), since: since)
        case .words(let words): words.replacingOccurrences(of: "\n", with: "，")
        }
    }
}

/// The ring round the button while the app listens: a pale disc behind it, as wide as
/// the voice is loud.
///
/// A view of its own so that the one thing that changes with every frame of the screen
/// is the one thing drawn again. It has no animation of its own: every size it shows is
/// one `VoiceRing` said, so that it cannot move when the voice does not.
///
/// **One ring.** A second, fainter one that followed the first a moment later was drawn
/// beside it and not kept: in the dozen points the ring has to move in, it was told from
/// the first by a few points for a few frames, which read as a smeared edge and not as a
/// second ring, and it was still out when the voice had stopped.
///
/// For somebody who asked the phone for less motion it keeps one size and is paler or
/// stronger instead. On a dark keyboard it has more colour.
private struct Halo: View {
    let model: KeyboardModel
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shown = VoiceRing.shown(
            reach: model.reach, reducesMotion: reducesMotion, isDark: scheme == .dark)
        Circle()
            .fill(Color.red.opacity(shown.opacity))
            .frame(width: shown.diameter, height: shown.diameter)
    }
}

/// One key: the shape and the press of the system's own, near enough.
private struct Key<Face: View>: View {
    let action: () -> Void
    @ViewBuilder let face: Face

    var body: some View {
        Button(action: action) {
            face
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyStyle())
    }
}

/// A key that says when it goes down and when it comes up, for the delete, which goes
/// on deleting while it is held.
///
/// Not a button: a button says only that it was pressed, and the system's own repeating
/// (`buttonRepeatBehavior`) calls a button again and again without saying when a hold
/// began, so that it could not be given an end. **`up` is said when the finger lifts and
/// when the touch is cancelled**, which is when the state of the gesture goes back by
/// itself, and when the key leaves the screen. A screen reader's press is one delete.
private struct HeldKey<Face: View>: View {
    let down: () -> Void
    let up: () -> Void
    @ViewBuilder let face: Face
    @GestureState private var isDown = false

    var body: some View {
        face
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(KeyGround(isPressed: isDown))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    // Said here as well as below: `up` twice is `up` once, and a lift
                    // must not depend on one way of hearing of it.
                    .onEnded { _ in up() }
            )
            .onChange(of: isDown) { _, isDown in
                if isDown { down() } else { up() }
            }
            .onDisappear(perform: up)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                down()
                up()
            }
    }
}

private struct KeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background(KeyGround(isPressed: configuration.isPressed))
    }
}

/// What a key stands on: the system's own key, near enough, in light and in dark.
private struct KeyGround: View {
    let isPressed: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(fill)
            .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
    }

    private var fill: Color {
        switch (scheme, isPressed) {
        case (.dark, false): Color(white: 0.42)
        case (.dark, true): Color(white: 0.3)
        case (_, false): .white
        case (_, true): Color(white: 0.78)
        }
    }
}

/// The round button under a finger: a little paler, and nothing else, so that it is
/// seen to have been pressed before the app has answered.
private struct RoundStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}
