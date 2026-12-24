#!/usr/bin/env bash
# build-appimage.sh içindeki sabit appimagetool / type2-runtime sürümlerinden
# daha yeni bir yayın olup olmadığını denetler. Yeni sürüm varsa 1 ile çıkar;
# haftalık CI işi bunu hatırlatıcı olarak kullanır.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_script="$root/scripts/build-appimage.sh"
pinned_tool=$(sed -n 's/^APPIMAGETOOL_VERSION=.*:-\([^}]*\)}.*/\1/p' "$build_script" | head -n 1)
pinned_runtime=$(sed -n 's/^RUNTIME_VERSION=.*:-\([^}]*\)}.*/\1/p' "$build_script" | head -n 1)
[[ -n $pinned_tool && -n $pinned_runtime ]] || {
    echo "FAIL: sabit AppImage araç sürümleri okunamadı" >&2
    exit 1
}

auth=()
if [[ -n ${GH_TOKEN:-} ]]; then
    auth=(-H "Authorization: Bearer $GH_TOKEN")
fi

latest_tag() {
    local repo=$1
    curl -fsSL "${auth[@]}" "https://api.github.com/repos/AppImage/$repo/releases?per_page=30" |
        python3 -c '
import json, sys
releases = [r for r in json.load(sys.stdin) if r["tag_name"] != "continuous"]
print(max(releases, key=lambda r: r["published_at"])["tag_name"] if releases else "")
'
}

latest_tool=$(latest_tag appimagetool)
latest_runtime=$(latest_tag type2-runtime)
[[ -n $latest_tool && -n $latest_runtime ]] || {
    echo "FAIL: GitHub release listesi okunamadı" >&2
    exit 1
}

status=0
if [[ $latest_tool != "$pinned_tool" ]]; then
    echo "YENİ: appimagetool $latest_tool (sabit: $pinned_tool)"
    status=1
fi
if [[ $latest_runtime != "$pinned_runtime" ]]; then
    echo "YENİ: type2-runtime $latest_runtime (sabit: $pinned_runtime)"
    status=1
fi
if (( status == 0 )); then
    echo "Güncel: appimagetool $pinned_tool, type2-runtime $pinned_runtime"
else
    echo "scripts/build-appimage.sh içindeki sürüm sabitlerini, SHA-256 değerlerini ve ISA denetimini güncelleyin." >&2
fi
exit "$status"
