let value_join b x =
  let y = if b then x + 2 else x - 3 in
  y * y

let handle n =
  try
    if n < 0 then raise Not_found;
    n + 1
  with Not_found -> 42

let switch x =
  match x with
  | 0 -> 11
  | 1 -> 17
  | 2 -> 23
  | 3 -> 31
  | _ -> 47
