#!/bin/bash
# Carries a person's own dictionary and rules from this Mac to the phone app, over the
# cable, and shows that what arrived is what was sent.
#
#   Scripts/phone-dictionary.sh              stage and check; the phone is not touched
#   Scripts/phone-dictionary.sh --to-phone   the same, then copy to the one iPhone on a
#                                            cable, read every file back and compare
#
# The files are a person's own. This prints counts, yes or no, and exit codes: never a
# term, never a file's name, never the app's identifier and never anything that names
# the phone. What it stages and what it reads back are deleted when it ends, however it
# ends.
#
# What is staged is what the loaders read and nothing else: the .yaml files of
# dictionary/, those of dictionary/projects/, and those of rules/. One file changes its
# name on the way. The words taught in the Mac app, added-in-app.yaml, are staged as the
# last name in projects/, because the phone keeps the words taught on it under that same
# name: carried under its own name, the Mac's file would write over the phone's lessons.
# So no added-in-app.yaml is ever staged, and a copy cannot touch the phone's.
#
# THERE IS NO OPTION THAT REMOVES ANYTHING ON THE PHONE, AND NONE IS TO BE ADDED.
# `devicectl device copy to --remove-existing-content true` empties the whole space the
# copy is made into, not the folder it names: tried on test files, it took a folder
# beside the destination with it, and in the app's container it would take the rules,
# the phone's taught words and the app's preferences (docs/measurements.md section 59).
# A folder copied onto one that is there writes over files of the same name and leaves
# the rest. So a file taken away or renamed on the Mac stays on the phone, and this says
# so when it ends; nothing here deletes one file there.
#
# SAYINGTYPE_OWN names another folder to stage from, one that holds dictionary/ and
# rules/, for trying this on invented files. Such a folder is never copied to a phone.
#
# How it ends: 0 done; 1 nothing to carry; 2 asked for wrongly; 3 a file's name is in the
# way of the Mac's taught words; 4 the staging is not a true copy; 5 the app's identifier
# or exactly one iPhone on a cable could not be found; 6 devicectl failed, and what it
# said follows with every name taken out; 7 what came back from the phone is not what
# was sent.
set -euo pipefail
shopt -s nullglob

usage() { sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; }

TO_PHONE=no
case "${1:-}" in
  "") ;;
  --to-phone) TO_PHONE=yes ;;
  -h | --help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
[ $# -le 1 ] || { usage >&2; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PERSONS="$HOME/Library/Application Support/SayingType"
OWN="${SAYINGTYPE_OWN:-$PERSONS}"
# The Mac's taught words, as the phone is to read them: after every other file of the
# Mac's, as the Mac reads them, and before the phone's own.
TAUGHT="added-in-app.yaml"
CARRIED="zz-taught-on-mac.yaml"
# Where the phone app keeps them, inside its own container.
REMOTE="Library/Application Support/SayingType"

if [ "$TO_PHONE" = yes ] && [ "$OWN" != "$PERSONS" ]; then
  echo "SAYINGTYPE_OWN is set: a folder that is not the person's own is never copied to a phone" >&2
  exit 2
fi
if [ ! -d "$OWN/dictionary" ] && [ ! -d "$OWN/rules" ]; then
  echo "neither dictionary/ nor rules/ is in the folder to stage from: nothing to carry" >&2
  exit 1
fi

WORK="$(mktemp -d -t sayingtype-phone)"
chmod 700 "$WORK"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM HUP
STAGE="$WORK/staged"
mkdir -p -m 700 "$STAGE"

# --- Staging ---------------------------------------------------------------------------

# Copies the .yaml files of one folder that are not hidden, which is what the loaders
# take, and says how many.
stage() { # <from> <to>
  local count=0 file
  [ -d "$1" ] || { echo 0; return; }
  mkdir -p -m 700 "$2"
  for file in "$1"/*.yaml; do
    [ -f "$file" ] || continue
    cp -p "$file" "$2/"
    count=$((count + 1))
  done
  echo "$count"
}

TOP=$(stage "$OWN/dictionary" "$STAGE/dictionary")
PROJECTS=$(stage "$OWN/dictionary/projects" "$STAGE/dictionary/projects")
RULES=$(stage "$OWN/rules" "$STAGE/rules")

if [ -e "$STAGE/dictionary/projects/$CARRIED" ]; then
  echo "a file in projects/ already has the name the Mac's taught words are carried under: stopping" >&2
  exit 3
fi
HAS_TAUGHT=no
if [ -f "$STAGE/dictionary/$TAUGHT" ]; then
  HAS_TAUGHT=yes
  mkdir -p -m 700 "$STAGE/dictionary/projects"
  mv "$STAGE/dictionary/$TAUGHT" "$STAGE/dictionary/projects/$CARRIED"
  TOP=$((TOP - 1))
  PROJECTS=$((PROJECTS + 1))
fi
rmdir "$STAGE/dictionary/projects" 2>/dev/null || true
rmdir "$STAGE/dictionary" "$STAGE/rules" 2>/dev/null || true

echo "staged: $TOP dictionary files, $PROJECTS in projects/, $RULES rule files"
echo "the Mac has taught words: $HAS_TAUGHT"

# --- What the staging must be, checked and not assumed ------------------------------------

# Every staged file, as a path under the staged folder, in one order.
LIST="$WORK/list"
(cd "$STAGE" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$LIST"
STAGED=$(wc -l < "$LIST" | tr -d ' ')
if [ "$STAGED" -eq 0 ]; then
  echo "no .yaml file to carry" >&2
  exit 1
fi

# Where a staged file came from on this Mac.
origin() { # <path under the staged folder>
  if [ "$1" = "dictionary/projects/$CARRIED" ]; then
    echo "$OWN/dictionary/$TAUGHT"
  else
    echo "$OWN/$1"
  fi
}

SAME=0
while IFS= read -r path <&3; do
  if cmp -s "$STAGE/$path" "$(origin "$path")"; then SAME=$((SAME + 1)); fi
done 3< "$LIST"
echo "staged files that are their originals byte for byte: $SAME of $STAGED"
[ "$SAME" -eq "$STAGED" ] || { echo "the staging is not a true copy: stopping" >&2; exit 4; }

if [ -e "$STAGE/dictionary/$TAUGHT" ]; then
  echo "a taught file was staged under its own name: stopping" >&2
  exit 4
fi
echo "no taught file under the phone's own name is staged: yes"

if [ "$HAS_TAUGHT" = yes ]; then
  # The loader reads projects/ in the order Swift puts the files' paths in, which is the
  # order of their characters once a name is made whole: a letter and its accent kept
  # apart on disk count as the one letter. Sorting the bytes as stored is not that order,
  # so the question is asked here the way the loader asks it, and answered yes or no: no
  # name of a file leaves the program that reads them.
  LAST=$(cd "$STAGE/dictionary/projects" && /usr/bin/python3 -I -c '
import os, sys, unicodedata
whole = lambda name: unicodedata.normalize("NFC", name)
names = [n for n in os.listdir(".") if n.endswith(".yaml") and not n.startswith(".")]
print("yes" if whole(max(names, key=whole)) == sys.argv[1] else "no")' "$CARRIED")
  if [ "$LAST" != yes ]; then
    echo "a file in projects/ would be read after the Mac's taught words, which on the Mac are read last: stopping" >&2
    echo "(its name sorts after the name they are carried under, as a name that begins with zzz, with ~ or in Chinese does)" >&2
    exit 3
  fi
  echo "the Mac's taught words are the last file read in projects/: yes"
fi

if [ "$TO_PHONE" = no ]; then
  echo "the phone was not touched; --to-phone copies what was staged"
  exit 0
fi

# --- The phone ---------------------------------------------------------------------------

CONFIG="$ROOT/iOS/Config/Local.xcconfig"
[ -f "$CONFIG" ] || { echo "iOS/Config/Local.xcconfig is not there: the app's identifier is not known" >&2; exit 5; }
APP=$(awk -F' *= *' '$1 == "APP_IDENTIFIER" { print $2 }' "$CONFIG" | tr -d ' \r' | tail -1)
[ -n "$APP" ] || { echo "Local.xcconfig names no APP_IDENTIFIER" >&2; exit 5; }

# The one iPhone on a cable. The listing names the phone and its owner, so it is read
# here and deleted, and only what must be kept out of sight is kept.
DEVICES="$WORK/devices.json"
xcrun devicectl list devices --json-output "$DEVICES" > /dev/null 2>&1 < /dev/null || {
  echo "devicectl could not list devices" >&2; exit 5; }
FOUND="$WORK/found"
/usr/bin/python3 -I - "$DEVICES" > "$FOUND" << 'PY'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
ours = [d for d in devices
        if d.get("hardwareProperties", {}).get("reality") == "physical"
        and d.get("connectionProperties", {}).get("transportType") == "wired"
        and d.get("connectionProperties", {}).get("pairingState") == "paired"]
print(len(ours))
if len(ours) == 1:
    d = ours[0]
    hardware, properties = d.get("hardwareProperties", {}), d.get("deviceProperties", {})
    print(d["identifier"])
    # Everything else that names this phone, to be kept out of anything printed.
    for value in (hardware.get("udid"), hardware.get("serialNumber"), hardware.get("ecid"),
                  properties.get("name")):
        if value not in (None, ""):
            print(value)
PY
rm -f "$DEVICES"
COUNT=$(sed -n 1p "$FOUND")
if [ "$COUNT" != 1 ]; then
  echo "paired iPhones on a cable: $COUNT, and it has to be exactly one" >&2
  exit 5
fi
PHONE=$(sed -n 2p "$FOUND")
# What may not be shown: the app's identifier, the team, everything that names the phone,
# and the names of the person's files, which is every name staged.
UNSAID="$WORK/unsaid"
{
  echo "$APP"
  awk -F' *= *' '$1 == "DEVELOPMENT_TEAM" { print $2 }' "$CONFIG" | tr -d ' \r' | tail -1
  sed -n '2,$p' "$FOUND"
  while IFS= read -r path <&3; do basename "$path"; basename "$path" .yaml; done 3< "$LIST"
} > "$UNSAID"
rm -f "$FOUND"

# What devicectl says, with all of that taken out. It is shown only when a step fails.
unsaid() {
  /usr/bin/python3 -I -c '
import re, sys
text = sys.stdin.read()
values = {line.rstrip("\n") for line in open(sys.argv[1], encoding="utf-8")}
# A name as short as two characters would take pieces out of every other word.
for value in sorted((v for v in values if len(v) > 2), key=len, reverse=True):
    text = re.sub(re.escape(value), "[not shown]", text, flags=re.IGNORECASE)
sys.stdout.write(text)' "$UNSAID"
}

# Runs one devicectl step, says how it ended, and stops everything if it failed.
step() { # <what it is> <devicectl arguments...>
  local what="$1" said="$WORK/said" code=0
  shift
  xcrun devicectl "$@" > "$said" 2>&1 < /dev/null || code=$?
  if [ "$code" -ne 0 ]; then
    echo "$what: exit $code" >&2
    unsaid < "$said" >&2
    rm -f "$said"
    exit 6
  fi
  rm -f "$said"
}

# A folder is copied onto the folder of the same name. No removal: see the top of this file.
for folder in dictionary rules; do
  [ -d "$STAGE/$folder" ] || continue
  step "copying $folder/ to the phone" device copy to --device "$PHONE" \
    --domain-type appDataContainer --domain-identifier "$APP" \
    --source "$STAGE/$folder" --destination "$REMOTE/$folder"
  echo "copied $folder/ to the phone: exit 0"
done

# Read back and compared with what was staged: a file at a time, and only the files that
# were sent, so that the words taught on the phone are never brought to this Mac.
BACK="$WORK/back"
ARRIVED=0
while IFS= read -r path <&3; do
  mkdir -p -m 700 "$(dirname "$BACK/$path")"
  step "reading a file back from the phone" device copy from --device "$PHONE" \
    --domain-type appDataContainer --domain-identifier "$APP" \
    --source "$REMOTE/$path" --destination "$BACK/$path"
  if cmp -s "$STAGE/$path" "$BACK/$path"; then ARRIVED=$((ARRIVED + 1)); fi
done 3< "$LIST"
echo "read back from the phone and the same byte for byte: $ARRIVED of $STAGED"
[ "$ARRIVED" -eq "$STAGED" ] || { echo "what is on the phone is not what was sent" >&2; exit 7; }

echo "nothing on the phone was removed: a file taken away or renamed on this Mac is still there"
echo "the words taught on the phone were not touched"
