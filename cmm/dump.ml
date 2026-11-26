(* Marshal is private, trusted compiler output, not an interchange format.
   Check the plain-text envelope BEFORE calling Marshal.from_channel. *)
let read path =
  let ch=open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in ch) (fun () ->
    let expect expected =
      let actual=input_line ch in
      if actual<>expected then failwith ("incompatible Cmm dump: expected " ^ expected ^ ", got " ^ actual) in
    expect "FPE-CMM";
    expect "format=1";
    expect ("ocaml=" ^ Config.version);
    if Config.version<>"4.14.2" then failwith "reader requires OCaml 4.14.2";
    expect ("build=" ^ Build_identity.compiler_digest);
    expect "kind=cmm-phrases";
    expect "";
    let phrases : Cmm.phrase list = Marshal.from_channel ch in
    if pos_in ch <> in_channel_length ch then failwith "trailing data in Cmm dump";
    phrases)
