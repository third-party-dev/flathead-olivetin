#!/bin/sh
# Build flathead-olivetin: a flathead "full" ELF file with OliveTin embedded.
#
#   ./build.sh [--flathead-dir DIR] [--olivetin-tarball FILE]... [--olivetin-config FILE] [x86_64] [aarch64]
#
# Output (out/): flathead-olivetin-ARCH, SHA256SUMS, flathead-inputs.txt, olivetin-inputs.txt
# and dist/release/: per architecture one tar.gz (the executable + a VERSIONS file) named
# flathead-olivetin-ARCH-VERSION-olivetin-OLIVETIN-flathead-FLATHEAD.tar.gz, plus SHA256SUMS.
# VERSION (file) is this project's version; EXPECT_VERSION=x.y.z (env) fails the build if it differs.
#
# flathead inputs (flathead.sh and flathead-full-ARCH): the directory given by
#   --flathead-dir / FLATHEAD_DIR (e.g. a flathead checkout's build/); if none or unusable,
#   the latest release of github.com/third-party-dev/flathead (FLATHEAD_TAG pins one,
#   FLATHEAD_OFFLINE=1 uses the newest cached one). Releases publish no checksums.
# OliveTin: --olivetin-tarball / OLIVETIN_TARBALL = an official OliveTin-linux-*.tar.gz;
#   else the latest release of github.com/OliveTin/OliveTin, verified against its
#   checksums.txt (OLIVETIN_TAG pins one, OLIVETIN_OFFLINE=1 uses the cache).
# --olivetin-config FILE embeds FILE as the entry olivetin_config (used when no -configdir is given).
# GITHUB_TOKEN (optional) is sent to api.github.com only.
set -eu
cd "$(dirname "$0")"
NL='
'
FLATHEAD_DIR=${FLATHEAD_DIR:-}
OT_TARBALLS=${OLIVETIN_TARBALL:+$OLIVETIN_TARBALL$NL}
OT_CONFIG=
ARCHES=
USER_ARCHES=

usage() { echo "usage: $0 [--flathead-dir DIR] [--olivetin-tarball FILE]... [--olivetin-config FILE] [x86_64] [aarch64]" >&2; exit 2; }
while [ $# -gt 0 ]; do
	case $1 in
	--flathead-dir) [ $# -ge 2 ] || usage; FLATHEAD_DIR=$2; shift 2 ;;
	--flathead-dir=*) FLATHEAD_DIR=${1#*=}; shift ;;
	--olivetin-tarball) [ $# -ge 2 ] || usage; OT_TARBALLS=$OT_TARBALLS$2$NL; shift 2 ;;
	--olivetin-tarball=*) OT_TARBALLS=$OT_TARBALLS${1#*=}$NL; shift ;;
	--olivetin-config) [ $# -ge 2 ] || usage; OT_CONFIG=$2; shift 2 ;;
	--olivetin-config=*) OT_CONFIG=${1#*=}; shift ;;
	x86_64|aarch64) ARCHES="$ARCHES $1"; shift ;;
	*) usage ;;
	esac
done
if [ -n "$OT_CONFIG" ] && [ ! -r "$OT_CONFIG" ]; then echo "$OT_CONFIG: cannot read" >&2; exit 1; fi

FO_VERSION=$(sed -n '1p' VERSION | tr -d ' \t\r')
case $FO_VERSION in
[0-9]*.[0-9]*.[0-9]*) ;;
*) echo "VERSION must look like X.Y.Z, got '$FO_VERSION'" >&2; exit 1 ;;
esac
if [ -n "${EXPECT_VERSION:-}" ] && [ "$EXPECT_VERSION" != "$FO_VERSION" ]; then
	echo "VERSION is $FO_VERSION, expected $EXPECT_VERSION" >&2; exit 1
fi
echo "== flathead-olivetin $FO_VERSION"

mkdir -p cache out
W=$(mktemp -d)
trap 'rm -rf "${W:?}"' EXIT
: > out/flathead-inputs.txt
: > out/olivetin-inputs.txt

# ---- helpers
fetch() { # URL OUT
	f_auth=
	case $1 in https://api.github.com/*) if [ -n "${GITHUB_TOKEN:-}" ]; then f_auth="Authorization: Bearer $GITHUB_TOKEN"; fi ;; esac
	if command -v curl >/dev/null 2>&1; then
		if [ -n "$f_auth" ]; then curl -fsSL --connect-timeout 20 --retry 3 -H "$f_auth" -o "$2" "$1"
		else curl -fsSL --connect-timeout 20 --retry 3 -o "$2" "$1"; fi
	elif command -v wget >/dev/null 2>&1; then
		if [ -n "$f_auth" ]; then wget -q -T 20 -t 3 --header "$f_auth" -O "$2" "$1"
		else wget -q -T 20 -t 3 -O "$2" "$1"; fi
	else echo "need curl or wget" >&2; exit 1; fi
}
sha() { sha256sum "$1" | cut -d' ' -f1; }
# release_json REPO TAG OUT: the release's JSON (latest when TAG is empty)
release_json() {
	if [ -n "$2" ]; then fetch "https://api.github.com/repos/$1/releases/tags/$2" "$3"
	else fetch "https://api.github.com/repos/$1/releases/latest" "$3"; fi
}
json_tag() { sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$1" | head -n 1; }
# json_asset JSON REGEX: download URL of the first asset whose URL ends in /REGEX
json_asset() {
	grep -o '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*"' "$1" | sed 's/^[^:]*:[[:space:]]*"//; s/"$//' |
		grep -E "/$2\$" | head -n 1
}
newest_cached() { ls -1 "$1" 2>/dev/null | sort -V | tail -n 1; }
goarch() { case $1 in x86_64) echo amd64 ;; aarch64) echo arm64 ;; esac; }

# ---- user-supplied OliveTin tarballs: detect the architecture of each (never run it)
TB_x86_64= TB_aarch64=
ot_detect() { # FILE -> prints x86_64|aarch64, or fails
	d=$(mktemp -d "$W/det.XXXXXX")
	tar -tzf "$1" > "$d/list" 2>/dev/null || { echo "$1: not a readable .tar.gz" >&2; return 1; }
	grep -Eq '(^|/)webui/index\.html$' "$d/list" || { echo "$1: no webui/index.html in it" >&2; return 1; }
	m=$(grep -E '^([^/]+/)?OliveTin$' "$d/list" | head -n 1)
	[ -n "$m" ] || { echo "$1: no OliveTin binary in it" >&2; return 1; }
	tar -xzf "$1" -O "$m" > "$d/bin"
	case $(od -An -tx1 -j18 -N1 "$d/bin" | tr -d ' \n') in
	3e) echo x86_64 ;;
	b7) echo aarch64 ;;
	*) echo "$1: OliveTin is neither x86_64 nor aarch64" >&2; return 1 ;;
	esac
}
printf '%s' "$OT_TARBALLS" > "$W/tbs"
while IFS= read -r tb; do
	[ -n "$tb" ] || continue
	[ -r "$tb" ] || { echo "$tb: cannot read" >&2; exit 1; }
	a=$(ot_detect "$tb") || exit 1
	case $a in x86_64) TB_x86_64=$tb ;; aarch64) TB_aarch64=$tb ;; esac
	echo "olivetin: user-supplied $tb ($a)"
	USER_ARCHES="$USER_ARCHES $a"
done < "$W/tbs"
if [ -z "$ARCHES" ]; then ARCHES=${USER_ARCHES:-x86_64 aarch64}; fi

# ---- flathead inputs
FL_USER=0 FL_DIR= FL_TAG= FL_JSON=
resolve_flathead() {
	if [ -n "$FLATHEAD_DIR" ]; then
		if [ -f "$FLATHEAD_DIR/flathead.sh" ]; then FL_USER=1; FL_DIR=$FLATHEAD_DIR; echo "flathead: using $FL_DIR"; return 0; fi
		echo "flathead: $FLATHEAD_DIR does not exist or has no flathead.sh; using the latest release instead" >&2
	fi
	FL_TAG=${FLATHEAD_TAG:-}
	if [ -z "$FL_TAG" ]; then
		if [ "${FLATHEAD_OFFLINE:-}" = 1 ]; then
			FL_TAG=$(newest_cached cache/flathead)
			[ -n "$FL_TAG" ] || { echo "flathead: FLATHEAD_OFFLINE=1 and nothing cached" >&2; exit 1; }
		else
			FL_JSON=$W/flathead.json
			release_json third-party-dev/flathead "" "$FL_JSON"
			FL_TAG=$(json_tag "$FL_JSON")
			[ -n "$FL_TAG" ] || { echo "flathead: cannot read the latest release tag" >&2; exit 1; }
		fi
	fi
	FL_DIR=cache/flathead/$FL_TAG; mkdir -p "$FL_DIR"
	echo "flathead: using release $FL_TAG from github.com/third-party-dev/flathead (not checksum-verified; none published)"
}
fl_json() { # make sure FL_JSON exists
	if [ -n "$FL_JSON" ]; then return 0; fi
	if [ "${FLATHEAD_OFFLINE:-}" = 1 ]; then echo "flathead: $FL_DIR is incomplete and FLATHEAD_OFFLINE=1" >&2; exit 1; fi
	FL_JSON=$W/flathead.json; release_json third-party-dev/flathead "$FL_TAG" "$FL_JSON"
}
fl_get() { # REGEX of the asset name -> $W/dl
	fl_json
	u=$(json_asset "$FL_JSON" "$1") || true
	[ -n "$u" ] || { echo "flathead: release $FL_TAG has no asset matching $1" >&2; exit 1; }
	fetch "$u" "$W/dl"
}
fl_need() { # ensure flathead.sh and flathead-full-ARCH exist in FL_DIR
	if [ "$FL_USER" = 1 ]; then
		[ -f "$FL_DIR/flathead-full-$1" ] || { echo "flathead: $FL_DIR/flathead-full-$1 is missing" >&2; exit 1; }
		return 0
	fi
	if [ ! -f "$FL_DIR/flathead.sh" ]; then fl_get 'flathead\.sh'; cp "$W/dl" "$FL_DIR/flathead.sh"; fi
	if [ ! -f "$FL_DIR/flathead-full-$1" ]; then
		fl_get "flathead-full-$1-[^/]*\\.tar\\.gz"
		tar -xzf "$W/dl" -C "$FL_DIR" "flathead-full-$1"
		chmod 755 "$FL_DIR/flathead-full-$1"
	fi
}

# ---- OliveTin release (downloaded)
OT_TAG_R=
ot_release_tag() {
	if [ -n "$OT_TAG_R" ]; then return 0; fi
	OT_TAG_R=${OLIVETIN_TAG:-}
	if [ -z "$OT_TAG_R" ]; then
		if [ "${OLIVETIN_OFFLINE:-}" = 1 ]; then
			OT_TAG_R=$(newest_cached cache/olivetin)
			[ -n "$OT_TAG_R" ] || { echo "olivetin: OLIVETIN_OFFLINE=1 and nothing cached" >&2; exit 1; }
		else
			release_json OliveTin/OliveTin "" "$W/ot.json"
			OT_TAG_R=$(json_tag "$W/ot.json")
			[ -n "$OT_TAG_R" ] || { echo "olivetin: cannot read the latest release tag" >&2; exit 1; }
		fi
	fi
	echo "olivetin: using release $OT_TAG_R from github.com/OliveTin/OliveTin"
}
ot_download() { # ARCH -> sets OT_TB
	ot_release_tag
	od_dir=cache/olivetin/$OT_TAG_R
	od_name=OliveTin-linux-$(goarch "$1").tar.gz
	mkdir -p "$od_dir"
	if [ ! -s "$od_dir/$od_name" ] || [ ! -s "$od_dir/checksums.txt" ]; then
		if [ "${OLIVETIN_OFFLINE:-}" = 1 ]; then echo "olivetin: $od_dir is incomplete and OLIVETIN_OFFLINE=1" >&2; exit 1; fi
		od_base=https://github.com/OliveTin/OliveTin/releases/download/$OT_TAG_R
		fetch "$od_base/checksums.txt" "$od_dir/checksums.txt"
		fetch "$od_base/$od_name" "$od_dir/$od_name"
	fi
	od_want=$(awk -v n="$od_name" '$2 == n { print $1; exit }' "$od_dir/checksums.txt")
	[ -n "$od_want" ] || { echo "olivetin: $od_name is not in checksums.txt" >&2; exit 1; }
	od_got=$(sha "$od_dir/$od_name")
	if [ "$od_got" != "$od_want" ]; then
		rm -f "${od_dir:?}/${od_name:?}"
		echo "olivetin: SHA-256 mismatch for $od_name: got $od_got want $od_want" >&2
		exit 1
	fi
	OT_TB=$od_dir/$od_name
}

# ---- legal text
license_for() { # OUT ARCH VERSION TOPDIR
	{ cat "$4/LICENSE"
	  sed -e "s/@ARCH@/$2/g" -e "s|@VERSION@|$3|g" legal/olivetin-notice.txt
	} > "$1"
}

resolve_flathead
EPOCH=${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || date +%s)}

mkdir -p dist/release
rm -f dist/release/*.tar.gz dist/release/SHA256SUMS

for a in $ARCHES; do
	fl_need "$a"
	FH="sh $FL_DIR/flathead.sh"
	out=out/flathead-olivetin-$a

	OT_TB=
	case $a in x86_64) OT_TB=$TB_x86_64 ;; aarch64) OT_TB=$TB_aarch64 ;; esac
	TB_USED=
	if [ -n "$OT_TB" ]; then
		TB_USED=$OT_TB
		ver="user-supplied archive, SHA-256 $(sha "$OT_TB")"
	else
		ot_download "$a"
		ver=$OT_TAG_R
	fi
	src=$OT_TB
	echo "$a  $src  $ver" >> out/olivetin-inputs.txt
	echo "$a  $FL_DIR/flathead-full-$a  $(sha "$FL_DIR/flathead-full-$a")  ${FL_TAG:-local}" >> out/flathead-inputs.txt

	x=$(mktemp -d "$W/x.XXXXXX")
	tar -xzf "$src" -C "$x"
	top=$(dirname "$(ls "$x"/*/OliveTin "$x"/OliveTin 2>/dev/null | head -n 1)")
	if [ ! -f "$top/OliveTin" ] || [ ! -f "$top/webui/index.html" ] || [ ! -f "$top/LICENSE" ]; then
		echo "$src: unexpected layout (need OliveTin, webui/index.html and LICENSE)" >&2; exit 1
	fi

	tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$EPOCH" -C "$top" -cf - webui | gzip -n -9 > "$x/olivetin_assets.tar.gz"
	license_for "$x/olivetin.license" "$a" "$ver" "$top"

	cp "$FL_DIR/flathead-full-$a" "$out"
	chmod 755 "$out" "$top/OliveTin"
	$FH embed -b "$out" -l "$x/olivetin.license" olivetin_bin "$top/OliveTin"
	$FH embed -b "$out" -t data olivetin_assets "$x/olivetin_assets.tar.gz"
	$FH embed -b "$out" olivetin scripts/olivetin.sh
	printf 'flathead-olivetin %s\nOliveTin %s\nflathead %s\n' "$FO_VERSION" "$ver" "${FL_TAG:-local}" > "$x/version.txt"
	$FH embed -b "$out" -t data olivetin_version "$x/version.txt"
	if [ -n "$OT_CONFIG" ]; then $FH embed -b "$out" -t data olivetin_config "$OT_CONFIG"; fi

	# the index is plain text near the end of the file: works for any architecture
	names="olivetin_bin olivetin_assets olivetin olivetin_version"
	if [ -n "$OT_CONFIG" ]; then names="$names olivetin_config"; fi
	for n in $names; do
		tail -c 65536 "$out" | LC_ALL=C awk -v n="$n" '$1 == n { f = 1 } END { exit !f }' ||
			{ echo "$out: entry $n is missing" >&2; exit 1; }
	done
	if [ "$a" = "$(uname -m)" ]; then
		"./$out" verify >/dev/null || { echo "$out: verify failed" >&2; exit 1; }
		"./$out" license olivetin_bin | grep -q 'GNU AFFERO' || { echo "$out: license is not embedded" >&2; exit 1; }
	fi
	echo "built $out ($(wc -c < "$out") bytes; OliveTin $ver)"

	# dist/release: a deterministic tar.gz holding the executable and a VERSIONS file. The file
	# name says which OliveTin and flathead were used ("custom" = a user-supplied OliveTin archive).
	fl_v=$($FH --version | awk '{ print $NF }')
	if [ -n "$TB_USED" ]; then ot_v=custom; else ot_v=$ver; fi
	pkg="flathead-olivetin-$a-$FO_VERSION-olivetin-$(echo "$ot_v" | tr -c 'A-Za-z0-9._\n-' _)-flathead-$(echo "$fl_v" | tr -c 'A-Za-z0-9._\n-' _)"
	mkdir "$x/pkg"
	cp "$out" "$x/pkg/flathead-olivetin-$a"
	{ echo "flathead-olivetin $FO_VERSION ($a)"; echo "OliveTin $ver"; echo "flathead $fl_v (${FL_TAG:-local directory})"; } > "$x/pkg/VERSIONS"
	tar --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$EPOCH" -C "$x/pkg" -cf - "flathead-olivetin-$a" VERSIONS |
		gzip -n -9 > "dist/release/$pkg.tar.gz"
done

(cd out && sha256sum flathead-olivetin-* > SHA256SUMS)

(cd dist/release && sha256sum ./*.tar.gz | sed 's| \./| |' > SHA256SUMS)
echo "== dist/release ($FO_VERSION)"; ls -l dist/release | awk 'NR>1 { print "  " $5, $9 }'
echo "== done"
