# OCaml 4.14.2 Cmm → TAC

The first implementation phase is complete: native compiler capture, structured
Cmm printing, ordinary TAC lowering, and focused validation. Semantic type
propagation, SSA/φ insertion, embeddings, and corpus tooling remain future work.

## Run it in WSL

```bash
cd '/mnt/c/Users/Rajat/OneDrive/Documents/ChatGPT/Functional Program Embedding Phase-1'
opam exec --switch=4.14.2 -- ocamlopt -version
./extract_cmm.sh examples/square_plus_one.ml
```

The compiler must report `4.14.2`. The extraction command accepts one `.ml`
file and an optional output directory:

```bash
./extract_cmm.sh examples/factorial.ml
./extract_cmm.sh examples/control_flow.ml
./extract_cmm.sh examples/square_plus_one.ml outputs/my-inspection
```

Use a self-contained compilation unit, or a unit whose required compiled
interfaces are already available to the compiler. Dependency/package resolution
and arbitrary compiler-option forwarding are not part of this first CLI.
Run from the project root; relative paths are resolved there.

Open these three files first in VS Code:

1. `examples/square_plus_one.ml`
2. `outputs/tac/square_plus_one/square_plus_one.cmm-tree.txt`
3. `outputs/tac/square_plus_one/square_plus_one.tac.txt`

The same output directory also contains the stock and patched `-dcmm` reports,
a `Printcmm` rendering of the captured phrases, a private `.cmm.bin` dump, and
separate `compiled/` and `stock/` native artifacts. Binary dumps and compilation
artifacts are ignored by Git; regenerate them after rebuilding the compiler.
Readable reports remain available for inspection.

## Read the TAC listing

The `.tac.txt` report uses an LLVM-like layout. Function definitions are enclosed
in braces, `%` names identify local values, `@` names identify symbols, and
`bb0`, `bb1`, etc. identify basic blocks. The square function now prints as:

```text
define @camlSquare_plus_one__square_plus_one_267(Val %x_269) {
bb0:
  %y_270 = Caddi Int %x_269, 2       ; i0
  %t1 = Casr Int %y_270, 1         ; i1
  %t2 = Caddi Int %y_270, -1         ; i2
  %t3 = Cmuli Int %t2, %t1           ; i3
  %t4 = Caddi Int %t3, 1            ; i4
  RET Int %t4                     ; i5 synthetic
}
```

The type after an operation is its **result Cmm machine type**. Thus `Caddi Int`
can read `%x_269`, whose parameter machine type is `Val`. This is our readable
Cmm notation, not LLVM's operand typing rules, and the file is not input to
`llvm-as`. Comparisons still produce Cmm `Int`, not an invented LLVM `i1`.
`RET` and conditional `BR` show the operand's machine type. No function return
type is invented: Cmm's `fundecl` carries parameter types, while each `RET`
displays the type of the value actually being returned. Multi-component types
are printed as `{Int,Float}`, and an empty type is printed as `Void`.

Operation names are the canonical Cmm constructors: `Caddi`, `Cmuli`, `Casr`,
and `Capply Val @callee(...)`, for example. Comparisons retain their predicates
as separate attributes: `Ccmpi Int %n, 3 [pred=Cle]`. Address and floating-point
operations retain their distinct `Ccmpa`/`Ccmpf` names. Memory
operations retain their chunk/mutability/initialization attributes and Cmm
operand order (a store's address precedes its value). Float comparison
predicates use their original Cmm names, with `CFnlt` denoting the negation of
less-than, etc.

Control flow is explicit:

```text
BR Int %t1, label %bb1, label %bb2
JUMP label %bb3
Craise Void %exn [Raise_regular] unwind label %bb2
```

Conditional branches use a nonzero test; the first target is true and the
second is false. `SWITCH` lists every selector index and target on separate
lines. `unwind` names the exceptional target of the particular operation; for
a call, normal execution continues at the next instruction. Block comments
list normal and exceptional predecessors separately. Handler inputs and
mutable/join variables retain their types. Assignments and multiple definitions
remain ordinary TAC; this presentation does not introduce SSA or phi nodes.

Long debug and origin comments are in the companion `.tac-details.txt` report.
Look up the function symbol and instruction ID, such as `i0`, to see the exact
Cmm constructor, source location, machine type, and lowering origin. The main
listing keeps IDs and synthetic markers beside instructions. Detailed reports
also retain operation counts and explicit normal/exceptional successor lists.

## Canonical opcodes for a later entity vocabulary

Both listings use the same opcode names stored in `Tac.instruction.opcode`.
The readable printer no longer translates `Caddi` to `add` or `Cmuli` to `mul`.
Types and operation attributes remain separate from the opcode. For example:

```text
%t1 = Ccmpi Int %n, 3 [pred=Cle]
```

A later entity exporter could encode this as an opcode entity `Ccmpi`, a
machine-type entity `Int`, and a predicate entity `Cle`, with operands and their
positions represented separately. This avoids creating an opcode for every
combination of type, predicate, variable name, and literal. Load/store chunks,
mutability, and call attributes can likewise have separate features. The
existing `cmm_operation` field preserves the structured constructor payload;
an exporter should consume the records, not parse the printed text.

Lowering-generated operations have their own names: `COPY`, `ASSIGN`, `TUPLE`,
`BR`, `JUMP`, `SWITCH`, and `RET`. Not every Cmm expression constructor is an
operation: `Clet`, `Csequence`, and control structures become bindings, ordering,
and control flow. The current form remains ordinary TAC. SSA construction and
any phi entities are later work, as is the vocabulary exporter. Future semantic
type entities must remain distinct from the machine types recorded here.

## Compiler and capture

The existing switch is `/home/rajat18/.opam/4.14.2`. No switch or packages were
reinstalled or patched. `cmm/bootstrap.sh` copies the actual opam-retained
4.14.2 sources, modifies that private copy, and runs `configure`,
`make -j8 world.opt`, and `make install`. OCaml's makefiles cannot reliably use
the spaces in this workspace path, so compilation is staged under
`/tmp/fpe-cmm-4142-<workspace-hash>/`. The resulting private toolchain is copied
into `_build/cmm/toolchain/`. The scripts set `OCAMLLIB` explicitly to its
relocated standard library; execution does not depend on the staging directory.

The source location defaults to the selected switch's
`.opam-switch/sources/ocaml-base-compiler.4.14.2`. If an opam cleanup removed it,
set `OCAML_414_SOURCE` to an unpacked 4.14.2 source tree. `OCAML_SWITCH` can name
another existing 4.14.2 switch. Build logs are in
`_build/cmm/compiler-build.log` and `_build/cmm/compiler-configure.log`.
Only an explicit bootstrap/extraction command initiates this build; Dune's
existing Typedtree tools have no new toolchain dependency.

`cmm/patch_compiler.py` inserts `fpe_dump_cmm` immediately after
`Cmmgen.compunit` in `Asmgen.end_gen_implementation`, before `compile_phrases`.
It returns the original `Cmm.phrase list` to the compiler unchanged. The hook
is inactive unless `FPE_CMM_DUMP` names an output path, and skips native
toplevel capture. Normal assembly generation and linking continue.

The dump has a text envelope followed by Marshal data. `Dump.read` checks the
magic, schema version, OCaml version, compiler executable digest, and dump kind
**before decoding**. The expected executable digest is compiled into the reader
when it is built against that private compiler's own libraries. This run used
compiler digest `5985f2f6a8ab4e3bda7eb40832c227ef`. A different compiler build
requires regenerating its dumps and reader. These checks prevent accidental
cross-version/build decoding; Marshal remains a trusted local format, not a
safe format for arbitrary external input.

## Walkthrough: square_plus_one

The source annotates `x` and the result as OCaml `int`. The captured Cmm gives
parameter `x_269` machine type **Val**. The pretty tree spells out constructors;
the stock printer writes `x/269: val`. Both refer to the same compiler binding.
Names and stamps can change when the source/compiler options change.

The body observed in stock 4.14.2 output is:

```text
(let y/270 (+ x/269 2) (+ (* (+ y/270 -1) (>>s y/270 1)) 1))
```

The binding `y` survives Cmm generation. Its initializer is a single `Caddi`
with literal `2`; there is no separate instruction for the source literal `1`
or a redundant copy into `y`. The lowerer lets the operation write `y_270`
directly. Cmm has already expanded the multiplication into tagged arithmetic.

| TAC instruction | Cmm operation or structural step |
| --- | --- |
| `%y_270 = Caddi Int %x_269, 2 ; i0` | Initializer of `Clet y_270`; the reachable `Cop Caddi` writes the binding directly. |
| `%t1 = Casr Int %y_270, 1 ; i1` | Right operand of the nested multiplication, evaluated first. |
| `%t2 = Caddi Int %y_270, -1 ; i2` | Left operand of the multiplication, evaluated second. |
| `%t3 = Cmuli Int %t2, %t1 ; i3` | The multiplication, with operands restored to their original left/right positions. |
| `%t4 = Caddi Int %t3, 1 ; i4` | The outer addition in Cmm. |
| `RET Int %t4 ; i5 synthetic` | Synthetic terminator introduced because the function body starts in `Tail` context. No Cmm `Cop` corresponds to it. |

On the observed 64-bit target, an OCaml integer `n` is represented by
`2*n + 1`. If the input value is `X = 2*x + 1`, adding `2` produces the
encoded `y = x + 1`. Calling its encoded value `Y`, `Y >>s 1` is the untagged
`y`, and `Y - 1` is `2*y`. Multiplying these produces `2*y*y`; adding `1`
retags the result. This explains the actual five Cmm arithmetic operations,
without imposing a one-instruction-per-source-expression model. As usual,
arithmetic is subject to the target's finite integer width.

All five operation instructions retain the compiler's debug locations, displayed
in the companion `.tac-details.txt` report. `i0` points to line 2; `i1` through
`i4` point to line 3. `RET` has no
invented source location. Their result machine types are `Int`, which describes
register/GC treatment; it is not proof of an OCaml semantic `int` type.
The unit's separate `entry` function stores its closure with
`Cstore(Word_val,Root_initialization)` and returns tagged unit `1`.

## Lowering model

`Tac.operand` contains only atomic variables, constants, symbols, and an explicit
void operand. Tuple values are represented by a destination with a multi-component
Cmm machine type, built by `TUPLE`; nested expressions never occur as operands.
`Tac.instruction` contains a stable per-function ID, opcode and detailed display,
operands, optional destination, optional full `Cmm.machtype`, original operation,
debug information, origin, synthetic flag, terminator flag, and exceptional
targets. `Tac.block` keeps normal and exceptional successors separately and
declares handler inputs. `Tac.func` records parameters, bindings, mutable/join
variables, handler parameters, type information, and Cop accounting.

`Lower.lower` distinguishes `Tail`, `Value`, and `Effect`. Arguments are evaluated
right to left by `lower_args`, while the final operand list retains source
positions. A mutable operand read before a later argument can modify it is
conservatively snapshotted. Immutable atom bindings alias their operands unless
the operand is mutable, a join destination, or a static-handler parameter; those
bindings get a snapshot. `Cassign` writes the original mutable variable.

`arms` creates continuation blocks only when an arm continues. Value arms write
a shared destination; tail arms return directly. `Cswitch` retains its full
selector-to-case mapping, including repeated and reordered case indices.
Static catches maintain lexical label scope. Exit arguments are transferred in
parallel using temporary snapshots before parameter writes. Recursive catches
produce normal loop backedges. Dynamic handlers use separate exceptional edges
and a declared exception input at their entry block. Raising operations end
their block; possibly raising calls retain normal continuation too. Calls,
external calls, allocation, explicit raises, and bounds checks conservatively
have edges to the innermost active handler. Instructions outside a handler have
no local exceptional target; exceptions can escape the function. This is not
interprocedural exception analysis or a runtime trap-stack implementation.

Synthetic copies/jumps and returns are marked. Initialization copies,
assignments, static exits, and conditional terminators identify their explicit
Cmm structural origin. Each reachable `Cop` whose arguments finish emits exactly
one operation instruction. Operations skipped after a diverging expression,
including enclosing operations with a diverging argument, count as `dead_cops`.
All syntactic handler bodies are lowered, even if later reachability analysis
could prove them unreachable; no constant propagation or whole-CFG dead-code
elimination is performed here.

The model permits multiple definitions of mutable variables, joins, and handler
parameters. It is intentionally ordinary TAC, without φ nodes.

## Reference and version differences

The behavioral reference is
[`hghit-harshit/ocaml2vec` at `9eee61273e720f7ce7e26402ee488c0a45c6318e`](https://github.com/hghit-harshit/ocaml2vec/tree/9eee61273e720f7ce7e26402ee488c0a45c6318e).
The implementation was informed by its capture patch, `cmm_lower.ml`,
`cmm_ent.ml`, `cmm_text.ml`, `phase2_cmm.sh`, and factorial source/tree/TAC
examples. Compiler-specific decisions were checked against the actual 4.14.2
`asmcomp/cmm.mli`, `asmcomp/asmgen.ml`, and `asmcomp/selectgen.ml` sources
retained by opam. Expected arithmetic/order assertions come from our own
4.14.2 compilations; the 5.5.1 golden files were not copied as expected output.

Observed differences from the reference's factorial examples:

- Parameters such as `n` are `Val` here, whereas the reference example prints
  `Int`. We retain the emitted machine type.
- 4.14.2 uses `Cvar` for both mutable and immutable reads. `Cvar_mut`,
  `Creturn_addr`, `Cdls_get`, and `Cpoll` do not exist in this version. Its memory
  chunks also lack the newer `Sixtyfour` constructor.
- `Cload` carries `(memory_chunk, mutability)`, with no atomic-load field.
- Our observed symbols use `camlFactorial__fact_rec_267`; the newer example
  uses dotted symbols and different identifier stamps.
- Module initialization here uses root-initialization stores; the reference's
  examples use external `caml_initialize` calls.
- The recursive arithmetic order and the loop's old-index snapshot agree
  structurally despite those representation differences.
- `Cassign` returns an empty register vector in 4.14.2 `Selectgen`, so TAC uses
  `void`, not the reference lowerer's tagged `1` convention. Empty tuples are
  also void. Full machine-type arrays are preserved rather than reduced to one
  component. `Copaque` forwards its argument register vector as in `emit_expr`.
- Switch case maps and lexical catch scopes are retained explicitly. Exceptional
  edges are attached to potentially raising operations rather than every
  instruction inside a protected body. Static-handler inputs are treated as
  redefinable so immutable snapshots remain valid across a backedge.

The stock dump and patched dump are byte-identical for all tested source units.
Printing the captured phrases with `Printcmm` also agrees with stock, except
for the stock `cmm:` heading, blank lines, and a final empty `(data)` phrase.
That final phrase comes from `Cmm_helpers.reference_symbols`, called by
`Asmgen.end_gen_implementation` **after** `compile_phrases`. For units declaring
external primitives it need not be empty. It is deliberately outside this
capture point. The constructor tree expands abbreviated operation names, uses
unique variable names, includes full machine-type labels, and exposes structural
nodes that the stock printer flattens for readability.

## Validation and exact commands

The successful build/extraction/test commands run in the WSL workspace were:

```bash
opam switch list --short
opam exec --switch=4.14.2 -- ocamlopt -version
bash cmm/bootstrap.sh
./extract_cmm.sh examples/square_plus_one.ml
./extract_cmm.sh examples/factorial.ml
./extract_cmm.sh examples/control_flow.ml
./cmm/test.sh > outputs/tac/test-results.txt 2>&1
opam exec --switch=4.14.2 -- dune build
```

The bootstrap executes these compiler build commands within its private staging
directory (the actual stage in this workspace is
`/tmp/fpe-cmm-4142-b4ec4faf63da14e2`):

```bash
./configure --prefix=/tmp/fpe-cmm-4142-b4ec4faf63da14e2/install
make -j8 world.opt
make install
```

`cmm/bootstrap.sh`, `extract_cmm.sh`, and `cmm/test.sh` contain the exact reader
link commands, compiler options, output paths, and native execution commands.
All native example compilations use `-g -dcmm -c`. Run `./cmm/test.sh` again
to reproduce the validation; the saved report records **16 passing test groups**
plus deterministic extraction/recompilation, stock/capture comparisons, four
pre-Marshal rejection checks, and native execution. The existing Dune build
also passed.

The tests execute square inputs −20 through 20, recursive and iterative factorial
inputs 0 through 10, and both value-join arms for inputs −10 through 10. A small
test-only TAC interpreter checks integer/control-flow results against independent
source-level expectations. Native execution additionally checks real exception
handling and the source switch. Constructed 4.14.2 fixtures exercise mutable
argument ordering, snapshots, recursive parallel transfers, value joins,
nontrivial switch index maps, dead operations, nested dynamic handlers, calls
that raise, lexical static-label scope, tuples, phantom bindings, and void
assignment results. The fixture tree and TAC are retained at
`outputs/tac/fixtures.cmm-tree.txt` and `outputs/tac/fixtures.tac.txt`.

Every lowered function is checked for one final terminator per block, valid
successor labels, atomic/defined operands, unique contiguous instruction IDs,
permitted multiple definitions, and emitted-plus-dead Cop conservation against
an independent exhaustive constructor traversal. A failed invariant aborts
extraction rather than leaving an apparently valid report.

All OCaml 4.14.2 expression and operation constructors are covered by the
implementation. This is a first extractor, not a proof of compiler equivalence:
the test interpreter intentionally covers only its numeric/control fixture
subset, and external calls/heap behavior are represented rather than simulated
by the production tool. Native toplevel, packaged compilation, external dump
interchange, and compiler versions other than 4.14.2 are outside the CLI's scope.

## Where later semantic provenance belongs

Attach Typedtree-derived provenance to `Tac.instruction` alongside, rather than
inside, `cmm_machine_type`. `Lower.emit` is the central operation/structural
emission point. The `Cop` arm already passes the original operation and
`Debuginfo.t`; `copy`, `bind`, `Clet_mut`, `Cassign`, `lower_args`, and `arms`
are the points where provenance-transfer rules will be needed for generated
instructions and aliases. `remember` retains original
`Backend_var.With_provenance.t` values in `Tac.func.bindings`; function
parameters, function debug data, and declared handler inputs provide additional
attachment points. Immutable aliases that emit no instruction will need explicit
binding-to-origin records for that later phase.

Debug spans alone are not a complete Typedtree identity mapping. Do not infer
semantic types from machine `Int`/`Val`, a name, or a nearby line. This phase
records available compiler evidence and structural origins without making those
inferences.
