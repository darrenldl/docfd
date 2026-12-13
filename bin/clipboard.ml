let pipe_to_clipboard (f : out_channel -> unit) : unit =
  match Params.clipboard_copy_cmd_and_args with
  | None -> ()
  | Some (cmd, args) -> (
      Proc_utils.pipe_to_command f
        cmd args
    )

let pipe_from_clipboard (f : in_channel -> unit) : unit =
  match Params.clipboard_paste_cmd_and_args with
  | None -> ()
  | Some (cmd, args) -> (
      Proc_utils.pipe_from_command f
        cmd args
    )

let get_string () : string =
  let buf = Buffer.create 512 in
  pipe_from_clipboard (fun ic ->
      let lines = In_channel.input_lines ic in
      List.iter (fun line ->
          Buffer.add_string buf (String.trim line)
        ) lines
    );
  Buffer.contents buf
