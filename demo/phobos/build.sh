#!/bin/sh
# Create the documentation of the D standard library as a demo. The result is build/phobos/index.html.
#
# Usage: build.sh [compiler]
#
# The sources belong to the compiler, so they always have the right version.
set -eu
compiler=$(realpath "$(command -v "${1:-ldc2}")")
cd "$(dirname "$0")/../.."
ln -sfn "$(dirname "$compiler")/../import/std" demo/phobos/std
[ -f demo/phobos/std/package.d ] || { echo "The compiler has no sources of the standard library" >&2; exit 1; }
# Reading the whole library takes much longer without optimization.
dub build --build=release --compiler="$compiler"
./daiku-doc --root demo/phobos --compiler "$compiler" --macros demo/phobos/phobos.ddoc --output build/phobos

# The modules of the runtime library are not a part of these pages, so refer to the official ones.
sed -i -E ':a
s|href="((core\|etc)\.[^"#]*\.html)|href="https://dlang.org/phobos/\1|
s|(dlang\.org/phobos/[^".#]*)\.([^"#]*\.html)|\1_\2|
ta' build/phobos/*.html
