#!/bin/zsh
# Run from the repository root. Tests supply a temporary device directory.
set -eu
export COPYFILE_DISABLE=1
d=${1:?Missing device directory}
k="$d/.adds/koreader"
cfg="$k/settings/royalroad.lua"
nm="$d/.adds/nm/royalroad"
fail() { echo "$1" >&2; exit 1; }
[[ -w "$k/plugins" && -f "$k/reader.lua" && -d "$d/.adds/nm" ]] || fail "Connect the Kobo with KOReader and NickelMenu installed."
grep -q '^N428' "$d/.kobo/version" || fail "Expected Kobo Libra Colour (N428)."
grep -q '^ExcludeSyncFolders=' "$d/.kobo/Kobo/Kobo eReader.conf" || fail "Check your Kobo folder exclusions."
[[ -f "$cfg" ]] || fail "Initialize Royal Road Downloader in KOReader first."
grep -Eq '^ *\["download_dir"\] = "/mnt/onboard/(RoyalRoad|\.adds/koreader/royalroad)"' "$cfg" || fail "Unrecognized Royal Road download folder."
[[ ! -e "$nm" ]] || cmp -s install/royalroad-menu "$nm" || fail "Custom NickelMenu file found. Left unchanged."

# Validate every destination before modifying any device files.
files=(plugins/*/*.lua plugins/royalroad.koplugin/icons/*.svg plugins/royalroad.koplugin/royalroad/*.{lua,css,sh})
for file in "${files[@]}"; do
    dest="$k/$file"
    if [[ -e "$dest" ]] && ! cmp -s "$file" "$dest"; then
        hash=$(shasum -a 256 < "$dest")
        grep -Fqx "${file#plugins/} ${hash%% *}" install/known-versions.sha256 || fail "Unknown version of $file. Left unchanged."
    fi
done
mkdir -p backups
backup=$(mktemp -d "$PWD/backups/upgrade.XXXXXXXX")
echo "Backup in $backup"
cp "$cfg" "$backup/royalroad.lua"
mkdir -p "$d/RoyalRoad"
if grep -Fq '["download_dir"] = "/mnt/onboard/.adds/koreader/royalroad"' "$cfg"; then
    for book in "$k"/royalroad/*.epub(N); do
        out="$d/RoyalRoad/$book:t"
        if [[ ! -e "$out" ]]; then
            unzip -tq "$book"
            cp "$book" "$out.part"
            cmp "$book" "$out.part"
            mv "$out.part" "$out"
        else
            cmp "$book" "$out"
        fi
    done
fi
sed 's|"/mnt/onboard/\.adds/koreader/royalroad/|"/mnt/onboard/RoyalRoad/|g;s|"/mnt/onboard/\.adds/koreader/royalroad"|"/mnt/onboard/RoyalRoad"|g' "$cfg" > "$backup/updated.lua"
grep -Fq '["download_dir"] = "/mnt/onboard/RoyalRoad"' "$backup/updated.lua"
install_verified() {
    local src="$1" target="$2"
    if cmp -s "$src" "$target"; then return; fi
    mkdir -p "$target:h"
    local staging=$(mktemp "$target.tmp.XXXXXXXX")
    cp "$src" "$staging"
    cmp "$src" "$staging"
    mv "$staging" "$target"
    cmp "$src" "$target"
}
for file in "${files[@]}"; do
    dest="$k/$file"
    if [[ -e "$dest" ]] && ! cmp -s "$file" "$dest"; then
        mkdir -p "$backup/$file:h"
        cp "$dest" "$backup/$file"
    fi
    install_verified "$file" "$dest"
done
install_verified install/royalroad-menu "$nm"
install_verified "$backup/updated.lua" "$cfg"
sync
echo "Ready. Eject the Kobo, restart it, and open NickelMenu > Royal Road."
