# SayingType on a phone

A first test build, begun on 2026-12-25 on the `ios` branch. **Nothing here has run on a
phone.** It compiles for one, and its screens were looked at in a simulator. What is and
is not known is in `docs/measurements.md`, section 51.

## What it is

One app, and a keyboard inside it.

- **The app** is where things are heard and decided: one button that listens, the phone's
  own recogniser, and the same correction pipeline as the Mac, with the same dictionary
  and rules, from `SayingTypeCore`. The sentence is shown, can be copied, and can be
  handed to the keyboard.
- **The keyboard** is how text reaches another app's cursor, because a keyboard is the
  only thing iOS lets put it there. A person switches it on in the system's settings. It
  types the sentence the app left for it, and in this build it tries whether it may
  listen by itself and says what the system answered.

Nothing is sent anywhere by this app. The recogniser is used only when it can work on the
device, the keyboard has no network code in it, and the log has what happened and never
a word. **One thing may leave the phone by the system's hand and the person's own act:
what is copied.** 複製 puts the sentence on the system's pasteboard, and with Universal
Clipboard on the system carries that to the person's other devices. Whether it should is
not decided; `docs/backlog.md`, P10.

Nothing dictated is written to disk except the one sentence a person hands to the
keyboard by pressing the button that says so: one file, removed by the keyboard as it
takes it, never typed if it cannot be removed, removed unread after ten minutes, and
asked to be kept locked while the phone is.

## What this build is for

Three questions that only a phone answers:

1. Does the phone recognise Mandarin as spoken in Taiwan (`zh-TW`) on the device? If it
   can only do so by sending the sound to Apple, the app says so and does not.
2. May a keyboard listen? Apple's documentation says a custom keyboard has no microphone.
   試鍵盤錄音 tries, one step at a time, and reports the step that stopped it and the
   system's error code.
3. Do the app and its keyboard share a folder when signed with a free Apple account? They
   do in the simulator, where nothing is signed.

What the keyboard becomes depends on the second answer. If it may listen, it dictates. If
not, it sends the person to the app to speak and types what comes back.

## Building

The Xcode project is here because an app with an extension cannot be made by SwiftPM
alone. It is the one `.xcodeproj` in the repository, and it holds no code: the sources
are the folders `App/` and `Keyboard/`, read from disk as they are, and everything else
comes from the package one folder up.

```bash
# for a simulator
xcodebuild -project iOS/SayingType.xcodeproj -scheme SayingType \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath .build/xcode-ios build

# for a phone, to see that it compiles, signed by nobody
xcodebuild -project iOS/SayingType.xcodeproj -scheme SayingType \
  -destination 'generic/platform=iOS' \
  -derivedDataPath .build/xcode-ios CODE_SIGNING_ALLOWED=NO build
```

The output is enormous; pipe it through `grep -E "error|BUILD"`.

## Putting it on a phone

**Not to be done without the person whose account it is.** A free Apple account registers
the bundle identifier the first time something is signed with it, and does not give it
back for a while. The user chose theirs on 2026-12-25 and it is on this machine only, in
`Config/Local.xcconfig`; `dev.sayingtype.SayingType` stays the placeholder in every file
git keeps, as on the Mac.

Done once, on 2026-12-25, for one phone, from the command line and with a free account;
`docs/measurements.md` section 51 has what happened.

1. In Xcode, Settings, Accounts: sign in, and click the account once. Until then Xcode
   has not asked Apple which team the account has, and nothing can be signed. If the
   keychain has no Apple Development certificate after that, Manage Certificates on the
   same page, the plus, Apple Development. **Do not choose a team in the project's
   Signing pane**: that writes it into the project file, which git keeps.
2. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig`, which git ignores,
   and put the team and the identifier in it. **The team identifier belongs to a person
   and never goes in the repository.**
3. With the phone connected by cable and unlocked:

   ```bash
   xcrun devicectl list devices          # the phone's identifier
   xcodebuild -project iOS/SayingType.xcodeproj -scheme SayingType -configuration Release \
     -destination 'id=…' -derivedDataPath .build/xcode-ios \
     -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
   xcrun devicectl device install app --device … \
     .build/xcode-ios/Build/Products/Release-iphoneos/SayingType.app
   ```

   The build registers the phone and the identifiers and fetches the two profiles. The
   keychain may ask for the Mac's password the first time something is signed.
4. On the phone, the first time: 設定 → 一般 → VPN 與裝置管理, and trust the developer.
   Until then the app is there and will not open.
5. A free account's build stops opening after seven days and has to be built and
   installed again.

**The build's output names the team and the identifier on nearly every line.** Keep it
out of anything that is shared.

Then, in the app, the keyboard symbol at the top right has the steps for switching the
keyboard on and a field to try it in.

## Looking at it without a phone

The simulator has no recogniser to hear with, and nobody to answer the system's
questions, so a debug build takes launch arguments (`App/Demo.swift`):

```bash
xcrun simctl boot "iPhone 17"
xcrun simctl install booted .build/xcode-ios/Build/Products/Debug-iphonesimulator/SayingType.app
xcrun simctl launch booted dev.sayingtype.SayingType \
  -SayingTypeDemoText "我昨天读奥德赛跟鼠疫，重复看了两次。"      # a sentence, as if heard
#  -SayingTypeDemoScreen keyboard     the page about the keyboard
#  -SayingTypeDemoScreen typing       that page, with its field taking the keys
#  -SayingTypeDemoHandoff YES         leave the sentence for the keyboard
xcrun simctl io booted screenshot /tmp/phone.png
```

A simulator booted this way has no window, and nothing is pressed in anybody's session.
To have the keyboard come up in it, with nobody to add it in the settings:

```bash
xcrun simctl spawn booted defaults write -g AppleKeyboards -array \
  "dev.sayingtype.SayingType.keyboard" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl shutdown booted && xcrun simctl boot "iPhone 17"
```

**Look at the photographs after any change to a screen**, as on the Mac.

## What is where

```
App/                       the app
  SayingTypePhoneApp.swift   the entry point
  DictationModel.swift       joins the button to the microphone, the engine and the pipeline
  DictationScreen.swift      the one screen
  KeyboardSteps.swift        how to switch the keyboard on, and a field to try it in
  PhoneRecorder.swift        the microphone, as 16 kHz mono
  Demo.swift                 launch arguments for photographs, debug builds only
Keyboard/                  the keyboard extension
  KeyboardViewController.swift   the one thing that reaches the text field
  KeyboardModel.swift            what the keys do
  KeyboardView.swift             how it is drawn
  MicrophoneProbe.swift          whether a keyboard may listen
Config/                    build settings, Info.plists, entitlements
SayingType.xcodeproj/      two targets and no code
```

What a tap means (`PhoneDictation`), which opening of the microphone is the live one
(`MicrophoneOpenings`), what becomes of a sentence when the app leaves the screen
(`Absence`) and the sentence left for the keyboard (`HandoffStore`) are in the
package, in `Sources/SayingTypePhone/`, so that they are tested on a Mac by
`./Scripts/test.sh` with no phone. The keyboard links that target and nothing else of the
package: a keyboard is given little memory, and holds no dictionary, no rules and no
engine.

## What it does not do

- No Qwen3-ASR. Whether a phone has the memory for it is a later question; the built-in
  recogniser is the one on the Mac that measured least accurate.
- No settings, no dictionary of one's own on the phone, no teaching a word, no history
  kept past the app being closed.
- No letters on the keyboard. The person's own keyboard is one press of the globe away.
- No icon. The logo is not decided.
- The words that explain Full Access are a first draft.
