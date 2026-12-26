#!/bin/bash
# Синхронізація з ЛОКАЛЬНОЮ копією сайту: run_sync.sh <адреса> <файл із доступами> <reader|boss> <куди скріншоти>
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
export WUJI_BASE="$1" WUJI_USERS="$2" WUJI_WHO="$3" WUJI_BETWEEN=1 WUJI_TESTS="$HERE" WUJI_PHASES="${WUJI_PHASES:-login launch jump back expired}"
export WUJI_EMAIL="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))[sys.argv[2]]["email"])' "$2" "$3")"
export WUJI_PASSWORD="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))[sys.argv[2]]["password"])' "$2" "$3")"
[ "$3" = boss ] && export WUJI_SITE=9 || export WUJI_SITE=12
code=0; bash "$HERE/run_ko.sh" 1264 1680 "$4" || code=$?
last="$(python3 -I "$HERE/site_steps.py" "${WUJI_END:-end}")"; echo "$last"
if grep -q FAIL <<<"$last"; then code=1; fi
exit $code
