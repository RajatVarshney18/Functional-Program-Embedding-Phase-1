let write path contents =
  let ch=open_out path in Fun.protect ~finally:(fun () -> close_out ch) (fun () -> output_string ch contents)
let () =
  try
    if Array.length Sys.argv<>3 then failwith "usage: extract DUMP OUTPUT_PREFIX";
    let phrases=Dump.read Sys.argv.(1) in
    let functions=Verify.lower phrases in
    let prefix=Sys.argv.(2) in
    write (prefix ^ ".cmm-tree.txt") (Render.tree phrases);
    write (prefix ^ ".tac.txt") (Render.tac functions);
    write (prefix ^ ".tac-details.txt") (Render.tac_details functions);
    let ch=open_out (prefix ^ ".captured-dcmm.txt") in
    Fun.protect ~finally:(fun () -> close_out ch) (fun () ->
      let fmt=Format.formatter_of_out_channel ch in
      List.iter (fun p -> Printcmm.phrase fmt p; Format.fprintf fmt "@.") phrases;
      Format.pp_print_flush fmt ());
    Printf.printf "Verified %d functions; %d Cop emitted + %d dead\n" (List.length functions)
      (List.fold_left (fun n f -> n+f.Tac.total_cops-f.dead_cops) 0 functions)
      (List.fold_left (fun n f -> n+f.Tac.dead_cops) 0 functions)
  with exn -> Printf.eprintf "extract: %s\n" (Printexc.to_string exn); exit 1
