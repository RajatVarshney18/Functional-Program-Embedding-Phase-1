(* A function-oriented reading view of OCaml 4.14.2 -dcmm text. *)
type form = Atom of string | Group of form list

(* Split a function into forms, keeping quoted symbols, location annotations,
   and modifiers like val(root-init) intact. *)
let parse text =
  let n = String.length text and pos = ref 0 in
  let space = function ' ' | '\n' | '\r' | '\t' -> true | _ -> false in
  let skip_until delimiter =
    match String.index_from_opt text !pos delimiter with
    | Some i -> pos := i + 1
    | None -> failwith "unterminated token"
  in
  let rec forms inside acc =
    while !pos < n && space text.[!pos] do incr pos done;
    if !pos = n then
      if inside then failwith "unclosed group" else List.rev acc
    else match text.[!pos] with
    | ')' ->
        if not inside then failwith "unexpected closing parenthesis";
        incr pos; List.rev acc
    | '(' ->
        incr pos;
        let group = Group (forms true []) in
        forms inside (group :: acc)
    | _ ->
        let start = !pos in
        while !pos < n && not (space text.[!pos]) && text.[!pos] <> ')' do
          match text.[!pos] with
          | '"' -> incr pos; skip_until '"'
          | '{' -> incr pos; skip_until '}'
          | '(' -> incr pos; skip_until ')'
          | _ -> incr pos
        done;
        forms inside (Atom (String.sub text start (!pos - start)) :: acc)
  in
  forms false []

let rec literal = function
  | Atom s -> s
  | Group xs -> "(" ^ String.concat " " (List.map literal xs) ^ ")"

let opname s = List.hd (String.split_on_char '{' s)

let precedence = function
  | "*" | "/" -> 5
  | "+" | "-" -> 4
  | ">>s" | ">>u" | "<<" -> 3
  | "!=" | "==" | "<=" | "<" | ">=" | ">" -> 2
  | _ -> 0

let rec expression context fmt node =
  match node with
  | Group [Atom op; left; right] when precedence op > 0 ->
      let level = precedence op in
      (* Preserve the operand tree, including a nested right operand. *)
      let parens = level < context in
      if parens then Format.pp_print_char fmt '(';
      Format.fprintf fmt "@[<hov 2>%a@ %s %a@]" (expression level) left op
        (expression (level + 1)) right;
      if parens then Format.pp_print_char fmt ')'
  | Group (Atom op :: callee :: rest) when opname op = "app" ->
      (match List.rev rest with
       | Atom kind :: args ->
           let sep fmt () = Format.fprintf fmt ",@ " in
           Format.fprintf fmt "@[<hov 2>call[%s] %s(@,%a)@]" kind (literal callee)
             (Format.pp_print_list ~pp_sep:sep (expression 0)) (List.rev args)
       | _ -> Format.pp_print_string fmt (literal node))
  | _ -> Format.pp_print_string fmt (literal node)

let expr node = Format.asprintf "%a" (expression 0) node

let render_function text =
  let buf = Buffer.create 512 in
  let line depth s =
    String.split_on_char '\n' s |> List.iter (fun part ->
      Buffer.add_string buf (String.make (2 * depth) ' ' ^ part ^ "\n"))
  in
  let rec body depth = function
    | Group (Atom "let" :: Atom id :: value :: scope) when scope <> [] ->
        line depth ("let " ^ id ^ " = " ^ expr value ^ " in");
        List.iter (body (depth + 1)) scope
    | Group [Atom "if"; test; yes; no] ->
        line depth ("if " ^ expr test ^ " then");
        body (depth + 1) yes;
        line depth "else";
        body (depth + 1) no
    | other -> line depth (expr other)
  in
  match parse text with
  | [Group (Atom head :: Atom name :: Group params :: contents)]
      when opname head = "function" ->
      line 0 ("function " ^ name ^ "(" ^ String.concat " " (List.map literal params) ^ ")");
      List.iter (body 1) contents;
      Buffer.contents buf
  | _ -> failwith "unrecognised function header"

let report input =
  let ch = open_in input in
  Fun.protect ~finally:(fun () -> close_in ch) (fun () ->
    if input_line ch <> "cmm:" then failwith "expected an OCaml -dcmm dump";
    let result = Buffer.create 2048 and current = Buffer.create 512 in
    let finish () =
      if Buffer.length current > 0 then begin
        let original = String.trim (Buffer.contents current) in
        (* Preserve unfamiliar function syntax verbatim. *)
        let rendered = try render_function original with Failure _ -> original ^ "\n" in
        if Buffer.length result > 0 then Buffer.add_char result '\n';
        Buffer.add_string result rendered;
        Buffer.clear current
      end
    in
    let rec read () =
      match input_line ch with
      | s ->
          if String.starts_with ~prefix:"(" s then finish ();
          if Buffer.length current > 0 || String.starts_with ~prefix:"(function" s then begin
            Buffer.add_string current s;
            Buffer.add_char current '\n'
          end;
          read ()
      | exception End_of_file -> finish ()
    in
    read ();
    if Buffer.length result = 0 then "No functions in this Cmm dump.\n"
    else Buffer.contents result)

let () =
  if Array.length Sys.argv <> 3 then begin
    prerr_endline "Usage: pretty_cmm INPUT.txt OUTPUT.txt"; exit 2
  end;
  try
    if Sys.argv.(1) = Sys.argv.(2) then invalid_arg "use a separate output file";
    let text = report Sys.argv.(1) in
    let ch = open_out Sys.argv.(2) in
    Fun.protect ~finally:(fun () -> close_out ch) (fun () -> output_string ch text)
  with exn ->
    prerr_endline ("pretty_cmm: " ^ Printexc.to_string exn); exit 1
