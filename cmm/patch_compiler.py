"""Insert a capture hook in a private copy; never edit the opam switch."""
from pathlib import Path
import sys

source = Path(sys.argv[1])
assert (source / "VERSION").read_text().splitlines()[0] == "4.14.2"
path = source / "asmcomp/asmgen.ml"
text = path.read_text()
needle = '  ++ Profile.record "cmm" Cmmgen.compunit\n'
assert text.count(needle) == 1
text = text.replace(needle, needle + '  ++ (fun phrases -> if toplevel = None then fpe_dump_cmm phrases; phrases)\n')
path.write_text(Path(sys.argv[2]).read_text() + "\n" + text)
