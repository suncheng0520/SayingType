/// Whether a field holds a word that is still being chosen.
///
/// A Zhuyin keyboard writes the sounds being typed into the field, as text, until a
/// character is chosen for them. A form that tries its fields at every change would
/// make a lesson of the sounds, and a press of its button at that moment would keep
/// one: a word written in sound symbols, changing every sentence after it. So text
/// with a Bopomofo letter or one of its tone marks in it is not yet a word.
///
/// It does nothing for a keyboard that composes in Latin letters, which cannot be told
/// from an English term, nor for one that composes in the parts of characters, which
/// are characters. And it refuses a word that is itself written with these letters:
/// there is no telling that from one half typed.
public enum HalfTyped {

    /// True when the text has a Bopomofo letter or one of its tone marks in it.
    public static func holdsSounds(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: isSound)
    }

    private static func isSound(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        // Bopomofo, ㄅ to ㄯ, and what the block leaves unassigned before it.
        case 0x3100...0x312F: true
        // Bopomofo Extended, for Taiwanese and Hakka.
        case 0x31A0...0x31BF: true
        // The tones as a keyboard writes them: ˇ, ˉ, ˊ, ˋ and ˙.
        case 0x02C7, 0x02C9, 0x02CA, 0x02CB, 0x02D9: true
        // The two more that Taiwanese has.
        case 0x02EA, 0x02EB: true
        default: false
        }
    }
}
