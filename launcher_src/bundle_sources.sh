# launcher/bundle_sources.sh -- sourced by launcher/build.sh and launcher/publish.sh (2026-12-17). bundle_sources GEN
# prints, one per line, the SRC=DEST pairs this game's launcher bundle must hold byte for byte: the gen's pages and
# table, the runtime, xrc.h, the Vulkan and FFmpeg headers, the PGO profile, and the hand-written override routines from
# where they are edited (xrc_work/overrides/<game>: a gen copies them when it is made, so one edited later makes that gen
# stale). ff13decomp2's tools/bundle_verify/release_check.sh checks a launcher against them (bundle_check).
PROFDATA=alba.profdata
OVR_DIRS="/mnt/c/Users/psivstar/Documents/proj/xrc_work/overrides/Final Fantasy XIII-2
/mnt/c/Users/psivstar/Documents/proj/xrc_work/overrides/bink2w32"
bundle_sources() {
	echo "$1/src=gen/src"
	echo "$1/xrc_table.c=gen/xrc_table.c"
	[ ! -d "$1/match" ] || echo "$1/match=gen/match"
	echo "src/runtime=runtime"
	echo "src/include/xrc.h=include/xrc.h"
	echo "third_party/vulkan/include=vulkan/include"
	echo "third_party/ffmpeg/include=ffmpeg/include"
	echo "build/pgo/$PROFDATA=pgo/$PROFDATA"
	echo "$OVR_DIRS" | while IFS= read -r d; do
		for f in "$d"/*.c "$d"/*.h; do [ ! -f "$f" ] || echo "$f=gen/src/overrides/${f##*/}"; done
	done
}
# bundle_check [--compile] FILE GEN: FILE (a launcher, a bundle.bin or bundle_macos.bin) against bundle_sources GEN
bundle_check() {
	c=""; [ "$1" = --compile ] && { c=--compile; shift; }
	bundle_sources "$2" | tr '\n' '\0' | xargs -0 sh "${FF13DECOMP:-$HOME/proj/ff13decomp2}/tools/bundle_verify/release_check.sh" $c "$1"
}
