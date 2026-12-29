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

On 2026-12-27 the user's own dictionary and rules were copied from the Mac into the app
on that phone, over the cable, and teaching the app a word was built. **That build went
onto the phone the same morning, from `25bb44a`, and the user taught it a word there:
「找到了，可以教，句子有改對」. Nothing else of it on a phone has been reported**; section 59.

That evening the smaller model joined it: a build of `b8947cb`, the model's five files
over the cable, and new signing, which lasts until 2027-01-03. The user chose the model.
It wrote a sentence as they had said it and, with the key in another app, a message of
three more; section 69. The next afternoon the keyboard with the round button followed, a
build of `5c5c8e6`, with new signing until 2027-01-04, and two hours later the ring that
moves with the voice and the filler rules, a build of `7ecea2b` with that same signing.

**On the phone since the morning of 2026-12-29, and not reported on yet: the trip**, a
build of `7fdb2db` with that same signing. The user asked on 2026-12-28 for a press of
the keyboard's button, with the app not standing by, to open the app, begin listening
and come back to where they were by itself. It had run in two simulators, where the one
thing it turns on could not be tried: a simulator never says which app the keyboard is
in. Section 71.

## What it is

One app, and a keyboard inside it.

- **The app** is where things are heard and decided: one button that listens, the phone's
  own recogniser, and the same correction pipeline as the Mac, with the same dictionary
  and rules, from `SayingTypeCore`. The sentence is shown and can be copied, and a word
  in it that was written wrongly can be taught.
- **The keyboard** is how text reaches another app's cursor, because a keyboard is the
  only thing iOS lets put it there. A person switches it on in the system's settings. It
  has a round button in the middle, the app's own button in the app's colours, with
  ， 。 ？ to its left and a delete, a space and a return to its right, and no letters.
  A keyboard may not listen, so the button asks the app to, and types the sentence that
  comes back. **It is red only while the app says the microphone is open**; pressed and
  not yet answered it is grey with a spinner. Under it stands the time while the app
  listens, and otherwise, in two short lines at the most, what a person has to do. A
  delete held down goes on deleting, a character at a time, and stops by itself after
  ten seconds if nothing stopped it sooner. This look is the user's choice of
  2026-12-27 and reached their phone the day after (`docs/backlog.md`, P21). **While
  the app listens, the ring round the button moves with the person's voice**, out
  when they speak and back when they do not, which they asked for on 2026-12-28 so as
  to see that they are heard; on their phone since that afternoon (P22).
- **What is said while thinking is not written**: 嗯 and 呃, and a word said twice while
  looking for the next one, 就是就是就是. The Mac has a switch for it and the phone has
  none, by the user's word on 2026-12-28. The rules are the Mac's, three of
  `rules/default.yaml`, and a `disable:` in a rule file of one's own switches one off.
- **Who writes the sentences can be chosen**, in the sheet behind 辨識 on the main
  screen: the phone's own recogniser, which it is until a person chooses, or Qwen3-ASR's
  0.6B, a gigabyte that also runs on the phone. That one cannot be chosen while its
  files are not on the phone: they come over a cable (below), and nothing in the app
  fetches them. Whatever it does not write, or not in time, the phone's own recogniser
  writes from the same sound, and the sentence's card says why
  (`docs/measurements.md` sections 66, 68 and 69).
- **Standing by** is what lets the app answer the key while another app is on the
  screen. 鍵盤待命, a switch on the app's main screen, puts up a small
  picture-in-picture window that says SayingType and 待命中; while it is up the system
  keeps the app running. **The microphone is opened only between a press of the key
  and the next**, and the window says 聆聽中 while it is. The window goes when the
  switch is turned off, when it is closed, or by itself ten minutes after the last
  sentence, or after it went up if there was none. Ten is the user's figure of
  2026-12-28, where it was five. That it goes by itself did not work behind another
  app until 2026-12-27, and has not been seen on a phone since
  (`docs/measurements.md` sections 62 and 64). It can be pushed off the edge of the
  screen, and by the user's account the key still works with it there.
- **With the app not standing by, a press of the keyboard's button is a trip**, asked
  for by the user on 2026-12-28. The keyboard opens SayingType, which listens at once,
  puts the window up and goes back by itself to the app the person was in, where the
  keyboard that comes up shows red and the clock, and a press ends the sentence and
  types it. After that the app is standing by, and the next sentence needs no trip.
  **Going back is not something Apple offers an app**, so this rests on two things
  Apple has not published: learning which app the keyboard is in, and opening that app
  again. The user chose it knowing that it may stop working with an update of iOS and
  that the App Store may refuse it. **When any of it fails the app stays in front,
  still recording, and one line says to swipe right along the bottom edge**; the
  recording is not broken off, and 取消 there keeps the sentence in the app. No trip is
  made without Full Access, from a field of SayingType itself, or while a sentence is
  still on its way. **A trip from a place that closes when it is left, such as a share
  sheet, Spotlight or a notification's reply, closes it, and what was typed there is
  lost**: nothing in the keyboard can tell such a place from any other. 測試資訊 says
  how the last trip went and never which app. Not yet on a phone; section 71.

Nothing is sent anywhere by this app. The recogniser is used only when it can work on the
device, the keyboard has no network code in it, and the log has what happened and never
a word. **For a trip the app learns which app the person was in**, uses that to go back
and for nothing else, holds it in memory until the return is decided, and then drops
it: it is in no file, no log, no address and nothing the screen shows. **One thing may leave the phone by the system's hand and the person's own act:
what is copied.** 複製 puts the sentence on the system's pasteboard, and with Universal
Clipboard on the system carries that to the person's other devices. Whether it should is
not decided; `docs/backlog.md`, P10.

Nothing dictated is written to disk except the one sentence that answers a press of the
keyboard's key: one file, written only while that keyboard says it is on the screen,
removed by the keyboard as it types it, never typed if it cannot be removed, removed by
the app seven seconds later if it was not taken, and asked to be kept locked while the
phone is. A sentence said with the app's own button is never written anywhere. **A word
a person teaches is kept**, at their press of 加入字典 and not before: the word that was
written and the word that was meant, in one file of their own dictionary.

**How loud the voice is, and nothing of what it says, is told to the keyboard while the
app listens for it**: one number and the moment it was read, in eight bytes of a file in
the folder the two share, for the ring round the keyboard's button. No sound crosses and
none can be made from it. It is there only for as long as a recording the keyboard asked
for, says nothing and is removed when that ends, and is never logged.

## A person's own dictionary and rules

The app reads two folders of the person's own, in its own container and not in the one
it shares with the keyboard, which holds no dictionary:
`Library/Application Support/SayingType/dictionary/` and `.../rules/`. They are read as
the Mac reads its own, after the shipped files, so the person's entry wins. **They are
looked at before every sentence and when the app comes back to the screen**, and read
again when a file has been added, changed or taken away; 測試資訊, at the foot of the
main screen, says how many terms and rules are in force and how many of the person's
files were read. A file that cannot be used is left out and named on the screen, and
dictation goes on.

Three ways for a file to get there were chosen by the user on 2026-12-27, in this order.

1. **Over the cable**, done that day for the Mac's own files:

   ```bash
   xcrun devicectl device copy to --device … \
     --domain-type appDataContainer --domain-identifier dev.sayingtype.SayingType \
     --source ~/Library/Application\ Support/SayingType/dictionary \
     --destination "Library/Application Support/SayingType/dictionary"
   ```

   and the same for `rules`. The identifier is the one the build was signed under, which
   is not the placeholder. **These are a person's own words: copy them and print nothing
   of them**, counts and exit codes only.

   `Scripts/phone-dictionary.sh` does it in the layout described below, and is the way
   to do it again:

   ```bash
   ./Scripts/phone-dictionary.sh              # stage and check; the phone is not touched
   ./Scripts/phone-dictionary.sh --to-phone   # then copy, read every file back, compare
   ```

   It stages what the loaders read and nothing else, checks that the Mac's taught words
   would be read last of the Mac's files, copies each folder onto the folder of its name
   on the one paired iPhone that is on a cable, and reads back the files it sent, those
   only, so that the phone's own lessons never come to the Mac. The identifier comes
   from `Config/Local.xcconfig`. It prints counts, yes or no, and exit codes; when
   `devicectl` fails, what that said is shown with the identifier, the phone's names and
   the files' names taken out. **It has no way to remove anything on the phone, and is
   not to be given one**, for the reason further down. **Its copy has been run against a
   stand-in for `devicectl` on invented files, and never against a phone**; the copies
   that are on the phone were made by hand (section 59).
2. **Taught in the app**: 教它一個詞 beside 複製 on the newest sentence, and from a long press
   on an earlier one. The wrong word is selected in the sentence, the right one typed,
   and the form says what the sentence would become before anything is kept. While a
   field holds Zhuyin's sound symbols, a word not yet chosen, nothing can be kept. It is
   the Mac's lesson, checked and kept by the same code (`TaughtTerms`), in
   `added-in-app.yaml`, the one file of the person's that the app writes. 教過的詞, from the
   toolbar, lists what that file says and takes a word back with a swipe, since a phone
   has no file to open.
3. **Imported from the Files app**: not built.

**Lessons from the Mac and lessons from the phone are two files**, on the one phone
since 2026-12-27. `added-in-app.yaml` is what teaching writes on either machine, so a
Mac's file of that name, copied as it is, is the file the phone would write into, and
the next copy would write over what the phone was taught. The layout that keeps them
apart: the Mac's taught file goes over as a file in `projects/` whose name sorts after
every other there, and no `added-in-app.yaml` is copied. Last in `projects/` is where it
is read after every other file of the Mac's and before the phone's own lessons, which
then have the last word; `CarriedLessonsTests` holds that this gives the dictionary the
Mac has.

**Never give `devicectl device copy to` `--remove-existing-content true` for this
container.** Its help says it removes files from the destination directory. Tried on
test files in a phone's temporary space, it emptied the whole space the copy was made
into and left only the folder copied: here it would take the rules and the app's
preferences with the old dictionary. Without it, a folder copied onto one that is there
writes over a file of the same name and leaves the others, so a copy staged with no
`added-in-app.yaml` cannot touch the phone's own lessons. A file taken away on the Mac
stays on the phone: nothing here deletes one file there. Section 59.

**The folders are in the phone's backups**, iCloud's if that is on, by the user's word
on 2026-12-27; nothing marks them to be left out.

## The smaller model, over the cable

Whoever chooses Qwen3-ASR 0.6B under 辨識 needs its five files on the phone, a gigabyte
beside the app, and this version of the app does not fetch them:

```bash
./Scripts/phone-model.sh              # find them on this Mac and check them; the phone is not touched
./Scripts/phone-model.sh --to-phone   # then copy them, and list what arrived
```

Open 辨識 in the app once before the copy: that makes the folder and marks it as not for
backup. The files are held to the published sizes and SHA-256 here, and again by the app,
which reads them before the model can be chosen. When the app says 檔案不對 or
檔案不完整, press 刪掉模型 and copy again. **It has no way to remove anything on the
phone, and is not to be given one.** The half that touches a phone has run once, on
2026-12-27: 30 s, five files of five. A copy is asked of the phone's owner each time.
Sections 68 and 69.

## How the key and the app talk

Through the folder the two share, and nothing else. The keyboard writes a request with
the press's own identifier and posts a notification that says only "look"; the app takes
the request once and writes what it is doing. **A start is acted on only fresh, with the
window up. A stop is obeyed whenever a recording is in hand.** While it listens for the
key the app expects the keyboard to say twice a second that it is still on the screen,
and ends the recording, keeping the sentence, when it has not for three seconds. The
keyboard has no network code and no claim on the microphone.

**A trip adds one thing to that: the keyboard opens the app, by its address, and the
address means nothing.** Any program on the phone can open it, so it is one more "look":
what is acted on is a request for a trip in the folder, removed first and no more than
three seconds old, and what an address says after its name is not read. Opened with
nothing in the folder, or with a request that is old or was made from a field of the
app's own, the app shows its ordinary screen and opens no microphone. The request
carries the process number of the app the keyboard is in, **a number and never a
name**; the app believes the name the system gives only when it comes with that number
(`HostPairing`). The recording a trip begins has no keyboard watching it at first: in
front the app's own screen and limit hold it, and once the app is no longer in front a
keyboard has eight seconds to say that it is there for it, once, and three after that
as for any other. None in that time, and it ends with its sentence kept in the app.

**One thing crosses another way: how loud the voice is, twenty times a second.** A file
written whole is wrong for that, so the app makes a file of eight bytes for each
recording the key asked for, and both programs map it into their memory
(`LoudnessLine`): the app stores a word there and the keyboard loads it at every frame
of the screen, and neither asks the system for anything to do so. **Not the state of a
Darwin notification**, which would need no file: any program on the phone could read
that, and write it. The keyboard believes a number for a quarter of a second, so that
an app that was stopped leaves the ring at rest, and has the bytes mapped and the
screen's clock running only while the app says it is listening for it (`VoiceRing`).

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
5. A free account's build stops opening when its two profiles end, seven days after
   Apple made them. **Installing it again does not add to that**: a build made without
   `-allowProvisioningUpdates` is signed with the profiles already on the Mac and ends
   when they do. New ones have to come from Apple, which is what that flag is for.
   They come before the old ones have ended if those are out of the way: on 2026-12-27,
   with five days left, the two were moved out of
   `~/Library/Developer/Xcode/UserData/Provisioning Profiles` and the build brought two
   new ones. With the old ones left there it has not been tried. Section 69.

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
#  -SayingTypeDemoScreen facts        the test facts opened
#  -SayingTypeDemoScreen teach        the form for teaching a word, on that sentence
#      -SayingTypeDemoHeard "…" -SayingTypeDemoMeant "…"   its two fields filled in
#      -SayingTypeDemoSelect "4,3"    three characters selected, from the fifth
#      -SayingTypeDemoPress keep      加入字典 pressed at the first change of a field
#  -SayingTypeDemoScreen kept         that lesson kept, which writes a file
#  -SayingTypeDemoScreen taught       the list of what was taught
#  -SayingTypeDemoScreen forgot       that lesson taken back, and the list
#  -SayingTypeDemoScreen recogniser   the sheet behind 辨識; notices, the licences in it;
#                                     delete, the question 刪掉模型 asks
#      -SayingTypeDemoPress choose    the model chosen, or delete, deleted: saved and done
#  -SayingTypeDemoNote model          an explanation open: model, fullStop, standby
#  -recogniser qwen3-asr-0.6b         the 0.6B chosen; its files have to be in the
#                                     simulator's own models folder, the real ones
#  -SayingTypeDemoModel answers       something stands in for the model: answers, silent,
#                                     refuses, hangs, slow, loading, broken
#      -SayingTypeDemoMemory 2000     megabytes the phone is said to have left
#      -SayingTypeDemoCheckSeconds 30 the reading of its files made that much longer
#  -dropsFinalFullStop YES            句尾加句號 switched off
xcrun simctl io booted screenshot /tmp/phone.png
```

**For photographs, build it signed by nobody and under the placeholder**:
`CODE_SIGNING_ALLOWED=NO APP_IDENTIFIER=dev.sayingtype.SayingType DEVELOPMENT_TEAM=`
after `build` on the first command above. A build made that way on 2026-12-27 had
neither the team nor the identifier in any file of its derived data, and installed and
ran in the simulator. It has no entitlements, so no folder shared with the keyboard,
which 測試資訊 says; the keyboard's key cannot be tried in it.

A simulator booted this way has no window, and nothing is pressed in anybody's session.
A simulated iPhone has no picture in picture: the switch is disabled there and a line
says so. A simulated iPad has it. **A build for a simulator has no microphone in it**
(`App/Microphone.swift`): the microphone a simulator opens is the Mac's, macOS asks the
person at the Mac about it, and a trip begins a recording with nobody pressing anything
in the app. So since 2026-12-28 such a build listens to nothing, always, with no switch
that says otherwise; what it "hears" is silence, and with `-SayingTypeDemoText` a
stand-in writes the sentence.
To have the keyboard come up in it, with nobody to add it in the settings:

```bash
xcrun simctl spawn booted defaults write -g AppleKeyboards -array \
  "dev.sayingtype.SayingType.keyboard" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn booted defaults write -g AppleKeyboardsExpanded -int 1
xcrun simctl shutdown booted && xcrun simctl boot "iPhone 17"
```

Without the second line a simulator makes the list again from its language when it
starts, and the system's keyboard comes up instead.

**Nothing presses the keyboard's button there, and it could ask nobody if it were
pressed.** So that its faces can be photographed, a debug build for a simulator, and no
other build, reads what to show from the simulator's own settings
(`Keyboard/KeyboardDemo.swift` lists the states), and reaches each by the calls that
reach it on a phone:

```bash
xcrun simctl spawn booted defaults write -g SayingTypeDemoKey listening
xcrun simctl spawn booted defaults write -g SayingTypeDemoKeySeconds 12
xcrun simctl launch booted dev.sayingtype.SayingType \
  -SayingTypeDemoText "今天下午三點開會。" -SayingTypeDemoScreen typing
xcrun simctl spawn booted defaults delete -g SayingTypeDemoKey     # the real keyboard again
```

With no such setting the keyboard there is the real one without Full Access.

**For a film of the ring that follows the voice**, `SayingTypeDemoKeyLevels` is what the
app would say of the loudness, one number for each twentieth of a second with commas
between, made beforehand from a recording; no microphone is asked for. The keyboard says
them where an app would, in a file of its own that it maps a second time to read, so
that from there on what is filmed is what a phone does. `xcrun simctl io booted
recordVideo` films it.

**A trip can be run there, as far as "which app".** A simulator says Full Access is
off, has no window on an iPhone, and its record never names the app the keyboard is in
(section 71). Four settings stand in for those, in a simulator's debug build and no
other, and everything else is then what a phone does: the request, the app opened by
its address, the two ways back, the keyboard that takes the recording, the sentence
typed.

```bash
xcrun simctl spawn booted defaults write -g SayingTypeDemoText "今天下午三點開會"
xcrun simctl spawn booted defaults write -g SayingTypeDemoFullAccess -bool YES
xcrun simctl spawn booted defaults write -g SayingTypeDemoWindow pretend    # an iPhone; an iPad has a real one
xcrun simctl spawn booted defaults write -g SayingTypeDemoHost com.apple.Preferences
#  SayingTypeDemoWay address       the first way back is said to be missing, so the second is tried
#  SayingTypeDemoKey trip          for a photograph: opening, taken, noApp, busy
```

They are written for every program in the simulator, since the keyboard starts the app
with no arguments. **The build has to carry its entitlements for this**, or the two
share no folder: `CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO`.
**Such a build holds the team's identifier in every program of it, taken from Xcode's
own accounts, even when made from a copy with no `Local.xcconfig`**: delete it and the
log of its build when done, and share neither. Nothing in the repository presses the
keyboard's button; the presses of section 71 were made by a test kept outside it.

**Look at the photographs after any change to a screen**, as on the Mac.

## What is where

```
App/                       the app
  SayingTypePhoneApp.swift   the entry point
  DictationModel.swift       joins the button to the microphone, the engine and the pipeline
  DictationScreen.swift      the one screen
  Teaching.swift             teaching a word from a sentence, and what was taught
  Recogniser.swift           the row and the sheet where who writes is chosen, its words
  ChosenModel.swift          the one place the 0.6B's engine is made, and its stand-ins
  KeyboardSteps.swift        how to switch the keyboard on, and a field to try it in
  PhoneRecorder.swift        the microphone, as 16 kHz mono, and the one kind of session
  Standby.swift              the small window, and the picture drawn into it
  HostApp.swift              for a trip: which app the keyboard was in, and the ways back;
                             the one file in the app that uses what Apple has not published
  Microphone.swift           what the app asks of a microphone, and the nothing a simulator has
  Demo.swift                 launch arguments for photographs, debug builds only
  Assets.xcassets/           the icon, as the user's logo pack gave it
Keyboard/                  the keyboard extension
  KeyboardViewController.swift   the one thing that reaches the text field, and the screen's clock
  KeyboardModel.swift            joins the key to the shared folder and the field
  KeyboardView.swift             how it is drawn
  KeyboardDemo.swift             states to photograph and a voice to film, in a simulator's debug build only
Shared/                    compiled into both programs
  RoundFace.swift            the round button that listens, as the app and the keyboard draw it
  Runtime.swift              looks a method up by name and holds it to its shape before a call
Config/                    build settings, Info.plists, entitlements
SayingType.xcodeproj/      two targets and no code
```

**The icon is the iOS set of the user's logo pack, as it came** (2026-12-27, at their
word 「logo 套用所有應用」): `App/Assets.xcassets/AppIcon.appiconset`, one image 1024 pixels a
side with its dark and its tinted form, the same bytes as the pack's. Nothing in it is
redrawn or recoloured here; a change to the logo is a new pack from the user, and the
pack's originals are in `branding/`. The app's target names the set
(`ASSETCATALOG_COMPILER_APPICON_NAME`). The keyboard has no icon of its own and the
build asks for none. **Seen on a simulator's Home Screen in its ordinary form and
nowhere else**: the dark and tinted forms are in the compiled catalog, which was read,
and nobody has looked at them on a Home Screen, since a simulator's appearance does not
change how icons are drawn there. It went onto the phone with the build of 2026-12-27,
and nobody has said how it looks there.

What a tap means (`PhoneDictation`), which opening of the microphone is the live one
(`MicrophoneOpenings`), what becomes of a sentence when the app leaves the screen
(`Absence`), the sentence left for the keyboard (`HandoffStore`), what the keyboard's
key does (`KeyDictation`), which face the round button shows in either program
(`ButtonFace`), when a held delete lets the next character go (`HeldDelete`), what the
keyboard says under its button (`KeyWords`), how loud the voice is and the bytes it
crosses in (`Loudness`, `LoudnessLine`), how far out that puts the ring round the
keyboard's button and how much room the ring has (`VoiceRing`, `KeyboardRoom`), whether
a field holds a word still being
chosen (`HalfTyped`), and what passes between the key and the app and what the app does
about it (`KeySignal`, `KeyAnswer`, `KeyWatch`, `StandingBy`), and a trip, with whether
a name is believed, the addresses of the second way back and its words (`Trip`,
`HostPairing`, `ReturnAddress`, `TripWords`) are in the package, in
`Sources/SayingTypePhone/`, so that they are tested on a Mac by `./Scripts/test.sh` with
no phone. So are those for the second recogniser: what a person chose (`PhoneSettings`),
who writes a sentence and when the model is held (`ModelUse`), and the carrying out of it
(`ModelRunner`). The keyboard links that target and nothing else of the package: a
keyboard is given little memory, and holds no dictionary, no rules and no engine.

## What it does not do

- No Qwen3-ASR of the size the Mac runs, which is 2.5 GB and has not been tried on a
  phone. The smaller one is what a person may choose here, and **nothing in the app
  downloads it**: that is built only if some days of use say it is worth keeping
  (backlog P7). Sections 61, 62, 63, 65, 66, 68 and 69.
- No Whisper either. It was tried once on a phone, in a build that is not in the
  repository, on three invented sentences in a generated voice: behind the window its
  626 MB model took 2.0 to 2.7 s a sentence on the Neural Engine and over 7 s on the
  processor alone. Whether to build it is backlog P7, with what it would take.
  `docs/measurements.md` sections 57 and 60.
- No settings, and no history kept past the app being closed.
- No file of one's own brought in from the Files app, no rule written on the phone, no
  changing how a term itself is written, and no lesson taught on the phone going back
  to the Mac.
- No letters on the keyboard. The person's own keyboard is one press of the globe away.
- No refusing a trip from a place that closes when it is left: a share sheet, Spotlight,
  a notification's reply. And no trip that is known to work on a phone, yet.
- No way to carry a sentence to the keyboard afterwards. One that did not reach its
  field is in the app, to be copied.
- The words that explain Full Access are a first draft.
