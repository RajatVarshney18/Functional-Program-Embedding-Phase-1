(* This is ordinary TAC, deliberately not SSA. Machine types are register
   descriptions, never OCaml semantic types. *)
type operand = Var of string | Int of int | Nativeint of nativeint | Float of float | Symbol of string | Void
type instruction = {
  id : int;
  opcode : string;
  display : string;
  operands : operand list;
  destination : string option;
  cmm_machine_type : Cmm.machtype option;
  cmm_operation : Cmm.operation option;
  debug : Debuginfo.t option;
  origin : string;
  synthetic : bool;
  terminator : bool;
  exceptional_targets : int list;
  switch_targets : int list option; (* entry k is the target for selector k *)
}
type block = {
  label : int;
  mutable inputs : string list; (* static parameters or dynamic exception bucket *)
  mutable instructions : instruction list;
  mutable normal_successors : int list;
  mutable exceptional_successors : int list;
}
type func = {
  symbol : string;
  debug : Debuginfo.t;
  parameters : (string * Cmm.machtype) list;
  bindings : Backend_var.With_provenance.t list;
  mutable_variables : string list;
  join_variables : string list;
  handler_parameters : string list;
  variable_types : (string, Cmm.machtype) Hashtbl.t;
  blocks : block list;
  total_cops : int;
  dead_cops : int;
}
