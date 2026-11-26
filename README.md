# Functional Program Embedding, Phase 1

The structured **OCaml 4.14.2 Cmm → TAC phase is implemented and tested**.
From the WSL terminal in this folder, run:

```bash
./extract_cmm.sh examples/square_plus_one.ml
./cmm/test.sh
```

Open `examples/square_plus_one.ml`,
`outputs/tac/square_plus_one/square_plus_one.cmm-tree.txt`, and
`outputs/tac/square_plus_one/square_plus_one.tac.txt` side by side.
The [implementation and walkthrough](docs/cmm-tac.md) explain every instruction,
compiler capture, tests, version differences, and later provenance attachment
points. `outputs/tac/test-results.txt` records the completed validation run.
The first command builds a private compiler if necessary; it preserves the
installed opam switch. The existing Typedtree/Lambda tools below remain usable.

TAC reports use an LLVM-like layout with `define`, `%values`, `@symbols`, labeled
blocks, and machine types beside operations. For example, `%y_270 = Caddi Int
%x_269, 2` has result machine type `Int`. Each instruction ID links conceptually
to the same ID in the companion `.tac-details.txt` report, which retains the
original Cmm operation, debug locations, and lowering origin. The notation is
ordinary Cmm TAC, not LLVM IR or SSA.
Opcodes retain the Cmm constructor names (`Caddi`, `Cmuli`, `Capply`, etc.);
predicates and other attributes are separate so a later entity vocabulary can
reuse these canonical operation names. Structural operations use `COPY`, `BR`,
`JUMP`, `RET`, and the other names stored in the TAC records.

The first experiment follows `square_plus_one` from OCaml source into the compiler's Typedtree. Use OCaml **4.14.2** for every dump so we can compare identifiers, source spans, and compiler representations across stages. The function computes `(x + 1) * (x + 1)`.

## Ubuntu on WSL 2

Open an Ubuntu terminal and run these commands to open this project in VS Code.

```bash
cd '/mnt/c/Users/Rajat/OneDrive/Documents/ChatGPT/Functional Program Embedding Phase-1'
code .
```

The VS Code status bar should show **WSL: Ubuntu**. The workspace settings select the existing Ubuntu opam switch named `4.14.2`. Use the integrated Ubuntu terminal to verify the compiler and build the example.

```bash
opam exec --switch=4.14.2 -- ocamlc -version
opam exec --switch=4.14.2 -- dune build examples/example.cma
```

## Generate the first Typedtree

Run the following in the project folder. The compiler writes its textual dump to standard error.

```bash
opam exec --switch=4.14.2 -- ocamlc -i examples/example.ml
mkdir -p outputs/raw outputs/compiled
opam exec --switch=4.14.2 -- ocamlc -bin-annot -dtypedtree -c -o outputs/compiled/example.cmo examples/example.ml 2> outputs/raw/typedtree.txt
```

Expect `val square_plus_one : int -> int`. After successful compilation, open `examples/example.ml` beside `outputs/raw/typedtree.txt`. Find the parameter `x`, the binding of `y`, and the applications of `+` and `*`. Keep `outputs/compiled/example.cmt` for programmatic access to inferred expression types. Lambda and Cmm come after this inspection.

## Readable typed AST

`tools/pretty_typedtree.ml` uses `compiler-libs.common`, `Cmt_format`, and
`Tast_iterator` to read the actual typed AST from a `.cmt` file. It does not parse
the textual dump. To rebuild the library and print every file in `examples/*.ml`, run:

```bash
./rebuild_pretty_tree.sh
```

After Dune builds the example library, the script compiles each source twice
with matching options. The first invocation captures raw Lambda with `-drawlambda`.
The second captures simplified Lambda with `-dlambda` and supplies the `.cmt`
for both Typedtree reports.
For example, compare `outputs/raw/typedtree_example.txt` with
`outputs/pretty/typedtree_pretty_example.txt`. The raw report uses OCaml's
`Printtyped.implementation` printer, so both reports refer to the same bindings.

Each expression and pattern in the output shows its AST
constructor and semantic type on one line. Indentation shows children. Under
`Texp_apply`, the first child is the function and the remaining children are
its arguments in order. The optional `[annotation: int]` marks a source
constraint. Identifier stamps connect bindings to uses within this compilation.

This first printer focuses on expressions and patterns. Other structure items
are traversed generically; it is not a complete rendering of module/class/type
declarations or typing environments. Use OCaml 4.14.2 for both compilation and
the reader, and regenerate the `.cmt` after source edits. The original raw dump
is retained for comparison. The output text file is overwritten on each run.

## Follow a binding into Lambda

Open `outputs/lambda/simplified/lambda_example.txt` beside the pretty Typedtree for
`example.ml`. In this build, the function parameter appears as `x/271[int]`.
The Typedtree application of `Stdlib!.+` becomes the Lambda primitive
`(+ x/271 1)`. Lambda binds its result to `y/272`, and `(* y/272 y/272)`
reads that binding twice. The Lambda printer uses prefix notation for both
operations. The `[int]` marker describes Lambda's value kind. The Typedtree
provides the OCaml semantic type. Identifier stamps can change on later builds.

## Compare raw and simplified Lambda

The bytecode compiler prints the same Lambda representation before and after
`Simplif.simplify_lambda`. Compare the factorial dumps with:

```bash
diff -u outputs/lambda/{raw,simplified}/lambda_example2.txt
```

In raw Lambda the nonzero branch takes a static exit to the recursive case.
After simplification the recursive case appears directly inside the conditional.
The parameter binding and recursive call remain visible. For the current
square_plus_one and fibonacci examples, the two dumps are identical.

## Follow a binding into Cmm

The same rebuild script also runs the native compiler once per example with
`-dlambda -dcmm`. Open `outputs/lambda/native/lambda_example.txt` beside
`outputs/cmm/cmm_example.txt`. Both come from that single native compilation.

In the Cmm file, find the function named `camlExample__square_plus_one_269`.
The parameter appears as `x/271: val`, and the body binds `y/272` to
`(+ x/271 2)`. On this target, OCaml encodes an integer n as 2n + 1,
so adding 2 to the encoded value implements the source operation `x + 1`.
Both operands of the multiplication still read `y/272`. The adjustments
around the multiply produce a tagged integer result. The Cmm parameter type
`val` describes an OCaml runtime value. Look up the source-level type `int`
in the Typedtree report.

## Readable Cmm

This section describes the earlier textual viewer. The new structured extractor
above does not use this parser or depend on `-dcmm` formatting.

Running `./rebuild_pretty_tree.sh` also writes one function view per example
in `outputs/cmm/pretty/`. Read the last expression of a function as its result.
`call[val]` is a call returning an OCaml runtime value. `>>s` is a signed
right shift. Numeric literals are the actual Cmm constants, including the
adjustments for tagged integers.

The OCaml tool reads the 4.14.2 textual Cmm dump. It formats function bodies,
simple bindings, conditionals, calls and arithmetic. Other expressions retain
their prefix form. Static data declarations are available in the raw dump.
To format a single existing dump:

```bash
opam exec --switch=4.14.2 -- dune exec tools/pretty_cmm.exe -- outputs/cmm/cmm_example.txt outputs/cmm/pretty/cmm_pretty_example.txt
```
