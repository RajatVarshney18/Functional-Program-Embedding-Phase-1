open Cmm
open Tac
module O = Cmm_ops
type context = Tail | Value | Effect
type result = Diverged | Value_of of operand | Done
type state = {
  mutable blocks : block list;
  mutable current : block option;
  mutable next_block : int;
  mutable next_instruction : int;
  mutable next_temp : int;
  aliases : (string, operand) Hashtbl.t;
  types : (string, machtype) Hashtbl.t;
  redefinable : (string, unit) Hashtbl.t;
  mutable mutables : string list;
  mutable joins : string list;
  mutable handler_params : string list;
  mutable bindings : Backend_var.With_provenance.t list;
  mutable traps : int list;
  mutable exits : (int * (string list * int)) list;
  mutable dead : int;
}
let block s =
  let b = {label=s.next_block; inputs=[]; instructions=[]; normal_successors=[]; exceptional_successors=[]} in
  s.next_block <- s.next_block + 1; s.blocks <- b::s.blocks; b
let temp s = s.next_temp <- s.next_temp + 1; "%t" ^ string_of_int s.next_temp
let destination s = function Some x -> x | None -> temp s
let type_of s = function
  | Var x -> (match Hashtbl.find_opt s.types x with Some t -> t | None -> failwith ("unknown machine type: " ^ x))
  | Int _ | Nativeint _ | Symbol _ -> typ_int | Float _ -> typ_float | Void -> typ_void
let set_type s x t =
  match Hashtbl.find_opt s.types x with
  | None -> Hashtbl.replace s.types x t
  | Some old ->
      if Array.length old <> Array.length t then failwith ("machine type arity mismatch: " ^ x);
      Hashtbl.replace s.types x (Array.mapi (fun i c -> Cmm.lub_component c t.(i)) old)
let emit s ?destination ?cmm_machine_type ?cmm_operation ?debug
    ?(synthetic=false) ?(terminator=false) ?(successors=[]) ?switch_targets
    ?(exceptional_targets=[]) ~origin ~opcode ~display operands =
  let b = match s.current with Some b -> b | None -> failwith "emit after terminator" in
  let i = {id=s.next_instruction; opcode; display; operands; destination; cmm_machine_type;
    cmm_operation; debug; origin; synthetic; terminator; exceptional_targets; switch_targets} in
  s.next_instruction <- s.next_instruction + 1;
  b.instructions <- i :: b.instructions;
  b.exceptional_successors <- List.sort_uniq compare (b.exceptional_successors @ exceptional_targets);
  (match destination, cmm_machine_type with Some d, Some t -> set_type s d t | _ -> ());
  if terminator then (b.normal_successors <- successors; s.current <- None)
let structural s ?destination ?cmm_machine_type ?(synthetic=false) ?(terminator=false)
    ?(successors=[]) ?switch_targets ~origin op operands =
  emit s ?destination ?cmm_machine_type ~synthetic ~terminator ~successors ?switch_targets
    ~origin ~opcode:op ~display:op operands
let copy s ~origin ~synthetic d op =
  structural s ~destination:d ~cmm_machine_type:(type_of s op) ~synthetic ~origin "COPY" [op]
let jump s ~synthetic ~origin b operands =
  structural s ~synthetic ~terminator:true ~successors:[b] ~origin "JUMP" operands
let return s op = structural s ~synthetic:true ~terminator:true ~origin:"Tail result" "RET" [op]; Diverged
let atom s ctx op = match ctx with Tail -> return s op | Value -> Value_of op | Effect -> Done
let resolve s v = let x=O.var v in match Hashtbl.find_opt s.aliases x with Some a -> a | None -> Var x
let redefinable s = function Var x -> Hashtbl.mem s.redefinable x | _ -> false
let remember s vp = s.bindings <- vp :: s.bindings; O.bound vp
let bind s x op =
  if redefinable s op then copy s ~origin:"Clet snapshot" ~synthetic:true x op
  else (Hashtbl.replace s.aliases x op; set_type s x (type_of s op))
let dead s e = s.dead <- s.dead + O.count_cops e
let rec lower s ctx ?dst e = match e with
  | Cconst_int (n,_) -> atom s ctx (Int n)
  | Cconst_natint (n,_) -> atom s ctx (Nativeint n)
  | Cconst_float (n,_) -> atom s ctx (Float n)
  | Cconst_symbol (n,_) -> atom s ctx (Symbol n)
  | Cvar v -> atom s ctx (resolve s v)
  | Cphantom_let (vp,_,body) -> ignore (remember s vp); lower s ctx ?dst body
  | Clet (vp,definition,body) ->
      let x = remember s vp in
      (match lower s Value ~dst:x definition with
       | Value_of (Var y) when y=x -> ()
       | Value_of op -> bind s x op | Diverged -> () | Done -> assert false);
      continue s ctx ?dst body
  | Clet_mut (vp,mt,definition,body) ->
      let x = remember s vp in
      Hashtbl.replace s.types x mt; Hashtbl.replace s.redefinable x ();
      s.mutables <- x :: s.mutables;
      (match lower s Value definition with
       | Value_of op -> structural s ~destination:x ~cmm_machine_type:mt ~origin:"Clet_mut initialization" "COPY" [op]
       | Diverged -> () | Done -> assert false);
      continue s ctx ?dst body
  | Cassign (v,e) ->
      let x=O.var v in
      (match lower s Value e with
       | Value_of op ->
           structural s ~destination:x ~cmm_machine_type:(Hashtbl.find s.types x) ~origin:"Cassign" "ASSIGN" [op];
           (* 4.14.2 Selectgen returns an empty register array, not tagged 1. *)
           atom s ctx Void
       | Diverged -> Diverged | Done -> assert false)
  | Ctuple [] -> atom s ctx Void
  | Ctuple es ->
      (match lower_args s es with
       | None -> Diverged
       | Some ops ->
           let t=Array.concat (List.map (type_of s) ops) in
           let d=if ctx=Effect then None else Some (destination s dst) in
           structural s ?destination:d ~cmm_machine_type:t ~origin:"Ctuple" "TUPLE" ops;
           result s ctx d)
  | Cop (op,args,dbg) ->
      (match lower_args s args with
       | None -> s.dead <- s.dead + 1; Diverged
       | Some ops ->
           let mt=O.result_type op (List.map (type_of s) ops) in
           let terminator=match op with Craise _ -> true | _ -> false in
           let d=if ctx=Effect || terminator || mt=typ_void then None else Some (destination s dst) in
           let exceptional_targets=if O.may_raise op then (match s.traps with h::_ -> [h] | [] -> []) else [] in
           emit s ?destination:d ~cmm_machine_type:mt ~cmm_operation:op ~debug:dbg ~terminator
             ~exceptional_targets ~origin:"Cop" ~opcode:(O.name op) ~display:(O.display op) ops;
           if terminator then Diverged else result s ctx d)
  | Csequence (a,b) ->
      (match lower s Effect a with Diverged -> dead s b; Diverged | Done -> lower s ctx ?dst b | Value_of _ -> assert false)
  | Cifthenelse (c,_,t,_,f,_) ->
      (match lower s Value c with
       | Diverged -> dead s t; dead s f; Diverged
       | Done -> assert false
       | Value_of op ->
           let bt=block s in let bf=block s in
           structural s ~terminator:true ~successors:[bt.label;bf.label] ~origin:"Cifthenelse" "BR" [op];
           arms s ctx ?dst [Some bt,(fun d -> lower s ctx ?dst:d t); Some bf,(fun d -> lower s ctx ?dst:d f)])
  | Cswitch (scrut,index,cases,_) ->
      (match lower s Value scrut with
       | Diverged -> Array.iter (fun (e,_) -> dead s e) cases; Diverged
       | Done -> assert false
       | Value_of op ->
           let bs=Array.map (fun _ -> block s) cases in
           let targets=Array.to_list (Array.map (fun i -> bs.(i).label) index) in
           structural s ~terminator:true ~successors:(List.sort_uniq compare targets) ~switch_targets:targets
             ~origin:"Cswitch" "SWITCH" [op];
           arms s ctx ?dst (Array.to_list (Array.mapi (fun i (e,_) -> Some bs.(i),(fun d -> lower s ctx ?dst:d e)) cases)))
  | Ccatch (recursive,handlers,body) ->
      let outer=s.exits in
      let hs=List.map (fun (id,ps,h,_) ->
        let b=block s in
        let names=List.map (fun (vp,mt) ->
          let x=remember s vp in Hashtbl.replace s.types x mt;
          Hashtbl.replace s.redefinable x (); s.handler_params <- x::s.handler_params; x) ps in
        b.inputs <- names; id,names,b,h) handlers in
      let inside=List.map (fun (id,ps,b,_) -> id,(ps,b.label)) hs @ outer in
      let in_body d = s.exits <- inside; lower s ctx ?dst:d body in
      let in_handler e d =
        s.exits <- (match recursive with Recursive -> inside | Nonrecursive -> outer);
        lower s ctx ?dst:d e in
      let r=arms s ctx ?dst ((None,in_body)::List.map (fun (_,_,b,e) -> Some b,in_handler e) hs) in
      s.exits <- outer; r
  | Cexit (id,args) ->
      (match lower_args s args with
       | None -> Diverged
       | Some ops ->
           let params,target=List.assoc id s.exits in
           (* Snapshot all cross-parameter sources before writing any target. *)
           let ops=List.map2 (fun p op -> match op with
             | Var v when v<>p && List.mem v params -> let t=temp s in copy s ~origin:"Cexit parallel snapshot" ~synthetic:true t op; Var t
             | _ -> op) params ops in
           List.iter2 (fun p op -> copy s ~origin:"Cexit argument" ~synthetic:true p op) params ops;
           jump s ~synthetic:false ~origin:"Cexit" target []; Diverged)
  | Ctrywith (body,vp,handler,_) ->
      let b=block s in let h=block s in
      jump s ~synthetic:true ~origin:"Ctrywith entry" b.label [];
      let x=remember s vp in Hashtbl.replace s.types x typ_val;
      h.inputs <- [x];
      s.handler_params <- x::s.handler_params;
      let in_body d = let outer=s.traps in s.traps <- h.label::outer;
        let r=lower s ctx ?dst:d body in s.traps <- outer; r in
      arms s ctx ?dst [Some b,in_body; Some h,(fun d -> lower s ctx ?dst:d handler)]
and continue s ctx ?dst body = match s.current with
  | None -> dead s body; Diverged | Some _ -> lower s ctx ?dst body
and result s ctx = function Some d -> atom s ctx (Var d) | None -> atom s ctx Void
and lower_args s args =
  let rec loop acc = function
    | [] -> Some acc
    | e::rest -> (match lower s Value e with
        | Diverged -> List.iter (dead s) rest; None
        | Done -> assert false
        | Value_of op ->
            (* A later-evaluated argument can assign a variable read here. *)
            let op=if rest<>[] && redefinable s op then
              let t=temp s in copy s ~origin:"argument snapshot" ~synthetic:true t op; Var t else op in
            loop (op::acc) rest) in
  loop [] (List.rev args)
and arms s ctx ?dst branches =
  let join_dst=if ctx=Value then Some (destination s dst) else None in
  (match join_dst with Some j -> Hashtbl.replace s.redefinable j (); s.joins <- j::s.joins | None -> ());
  let continuation=ref None in
  let finish () =
    let b=match !continuation with Some b -> b | None -> let b=block s in continuation:=Some b; b in
    jump s ~synthetic:true ~origin:"continuing arm" b.label [] in
  List.iter (fun (entry,run) ->
    (match entry with Some b -> s.current <- Some b | None -> ());
    match run join_dst,join_dst with
    | Diverged,_ -> ()
    | Done,_ -> finish ()
    | Value_of op,Some d -> if op<>Var d then copy s ~origin:"value join" ~synthetic:true d op; finish ()
    | Value_of _,None -> assert false) branches;
  s.current <- !continuation;
  match !continuation,join_dst with None,_ -> Diverged | Some _,Some d -> Value_of (Var d) | Some _,None -> Done

let lower_fundecl fd =
  let s={blocks=[];current=None;next_block=0;next_instruction=0;next_temp=0;
    aliases=Hashtbl.create 32;types=Hashtbl.create 32;redefinable=Hashtbl.create 16;
    mutables=[];joins=[];handler_params=[];bindings=[];traps=[];exits=[];dead=0} in
  let parameters=List.map (fun (vp,t) -> let x=remember s vp in Hashtbl.replace s.types x t; x,t) fd.fun_args in
  s.current <- Some (block s);
  ignore (lower s Tail fd.fun_body);
  {symbol=fd.fun_name;debug=fd.fun_dbg;parameters;bindings=List.rev s.bindings;
   mutable_variables=List.rev s.mutables;join_variables=List.sort_uniq compare s.joins;
   handler_parameters=List.rev s.handler_params;variable_types=s.types;
   blocks=List.rev_map (fun b -> {b with instructions=List.rev b.instructions}) s.blocks;
   total_cops=O.count_cops fd.fun_body;dead_cops=s.dead}
