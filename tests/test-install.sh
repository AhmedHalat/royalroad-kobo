#!/bin/zsh
set -eu
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir "$t/project"
cp -R install plugins "$t/project/"
cd "$t/project"
d="$t/device"
k="$d/.adds/koreader"
mkdir -p "$k/plugins" "$k/settings" "$d/.adds/nm" "$d/.kobo/Kobo"
touch "$k/reader.lua"
echo N428 > "$d/.kobo/version"
echo ExcludeSyncFolders=mock > "$d/.kobo/Kobo/Kobo eReader.conf"
echo '["download_dir"] = "/mnt/onboard/.adds/koreader/royalroad",' > "$k/settings/royalroad.lua"
zsh install/install.sh "$d" >/dev/null
grep -Fq '"/mnt/onboard/RoyalRoad"' "$k/settings/royalroad.lua"
zsh install/install.sh "$d" >/dev/null
for file in plugins/**/*.lua; do cmp "$file" "$k/$file"; done
cmp install/royalroad-menu "$d/.adds/nm/royalroad"
echo custom > "$k/plugins/koboshelf.koplugin/main.lua"
if zsh install/install.sh "$d" >"$t/log" 2>&1; then exit 1; fi
grep -q 'Unknown version' "$t/log"
grep -qx custom "$k/plugins/koboshelf.koplugin/main.lua"
echo "Installer, repeat installation and custom file protection passed"
