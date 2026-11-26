#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

if (( $# != 0 )); then
  echo "Usage: $0 (processes all examples/*.ml)" >&2
  exit 2
fi

shopt -s nullglob
sources=(examples/*.ml)
if (( ${#sources[@]} == 0 )); then
  echo "No .ml files found in examples/."
  exit 0
fi

# Build the library, its editor information, and the printer once.
opam exec --switch=4.14.2 -- dune build @check examples/example.cma examples/example.cmxa tools/pretty_typedtree.exe tools/pretty_cmm.exe

mkdir -p outputs/pretty outputs/raw outputs/lambda/{raw,simplified,native} outputs/cmm/pretty
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
byte_dir=_build/default/examples/.example.objs/byte
for source_file in "${sources[@]}"; do
  name=${source_file##*/}
  name=${name%.ml}
  # The library's main module is unprefixed; Dune wraps its sibling modules.
  if [[ ${name^} == Example ]]; then
    unit=example
  else
    unit="example__${name^}"
  fi
  # Separate invocations keep the compiler's two unlabelled dumps in separate files.
  compiler=(opam exec --switch=4.14.2 -- ocamlc -I "$byte_dir" -open Example__
            -no-alias-deps -bin-annot -dump-into-file -c -o "$scratch/$unit.cmo")
  "${compiler[@]}" -drawlambda "$source_file"
  mv "$scratch/$unit.cmo.dump" "$scratch/raw.dump"
  "${compiler[@]}" -dlambda "$source_file"
  _build/default/tools/pretty_typedtree.exe "$scratch/$unit.cmt" \
    "outputs/pretty/typedtree_pretty_${name}.txt" "outputs/raw/typedtree_${name}.txt"
  cp "$scratch/raw.dump" "outputs/lambda/raw/lambda_${name}.txt"
  cp "$scratch/$unit.cmo.dump" "outputs/lambda/simplified/lambda_${name}.txt"

  # Capture both native stages in one run so their identifiers correspond.
  opam exec --switch=4.14.2 -- ocamlopt -I "$byte_dir" -I _build/default/examples/.example.objs/native \
    -open Example__ -no-alias-deps -dlambda -dcmm -dump-into-file \
    -c -o "$scratch/$unit.cmx" "$source_file"
  dump="$scratch/$unit.cmx.dump"
  if ! grep -qx 'cmm:' "$dump"; then
    echo "Missing Cmm section in the native dump for $source_file" >&2
    exit 1
  fi
  sed '/^cmm:$/,$d' "$dump" > "outputs/lambda/native/lambda_${name}.txt"
  sed -n '/^cmm:$/,$p' "$dump" > "outputs/cmm/cmm_${name}.txt"
  _build/default/tools/pretty_cmm.exe "outputs/cmm/cmm_${name}.txt" "outputs/cmm/pretty/cmm_pretty_${name}.txt"
done
