import Foundation

/// The second way back from a trip: an address of the other app's own that only
/// brings it forward, opened by the published call.
///
/// The first way, by the app's identifier, brings any app back as it was left, and is
/// not published (`Trip`). This one is, and reaches only the apps listed here.
///
/// **An app is listed only when its address does nothing but open it.** An address
/// that begins a new message, opens a new page or asks a question would change what
/// the person had in front of them, and the sentence would be typed somewhere they did
/// not choose. So a browser is not listed, nor any app whose only address acts, and
/// each address is the bare form and nothing after it: `addresses` is held by a test
/// to that.
///
/// **Where each entry comes from is in `docs/measurements.md` section 71.** None has
/// been tried on a phone from this app:
///
/// - WhatsApp and Slack: their makers publish a form that only opens the app.
/// - Messages: `ichat://`, which Apple does not publish and the app declares. Seen in
///   a simulator on iOS 27.3 to bring Messages forward as it was left, from its list,
///   from a conversation with the field in use, and from a message being written.
///   **Not `sms:`**: Apple's page calls that with no number "Launch Messages App",
///   and in the same simulator it opened a new message over the list.
/// - Notes: Apple publishes nothing for it and a simulator has no Notes, so this one
///   is known by repute alone. It is here because it is where most people will first
///   try a trip; if it is wrong the call says no and the app stays in front.
///
/// The published addresses of the other messengers that were read all do something;
/// section 71 has each. An entry that turns out to do more than bring its app
/// forward is taken out.
public enum ReturnAddress {

    /// The address that only brings this app forward, or nil when none is known.
    ///
    /// - Parameter identifier: the app's bundle identifier.
    public static func address(for identifier: String) -> URL? {
        addresses[identifier].flatMap { URL(string: $0) }
    }

    /// Bundle identifier to address.
    static let addresses: [String: String] = [
        "com.apple.mobilenotes": "mobilenotes://",
        "com.apple.MobileSMS": "ichat://",
        "net.whatsapp.WhatsApp": "whatsapp://app",
        "com.tinyspeck.chatlyio": "slack://open",
    ]
}
