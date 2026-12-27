#!/bin/bash
# Carries the model a person may choose on the phone, Qwen3-ASR 0.6B, from this Mac to
# the phone app, over the cable.
#
#   Scripts/phone-model.sh              find the five files and check them; the phone is not touched
#   Scripts/phone-model.sh --to-phone   the same, then copy them to the one iPhone on a
#                                       cable and list what arrived
#
# IT FETCHES NOTHING. The files are on this Mac already, or it stops and says so.
#
# The model's files are their publisher's, the same for everybody, so their names and
# sizes are printed. What is never printed is the app's identifier and anything that
# names the phone. What is staged is deleted when this ends, however it ends.
#
# A model's folder as it was fetched holds more than the model: a README, a chat
# template, an index. Only the five files the engine reads go to the phone, and each is
# held first to the size and the SHA-256 the engine holds it to
# (`Qwen3ASREngine.published`; a test keeps the rows below the same as those). A file
# that is not the published one stops this before the phone is touched. The staging is
# a clone where the disk can make one, so it takes no second gigabyte.
#
# THERE IS NO OPTION THAT REMOVES ANYTHING ON THE PHONE, AND NONE IS TO BE ADDED.
# `devicectl device copy to --remove-existing-content true` empties the whole space the
# copy is made into, not the folder it names (docs/measurements.md section 59): in the
# app's container that is the person's dictionary, their rules, the words they taught
# and the app's preferences. A folder copied onto one that is there writes over files of
# the same name and leaves the rest. Deleting the model is the app's own button.
#
# THE APP IS THE JUDGE OF WHAT ARRIVED. Nothing is read back: a gigabyte brought back to
# be fingerprinted here would say no more than the app's own reading of it does, which it
# does before the model can be chosen. This lists the one folder and compares names and
# sizes, and that is all.
#
# The model's folder has to be on the phone before the copy: the app makes it, and marks
# the models folder as not for backup, when the sheet 辨識 is opened. This looks first and
# stops if it is not there.
#
# SAYINGTYPE_MODEL names the folder the five files are in, when they are not in this
# Mac's own models folder. Whatever folder they come from, they are held to the table.
# SAYINGTYPE_MODEL_TABLE names another table, in the shape of the one below, for trying
# this on invented files. With another table nothing is ever copied to a phone.
#
# How it ends: 0 done; 1 the files are not on this Mac; 2 asked for wrongly; 4 a file is
# not the published one, or the staging is not the five files; 5 the app's identifier or
# exactly one iPhone on a cable could not be found; 6 devicectl failed, and what it said
# follows with every name taken out; 7 what the phone lists is not the five files at
# their sizes; 8 the model's folder is not on the phone.
#
# THE HALF THAT TOUCHES THE PHONE HAS RUN ONCE, on 2026-12-27: 30 s for all of it, five
# files of five (docs/measurements.md section 69). What is not known from a run is said
# where it stands.
set -euo pipefail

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
MODEL="Qwen3-ASR-0.6B-8bit"
# Under the app's models folder, on the Mac and in the phone app's container alike.
PLACE="models/mlx-community/$MODEL"
SOURCE="${SAYINGTYPE_MODEL:-$HOME/Library/Application Support/SayingType/models/$PLACE}"
# Where the phone app looks for it, inside its own container.
REMOTE="Library/Application Support/SayingType/models/$PLACE"

# The five files, as published at commit 89e96d92ba34aca20b3e29fb10cc284097d1219f:
# SHA-256, bytes, name. The largest last, so that a small one that is wrong is found
# before a gigabyte is read.
# table begins
PUBLISHED="5d104a945fed08728ab010f12bf3ce5ab4d0794bba276d81bff5bd83ae9d2be0 7187 config.json
4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c 12487 tokenizer_config.json
ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910 2776833 vocab.json
8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5 1671853 merges.txt
b5bfe4abc1b4c6e58b633096682ec2b6297298add1527119936107d211adf0e8 1006229426 model.safetensors"
# table ends

TABLE="$PUBLISHED"
OWN_TABLE=no
if [ -n "${SAYINGTYPE_MODEL_TABLE:-}" ]; then
  [ -f "$SAYINGTYPE_MODEL_TABLE" ] || { echo "SAYINGTYPE_MODEL_TABLE names no file" >&2; exit 2; }
  TABLE="$(grep -v '^[[:space:]]*$' "$SAYINGTYPE_MODEL_TABLE")"
  OWN_TABLE=yes
fi
if [ "$TO_PHONE" = yes ] && [ "$OWN_TABLE" = yes ]; then
  echo "SAYINGTYPE_MODEL_TABLE is set: files held to a table that is not the published one are never copied to a phone" >&2
  exit 2
fi
# A table is rows of a fingerprint, a size and a plain name, and nothing else.
if ! printf '%s\n' "$TABLE" | awk '
  NF != 3 || $1 !~ /^[0-9a-f]{64}$/ || $2 !~ /^[0-9]+$/ || $3 ~ /\// || $3 ~ /^\./ { bad = 1 }
  seen[$3]++ { bad = 1 }
  END { exit bad || NR == 0 }'; then
  echo "the table is not rows of a SHA-256, a size and a file's name" >&2
  exit 2
fi
FILES=$(printf '%s\n' "$TABLE" | wc -l | tr -d ' ')

if [ ! -d "$SOURCE" ]; then
  echo "the model's folder is not on this Mac, and nothing is fetched here" >&2
  exit 1
fi

WORK="$(mktemp -d -t sayingtype-model)"
chmod 700 "$WORK"
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT TERM HUP
STAGE="$WORK/$MODEL"
mkdir -m 700 "$STAGE"

# --- Staging, and what the staging must be ------------------------------------------------

MISSING=0
while read -r _ _ name <&3; do
  if [ ! -f "$SOURCE/$name" ]; then
    echo "not on this Mac: $name" >&2
    MISSING=$((MISSING + 1))
    continue
  fi
  # A clone where the disk makes one, and a copy where it does not.
  cp -c "$SOURCE/$name" "$STAGE/$name" 2> /dev/null || cp "$SOURCE/$name" "$STAGE/$name"
done 3<<< "$TABLE"
if [ "$MISSING" -gt 0 ]; then
  echo "files of the model that are not on this Mac: $MISSING of $FILES, and nothing is fetched here" >&2
  exit 1
fi

RIGHT=0
while read -r sha bytes name <&3; do
  has=$(stat -f %z "$STAGE/$name")
  if [ "$has" != "$bytes" ]; then
    echo "not its size: $name" >&2
    continue
  fi
  if [ "$(shasum -a 256 "$STAGE/$name" | awk '{ print $1 }')" != "$sha" ]; then
    echo "its size, and not the published file: $name" >&2
    continue
  fi
  RIGHT=$((RIGHT + 1))
done 3<<< "$TABLE"
echo "staged files that are the published ones, by size and SHA-256: $RIGHT of $FILES"
[ "$RIGHT" -eq "$FILES" ] || { echo "a file is not the published one: stopping" >&2; exit 4; }

STAGED=$(find "$STAGE" -mindepth 1 | wc -l | tr -d ' ')
echo "staged, and nothing else with them: $STAGED of $FILES"
[ "$STAGED" -eq "$FILES" ] || { echo "the staging is not the $FILES files: stopping" >&2; exit 4; }
echo "to carry: $(printf '%s\n' "$TABLE" | awk '{ total += $2 } END { printf "%.0f MB", total / 1000000 }')"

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
# What may not be shown: the app's identifier, the team, and everything that names the
# phone. The model's own names are everybody's and are left in.
UNSAID="$WORK/unsaid"
{
  echo "$APP"
  awk -F' *= *' '$1 == "DEVELOPMENT_TEAM" { print $2 }' "$CONFIG" | tr -d ' \r' | tail -1
  sed -n '2,$p' "$FOUND"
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

# Lists the model's folder on the phone, and that folder only: the dictionary and the
# rules beside it have names that are a person's own. What is listed is left in a file
# for `arrived` to read, and whether the listing was made is how this ends.
LISTING="$WORK/listing.json"
list() {
  rm -f "$LISTING"
  xcrun devicectl device info files --device "$PHONE" \
    --domain-type appDataContainer --domain-identifier "$APP" \
    --subdirectory "$REMOTE" --json-output "$LISTING" > "$WORK/said" 2>&1 < /dev/null
}

# How many of the table's files the listing has at their sizes, and which it has not.
#
# This was written before anybody had seen what `device info files` writes, so nothing here
# depends on its shape; in its one run it found the names and the sizes there. A file
# counts as listed when its name stands anywhere in the listing as
# the last part of a path, and as listed at its size when that size stands in the same
# entry, as a number or as digits. It answers with two numbers, how many are listed at
# their sizes and how many are listed at all; or "unreadable"; or "nested" when the
# model's folder stands inside itself, which a copy made into the folder and not onto it
# would leave.
arrived() {
  /usr/bin/python3 -I - "$LISTING" "$MODEL" << PY
import json, sys
table = [line.split() for line in """$TABLE""".splitlines() if line.strip()]
try:
    listing = json.load(open(sys.argv[1]))
except Exception:
    print("unreadable")
    sys.exit(0)
twice = sys.argv[2] + "/" + sys.argv[2]
entries = []
def walk(node):
    if isinstance(node, dict):
        entries.append(node)
        for value in node.values():
            walk(value)
    elif isinstance(node, list):
        for value in node:
            walk(value)
walk(listing)
if any(twice in v for e in entries for v in e.values() if isinstance(v, str)):
    print("nested")
    sys.exit(0)
def names(entry):
    return {v.rstrip("/").split("/")[-1] for v in entry.values() if isinstance(v, str)}
def numbers(entry):
    found = set()
    def collect(value):
        if isinstance(value, bool):
            return
        if isinstance(value, (int, float)):
            found.add(int(value))
        elif isinstance(value, str) and value.isdigit():
            found.add(int(value))
        elif isinstance(value, dict):
            for inner in value.values():
                collect(inner)
    for value in entry.values():
        collect(value)
    return found
right, seen = 0, 0
for sha, size, name in table:
    having = [e for e in entries if name in names(e)]
    seen += 1 if having else 0
    right += 1 if any(int(size) in numbers(e) for e in having) else 0
print("%d %d" % (right, seen))
PY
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

# The folder is the app's to make. NOT KNOWN FROM A RUN: whether listing a folder that is
# not there fails or lists nothing. A failure is taken to mean it is not there.
if ! list; then
  echo "the model's folder could not be listed on the phone: open SayingType there and tap 辨識 once, which makes it" >&2
  unsaid < "$WORK/said" >&2
  exit 8
fi
echo "the model's folder is on the phone: yes"

# The folder is copied onto the folder of the same name. No removal: see the top of this
# file. devicectl skips a file that has not changed, so a copy that broke off is mended
# by the same copy made again.
step "copying the model to the phone" device copy to --device "$PHONE" \
  --domain-type appDataContainer --domain-identifier "$APP" \
  --source "$STAGE" --destination "$REMOTE" --timeout 1800
echo "copied the model to the phone: exit 0"

if ! list; then
  echo "listing what arrived: failed" >&2
  unsaid < "$WORK/said" >&2
  exit 6
fi
COUNTS=$(arrived)
case "$COUNTS" in
  "$FILES $FILES")
    echo "listed on the phone at their sizes: $FILES of $FILES"
    ;;
  unreadable)
    echo "what the phone lists could not be read: the app's own check is the only one"
    ;;
  nested)
    echo "the model's folder is listed inside itself: the copy went into the folder and not onto it" >&2
    exit 7
    ;;
  "0 $FILES")
    # Every name and not one size: far more likely sizes this does not know how to
    # find than five files all cut short.
    echo "listed on the phone: $FILES of $FILES; their sizes could not be read, and the app's own check is the only one"
    ;;
  "0 0")
    echo "none of the model's files was found in what the phone lists: nothing arrived, or the listing is in a shape this does not read" >&2
    echo "the app's own check says which: open SayingType and tap 辨識" >&2
    exit 7
    ;;
  *)
    echo "listed on the phone: ${COUNTS##* } of $FILES, at their sizes: ${COUNTS%% *}" >&2
    echo "what is on the phone is not the $FILES files at their sizes: make the same copy again" >&2
    exit 7
    ;;
esac

echo "nothing on the phone was removed"
echo "the app is the judge: open SayingType and tap 辨識. It reads the files, which takes seconds, and then the model can be chosen, or it says the files cannot be used"
