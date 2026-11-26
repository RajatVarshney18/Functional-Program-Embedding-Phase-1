open Tac

(* A separate constructor traversal: do not call the lowerer's counter or
   shared children function, which could hide an omitted subtree. *)
let rec count = function
  | Cmm.Cconst_int _ | Cconst_natint _ | Cconst_float _ | Cconst_symbol _ | Cvar _ -> 0
  | Clet (_,a,b) | Clet_mut (_,_,a,b) | Csequence (a,b) -> count a + count b
  | Cphantom_let (_,_,e) | Cassign (_,e) -> count e
  | Cop (_,es,_) -> 1 + List.fold_left (fun n e -> n+count e) 0 es
  | Ctuple es | Cexit (_,es) -> List.fold_left (fun n e -> n+count e) 0 es
  | Cifthenelse (c,_,a,_,b,_) -> count c + count a + count b
  | Cswitch (e,_,cases,_) -> count e + Array.fold_left (fun n (e,_) -> n+count e) 0 cases
  | Ccatch (_,hs,b) -> count b + List.fold_left (fun n (_,_,e,_) -> n+count e) 0 hs
  | Ctrywith (b,_,h,_) -> count b + count h

let function_ fd f =
  let check p msg = if not p then failwith (f.symbol ^ ": " ^ msg) in
  let labels=List.map (fun b -> b.label) f.blocks in
  check (List.length labels=List.length (List.sort_uniq compare labels)) "duplicate block labels";
  let instructions=List.concat_map (fun b -> b.instructions) f.blocks in
  let ids=List.map (fun i -> i.id) instructions |> List.sort compare in
  check (ids=List.init (List.length ids) Fun.id) "instruction IDs not unique/contiguous";
  let definitions=List.filter_map (fun i -> i.destination) instructions in
  let known=List.map fst f.parameters @ f.handler_parameters @ definitions in
  let redefinable=f.mutable_variables @ f.join_variables @ f.handler_parameters in
  List.iter (fun x -> check (List.mem x redefinable || List.length (List.filter ((=) x) definitions)=1)
    ("multiple definitions of immutable variable " ^ x)) (List.sort_uniq compare definitions);
  List.iter (fun b ->
    (match List.rev b.instructions with
     | last::rest -> check last.terminator "unfinished block"; check (List.for_all (fun i -> not i.terminator) rest) "early terminator"
     | [] -> check false "empty block");
    List.iter (fun l -> check (List.mem l labels) "dangling successor") (b.normal_successors @ b.exceptional_successors);
    let exceptional=List.concat_map (fun i -> i.exceptional_targets) b.instructions |> List.sort_uniq compare in
    check (exceptional=b.exceptional_successors) "exceptional edge mismatch";
    List.iter (fun i ->
      List.iter (function Var v -> check (List.mem v known) ("undefined operand " ^ v)
        | Int _ | Nativeint _ | Float _ | Symbol _ | Void -> ()) i.operands;
      (match i.switch_targets with Some ts -> check (List.sort_uniq compare ts=b.normal_successors) "switch targets lost" | None -> ());
      if i.synthetic then check (i.debug=None) "invented source location on synthetic instruction") b.instructions) f.blocks;
  let emitted=List.length (List.filter (fun i -> i.cmm_operation<>None) instructions) in
  check (emitted+f.dead_cops=count fd.Cmm.fun_body) "Cop conservation failed";
  check (f.total_cops=count fd.Cmm.fun_body) "independent Cop count mismatch"

let lower phrases = List.filter_map (function
  | Cmm.Cdata _ -> None
  | Cfunction fd -> let f=Lower.lower_fundecl fd in function_ fd f; Some f) phrases
