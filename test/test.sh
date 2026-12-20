#!/bin/sh
# Tests for flathead-olivetin.
# usage: test/test.sh [out/flathead-olivetin-ARCH]   (default: this host's architecture)
# T1-T8 test the config editor (offline, OliveTin is not started), T9 the script flow in
# dry-run mode, T10-T11 start the real OliveTin, T12 runs in an image with no shell.
cd "$(dirname "$0")/.." || exit 2
A=$(uname -m)
BASE=$(realpath "${1:-out/flathead-olivetin-$A}") || exit 2
SCRIPT=$(realpath scripts/olivetin.sh)
W=$(mktemp -d "${TMPDIR:-/tmp}/fho-test.XXXXXX") || exit 2
PIDS=
cleanup() { for p in $PIDS; do /bin/kill -TERM -- "-$p" 2>/dev/null; done; rm -rf "${W:?}"; }
trap cleanup EXIT
pass=0; fail=0
ok()  { echo "PASS  $1"; pass=$((pass + 1)); }
bad() { echo "FAIL  $1${2:+: $2}"; fail=$((fail + 1)); }
FH=$W/fh; cp "$BASE" "$FH"; chmod 755 "$FH"
MARK_B='# BEGIN flathead-olivetin webUIDir (managed; replaced on every run)'
MARK_E='# END flathead-olivetin webUIDir'

# edit FILE WEBUIDIR: run the editor under the embedded busybox (the awk that ships)
edit() { mkdir -p "$W/rd"; FLATHEAD_RUNDIR=$W/rd FHO_EDIT_ONLY=1 FHO_WEBUI=$2 "$FH" busybox sh "$SCRIPT" "$1"; }
# strip FILE: undo our edit (drop the block, restore the commented original)
strip() {
	awk -v b="$MARK_B" -v e="$MARK_E" '
		$0 == b { inb = 1; next }
		inb && $0 == e { inb = 0; next }
		inb && index($0, "# original: ") == 1 { print substr($0, 13); next }
		inb { next }
		{ print }' "$1"
}
count() { grep -c -x -F "$2" "$1"; }

cat > "$W/orig-none.yaml" <<'EOF'
# top comment

listenAddressSingleHTTPFrontend: 0.0.0.0:1337   # trailing comment
actions:
  - title: x   # keep me
    shell: echo hi
EOF
cat > "$W/orig-has.yaml" <<'EOF'
# Header comment
logLevel: "INFO"

#   odd   spacing kept
   # indented comment
webUIDir: /var/www/olivetin   # old value
actions:
    - title:   two spaces
      shell: ls
# last comment
EOF

echo "== config editor (busybox awk)"
# T1
cp "$W/orig-none.yaml" "$W/t1.yaml"; edit "$W/t1.yaml" /a/webui
if grep -qx "webUIDir: '/a/webui'" "$W/t1.yaml" && [ "$(count "$W/t1.yaml" "$MARK_B")" = 1 ] && strip "$W/t1.yaml" | cmp -s - "$W/orig-none.yaml"
then ok "T1 no webUIDir: block appended, rest byte-identical"; else bad "T1" "$(cat "$W/t1.yaml")"; fi
# T2
cp "$W/orig-has.yaml" "$W/t2.yaml"; edit "$W/t2.yaml" /a/webui
if grep -qx "# original: webUIDir: /var/www/olivetin   # old value" "$W/t2.yaml" && grep -qx "webUIDir: '/a/webui'" "$W/t2.yaml" &&
   ! grep -q '^webUIDir: /var' "$W/t2.yaml" && strip "$W/t2.yaml" | cmp -s - "$W/orig-has.yaml"
then ok "T2 existing webUIDir: commented out, ours beneath, rest byte-identical"; else bad "T2" "$(diff "$W/orig-has.yaml" "$W/t2.yaml")"; fi
# T3
cp "$W/t2.yaml" "$W/t3.yaml"; edit "$W/t3.yaml" /b/other
if grep -qx "webUIDir: '/b/other'" "$W/t3.yaml" && ! grep -q "/a/webui" "$W/t3.yaml" && [ "$(count "$W/t3.yaml" "$MARK_B")" = 1 ] &&
   [ "$(count "$W/t3.yaml" "$MARK_E")" = 1 ] && [ "$(wc -l < "$W/t3.yaml")" = "$(wc -l < "$W/t2.yaml")" ] && strip "$W/t3.yaml" | cmp -s - "$W/orig-has.yaml"
then ok "T3 second run replaces the value, one block"; else bad "T3" "$(diff "$W/t2.yaml" "$W/t3.yaml")"; fi
# T4
cp "$W/t3.yaml" "$W/t4.yaml"; touch -d '2001-01-01 00:00:00' "$W/t4.yaml"; edit "$W/t4.yaml" /b/other
if cmp -s "$W/t3.yaml" "$W/t4.yaml" && [ "$(stat -c %Y "$W/t4.yaml")" = 978307200 ]
then ok "T4 same path: file unchanged and not rewritten"; else bad "T4"; fi
# T5
printf 'a: 1\nb: 2' > "$W/t5.yaml"; edit "$W/t5.yaml" /a/webui
if [ "$(sed -n 1,2p "$W/t5.yaml" | tr '\n' ' ')" = "a: 1 b: 2 " ] && grep -qx "$MARK_E" "$W/t5.yaml" && [ "$(tail -n 1 "$W/t5.yaml")" = "$MARK_E" ]
then ok "T5 no trailing newline: block on its own lines"; else bad "T5" "$(cat "$W/t5.yaml")"; fi
# T6
cp "$W/orig-none.yaml" "$W/t6.yaml"; edit "$W/t6.yaml" "/it's #1 dir/webui"
if grep -qxF "webUIDir: '/it''s #1 dir/webui'" "$W/t6.yaml"; then ok "T6 path with space, # and quote is YAML-quoted"; else bad "T6" "$(tail -3 "$W/t6.yaml")"; fi
# T7
printf 'a: 1\n%s\nb: 2\n' "$MARK_B" > "$W/t7.yaml"; cp "$W/t7.yaml" "$W/t7.orig"
if edit "$W/t7.yaml" /a/webui 2>"$W/t7.err"; then bad "T7 unterminated block should fail"; elif cmp -s "$W/t7.yaml" "$W/t7.orig" && grep -q 'olivetin: cannot edit' "$W/t7.err"; then ok "T7 BEGIN without END: error, file unchanged"; else bad "T7" "$(cat "$W/t7.err")"; fi
# T8
r=0
if edit "$W/missing.yaml" /a/webui 2>"$W/t8.err"; then r=1; fi
[ ! -e "$W/missing.yaml" ] && grep -q 'olivetin: cannot edit' "$W/t8.err" || r=1
if [ "$(id -u)" != 0 ]; then
	cp "$W/orig-none.yaml" "$W/ro.yaml"; chmod 444 "$W/ro.yaml"
	if edit "$W/ro.yaml" /a/webui 2>/dev/null; then r=1; fi
	cmp -s "$W/ro.yaml" "$W/orig-none.yaml" || r=1
fi
[ $r = 0 ] && ok "T8 missing / read-only config: error, nothing created or changed" || bad "T8"

v=$("$FH" extract olivetin_version - 2>&1)
if echo "$v" | grep -q '^flathead-olivetin [0-9][0-9.]*$' && echo "$v" | grep -q '^OliveTin ' && [ "$(sed -n 1p VERSION | tr -d ' \t\r')" = "$(echo "$v" | sed -n 's/^flathead-olivetin //p')" ]
then ok "T0 olivetin_version entry matches VERSION"; else bad "T0" "$v"; fi

echo "== script flow (dry run)"
dry() { "$FH" run --dry-run olivetin "$@" 2>&1; }
mine() { ls -d /dev/shm/flathead.[0-9]* /tmp/flathead.[0-9]* "/run/user/$(id -u)"/flathead.[0-9]* 2>/dev/null; }
# T9a
o=$(dry); rc=$?
if [ $rc = 0 ] && echo "$o" | grep -q 'listenAddressSingleHTTPFrontend: 127.0.0.1:1337' && echo "$o" | grep -q "^$MARK_B\$" &&
   echo "$o" | grep -q "^webUIDir: '.*/webui'\$" && echo "$o" | grep -q 'would run: olivetin_bin -configdir .*/config$' && [ -z "$(mine)" ]
then ok "T9a no args: minimal config in the run dir, -configdir added, run dir removed"; else bad "T9a" "rc=$rc $o"; fi
# T9b
mkdir "$W/c1" "$W/c2" "$W/c3" "$W/c4"
for d in c1 c2 c3 c4; do cp "$W/orig-has.yaml" "$W/$d/config.yaml"; done
o1=$(dry -configdir "$W/c1" -startuptrace); o2=$(dry --configdir "$W/c2" -version); o3=$(dry -configdir="$W/c3"); o4=$(dry --configdir="$W/c4" -syntaxcheck)
r=0
for d in c1 c2 c3 c4; do grep -qx "$MARK_B" "$W/$d/config.yaml" || r=1; done
echo "$o1" | grep -q "would run: olivetin_bin -configdir $W/c1 -startuptrace\$" || r=1
echo "$o2" | grep -q "would run: olivetin_bin --configdir $W/c2 -version\$" || r=1
echo "$o3" | grep -q "would run: olivetin_bin -configdir=$W/c3\$" || r=1
echo "$o4" | grep -q "would run: olivetin_bin --configdir=$W/c4 -syntaxcheck\$" || r=1
[ $r = 0 ] && ok "T9b all four -configdir spellings edit the right file; arguments passed through unchanged" || bad "T9b" "$o1 $o2 $o3 $o4"
# T9c
o=$(dry -startuptrace -configdir); rc=$?
if [ $rc = 0 ] && echo "$o" | grep -q 'would run: olivetin_bin -startuptrace -configdir$' && ! echo "$o" | grep -q 'config:'
then ok "T9c -configdir without value: passed through, nothing edited"; else bad "T9c" "rc=$rc $o"; fi
# T9d: embedded olivetin_config
cp "$FH" "$W/fh-cfg"; printf '# my embedded config\nlogLevel: "DEBUG"\nwebUIDir: /nowhere\n' > "$W/my.yaml"
"$W/fh-cfg" embed -t data olivetin_config "$W/my.yaml"
o=$("$W/fh-cfg" run --dry-run olivetin 2>&1)
if echo "$o" | grep -q '^# my embedded config$' && echo "$o" | grep -q '^# original: webUIDir: /nowhere$' && echo "$o" | grep -q "^webUIDir: '.*/webui'\$" && ! echo "$o" | grep -q 'Ping 9.9.9.9'
then ok "T9d embedded olivetin_config used and adjusted"; else bad "T9d" "$o"; fi
# T9e: a missing config.yaml in -configdir is an error
mkdir "$W/empty"; o=$(dry -configdir "$W/empty"); rc=$?
if [ $rc != 0 ] && echo "$o" | grep -q 'olivetin: cannot edit' && [ ! -e "$W/empty/config.yaml" ]; then ok "T9e missing config.yaml: fails, creates nothing"; else bad "T9e" "rc=$rc $o"; fi

echo "== real OliveTin"
if [ "${SKIP_REAL:-}" = 1 ]; then echo "SKIP  T10, T10b, T11 (SKIP_REAL=1)"; else
PORT=$(( 20000 + $$ % 30000 ))
mkdir "$W/cfg"
printf '# test config\nlistenAddressSingleHTTPFrontend: 127.0.0.1:%s\nlogLevel: "INFO"\nwebUIDir: /nonexistent\n' "$PORT" > "$W/cfg/config.yaml"
# own session/process group (pid == pgid), like a service manager would start it
setsid "$FH" run olivetin -configdir "$W/cfg" > "$W/ot.out" 2> "$W/ot.err" &
OTPID=$!; PIDS="$PIDS $OTPID"
up=0; i=0
while [ $i -lt 50 ]; do
	if "$FH" busybox wget -q -O "$W/index.html" "http://127.0.0.1:$PORT/" 2>/dev/null; then up=1; break; fi
	i=$((i + 1)); sleep 0.2
done
if [ $up = 1 ] && grep -qi '<html' "$W/index.html" && grep -q '^# original: webUIDir: /nonexistent$' "$W/cfg/config.yaml" &&
   cat "$W/ot.out" "$W/ot.err" | grep -q 'Using webui directory:'
then ok "T10 OliveTin serves the unpacked web UI (webUIDir from our edit)"; else bad "T10" "up=$up $(tail -5 "$W/ot.err")"; fi
# T10b: TERM the whole process group (what Ctrl-C or a service manager does): OliveTin must
# go away and the run dir be removed. (flathead itself defers a TERM sent to its top
# process alone until the child exits, so that case is not what is tested here.)
/bin/kill -TERM -- "-$OTPID" 2>/dev/null
i=0; gone=0
while [ $i -lt 25 ]; do
	if ! "$FH" busybox wget -q -T 1 -O /dev/null "http://127.0.0.1:$PORT/" 2>/dev/null; then gone=1; break; fi
	i=$((i + 1)); sleep 0.2
done
sleep 0.5
if [ $gone = 1 ] && [ -z "$(mine)" ] && ! pgrep -f "$W/cfg" >/dev/null 2>&1; then ok "T10b TERM stops OliveTin and removes the run dir"; else bad "T10b" "gone=$gone left=$(mine)"; fi
# T11
o=$("$FH" run olivetin -version 2>&1 </dev/null | head -c 300)
if [ -n "$o" ]; then ok "T11 -version runs the embedded binary ($(echo "$o" | head -n 1 | cut -c 1-60))"; else bad "T11" "no output"; fi
fi

echo "== image without a shell"
ENG=$(command -v podman || command -v docker)
if [ -n "$ENG" ] && [ "$A" = "$(uname -m)" ]; then
	C=$W/ctx; mkdir "$C"; cp "$FH" "$C/fh"
	printf 'FROM scratch\nCOPY fh /fh\n' > "$C/Containerfile"
	if "$ENG" build -q -t flathead-olivetin-test "$C" >/dev/null 2>&1; then
		o=$("$ENG" run --rm --entrypoint /fh flathead-olivetin-test run --dry-run olivetin 2>&1)
		if echo "$o" | grep -q 'would run: olivetin_bin -configdir' && echo "$o" | grep -q "^webUIDir: '.*/webui'\$"; then ok "T12 scratch image: dry run works with no host tools"; else bad "T12" "$o"; fi
		"$ENG" rmi -f flathead-olivetin-test >/dev/null 2>&1
	else echo "SKIP  T12 (could not build the image)"; fi
else echo "SKIP  T12 (no podman/docker)"; fi

echo "---- $pass passed, $fail failed"
[ "$fail" = 0 ]
