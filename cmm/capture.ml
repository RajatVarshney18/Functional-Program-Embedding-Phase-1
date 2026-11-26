(* Prepended to Asmgen in our private 4.14.2 build. *)
let fpe_dump_cmm (phrases : Cmm.phrase list) =
  match Sys.getenv_opt "FPE_CMM_DUMP" with
  | None | Some "" -> ()
  | Some path ->
      let tmp = path ^ ".tmp" in
      let ch = open_out_bin tmp in
      Fun.protect ~finally:(fun () -> close_out ch) (fun () ->
        Printf.fprintf ch
          "FPE-CMM\nformat=1\nocaml=%s\nbuild=%s\nkind=cmm-phrases\n\n"
          Config.version (Digest.to_hex (Digest.file Sys.executable_name));
        Marshal.to_channel ch phrases []);
      Sys.rename tmp path
