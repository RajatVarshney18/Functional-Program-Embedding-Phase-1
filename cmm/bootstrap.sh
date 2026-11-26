#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
switch=${OCAML_SWITCH:-4.14.2}
test "$(opam exec --switch="$switch" -- ocamlopt -version)" = 4.14.2
prefix=$(opam var --switch="$switch" prefix)
src=${OCAML_414_SOURCE:-$prefix/.opam-switch/sources/ocaml-base-compiler.4.14.2}
test -f "$src/asmcomp/cmm.mli" || { echo "Set OCAML_414_SOURCE to OCaml 4.14.2 sources" >&2; exit 1; }
mkdir -p _build/cmm
exec 9>_build/cmm/build.lock
flock 9
# OCaml's makefiles do not support spaces in build paths. Stage the private
# build in WSL /tmp, then retain the compiler and its libraries in the project.
key=$(printf '%s' "$root" | sha256sum | cut -c1-16)
stage=/tmp/fpe-cmm-4142-$key
if [[ ! -f _build/cmm/compiler.ready ]] || ! cmp -s cmm/capture.ml _build/cmm/capture.ml; then
  mkdir -p "$stage"
  cp -a "$src/." "$stage/"
  python3 cmm/patch_compiler.py "$stage" cmm/capture.ml
  (cd "$stage"; ./configure --prefix="$stage/install" > configure.log 2>&1; make -j8 world.opt > build.log 2>&1; make install > install.log 2>&1)
  cp -a "$stage/install/." _build/cmm/toolchain/
  cp cmm/capture.ml _build/cmm/capture.ml
  cp "$stage/build.log" _build/cmm/compiler-build.log
  cp "$stage/configure.log" _build/cmm/compiler-configure.log
  touch _build/cmm/compiler.ready
fi
compiler=$root/_build/cmm/toolchain/bin/ocamlopt.opt
lib=$root/_build/cmm/toolchain/lib/ocaml
export OCAMLLIB="$lib"
digest=$(md5sum "$compiler" | cut -d' ' -f1)
fingerprint=$(cat cmm/*.ml cmm/bootstrap.sh | sha256sum | cut -d' ' -f1)
if [[ -x _build/cmm/extract && -x _build/cmm/fixtures && -f _build/cmm/reader.ready ]] && [[ $(cat _build/cmm/reader.ready) == "$digest:$fingerprint" ]]; then exit 0; fi
mkdir -p "$stage/reader"
printf 'let compiler_digest = "%s"\n' "$digest" > "$stage/reader/build_identity.ml"
cp cmm/*.ml "$stage/reader/"
cd "$stage/reader"
"$compiler" -w +8 -warn-error +8 -I "$lib/compiler-libs" -c build_identity.ml cmm_ops.ml tac.ml lower.ml render.ml dump.ml verify.ml
"$compiler" -w +8 -warn-error +8 -I "$lib/compiler-libs" ocamlcommon.cmxa ocamloptcomp.cmxa build_identity.cmx cmm_ops.cmx tac.cmx lower.cmx render.cmx dump.cmx verify.cmx main.ml -o extract
"$compiler" -w +8 -warn-error +8 -I "$lib/compiler-libs" ocamlcommon.cmxa ocamloptcomp.cmxa build_identity.cmx cmm_ops.cmx tac.cmx lower.cmx render.cmx dump.cmx verify.cmx fixtures.ml -o fixtures
cp extract "$root/_build/cmm/extract.next"
cp fixtures "$root/_build/cmm/fixtures.next"
mv "$root/_build/cmm/extract.next" "$root/_build/cmm/extract"
mv "$root/_build/cmm/fixtures.next" "$root/_build/cmm/fixtures"
printf '%s\n' "$digest:$fingerprint" > "$root/_build/cmm/reader.ready"
echo "Built Cmm extractor with private OCaml $("$compiler" -version) ($digest)"
