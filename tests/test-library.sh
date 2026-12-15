#!/bin/zsh
set -eu
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/files/META-INF"
texlua tests/test-library.lua "$t"
python3 - "$t" <<'PY'
import sys,zipfile,pathlib,xml.etree.ElementTree as ET
books=list(pathlib.Path(sys.argv[1]).glob('*.epub'))
assert len(books)==2
for book in books:
 with zipfile.ZipFile(book) as z:
  assert z.infolist()[0].filename=='mimetype' and z.infolist()[0].compress_type==0
  assert not z.comment and book.read_bytes()[-22:-18]==b"PK\x05\x06"
  assert z.testzip() is None
  for name in z.namelist():
   if name.endswith(('.xhtml','.opf','.ncx','.xml')):
    root=ET.fromstring(z.read(name))
    ids=[el.get('id') for el in root.iter() if el.get('id')]
    assert len(ids)==len(set(ids))
    if name.startswith('chapter_'):
     assert ('book-inner' in ids)==('kepub' in book.name)
print("Both generated archives passed ZIP, spine document and XML checks")
PY
sed "s|^settings=.*|settings=$t|;s/^sleep 5$/true/;s/^ *sleep [23]$/true/" plugins/royalroad.koplugin/royalroad/rr-import.sh > "$t/auto.sh"
cat > "$t/qndb" <<'MOCK'
#!/bin/sh
echo "$*" >> "$log"
case "$*" in *pfmRescanBooks) exit "$result";; esac
MOCK
chmod +x "$t/qndb"
export PATH="$t:$PATH" log="$t/events" result=1
sh "$t/auto.sh"
[[ ! -e "$log" ]]
touch "$t/rr-import.pending"
sh "$t/auto.sh"
[[ -e "$t/rr-import.pending" ]]
export result=0
sh "$t/auto.sh"
[[ ! -e "$t/rr-import.pending" ]]
grep -q pfmRescanBooks "$log"
echo "Simulated library import success, failure and no pending books passed"
