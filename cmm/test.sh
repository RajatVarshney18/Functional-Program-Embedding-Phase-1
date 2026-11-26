#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p outputs/tac
bash cmm/bootstrap.sh
test_root=$(mktemp -d /tmp/fpe-cmm-tests.XXXXXX)
trap 'rm -rf "$test_root"' EXIT
for unit in square_plus_one factorial control_flow; do
  ./extract_cmm.sh "examples/$unit.ml"
  prefix=outputs/tac/$unit/$unit
  cp "$prefix.cmm-tree.txt" "$test_root/$unit.cmm-tree.txt"
  cp "$prefix.tac.txt" "$test_root/$unit.tac.txt"
  cp "$prefix.tac-details.txt" "$test_root/$unit.tac-details.txt"
  _build/cmm/extract "$prefix.cmm.bin" "$test_root/$unit"
  cmp "$prefix.cmm-tree.txt" "$test_root/$unit.cmm-tree.txt"
  cmp "$prefix.tac.txt" "$test_root/$unit.tac.txt"
  cmp "$prefix.tac-details.txt" "$test_root/$unit.tac-details.txt"
  ./extract_cmm.sh "examples/$unit.ml"
  cmp "$prefix.cmm-tree.txt" "$test_root/$unit.cmm-tree.txt"
  cmp "$prefix.tac.txt" "$test_root/$unit.tac.txt"
  cmp "$prefix.tac-details.txt" "$test_root/$unit.tac-details.txt"
done
echo 'PASS deterministic re-extraction and independent recompilation (3 units)'
_build/cmm/fixtures outputs/tac/square_plus_one/square_plus_one.cmm.bin outputs/tac/factorial/factorial.cmm.bin outputs/tac/control_flow/control_flow.cmm.bin
python3 - "$test_root" <<'PY'
from pathlib import Path
import subprocess
import sys

temporary = Path(sys.argv[1])
for unit in ('square_plus_one', 'factorial', 'control_flow'):
    prefix = Path('outputs/tac') / unit / unit
    stock = prefix.with_suffix('.stock-dcmm.txt').read_text()
    captured = prefix.with_suffix('.captured-dcmm.txt').read_text()
    # Asmgen appends reference_symbols AFTER the capture point. These fixtures
    # have no external primitive declarations, so the extra phrase is (data).
    lines = [s for s in stock.splitlines() if s.strip() and s != 'cmm:']
    assert lines[-1] == '(data)'
    assert lines[:-1] == [s for s in captured.splitlines() if s.strip()], unit
print('PASS captured structured phrases match stock Printcmm (3 units; post-capture reference_symbols excluded)')

data = Path('outputs/tac/square_plus_one/square_plus_one.cmm.bin').read_bytes()
header, payload = data.split(b'\n\n', 1)
for field in ('format', 'ocaml', 'build', 'kind'):
    modified = b'\n'.join((field.encode() + b'=wrong') if line.startswith(field.encode() + b'=') else line
                          for line in header.splitlines())
    path = temporary / (field + '.bin')
    # Deliberately invalid Marshal payload: the envelope must reject it first.
    path.write_bytes(modified + b'\n\nnot a Marshal payload')
    result = subprocess.run(['_build/cmm/extract', str(path), str(temporary / 'invalid')], capture_output=True, text=True)
    assert result.returncode != 0 and 'incompatible Cmm dump' in result.stderr, result
    assert field + '=' in result.stderr, result.stderr
print('PASS dump format/version/build/kind rejected before Marshal decoding')
PY
export OCAMLLIB="$PWD/_build/cmm/toolchain/lib/ocaml"
compiler="$PWD/_build/cmm/toolchain/bin/ocamlopt.opt"
includes=(-I outputs/tac/square_plus_one/compiled -I outputs/tac/factorial/compiled -I outputs/tac/control_flow/compiled)
"$compiler" "${includes[@]}" -c -o "$test_root/test_native.cmx" cmm/test_native.ml
"$compiler" "${includes[@]}" outputs/tac/square_plus_one/compiled/square_plus_one.cmx outputs/tac/factorial/compiled/factorial.cmx outputs/tac/control_flow/compiled/control_flow.cmx "$test_root/test_native.cmx" -o "$test_root/native"
"$test_root/native"
echo 'PASS all Cmm/TAC checks'
