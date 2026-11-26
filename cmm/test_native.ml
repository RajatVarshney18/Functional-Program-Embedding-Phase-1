let () =
  for x = -20 to 20 do
    assert (Square_plus_one.square_plus_one x = (x + 1) * (x + 1))
  done;
  let result = ref 1 in
  for n = 0 to 10 do
    if n > 0 then result := !result * n;
    assert (Factorial.fact_rec n = !result);
    assert (Factorial.fact_loop n = !result)
  done;
  for x = -10 to 10 do
    List.iter (fun b ->
      let y = if b then x + 2 else x - 3 in
      assert (Control_flow.value_join b x = y * y)) [false; true];
    assert (Control_flow.handle x = if x < 0 then 42 else x + 1)
  done;
  List.iter (fun (x,y) -> assert (Control_flow.switch x = y))
    [-1,47;0,11;1,17;2,23;3,31;4,47];
  print_endline "PASS native execution of patched compiler output"
