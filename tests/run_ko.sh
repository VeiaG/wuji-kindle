#!/bin/bash
# Наша збірка у справжньому KOReader без вікна: run_ko.sh <ширина> <висота> <куди скріншоти>
# Потрібен розпакований Linux-реліз тієї ж версії в $KO_LINUX та Kindle-реліз у .cache/
set -e
HERE="$(cd "$(dirname "$0")/.." && pwd)"
KO_LINUX="${KO_LINUX:-$HOME/wuji-koreader-test/app/lib/koreader}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cp -r "$KO_LINUX" "$T/app"; mkdir -p "$T/home/patches" "$T/out"
export PYTHONDONTWRITEBYTECODE=1
python3 - "$HERE" "$T/app" <<'P'
import sys, zipfile, pathlib
sys.path.insert(0, sys.argv[1])
import build
root = pathlib.Path(sys.argv[2])
(root / "koreader.sh").unlink()
(root / "koreader.sh").write_bytes(zipfile.ZipFile(build.release()).read("koreader/koreader.sh"))
build.customize(root)
P
[ -z "$WUJI_BASE" ] || sed -i "s#https://wuji.world#$WUJI_BASE#" "$T/app/plugins/wuji.koplugin/wuji_api.lua"
cp "$HERE/tests/ko_scenario.lua" "$T/home/patches/2-scenario.lua"
# Помилка KOReader лише на 64-бітному ПК: stride (size_t) не годиться межею for. На Kindle size_t 32-бітний
sed -i 's/for i = 1, self\.stride\*h do/for i = 1, tonumber(self.stride*h) do/' "$T/app/ffi/blitbuffer.lua"
export KO_HOME="$T/home" WUJI_OUT="$T/out" SDL_VIDEO_DRIVER=offscreen SDL_VIDEODRIVER=offscreen LC_ALL=C.UTF-8
export EMULATE_READER_W="$1" EMULATE_READER_H="$2" EMULATE_READER_DPI=300 EMULATE_BB_TYPE=BB8
cd "$T/app"
for phase in ${WUJI_PHASES:-first resume missing offline}; do
    [ -z "$WUJI_BETWEEN" ] || python3 -I "$HERE/tests/site_steps.py" $phase >>"$T/out/log.txt"
    [ $phase = missing ] && rm -f "$T"/home/wuji/books/*/00002.html
    code=0; WUJI_PHASE=$phase timeout 200 ./reader.lua >"$T/out/$phase.log" 2>&1 &
    run=$!; sleep 5
    if grep -q "Patching failed" "$T/out/$phase.log"; then grep "Patching failed" "$T/out/$phase.log"; kill $run; fi
    wait $run || code=$?
    echo "$phase: exit $code"
    grep -E -A12 " ERROR |mismatch|coroutine crashed|luajit:" "$T/out/$phase.log" | grep -v "statistics.koplugin\|kosync.koplugin" | head -40 || true
done
touch "$T/out/log.txt"; cat "$T/out/log.txt"; mkdir -p "$3"; cp "$T"/out/*.png "$T"/out/*.log "$3/"
! grep -q FAIL "$T/out/log.txt"
