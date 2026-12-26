# SayingType on a phone

A test build, begun on 2026-12-25 on the `ios` branch, for one person's phone. The first
form of it ran there that day. The keyboard's key and the app standing by for it were
built on 2026-12-26 and tried on that phone the same night. By the user's account the
orange dot came on and the sentence was typed, with some words misheard; with the
window pushed off the edge of the screen the key still worked, and the dot went out
after the stop; and when they left a note for the home screen or another app without
pressing stop, the dot went out, nothing was typed, and the sentence was in the app's
list. **Those three reports are all this build has behind it on a phone**: how many
sentences, how many times and how many seconds were not reported. What is and is not
known is in `docs/measurements.md`, sections 51, 52, 54 and 56.

## What it is

One app, and a keyboard inside it.

- **The app** is where things are heard and decided: one button that listens, the phone's
  own recogniser, and the same correction pipeline as the Mac, with the same dictionary
  and rules, from `SayingTypeCore`. The sentence is shown and can be copied.
- **The keyboard** is how text reaches another app's cursor, because a keyboard is the
  only thing iOS lets put it there. A person switches it on in the system's settings. It
  is one key with a microphone on it. A keyboard may not listen, so the key asks the app
  to, and types the sentence that comes back.
- **Standing by** is what lets the app answer the key while another app is on the
  screen. 鍵盤待命, a switch on the app's main screen, puts up a small
  picture-in-picture window that says SayingType and 待命中; while it is up the system
  keeps the app running. **The microphone is opened only between a press of the key
  and the next**, and the window says 聆聽中 while it is. The window goes when the
  switch is turned off, when it is closed, or by itself after five minutes with no
  sentence. It can be pushed off the edge of the screen, and by the user's account the
  key still works with it there.

Nothing is sent anywhere by this app. The recogniser is used only when it can work on the
device, the keyboard has no network code in it, and the log has what happened and never
a word. **One thing may leave the phone by the system's hand and the person's own act:
what is copied.** 複製 puts the sentence on the system's pasteboard, and with Universal
Clipboard on the system carries that to the person's other devices. Whether it should is
not decided; `docs/backlog.md`, P10.

Nothing dictated is written to disk except the one sentence that answers a press of the
keyboard's key: one file, written only while that keyboard says it is on the screen,
removed by the keyboard as it types it, never typed if it cannot be removed, removed by
the app seven seconds later if it was not taken, and asked to be kept locked while the
phone is. A sentence said with the app's own button is never written anywhere.

## How the key and the app talk

Through the folder the two share, and nothing else. The keyboard writes a request with
the press's own identifier and posts a notification that says only "look"; the app takes
the request once and writes what it is doing. **A start is acted on only fresh, with the
window up. A stop is obeyed whenever a recording is in hand.** While it listens for the
key the app expects the keyboard to say twice a second that it is still on the screen,
and ends the recording, keeping the sentence, when it has not for three seconds. Nothing
in the app answers an address, and the keyboard has nothing that opens an app, no
network code and no claim on the microphone.

## What a phone has answered

1. The phone recognises Mandarin as spoken in Taiwan (`zh-TW`) on the device, and goes on
   doing so when the app is not on the screen.
2. A keyboard may not listen: refused fourteen times of fourteen.
3. The app and its keyboard do share a folder when signed with a free Apple account.
4. An app whose picture-in-picture window is up is asked from the keyboard and opens the
   microphone in under 0.2 s. **A record-only audio session takes the window down**; the
   app's is play-and-record from launch for that reason and must stay so.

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

**The products name the team too, a simulator's included.** A simulator build made on
2026-12-26 from a copy of the sources with no `Local.xcconfig` in it, under the
placeholder identifier, carried the team identifier 64 times: as the prefix of
`application-identifier` in the simulated entitlements (`SayingType.app-Simulated.xcent`,
`Entitlements-Simulated.plist`, and the keyboard's), and inside the app's and the
keyboard's binaries, where those entitlements are embedded. Its log, with the private
names taken out, had none. `DEVELOPMENT_TEAM` is empty in `Shared.xcconfig`; where Xcode
took the team from was not established. One thing points somewhere. A simulator build
made on the morning of 2026-12-25, whose newest file was of 11:01, 449 MB, had neither
private value in it; it was made before Xcode's preferences held a team for the account,
which they did from about 17:39 that day (`docs/measurements.md` section 51). The build
of 2026-12-26 was made the same way, for a simulator from sources with no
`Local.xcconfig`, and carried the team. That points to the team Xcode holds for the
account that is signed in, and proves nothing: it is one build before and one after.
What follows: **no product is ever shared or attached, whatever it was built for**, only
photographs and logs with the names taken out, and a product is deleted when it is done
with.

Then, in the app, the keyboard symbol at the top right has the steps for switching the
keyboard on and a field to try it in. After that: 鍵盤待命 on the main screen, another
app, the globe to the SayingType keyboard, and the key.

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
xcrun simctl io booted screenshot /tmp/phone.png
```

A simulator booted this way has no window, and nothing is pressed in anybody's session.
A simulated iPhone has no picture in picture: the switch is disabled there and a line
says so. A simulated iPad has it. **Never put the window up in a simulator and send it a
request: the microphone a simulator opens is the Mac's**, and macOS asks the person at
the Mac about it.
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
  PhoneRecorder.swift        the microphone, as 16 kHz mono, and the one kind of session
  Standby.swift              the small window, and the picture drawn into it
  Demo.swift                 launch arguments for photographs, debug builds only
Keyboard/                  the keyboard extension
  KeyboardViewController.swift   the one thing that reaches the text field
  KeyboardModel.swift            joins the key to the shared folder and the field
  KeyboardView.swift             how it is drawn
Config/                    build settings, Info.plists, entitlements
SayingType.xcodeproj/      two targets and no code
```

What a tap means (`PhoneDictation`), which opening of the microphone is the live one
(`MicrophoneOpenings`), what becomes of a sentence when the app leaves the screen
(`Absence`), the sentence left for the keyboard (`HandoffStore`), what the keyboard's
key does (`KeyDictation`), and what passes between the key and the app and what the app
does about it (`KeySignal`, `KeyAnswer`, `KeyWatch`, `StandingBy`) are in the
package, in `Sources/SayingTypePhone/`, so that they are tested on a Mac by
`./Scripts/test.sh` with no phone. The keyboard links that target and nothing else of the
package: a keyboard is given little memory, and holds no dictionary, no rules and no
engine.

## What it does not do

- No Qwen3-ASR, and not as the Mac runs it for as long as a sentence is recognised with
  the app off the screen: an app that is not in front is refused the graphics processor,
  and on the processor it took 140 s for one sentence on the Mac. The built-in recogniser
  is the one on the Mac that measured least accurate. Whether Whisper's 626 MB model
  would do better on a phone is backlog P7; nothing has been tried on one.
  `docs/measurements.md` section 57.
- No settings, no dictionary of one's own on the phone, no teaching a word, no history
  kept past the app being closed.
- No letters on the keyboard. The person's own keyboard is one press of the globe away.
- No dictating from the keyboard unless the app is standing by, and the window is put up
  by hand each time: the system starts one only at a person's tap.
- No way to carry a sentence to the keyboard afterwards. One that did not reach its
  field is in the app, to be copied.
- No icon. The logo is not decided.
- The words that explain Full Access are a first draft.
