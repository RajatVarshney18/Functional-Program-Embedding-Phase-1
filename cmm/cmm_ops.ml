(* OCaml 4.14.2 constructor mappings. Keep pattern matches exhaustive. *)
open Cmm

let component = function Val -> "Val" | Addr -> "Addr" | Int -> "Int" | Float -> "Float"
let machtype t = if t = [||] then "Void" else String.concat "," (Array.to_list (Array.map component t))
let var = Backend_var.unique_name
let bound v = var (Backend_var.With_provenance.var v)
let float_literal f = Printf.sprintf "%.17g" f
let chunk = function
  | Byte_unsigned -> "Byte_unsigned" | Byte_signed -> "Byte_signed"
  | Sixteen_unsigned -> "Sixteen_unsigned" | Sixteen_signed -> "Sixteen_signed"
  | Thirtytwo_unsigned -> "Thirtytwo_unsigned" | Thirtytwo_signed -> "Thirtytwo_signed"
  | Word_int -> "Word_int" | Word_val -> "Word_val" | Single -> "Single" | Double -> "Double"
let comparison = function Ceq -> "Ceq" | Cne -> "Cne" | Clt -> "Clt" | Cgt -> "Cgt" | Cle -> "Cle" | Cge -> "Cge"
let float_comparison = function
  | CFeq -> "CFeq" | CFneq -> "CFneq" | CFlt -> "CFlt" | CFnlt -> "CFnlt"
  | CFgt -> "CFgt" | CFngt -> "CFngt" | CFle -> "CFle" | CFnle -> "CFnle"
  | CFge -> "CFge" | CFnge -> "CFnge"
let mutability = function Asttypes.Mutable -> "Mutable" | Immutable -> "Immutable"
let initialization = function
  | Lambda.Assignment -> "Assignment" | Heap_initialization -> "Heap_initialization"
  | Root_initialization -> "Root_initialization"
let raise_kind = function
  | Lambda.Raise_regular -> "Raise_regular" | Raise_reraise -> "Raise_reraise" | Raise_notrace -> "Raise_notrace"
let exttype = function XInt -> "XInt" | XInt32 -> "XInt32" | XInt64 -> "XInt64" | XFloat -> "XFloat"
let name = function
  | Capply _ -> "Capply" | Cextcall _ -> "Cextcall" | Cload _ -> "Cload"
  | Calloc -> "Calloc" | Cstore _ -> "Cstore" | Caddi -> "Caddi" | Csubi -> "Csubi"
  | Cmuli -> "Cmuli" | Cmulhi -> "Cmulhi" | Cdivi -> "Cdivi" | Cmodi -> "Cmodi"
  | Cand -> "Cand" | Cor -> "Cor" | Cxor -> "Cxor" | Clsl -> "Clsl" | Clsr -> "Clsr" | Casr -> "Casr"
  | Ccmpi _ -> "Ccmpi" | Caddv -> "Caddv" | Cadda -> "Cadda" | Ccmpa _ -> "Ccmpa"
  | Cnegf -> "Cnegf" | Cabsf -> "Cabsf" | Caddf -> "Caddf" | Csubf -> "Csubf"
  | Cmulf -> "Cmulf" | Cdivf -> "Cdivf" | Cfloatofint -> "Cfloatofint" | Cintoffloat -> "Cintoffloat"
  | Ccmpf _ -> "Ccmpf" | Craise _ -> "Craise" | Ccheckbound -> "Ccheckbound" | Copaque -> "Copaque"
let display op = match op with
  | Capply t -> "Capply(result=" ^ machtype t ^ ")"
  | Cextcall (s, t, args, alloc) -> Printf.sprintf "Cextcall(%S,result=%s,args=[%s],%s)" s (machtype t)
      (String.concat "," (List.map exttype args)) (if alloc then "alloc" else "noalloc")
  | Cload (c,m) -> Printf.sprintf "Cload(%s,%s)" (chunk c) (mutability m)
  | Cstore (c,i) -> Printf.sprintf "Cstore(%s,%s)" (chunk c) (initialization i)
  | Ccmpi p | Ccmpa p -> name op ^ "(" ^ comparison p ^ ")"
  | Ccmpf p -> "Ccmpf(" ^ float_comparison p ^ ")"
  | Craise k -> "Craise(" ^ raise_kind k ^ ")"
  | (Calloc | Caddi | Csubi | Cmuli | Cmulhi | Cdivi | Cmodi | Cand | Cor | Cxor
    | Clsl | Clsr | Casr | Caddv | Cadda | Cnegf | Cabsf | Caddf | Csubf | Cmulf | Cdivf
    | Cfloatofint | Cintoffloat | Ccheckbound | Copaque) -> name op

(* selectgen.ml oper_result_type; Copaque is special-cased by emit_expr and
   actually forwards its complete argument register vector. *)
let result_type op argument_types = match op with
  | Capply t | Cextcall (_,t,_,_) -> t
  | Cload (Word_val,_) | Calloc | Caddv -> typ_val
  | Cload ((Single | Double),_) | Cnegf | Cabsf | Caddf | Csubf | Cmulf | Cdivf | Cfloatofint -> typ_float
  | Cload ((Byte_unsigned | Byte_signed | Sixteen_unsigned | Sixteen_signed
      | Thirtytwo_unsigned | Thirtytwo_signed | Word_int),_)
  | Caddi | Csubi | Cmuli | Cmulhi | Cdivi | Cmodi | Cand | Cor | Cxor | Clsl | Clsr | Casr
  | Ccmpi _ | Ccmpa _ | Ccmpf _ | Cintoffloat -> typ_int
  | Cadda -> typ_addr
  | Cstore _ | Craise _ | Ccheckbound -> typ_void
  | Copaque -> Array.concat argument_types

let may_raise = function
  | Capply _ | Cextcall _ | Craise _ | Ccheckbound | Calloc -> true
  | Cload _ | Cstore _ | Caddi | Csubi | Cmuli | Cmulhi | Cdivi | Cmodi | Cand | Cor | Cxor
  | Clsl | Clsr | Casr | Ccmpi _ | Ccmpa _ | Ccmpf _ | Caddv | Cadda | Cnegf | Cabsf
  | Caddf | Csubf | Cmulf | Cdivf | Cfloatofint | Cintoffloat | Copaque -> false

let children = function
  | Cconst_int _ | Cconst_natint _ | Cconst_float _ | Cconst_symbol _ | Cvar _ -> []
  | Clet (_,a,b) | Clet_mut (_,_,a,b) | Csequence (a,b) -> [a;b]
  | Cphantom_let (_,_,b) | Cassign (_,b) -> [b]
  | Ctuple es | Cop (_,es,_) | Cexit (_,es) -> es
  | Cifthenelse (c,_,t,_,f,_) -> [c;t;f]
  | Cswitch (e,_,arms,_) -> e :: Array.to_list (Array.map fst arms)
  | Ccatch (_,hs,b) -> b :: List.map (fun (_,_,e,_) -> e) hs
  | Ctrywith (b,_,h,_) -> [b;h]
let rec count_cops e =
  (match e with Cop _ -> 1 | _ -> 0) + List.fold_left (fun n e -> n + count_cops e) 0 (children e)
