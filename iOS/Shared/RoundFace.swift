import SayingTypePhone
import SwiftUI

/// The round button that listens, as it is drawn: a filled circle and one glyph.
///
/// **The app's button and the keyboard's are both this view**, compiled into both
/// programs from this one file, so the two cannot come to look different. Which of the
/// four faces is shown is `ButtonFace`'s to say, from `PhoneDictation` in the app and
/// from `KeyDictation` in the keyboard; this gives each its colour and its symbol.
///
/// The glyphs keep their share of the circle at any size: at 84 points across, the
/// app's, they are the 32 and 28 points they always were.
struct RoundFace: View {
    let face: ButtonFace
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(colour)
            glyph
        }
        .frame(width: diameter, height: diameter)
    }

    private var colour: Color {
        switch face.colour {
        case .accent: .accentColor
        case .grey: .gray
        case .red: .red
        }
    }

    @ViewBuilder private var glyph: some View {
        if let symbol = face.symbol {
            Image(systemName: symbol)
                .font(.system(size: diameter * (face.glyph == .stop ? 1.0 / 3 : 8.0 / 21)))
                .foregroundStyle(.white)
        } else {
            ProgressView()
                .tint(.white)
                .controlSize(diameter > 100 ? .large : .regular)
        }
    }
}
