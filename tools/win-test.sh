#!/usr/bin/env bash
#
# Run the AutoHotkey checks in the Windows VM, from the Mac.
#
#   tools/win-test.sh                      everything: validate all entry points,
#                                          run both self-tests
#   tools/win-test.sh lib/Socket.ahk ...   only what those files can break
#   tools/win-test.sh --changed            whatever git says is modified
#   tools/win-test.sh --no-sync            skip the copy when the VM is current
#   tools/win-test.sh --validate-only      stop before the self-tests
#
# Targeting is the point of the file arguments. A change to an include is a
# change to everything that pulls it in, so the script maps each file to the
# entry points that validate it and the self-tests that exercise it, and runs
# only those. Touch one extension and it re-validates natro_macro.ahk alone,
# runs no test, and is done in a fraction of the time.
#
# Why entry points and not every file: #Include inlines a library at parse time,
# so validating natro_macro.ahk parses everything it pulls in. Validating an
# include-only file on its own is redundant and, for the extension files, hangs
# AutoHotkey outright.
#
# The VM proves the code loads and the plumbing works. It has no Roblox, so it
# never proves the macro plays correctly - that stays the user's to check.
#
# Connection details live in tools/vm.env, gitignored:
#   VM_HOST=192.168.64.7
#   VM_USER=Jchaipas
#   VM_REPO=C:/natro
#
# Another Windows machine is another file of the same kind, chosen with
# WIN_ENV=tools/pc.env. It may name tests not to run there, for a machine that
# also plays: SKIP_TESTS="bench guidread" - the bench holds the real fleet's
# port, 47600, and the guid read test answers to natro_macro's window name.

set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${WIN_ENV:-tools/vm.env}"
[ -f "$CONFIG" ] || { echo "missing $CONFIG - see the header of this script"; exit 2; }
# shellcheck disable=SC1090
source "$CONFIG"
: "${VM_HOST:?set VM_HOST in $CONFIG}"
: "${VM_USER:?set VM_USER in $CONFIG}"
: "${VM_REPO:?set VM_REPO in $CONFIG}"

# --- what covers what -------------------------------------------------------
# For each entry point and each self-test, the owned files it depends on. A
# changed file selects every entry/test whose list contains it. Update these
# when an #Include changes - nm-check.py's own file list is the full set.

COVER_natro="submacros/natro_macro.ahk lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk submacros/extensions/boostlease.ahk submacros/extensions/interrupts.ahk submacros/extensions/blender.ahk submacros/extensions/fleet.ahk submacros/extensions/fleetstate.ahk lib/FleetHop.ahk submacros/extensions/notices.ahk submacros/extensions/amulet.ahk submacros/extensions/update.ahk submacros/extensions/hotbar.ahk submacros/extensions/paperbar.ahk submacros/extensions/goals.ahk lib/nm_InventorySearch.ahk lib/nm_OCR.ahk"
COVER_fleet="submacros/Fleet.ahk lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk lib/FleetHop.ahk"
COVER_sockettest="submacros/SocketSelfTest.ahk lib/Socket.ahk"
COVER_fleettest="submacros/FleetSelfTest.ahk lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk submacros/Fleet.ahk"
COVER_background="submacros/background.ahk submacros/extensions/guidshots.ahk submacros/extensions/passives.ahk submacros/extensions/guidread.ahk submacros/extensions/guidlanding.ahk"
COVER_noticetest="submacros/NoticeSelfTest.ahk submacros/extensions/notices.ahk submacros/extensions/guidlanding.ahk submacros/extensions/hotbar.ahk submacros/extensions/paperbar.ahk submacros/extensions/inventory.ahk lib/nm_InventorySearch.ahk lib/nm_OCR.ahk"
# the real background.ahk, started as natro_macro starts it, with no Roblox
COVER_guidreadtest="submacros/GuidReadSelfTest.ahk submacros/background.ahk submacros/extensions/guidread.ahk submacros/extensions/passives.ahk submacros/extensions/guidshots.ahk"
COVER_passivetest="submacros/PassiveSelfTest.ahk submacros/extensions/passives.ahk submacros/extensions/guidread.ahk"
COVER_exttest="submacros/ExtensionSelfTest.ahk submacros/extensions/goals.ahk lib/FleetHop.ahk lib/FleetProtocol.ahk lib/FleetRoster.ahk lib/FleetServers.ahk submacros/extensions/boostlease.ahk submacros/extensions/interrupts.ahk submacros/extensions/blender.ahk"
# the bench runs its own wiring check - tools/bench-selfcheck.txt, which the
# bench loads and runs because it accepts a file of commands as an argument
COVER_bench="submacros/FleetBench.ahk tools/bench-selfcheck.txt lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk submacros/Fleet.ahk"
# validated only, never run here: it needs to be told which window to build,
# and what it writes is read by a person, not checked against an answer
COVER_uidump="submacros/FleetUiDump.ahk lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk submacros/extensions/fleet.ahk submacros/extensions/fleetstate.ahk lib/FleetHop.ahk"

# the test drives the window's own handlers, on a folder it makes
COVER_screenlab="submacros/ScreenLab.ahk submacros/ScreenLabSelfTest.ahk submacros/extensions/screenlab.ahk lib/nm_OCR.ahk"

# the macro's side of the fleet, run for real: three stubs and the coordinators
# they start. Twice - on one PC, and on two (the argument)
COVER_election="submacros/FleetElectionTest.ahk submacros/FleetMacroStub.ahk lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk lib/FleetHop.ahk submacros/Fleet.ahk submacros/extensions/fleet.ahk submacros/extensions/fleetstate.ahk"

# entry point -> coverage var
ENTRY_FILES="submacros/natro_macro.ahk:COVER_natro submacros/Fleet.ahk:COVER_fleet submacros/SocketSelfTest.ahk:COVER_sockettest submacros/FleetSelfTest.ahk:COVER_fleettest submacros/ExtensionSelfTest.ahk:COVER_exttest submacros/FleetBench.ahk:COVER_bench submacros/FleetUiDump.ahk:COVER_uidump submacros/PassiveSelfTest.ahk:COVER_passivetest submacros/background.ahk:COVER_background submacros/NoticeSelfTest.ahk:COVER_noticetest submacros/GuidReadSelfTest.ahk:COVER_guidreadtest submacros/FleetMacroStub.ahk:COVER_election submacros/FleetElectionTest.ahk:COVER_election submacros/ScreenLab.ahk:COVER_screenlab submacros/ScreenLabSelfTest.ahk:COVER_screenlab"
# self-test -> name:script:diagfile:coverage var[:argument]
# the fifth field is an argument the script takes before /quiet - only the
# bench has one, because only the bench is driven by a file of commands
TEST_SPECS="socket:submacros/SocketSelfTest.ahk:socket_diag.txt:COVER_sockettest fleet:submacros/FleetSelfTest.ahk:fleet_diag.txt:COVER_fleettest extensions:submacros/ExtensionSelfTest.ahk:extension_diag.txt:COVER_exttest bench:submacros/FleetBench.ahk:fleet_bench.txt:COVER_bench:tools/bench-selfcheck.txt passives:submacros/PassiveSelfTest.ahk:passive_diag.txt:COVER_passivetest notices:submacros/NoticeSelfTest.ahk:notice_diag.txt:COVER_noticetest guidread:submacros/GuidReadSelfTest.ahk:guidread_diag.txt:COVER_guidreadtest election-one-pc:submacros/FleetElectionTest.ahk:election_diag.txt:COVER_election election-two-pcs:submacros/FleetElectionTest.ahk:election_diag.txt:COVER_election:two screenlab:submacros/ScreenLabSelfTest.ahk:screenlab_diag.txt:COVER_screenlab"

# every owned file, for the full-run default
ALL_FILES=(
  submacros/natro_macro.ahk
  lib/Socket.ahk lib/FleetProtocol.ahk lib/FleetSeal.ahk lib/FleetRoster.ahk lib/FleetServers.ahk
  submacros/Fleet.ahk submacros/FleetSelfTest.ahk submacros/SocketSelfTest.ahk
  submacros/ExtensionSelfTest.ahk submacros/FleetBench.ahk tools/bench-selfcheck.txt
  submacros/extensions/boostlease.ahk submacros/extensions/interrupts.ahk submacros/extensions/fleet.ahk
  submacros/extensions/fleetstate.ahk submacros/FleetUiDump.ahk submacros/extensions/blender.ahk
  submacros/PassiveSelfTest.ahk submacros/extensions/passives.ahk
  submacros/background.ahk submacros/extensions/guidshots.ahk submacros/extensions/guidread.ahk
  lib/FleetHop.ahk
  submacros/NoticeSelfTest.ahk submacros/extensions/notices.ahk submacros/extensions/hotbar.ahk
  submacros/extensions/amulet.ahk
  submacros/extensions/update.ahk
  submacros/extensions/hotbar.ahk
  submacros/extensions/paperbar.ahk
  submacros/extensions/goals.ahk
  submacros/extensions/inventory.ahk lib/nm_InventorySearch.ahk lib/nm_OCR.ahk
  submacros/GuidReadSelfTest.ahk
  submacros/FleetMacroStub.ahk submacros/FleetElectionTest.ahk
  submacros/ScreenLab.ahk submacros/ScreenLabSelfTest.ahk submacros/extensions/screenlab.ahk
)

# --- arguments --------------------------------------------------------------
SYNC=1
VALIDATE_ONLY=0
USE_GIT=0
TARGETS=()
for arg in "$@"; do
  case "$arg" in
    --no-sync) SYNC=0 ;;
    --validate-only) VALIDATE_ONLY=1 ;;
    --changed) USE_GIT=1 ;;
    --*) echo "unknown flag: $arg"; exit 2 ;;
    *) TARGETS+=("$arg") ;;
  esac
done

# whether the caller asked for a subset at all - a bare invocation means the
# whole suite, but "--changed" or named files that resolve to nothing means
# nothing, not everything
EXPLICIT=0
[ "${#TARGETS[@]}" -gt 0 ] && EXPLICIT=1
if [ "$USE_GIT" -eq 1 ]; then
  EXPLICIT=1
  # not only *.ahk: the bench's scenario is a text file, and leaving it out
  # meant an edited scenario silently running the previous one. The comment
  # goes here and not after the backslash below - a comment between a line
  # continuation and its redirect ends the command, and the loop then reads
  # from an empty stdin and reports that nothing changed.
  while IFS= read -r f; do [ -n "$f" ] && TARGETS+=("$f"); done \
    < <(git diff --name-only HEAD -- '*.ahk' 'tools/bench-selfcheck.txt')
fi

if [ "${#TARGETS[@]}" -eq 0 ]; then
  if [ "$EXPLICIT" -eq 1 ]; then
    echo "nothing changed - nothing to test"
    exit 0
  fi
  TARGETS=("${ALL_FILES[@]}")   # bare invocation: the whole suite
fi

# keep only owned files; anything else these tests cannot cover
CHANGED=()
for t in "${TARGETS[@]}"; do
  for o in "${ALL_FILES[@]}"; do
    [ "$t" = "$o" ] && CHANGED+=("$t")
  done
done
if [ "${#CHANGED[@]}" -eq 0 ]; then
  echo "none of the given files are tested here - nothing to do"
  echo "  (the suite covers: ${ALL_FILES[*]})"
  exit 0
fi

# does a space-separated list share any element with CHANGED?
intersects() {
  local item changed
  for item in $1; do
    for changed in "${CHANGED[@]}"; do
      [ "$item" = "$changed" ] && return 0
    done
  done
  return 1
}

echo "targeting: ${CHANGED[*]}"

# --- run --------------------------------------------------------------------
SSH="ssh -o ConnectTimeout=10 -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR ${VM_USER}@${VM_HOST}"
WIN_REPO="${VM_REPO//\//\\}"

echo "== 1. local checks =="
python3 tools/nm-check.py

if [ "$SYNC" -eq 1 ]; then
  echo "== 2. sync the changed files =="
  for f in "${CHANGED[@]}"; do
    scp -q -o LogLevel=ERROR -o StrictHostKeyChecking=accept-new "$f" "${VM_USER}@${VM_HOST}:${VM_REPO}/${f}"
  done
  echo "   ${#CHANGED[@]} copied"
  # the passive reader's captures and assets are data, not code: copied whole
  # whenever its test runs, so a new capture is never left behind
  if intersects "$COVER_passivetest"; then
    $SSH "cd ${WIN_REPO} && if not exist nm_image_assets\\passives mkdir nm_image_assets\\passives" >/dev/null 2>&1 || true
    scp -q -r -o LogLevel=ERROR tools/passive-rows "${VM_USER}@${VM_HOST}:${VM_REPO}/tools/"
    scp -q -r -o LogLevel=ERROR nm_image_assets/passives/. "${VM_USER}@${VM_HOST}:${VM_REPO}/nm_image_assets/passives/"
    echo "   passive rows and assets copied"
  fi
  if intersects "$COVER_noticetest $COVER_screenlab"; then
    scp -q -r -o LogLevel=ERROR tools/notice-shots "${VM_USER}@${VM_HOST}:${VM_REPO}/tools/"
    scp -q -r -o LogLevel=ERROR tools/hive-shots "${VM_USER}@${VM_HOST}:${VM_REPO}/tools/"
    scp -q -r -o LogLevel=ERROR tools/hotbar-shots "${VM_USER}@${VM_HOST}:${VM_REPO}/tools/"
    scp -q -r -o LogLevel=ERROR tools/paperbar-shots "${VM_USER}@${VM_HOST}:${VM_REPO}/tools/"
    scp -q -r -o LogLevel=ERROR tools/inventory-shots "${VM_USER}@${VM_HOST}:${VM_REPO}/tools/"
    $SSH "cd ${WIN_REPO} && if not exist nm_image_assets\\items mkdir nm_image_assets\\items" >/dev/null 2>&1 || true
    scp -q -r -o LogLevel=ERROR nm_image_assets/items/. "${VM_USER}@${VM_HOST}:${VM_REPO}/nm_image_assets/items/"
    echo "   notice, hive, hotbar, paper planter and inventory shots copied"
  fi
fi

# the tests write their roster and logs into settings\, gitignored and so absent
# from a fresh checkout; the coordinator cannot load its roster without it
$SSH "cd ${WIN_REPO} && if not exist settings mkdir settings" >/dev/null 2>&1 || true
# and tools\, which a scp of the bench scenario needs to already exist
$SSH "cd ${WIN_REPO} && if not exist tools mkdir tools" >/dev/null 2>&1 || true

echo "== 3. /Validate the affected entry points =="
fail=0
ran_validate=0
for spec in $ENTRY_FILES; do
  entry="${spec%%:*}"; covervar="${spec##*:}"
  intersects "${!covervar}" || continue
  ran_validate=1
  winf="${entry//\//\\}"
  vcode=0
  out=$(timeout 90 $SSH "cd ${WIN_REPO} && .\\submacros\\AutoHotkey64.exe /script /Validate /ErrorStdOut ${winf}" 2>&1) || vcode=$?
  # a validation that never ends is a dialog nobody can close over SSH - a
  # load-time warning, usually. It printed nothing, and was counted as a pass.
  [ "$vcode" -eq 124 ] && out="${out}timed out after 90 s: a dialog at load time? (#Warn, StdOut shows it)"
  if [ -n "$out" ]; then
    echo "   FAIL  $entry"
    echo "$out" | sed 's/^/         /'
    fail=1
  else
    echo "   ok    $entry"
  fi
done
[ "$ran_validate" -eq 1 ] || echo "   (no entry point depends on these files)"
[ "$fail" -eq 0 ] || { echo "validation failed - not running the tests"; exit 1; }

if [ "$VALIDATE_ONLY" -eq 1 ]; then
  echo "validation passed (tests skipped)"
  exit 0
fi

echo "== 4. the affected self-tests =="
ran_test=0
for spec in $TEST_SPECS; do
  IFS=: read -r name script diag covervar extra <<<"$spec"
  intersects "${!covervar}" || continue
  if [[ " ${SKIP_TESTS:-} " == *" $name "* ]]; then
    echo "   skip  $name (SKIP_TESTS in $CONFIG)"
    continue
  fi
  ran_test=1
  winscript="${script//\//\\}"
  code=0
  winextra=""
  [ -n "${extra:-}" ] && winextra=" .\\${extra//\//\\}"
  # ten minutes: the election test runs real grace periods, twice over
  timeout 600 $SSH "cd ${WIN_REPO} && .\\submacros\\AutoHotkey64.exe /script .\\${winscript}${winextra} /quiet" >/dev/null 2>&1 || code=$?
  if [ "$code" -eq 0 ]; then
    echo "   PASS  $name"
  else
    echo "   FAIL  $name"
    $SSH "type ${WIN_REPO}\\settings\\${diag}" 2>/dev/null | sed 's/^/         /' || true
    fail=1
  fi
done
[ "$ran_test" -eq 1 ] || echo "   (no self-test exercises these files - validation only)"

[ "$fail" -eq 0 ] && echo "== all green ==" || { echo "== failures above =="; exit 1; }
