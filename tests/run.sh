#!/bin/zsh
set -eu
cd "${0:A:h:h}"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
texlua tests/test.lua
texlua tests/test-style.lua
texlua tests/test-persistence.lua tests/vendor "$t"
texlua tests/test-covers.lua "$t"
RR_KOBO_SHELF=1 texlua tests/test-discover.lua plugins/royalroad.koplugin/royalroad/parser.lua "$t" "$@"
zsh tests/test-library.sh
zsh tests/test-install.sh
