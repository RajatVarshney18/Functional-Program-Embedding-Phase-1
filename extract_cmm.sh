#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -lt 1 || $# -gt 2 ]]; then echo "usage: ./extract_cmm.sh FILE.ml [OUTPUT_DIR]" >&2; exit 1; fi
source_file=$1
test -f "$source_file"
unit=$(basename "$source_file" .ml)
output_dir=${2:-outputs/tac/$unit}
mkdir -p "$output_dir/compiled" "$output_dir/stock"
output_dir=$(realpath "$output_dir")
root=$PWD
bash cmm/bootstrap.sh
compiler=$root/_build/cmm/toolchain/bin/ocamlopt.opt
export OCAMLLIB="$root/_build/cmm/toolchain/lib/ocaml"
FPE_CMM_DUMP="$output_dir/$unit.cmm.bin" "$compiler" -g -dcmm -c -o "$output_dir/compiled/$unit.cmx" "$source_file" 2> "$output_dir/$unit.patched-dcmm.txt"
# The stock compiler runs with its own standard library, not our local build.
env -u OCAMLLIB opam exec --switch="${OCAML_SWITCH:-4.14.2}" -- ocamlopt -g -dcmm -c -o "$output_dir/stock/$unit.cmx" "$source_file" 2> "$output_dir/$unit.stock-dcmm.txt"
_build/cmm/extract "$output_dir/$unit.cmm.bin" "$output_dir/$unit"
cmp "$output_dir/$unit.stock-dcmm.txt" "$output_dir/$unit.patched-dcmm.txt"
echo "Cmm tree and TAC: $output_dir"
