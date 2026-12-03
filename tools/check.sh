#!/bin/sh
# Static checks before a release: luacheck, and no `_` that hides the translation function.
# (luacheck leaves variables called `_` alone, so `for _, x in …` inside a file whose `_` is gettext slips
# through it, and calling _() there then fails at run time. That took KOReader down in 0.1.0.)
cd "$(dirname "$0")/../newsreader.koplugin" || exit 1
status=0
luacheck --std luajit --globals G_reader_settings G_defaults --no-unused-args --no-max-line-length -q . || status=1
for f in $(grep -rl 'local _ = require("gettext")' --include='*.lua' .); do
    if grep -nE '(for|local)[[:space:]]+_[[:space:]]*,|function[[:space:]]*\([^)]*\b_\b[^)]*\)' "$f"; then
        echo "$f: \`_\` is the translation function in this file; call the variable something else"
        status=1
    fi
done
exit $status
