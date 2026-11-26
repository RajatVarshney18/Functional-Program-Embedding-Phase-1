open Cmm
module O = Cmm_ops

let debug d = if Debuginfo.is_none d then "" else " " ^ Debuginfo.to_string d
let tree phrases =
  let out=Buffer.create 4096 in
  let line depth s = Buffer.add_string out (String.make (2*depth) ' ' ^ s ^ "\n") in
  let phantom = function
    | None -> "None"
    | Some (Cphantom_const_int n) -> "Cphantom_const_int " ^ Targetint.to_string n
    | Some (Cphantom_const_symbol s) -> "Cphantom_const_symbol " ^ s
    | Some (Cphantom_var v) -> "Cphantom_var " ^ O.var v
    | Some (Cphantom_offset_var {var;offset_in_words}) -> Printf.sprintf "Cphantom_offset_var %s %d" (O.var var) offset_in_words
    | Some (Cphantom_read_field {var;field}) -> Printf.sprintf "Cphantom_read_field %s %d" (O.var var) field
    | Some (Cphantom_read_symbol_field {sym;field}) -> Printf.sprintf "Cphantom_read_symbol_field %s %d" sym field
    | Some (Cphantom_block {tag;fields}) -> Printf.sprintf "Cphantom_block %d [%s]" tag (String.concat "," (List.map O.var fields)) in
  let params ps = String.concat ", " (List.map (fun (v,t) -> O.bound v ^ ": " ^ O.machtype t) ps) in
  let rec expression d e =
    let head = match e with
      | Cconst_int (n,_) -> "Cconst_int " ^ string_of_int n
      | Cconst_natint (n,_) -> "Cconst_natint " ^ Nativeint.to_string n ^ "n"
      | Cconst_float (f,_) -> "Cconst_float " ^ O.float_literal f
      | Cconst_symbol (s,_) -> "Cconst_symbol " ^ s
      | Cvar v -> "Cvar " ^ O.var v
      | Clet (v,_,_) -> "Clet " ^ O.bound v
      | Clet_mut (v,t,_,_) -> "Clet_mut " ^ O.bound v ^ " [Cmm machine type: " ^ O.machtype t ^ "]"
      | Cphantom_let (v,p,_) -> "Cphantom_let " ^ O.bound v ^ " = " ^ phantom p
      | Cassign (v,_) -> "Cassign " ^ O.var v
      | Ctuple _ -> "Ctuple"
      | Cop (op,_,dbg) -> "Cop " ^ O.display op ^ debug dbg
      | Csequence _ -> "Csequence"
      | Cifthenelse _ -> "Cifthenelse (condition, then, else)"
      | Cswitch (_,index,_,_) -> "Cswitch index=[" ^ String.concat "," (Array.to_list (Array.map string_of_int index)) ^ "]"
      | Ccatch (r,_,_) -> "Ccatch " ^ (match r with Recursive -> "Recursive" | Nonrecursive -> "Nonrecursive")
      | Cexit (n,_) -> "Cexit " ^ string_of_int n
      | Ctrywith (_,v,_,_) -> "Ctrywith exception=" ^ O.bound v in
    line d head;
    match e with
    | Ccatch (_,handlers,body) ->
        line (d+1) "body"; expression (d+2) body;
        List.iter (fun (id,ps,h,_) -> line (d+1) (Printf.sprintf "handler %d (%s)" id (params ps)); expression (d+2) h) handlers
    | Cswitch (scrut,_,cases,_) ->
        expression (d+1) scrut;
        Array.iteri (fun i (e,_) -> line (d+1) ("case " ^ string_of_int i); expression (d+2) e) cases
    | _ -> List.iter (expression (d+1)) (O.children e) in
  let data = function
    | Cdefine_symbol s -> "Cdefine_symbol " ^ s | Cglobal_symbol s -> "Cglobal_symbol " ^ s
    | Cint8 n -> "Cint8 " ^ string_of_int n | Cint16 n -> "Cint16 " ^ string_of_int n
    | Cint32 n -> "Cint32 " ^ Nativeint.to_string n | Cint n -> "Cint " ^ Nativeint.to_string n
    | Csingle f -> "Csingle " ^ O.float_literal f | Cdouble f -> "Cdouble " ^ O.float_literal f
    | Csymbol_address s -> "Csymbol_address " ^ s | Cstring s -> Printf.sprintf "Cstring %S" s
    | Cskip n -> "Cskip " ^ string_of_int n | Calign n -> "Calign " ^ string_of_int n in
  line 0 "; OCaml 4.14.2 structured Cmm; parameter annotations are Cmm machine types";
  List.iter (fun p -> line 0 ""; match p with
    | Cdata ds -> line 0 "Cdata"; List.iter (fun d -> line 1 (data d)) ds
    | Cfunction f -> line 0 ("Cfunction " ^ f.fun_name ^ " (" ^ params f.fun_args ^ ")" ^ debug f.fun_dbg); expression 1 f.fun_body) phrases;
  Buffer.contents out

let operand = function
  | Tac.Var x -> x | Int n -> string_of_int n | Nativeint n -> Nativeint.to_string n ^ "n"
  | Float f -> O.float_literal f | Symbol s -> "&" ^ s | Void -> "void"
let labels xs = String.concat "," (List.map (fun x -> "B" ^ string_of_int x) xs)
let tac_details fs =
  let out=Buffer.create 4096 in
  let line s = Buffer.add_string out (s ^ "\n") in
  line "; ordinary TAC; all type annotations below are Cmm machine types (not semantic types)";
  List.iter (fun (f:Tac.func) ->
    line ("\nfunction " ^ f.symbol ^ " (" ^ String.concat ", " (List.map (fun (v,t) -> v ^ ":" ^ O.machtype t) f.parameters) ^ ")");
    line (Printf.sprintf "  ; Cop accounting: emitted=%d dead=%d total=%d" (f.total_cops-f.dead_cops) f.dead_cops f.total_cops);
    List.iter (fun (k,vs) -> if vs<>[] then line ("  ; " ^ k ^ ": " ^ String.concat ", " vs))
      ["mutable",f.mutable_variables;"join",f.join_variables;"handler parameters",f.handler_parameters];
    List.iter (fun (b:Tac.block) ->
      line (Printf.sprintf "  B%d: normal=[%s] exceptional=[%s]%s" b.label (labels b.normal_successors) (labels b.exceptional_successors)
        (if b.inputs=[] then "" else " inputs=[" ^ String.concat "," b.inputs ^ "]"));
      List.iter (fun (i:Tac.instruction) ->
        let body=(match i.destination with None -> "" | Some d -> d ^ " = ") ^ i.display ^
          (match i.operands with [] -> "" | ops -> " " ^ String.concat ", " (List.map operand ops)) ^
          (if i.terminator && b.normal_successors<>[] then " -> " ^ labels b.normal_successors else "") in
        let notes=(match i.cmm_machine_type with None -> "" | Some t -> "Cmm machine type=" ^ O.machtype t ^ "; ") ^
          "origin=" ^ i.origin ^ (if i.synthetic then "; synthetic" else "") ^
          (match i.debug with None -> "" | Some d -> debug d) ^
          (if i.exceptional_targets=[] then "" else "; exceptional -> " ^ labels i.exceptional_targets) ^
          (match i.switch_targets with None -> "" | Some ts -> "; cases=" ^ String.concat "," (List.mapi (fun k t -> Printf.sprintf "%d:B%d" k t) ts)) in
        line (Printf.sprintf "    i%d: %-48s ; %s" i.id body notes)) b.instructions) f.blocks) fs;
  Buffer.contents out

(* LLVM-like presentation of ordinary Cmm TAC, not LLVM syntax or SSA.
   The type after an operation is its RESULT machine type. In particular,
   [add Int] can consume a parameter whose Cmm machine type is Val. *)
let ir_name prefix name =
  let simple = String.length name > 0 && String.for_all (function
    | 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' | '.' | '$' | '-' -> true
    | _ -> false) name in
  prefix ^ (if simple then name else Printf.sprintf "%S" name)

let local name =
  (* Lowering temporaries already carry a percent prefix. *)
  let is_temp = String.length name > 2 && String.starts_with ~prefix:"%t" name &&
    String.for_all (function '0'..'9' -> true | _ -> false) (String.sub name 2 (String.length name - 2)) in
  let name = if is_temp then String.sub name 1 (String.length name - 1) else name in
  ir_name "%" name
let global = ir_name "@"
let ir_type t = if Array.length t > 1 then "{" ^ O.machtype t ^ "}" else O.machtype t
let ir_operand = function
  | Tac.Var x -> local x | Int n -> string_of_int n
  | Nativeint n -> Nativeint.to_string n ^ "n"
  | Float f -> O.float_literal f | Symbol s -> global s | Void -> "void"
let operand_type (f:Tac.func) = function
  | Tac.Var x -> Hashtbl.find f.variable_types x
  | Int _ | Nativeint _ | Symbol _ -> typ_int
  | Float _ -> typ_float | Void -> typ_void
let typed_operand f = function
  | Tac.Void -> "Void"
  | operand -> ir_type (operand_type f operand) ^ " " ^ ir_operand operand
let label n = "%bb" ^ string_of_int n

let integer_predicate = function
  | Ceq -> "eq" | Cne -> "ne" | Clt -> "slt" | Cgt -> "sgt" | Cle -> "sle" | Cge -> "sge"
let address_predicate = function
  | Ceq -> "eq" | Cne -> "ne" | Clt -> "ult" | Cgt -> "ugt" | Cle -> "ule" | Cge -> "uge"
let float_predicate = function
  | CFeq -> "eq" | CFneq -> "neq" | CFlt -> "lt" | CFnlt -> "nlt"
  | CFgt -> "gt" | CFngt -> "ngt" | CFle -> "le" | CFnle -> "nle"
  | CFge -> "ge" | CFnge -> "nge"
let mnemonic = function
  | Capply _ -> "call" | Cextcall _ -> "extcall"
  | Cload _ -> "load" | Cstore _ -> "store" | Calloc -> "alloc"
  | Caddi -> "add" | Csubi -> "sub" | Cmuli -> "mul" | Cmulhi -> "mulhi"
  | Cdivi -> "sdiv" | Cmodi -> "srem" | Cand -> "and" | Cor -> "or" | Cxor -> "xor"
  | Clsl -> "shl" | Clsr -> "lshr" | Casr -> "ashr"
  | Ccmpi p -> "icmp " ^ integer_predicate p
  | Ccmpa p -> "acmp " ^ address_predicate p
  | Ccmpf p -> "fcmp " ^ float_predicate p
  | Caddv -> "add_val" | Cadda -> "add_addr"
  | Cnegf -> "fneg" | Cabsf -> "fabs" | Caddf -> "fadd" | Csubf -> "fsub"
  | Cmulf -> "fmul" | Cdivf -> "fdiv" | Cfloatofint -> "float_of_int" | Cintoffloat -> "int_of_float"
  | Craise _ -> "raise" | Ccheckbound -> "checkbound" | Copaque -> "opaque"
let operation_attributes = function
  | Cload (c,m) -> " [chunk=" ^ O.chunk c ^ ", " ^ O.mutability m ^ "]"
  | Cstore (c,k) -> " [chunk=" ^ O.chunk c ^ ", " ^ O.initialization k ^ "]"
  | Cextcall (_,_,args,alloc) -> " [abi_args=" ^
      (if args=[] then "default_words" else "(" ^ String.concat ", " (List.map O.exttype args) ^ ")") ^
      (if alloc then ", alloc]" else ", noalloc]")
  | Craise k -> " [" ^ O.raise_kind k ^ "]"
  | Capply _ | Calloc | Caddi | Csubi | Cmuli | Cmulhi | Cdivi | Cmodi | Cand | Cor | Cxor
  | Clsl | Clsr | Casr | Ccmpi _ | Ccmpa _ | Ccmpf _ | Caddv | Cadda | Cnegf | Cabsf
  | Caddf | Csubf | Cmulf | Cdivf | Cfloatofint | Cintoffloat | Ccheckbound | Copaque -> ""

let ir_instruction f (b:Tac.block) (i:Tac.instruction) =
  let args = String.concat ", " (List.map ir_operand i.operands) in
  let result_type = match i.cmm_machine_type with Some t -> ir_type t | None -> "" in
  let lhs = match i.destination with None -> "" | Some d -> local d ^ " = " in
  let result = match i.cmm_operation with
    | Some op ->
        let arguments = match op, i.operands with
          | Capply _, callee::args -> ir_operand callee ^ "(" ^ String.concat ", " (List.map ir_operand args) ^ ")"
          | Cextcall (name,_,_,_), _ -> global name ^ "(" ^ args ^ ")"
          | _ -> args in
        lhs ^ mnemonic op ^ " " ^ result_type ^ (if arguments="" then "" else " " ^ arguments) ^ operation_attributes op
    | None -> match i.opcode, i.operands, b.normal_successors with
        | "RET", [arg], _ -> "ret " ^ typed_operand f arg
        | "JUMP", _, [target] -> "br label " ^ label target
        | "BR", [condition], [yes;no] ->
            "br " ^ typed_operand f condition ^ ", label " ^ label yes ^ ", label " ^ label no
        | "SWITCH", [scrutinee], _ ->
            let targets=Option.get i.switch_targets in
            "switch " ^ typed_operand f scrutinee ^ " [\n" ^
              String.concat "\n" (List.mapi (fun index target -> Printf.sprintf "    %d: label %s" index (label target)) targets) ^
              "\n  ]"
        | ("COPY" | "ASSIGN" | "TUPLE"), _, _ -> lhs ^ String.lowercase_ascii i.opcode ^ " " ^ result_type ^ " " ^ args
        | _ -> failwith ("unknown structural TAC instruction: " ^ i.opcode) in
  result ^ (match i.exceptional_targets with
    | [] -> ""
    | targets -> " unwind " ^ String.concat ", " (List.map (fun n -> "label " ^ label n) targets))

let tac fs =
  let out=Buffer.create 4096 in
  let line s = Buffer.add_string out (s ^ "\n") in
  line "; Cmm TAC | OCaml 4.14.2 | LLVM-like layout, ordinary TAC (not SSA)";
  line "; Types: Val, Int, Addr, Float, Void. Operation type = result machine type.";
  line "; Instruction IDs refer to the companion .tac-details.txt provenance listing.";
  List.iter (fun (f:Tac.func) ->
    let typed_name v = ir_type (Hashtbl.find f.variable_types v) ^ " " ^ local v in
    let params=String.concat ", " (List.map (fun (v,t) -> ir_type t ^ " " ^ local v) f.parameters) in
    line ("\ndefine " ^ global f.symbol ^ "(" ^ params ^ ") {");
    List.iter (fun (kind,names) -> if names<>[] then
      line ("  ; " ^ kind ^ ": " ^ String.concat ", " (List.map typed_name names)))
      ["mutable",f.mutable_variables;"join",f.join_variables];
    List.iteri (fun index (b:Tac.block) ->
      if index>0 then line "";
      let predecessors select = List.filter_map (fun (p:Tac.block) ->
        if List.mem b.label (select p) then Some (label p.label) else None) f.blocks in
      let preds=predecessors (fun b -> b.Tac.normal_successors) in
      let exn_preds=predecessors (fun b -> b.Tac.exceptional_successors) in
      let notes=(if preds=[] then [] else ["preds: " ^ String.concat ", " preds]) @
        (if exn_preds=[] then [] else ["exceptional preds: " ^ String.concat ", " exn_preds]) in
      line (Printf.sprintf "bb%d:%s" b.label (if notes=[] then "" else " ; " ^ String.concat "; " notes));
      if b.inputs<>[] then line ("  ; handler inputs: " ^ String.concat ", " (List.map typed_name b.inputs));
      List.iter (fun (i:Tac.instruction) ->
        let lines=String.split_on_char '\n' (ir_instruction f b i) in
        let note=Printf.sprintf "; i%d%s" i.id (if i.synthetic then " synthetic" else "") in
        match lines with
        | [] -> assert false
        | first::rest -> line (Printf.sprintf "  %-52s %s" first note); List.iter line rest) b.instructions) f.blocks;
    line "}") fs;
  Buffer.contents out
