(* Built against OCaml 4.14.2. Read the typed AST, never parse -dtypedtree. *)
open Typedtree

let show printer value = Format.asprintf "%a" printer value
let ident = show Ident.print
let path = show Path.print
let semantic_type ty =
  Printtyp.reset ();
  show Printtyp.type_expr ty

let recursive = function Asttypes.Recursive -> " rec" | Nonrecursive -> ""
let label = function
  | Asttypes.Nolabel -> ""
  | Labelled s -> "~" ^ s
  | Optional s -> "?" ^ s

let constant = function
  | Asttypes.Const_int n -> string_of_int n
  | Const_char c -> Printf.sprintf "%C" c
  | Const_string (s, _, _) -> Printf.sprintf "%S" s
  | Const_float s -> s
  | Const_int32 n -> Int32.to_string n ^ "l"
  | Const_int64 n -> Int64.to_string n ^ "L"
  | Const_nativeint n -> Nativeint.to_string n ^ "n"

let pattern_name : type k. k general_pattern -> string = fun p ->
  match p.pat_desc with
  | Tpat_any -> "Tpat_any (wildcard)"
  | Tpat_var (id, _) -> "Tpat_var (bind " ^ ident id ^ ")"
  | Tpat_alias (_, id, _) -> "Tpat_alias (bind " ^ ident id ^ ")"
  | Tpat_constant c -> "Tpat_constant " ^ constant c
  | Tpat_tuple _ -> "Tpat_tuple"
  | Tpat_construct (_, c, _, _) -> "Tpat_construct " ^ c.Types.cstr_name
  | Tpat_variant (s, _, _) -> "Tpat_variant `" ^ s
  | Tpat_record _ -> "Tpat_record"
  | Tpat_array _ -> "Tpat_array"
  | Tpat_lazy _ -> "Tpat_lazy"
  | Tpat_value _ -> "Tpat_value"
  | Tpat_exception _ -> "Tpat_exception"
  | Tpat_or _ -> "Tpat_or"

let expression_name e = match e.exp_desc with
  | Texp_ident (p, _, _) -> "Texp_ident (use " ^ path p ^ ")"
  | Texp_constant c -> "Texp_constant " ^ constant c
  | Texp_let (r, _, _) -> "Texp_let" ^ recursive r
  | Texp_function f -> String.trim ("Texp_function " ^ label f.arg_label)
  | Texp_apply _ -> "Texp_apply"
  | Texp_match _ -> "Texp_match"
  | Texp_try _ -> "Texp_try"
  | Texp_tuple _ -> "Texp_tuple"
  | Texp_construct (_, c, _) -> "Texp_construct " ^ c.Types.cstr_name
  | Texp_variant (s, _) -> "Texp_variant `" ^ s
  | Texp_record _ -> "Texp_record"
  | Texp_field (_, _, l) -> "Texp_field " ^ l.Types.lbl_name
  | Texp_setfield (_, _, l, _) -> "Texp_setfield " ^ l.Types.lbl_name
  | Texp_array _ -> "Texp_array"
  | Texp_ifthenelse _ -> "Texp_ifthenelse"
  | Texp_sequence _ -> "Texp_sequence"
  | Texp_while _ -> "Texp_while"
  | Texp_for (id, _, _, _, _, _) -> "Texp_for (bind " ^ ident id ^ ")"
  | Texp_send _ -> "Texp_send"
  | Texp_new _ -> "Texp_new"
  | Texp_instvar _ -> "Texp_instvar"
  | Texp_setinstvar _ -> "Texp_setinstvar"
  | Texp_override _ -> "Texp_override"
  | Texp_letmodule _ -> "Texp_letmodule"
  | Texp_letexception _ -> "Texp_letexception"
  | Texp_assert _ -> "Texp_assert"
  | Texp_lazy _ -> "Texp_lazy"
  | Texp_object _ -> "Texp_object"
  | Texp_pack _ -> "Texp_pack"
  | Texp_letop _ -> "Texp_letop"
  | Texp_unreachable -> "Texp_unreachable"
  | Texp_extension_constructor _ -> "Texp_extension_constructor"
  | Texp_open _ -> "Texp_open"

let render tree =
  let buffer = Buffer.create 4096 in
  let depth = ref 0 in
  let line s = Buffer.add_string buffer (String.make (!depth * 2) ' ' ^ s ^ "\n") in
  let nested title f =
    line title;
    incr depth;
    Fun.protect ~finally:(fun () -> decr depth) f
  in
  let annotation ty = " [annotation: " ^ semantic_type ty.ctyp_type ^ "]" in
  let base = Tast_iterator.default_iterator in
  let visitor = { base with
    structure_item = (fun self item ->
      let title = match item.str_desc with
        | Tstr_value (r, _) -> "Tstr_value" ^ recursive r
        | _ -> "Structure item"
      in
      nested title (fun () -> base.structure_item self item));
    value_binding = (fun self binding ->
      nested "binding" (fun () -> base.value_binding self binding));
    case = (fun self case -> nested "case" (fun () ->
      self.pat self case.c_lhs;
      Option.iter (fun guard -> nested "when" (fun () -> self.expr self guard)) case.c_guard;
      self.expr self case.c_rhs));
    pat = (fun self p ->
      let notes = List.filter_map (function
        | Tpat_constraint ty, _, _ -> Some (annotation ty)
        | _ -> None) p.pat_extra in
      nested (pattern_name p ^ " : " ^ semantic_type p.pat_type ^ String.concat "" notes)
        (fun () -> base.pat self p));
    expr = (fun self e ->
      let notes = List.filter_map (function
        | Texp_constraint ty, _, _ -> Some (annotation ty)
        | _ -> None) e.exp_extra in
      nested (expression_name e ^ " : " ^ semantic_type e.exp_type ^ String.concat "" notes)
        (fun () -> match e.exp_desc with
          | Texp_apply (fn, args) ->
              self.expr self fn;
              List.iter (fun (lbl, arg) ->
                let visit () = match arg with
                  | Some child -> self.expr self child
                  | None -> line "<omitted>"
                in
                match lbl with Asttypes.Nolabel -> visit () | _ -> nested (label lbl) visit
              ) args
          | _ -> base.expr self e));
    typ = (fun _ _ -> ());
  } in
  visitor.structure visitor tree;
  Buffer.contents buffer

let () =
  if Array.length Sys.argv <> 3 && Array.length Sys.argv <> 4 then begin
    prerr_endline "Usage: pretty_typedtree INPUT.cmt PRETTY.txt [RAW.txt]";
    exit 2
  end;
  try
    let input = Sys.argv.(1) and output = Sys.argv.(2) in
    if input = output then invalid_arg "Input and output must differ";
    let raw = if Array.length Sys.argv = 4 then Some Sys.argv.(3) else None in
    if raw = Some input || raw = Some output then invalid_arg "Raw output needs a distinct path";
    let info = Cmt_format.read_cmt input in
    let tree = match info.cmt_annots with
      | Cmt_format.Implementation tree -> tree
      | _ -> failwith "Expected a complete implementation .cmt (compile a .ml with -bin-annot)"
    in
    let write path emit =
      let channel = open_out path in
      Fun.protect ~finally:(fun () -> close_out channel) (fun () -> emit channel);
      Printf.printf "Wrote %s\n" path
    in
    let text = render tree in
    write output (fun channel -> output_string channel text);
    Option.iter (fun path -> write path (fun channel ->
      let fmt = Format.formatter_of_out_channel channel in
      Printtyped.implementation fmt tree;
      Format.pp_print_flush fmt ())) raw
  with exn ->
    prerr_endline ("pretty_typedtree: " ^ Printexc.to_string exn);
    exit 1
