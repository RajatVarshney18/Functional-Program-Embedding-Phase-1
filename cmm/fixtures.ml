open Cmm
module T = Tac
let dbg=Debuginfo.none
let int n=Cconst_int (n,dbg)
let op o es=Cop (o,es,dbg)
let var n=Backend_var.With_provenance.create (Backend_var.create_local n)
let use v=Cvar (Backend_var.With_provenance.var v)
let assign v e=Cassign (Backend_var.With_provenance.var v,e)
let if_ c t f=Cifthenelse (c,dbg,t,dbg,f,dbg)
let seq a b=Csequence (a,b)
let fd ?(args=[]) name body={fun_name=name;fun_args=args;fun_body=body;
  fun_codegen_options=[];fun_poll=Lambda.Default_poll;fun_dbg=dbg}
let check p msg=if not p then failwith msg
let instructions (f:T.func)=List.concat_map (fun (b:T.block) -> b.instructions) f.blocks
let has_origin f origin=List.exists (fun (i:T.instruction) -> i.origin=origin) (instructions f)
let lower f=let t=Lower.lower_fundecl f in Verify.function_ f t; t

(* Test-only interpreter for the integer/control subset used below. It runs
   emitted TAC, not Cmm, and checks results against independently computed
   source-level expectations. It is intentionally not a production runtime. *)
type value = Number of int | Sym of string | Vector of value list | Nothing
exception Raised of value
let number = function Number n -> n | _ -> failwith "expected integer in test interpreter"
let rec run functions (f:T.func) values =
  let env=Hashtbl.create 32 in
  List.iter2 (fun (p,_) v -> Hashtbl.replace env p v) f.parameters values;
  let get = function
    | T.Var v -> Hashtbl.find env v | Int n -> Number n | Nativeint n -> Number (Nativeint.to_int n)
    | Symbol s -> Sym s | Void -> Nothing | Float _ -> failwith "float outside interpreter subset" in
  let target id=List.find (fun (b:T.block) -> b.label=id) f.blocks in
  let fuel=ref 10000 in
  let binary fn vs = match vs with [a;b] -> Number (fn (number a) (number b)) | _ -> failwith "binary arity" in
  let compare p a b = let yes=match p with Ceq -> a=b | Cne -> a<>b | Clt -> a<b | Cgt -> a>b | Cle -> a<=b | Cge -> a>=b in if yes then 1 else 0 in
  let rec block b =
    let rec step = function
      | [] -> failwith "fell off TAC block"
      | (i:T.instruction)::rest ->
          decr fuel; check (!fuel>0) "TAC loop exhausted fuel";
          let args=List.map get i.operands in
          let instruction () =
            match i.opcode,args with
            | "RET",[v] -> `Return v
            | "JUMP",_ -> `Jump (List.hd b.T.normal_successors)
            | "BR",[v] -> `Jump (List.nth b.normal_successors (if number v<>0 then 0 else 1))
            | "SWITCH",[v] -> `Jump (List.nth (Option.get i.switch_targets) (number v))
            | _ ->
                let result=match i.cmm_operation,i.opcode,args with
                | None,("COPY"|"ASSIGN"),[v] -> v
                | None,"TUPLE",vs -> Vector vs
                | Some Caddi,_,vs -> binary (+) vs
                | Some Csubi,_,vs -> binary (-) vs
                | Some Cmuli,_,vs -> binary ( * ) vs
                | Some Casr,_,vs -> binary (asr) vs
                | Some Clsl,_,vs -> binary (lsl) vs
                | Some Clsr,_,vs -> binary (lsr) vs
                | Some Cand,_,vs -> binary (land) vs
                | Some Cor,_,vs -> binary (lor) vs
                | Some Cxor,_,vs -> binary (lxor) vs
                | Some (Ccmpi p),_,vs -> binary (compare p) vs
                | Some (Capply _),_,Sym symbol::vs -> run functions (List.find (fun (f:T.func) -> f.symbol=symbol) functions) vs
                | Some (Cextcall ("test_raise",_,_,_)),_,[v] -> raise (Raised v)
                | Some (Craise _),_,[v] -> raise (Raised v)
                | Some Copaque,_,[v] -> v
                | _ -> failwith ("unsupported test instruction: " ^ i.display) in
                (match i.destination with Some d -> Hashtbl.replace env d result | None -> ());
                `Continue in
          (* Catch at the throwing instruction, before executing its normal
             continuation, so a later exception cannot be caught here. *)
          let result=try `Value (instruction ()) with Raised v -> `Exception v in
          match result with
          | `Value (`Return v) -> v
          | `Value (`Jump id) -> block (target id)
          | `Value `Continue -> step rest
          | `Exception v -> (match i.exceptional_targets with
              | [] -> raise (Raised v)
              | [h] -> let handler=target h in
                  Hashtbl.replace env (List.hd handler.inputs) v;
                  block handler
              | _ -> failwith "multiple immediate exception handlers")
    in step b.T.instructions
  in block (target 0)

let tests=ref 0
let test name fn=fn (); incr tests; Printf.printf "PASS %s\n%!" name
let constructed=ref []
let fixture f=constructed:=f::!constructed; lower f
let eval f inputs = run [f] f (List.map (fun n -> Number n) inputs)
let expect f inputs n = check (eval f inputs=Number n) (f.T.symbol ^ ": wrong execution result")

let () =
  test "right-to-left effects, operand positions, mutable argument snapshot" (fun () ->
    let x=var "x" in
    let f=fixture (fd "argument_order" (Clet_mut (x,typ_int,int 5,
      op Csubi [seq (assign x (int 9)) (int 20);use x]))) in
    expect f [] 15;
    check (has_origin f "argument snapshot") "missing snapshot");
  test "immutable binding retains old mutable value" (fun () ->
    let x=var "x" and y=var "y" in
    let f=fixture (fd "snapshot" (Clet_mut (x,typ_int,int 5,
      Clet (y,use x,seq (assign x (int 9)) (op Csubi [use y;use x]))))) in
    expect f [] (-4); check (has_origin f "Clet snapshot") "missing Clet snapshot");
  test "parallel static exit parameters and recursive backedge" (fun () ->
    let a=var "a" and b=var "b" and n=var "n" in
    let body=if_ (op (Ccmpi Ceq) [use n;int 0])
      (op Csubi [use a;use b])
      (Cexit (17,[use b;use a;op Csubi [use n;int 1]])) in
    let f=fixture (fd "parallel_exit" (Ccatch (Recursive,
      [17,[a,typ_int;b,typ_int;n,typ_int],body,dbg],Cexit (17,[int 10;int 20;int 1])))) in
    expect f [] 10;
    check (has_origin f "Cexit parallel snapshot") "missing parallel transfer snapshot";
    check (List.for_all (fun (b:T.block) -> b.exceptional_successors=[]) f.blocks) "static exit marked exceptional");
  test "handler parameter snapshot is not a changing alias" (fun () ->
    let p=var "p" and n=var "n" and old=var "old" in
    let body=Clet (old,use p,if_ (op (Ccmpi Ceq) [use n;int 0]) (use old)
      (Cexit (18,[op Caddi [use old;int 1];int 0]))) in
    let f=fixture (fd "handler_snapshot" (Ccatch (Recursive,
      [18,[p,typ_int;n,typ_int],body,dbg],Cexit (18,[int 4;int 1])))) in
    expect f [] 5; check (has_origin f "Clet snapshot") "handler parameter not snapshotted");
  test "continuing value conditional writes a join" (fun () ->
    let c=var "condition" and y=var "y" in
    let f=fixture (fd ~args:[c,typ_int] "value_join" (Clet (y,if_ (use c) (int 10) (int 20),op Caddi [use y;int 3]))) in
    expect f [1] 13; expect f [0] 23;
    check (List.length f.join_variables=1) "expected one join";
    check (List.length (List.filter (fun (i:T.instruction) -> i.origin="value join") (instructions f))=2) "missing join copies");
  test "switch preserves repeated and reordered index entries" (fun () ->
    let x=var "selector" in
    let f=fixture (fd ~args:[x,typ_int] "switch" (Cswitch (use x,[|1;0;1|],[|int 10,dbg;int 20,dbg|],dbg))) in
    List.iter (fun (x,y) -> expect f [x] y) [0,20;1,10;2,20]);
  test "dead operations in sequence, arguments and enclosing Cop" (fun () ->
    let raise_=op (Craise Lambda.Raise_notrace) [int 3] in
    let f=fixture (fd "dead_arguments" (seq
      (op Caddi [op Cmuli [int 2;int 3];raise_]) (op Csubi [int 4;int 5]))) in
    check (f.dead_cops=3 && f.total_cops=4) "wrong dead Cop count";
    let f=fixture (fd "dead_condition" (if_ raise_ (op Caddi [int 1;int 2]) (op Csubi [int 4;int 5]))) in
    check (f.dead_cops=2) "dead branch operations missing");
  test "dynamic raise and handler value join" (fun () ->
    let exn=var "exn" and y=var "y" in
    let f=fixture (fd "dynamic_handler" (Clet (y,
      Ctrywith (op (Craise Lambda.Raise_regular) [int 41],exn,op Caddi [use exn;int 1],dbg),
      op Cmuli [use y;int 2]))) in
    expect f [] 84;
    let raising=List.find (fun (i:T.instruction) -> i.opcode="Craise") (instructions f) in
    check (raising.terminator && List.length raising.exceptional_targets=1) "raise edge missing");
  test "nested handlers route reraises to outer handler" (fun () ->
    let inner=var "inner" and outer=var "outer" in
    let f=fixture (fd "nested_handler" (Ctrywith (
      Ctrywith (op (Craise Lambda.Raise_regular) [int 8],inner,
        op (Craise Lambda.Raise_reraise) [use inner],dbg),
      outer,op Caddi [use outer;int 1],dbg))) in
    expect f [] 9;
    let raises=List.filter (fun (i:T.instruction) -> i.opcode="Craise") (instructions f) in
    check ((List.nth raises 0).exceptional_targets<>(List.nth raises 1).exceptional_targets) "nested traps conflated");
  test "calls have both normal continuation and exceptional flow" (fun () ->
    let exn=var "call_exn" in
    let f=fixture (fd "call_exception" (Ctrywith (
      op (Cextcall ("test_raise",typ_int,[XInt],false)) [int 37],exn,use exn,dbg))) in
    expect f [] 37;
    let call=List.find (fun (i:T.instruction) -> i.opcode="Cextcall") (instructions f) in
    check (not call.terminator && call.exceptional_targets<>[]) "call flow missing");
  test "static catch scopes are restored across reused labels" (fun () ->
    let f=fixture (fd "catch_scope" (Ccatch (Nonrecursive,[7,[],int 42,dbg],
      seq (Ccatch (Nonrecursive,[7,[],int 1,dbg],Cexit (7,[]))) (Cexit (7,[]))))) in
    expect f [] 42);
  test "tuples, multi-component machine types, phantom binding, void assignment" (fun () ->
    let x=var "tuple" and ghost=var "ghost" in
    let f=fixture (fd "tuple_phantom" (Cphantom_let (ghost,Some (Cphantom_const_symbol "unused"),
      Clet (x,Ctuple [int 1;Cconst_float (2.5,dbg)],use x)))) in
    check (Hashtbl.find f.variable_types (Cmm_ops.bound x)=[|Int;Float|]) "lost tuple machine types";
    let x=var "mutable" in
    let f=fixture (fd "void_assignment" (Clet_mut (x,typ_int,int 0,assign x (int 1)))) in
    check (eval f []=Nothing) "assignment incorrectly returned tagged unit");
  test "all 4.14.2 operation constructors and payload printers" (fun () ->
    let chunks=[Byte_unsigned;Byte_signed;Sixteen_unsigned;Sixteen_signed;Thirtytwo_unsigned;Thirtytwo_signed;Word_int;Word_val;Single;Double] in
    let ops=[Capply [|Val;Int|];Cextcall ("external",typ_float,[XInt;XInt32;XInt64;XFloat],true);
      Calloc;Caddi;Csubi;Cmuli;Cmulhi;Cdivi;Cmodi;Cand;Cor;Cxor;Clsl;Clsr;Casr;Caddv;Cadda;
      Cnegf;Cabsf;Caddf;Csubf;Cmulf;Cdivf;Cfloatofint;Cintoffloat;Ccheckbound;Copaque] @
      List.map (fun c -> Cload (c,Asttypes.Mutable)) chunks @
      List.map (fun c -> Cstore (c,Lambda.Assignment)) chunks @
      List.concat_map (fun c -> [Ccmpi c;Ccmpa c]) [Ceq;Cne;Clt;Cgt;Cle;Cge] @
      List.map (fun c -> Ccmpf c) [CFeq;CFneq;CFlt;CFnlt;CFgt;CFngt;CFle;CFnle;CFge;CFnge] @
      List.map (fun k -> Craise k) [Lambda.Raise_regular;Raise_reraise;Raise_notrace] in
    (* Mapping coverage only: these synthetic operands are not backend input. *)
    List.iter (fun o -> check (String.length (Cmm_ops.display o)>0) "empty opcode";
      ignore (Cmm_ops.result_type o [typ_int;typ_float]); ignore (Cmm_ops.may_raise o)) ops);
  let loaded=Array.to_list Sys.argv |> List.tl |> List.concat_map (fun path -> Verify.lower (Dump.read path)) in
  let find prefix=List.find (fun (f:T.func) -> String.starts_with ~prefix f.symbol) loaded in
  if loaded<>[] then begin
    let tag n=Number (2*n+1) in
    test "compiled square: all inputs -20..20 and exact operation order" (fun () ->
      let f=find "camlSquare_plus_one__square_plus_one_" in
      for x= -20 to 20 do check (run loaded f [tag x]=tag ((x+1)*(x+1))) "square mismatch" done;
      check (List.map (fun (i:T.instruction) -> i.opcode) (instructions f)=
        ["Caddi";"Casr";"Caddi";"Cmuli";"Caddi";"RET"]) "square op order";
      check (snd (List.hd f.parameters)=typ_val) "source int parameter lost Val machine type";
      check (List.for_all (fun (i:T.instruction) -> match i.cmm_operation with
        None -> true | Some _ -> Option.fold ~none:false ~some:(fun d -> not (Debuginfo.is_none d)) i.debug) (instructions f)) "operation debug lost");
    test "compiled recursive and iterative factorial: 0..10" (fun () ->
      let rec_f=find "camlFactorial__fact_rec_" and loop_f=find "camlFactorial__fact_loop_" in
      let result=ref 1 in
      for n=0 to 10 do
        if n>0 then result:= !result*n;
        List.iter (fun f -> check (run loaded f [tag n]=tag !result) "factorial mismatch") [rec_f;loop_f]
      done;
      let rec_ops=List.map (fun (i:T.instruction) -> i.opcode) (instructions rec_f) in
      check (rec_ops=["Ccmpi";"BR";"RET";"Caddi";"Capply";"Casr";"Caddi";"Cmuli";"Caddi";"RET"]) "factorial evaluation order";
      let call=List.find (fun (i:T.instruction) -> i.opcode="Capply") (instructions rec_f) in
      check (List.hd call.operands=T.Symbol rec_f.symbol) "direct call symbol not operand zero";
      check (has_origin loop_f "Clet snapshot") "compiled loop snapshot missing";
      check (List.exists (fun (b:T.block) -> List.exists (fun l -> l<b.label) b.normal_successors) loop_f.blocks) "loop backedge missing");
    test "compiled value join: both arms across -10..10" (fun () ->
      let f=find "camlControl_flow__value_join_" in
      for x= -10 to 10 do List.iter (fun b -> let y=if b then x+2 else x-3 in
        check (run loaded f [tag (if b then 1 else 0);tag x]=tag (y*y)) "join mismatch") [false;true] done;
      check (f.join_variables<>[]) "compiled value join missing")
  end;
  let write p s=let ch=open_out p in output_string ch s; close_out ch in
  let phrases=List.rev_map (fun f -> Cfunction f) !constructed in
  write "outputs/tac/fixtures.cmm-tree.txt" (Render.tree phrases);
  write "outputs/tac/fixtures.tac.txt" (Render.tac (Verify.lower phrases));
  write "outputs/tac/fixtures.tac-details.txt" (Render.tac_details (Verify.lower phrases));
  Printf.printf "PASS %d test groups\n" !tests
