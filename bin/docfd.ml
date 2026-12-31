open Cmdliner
open Lwd_infix
open Docfd_lib
open Debug_utils
open Misc_utils
open File_utils
open Cli_utils

let compute_paths_from_globs ~report_progress globs =
  Seq.iter (fun s ->
      match Glob.parse s with
      | Some _ -> ()
      | None -> (
          exit_with_cli_error_msg
            (Fmt.str "failed to parse glob pattern: \"%s\"" s)
        )
    ) globs;
  list_files_recursive_filter_by_globs ~report_progress globs

type file_constraints = {
  no_pdftotext : bool;
  no_pandoc : bool;
  paths_were_specified_by_user : bool;
  exts : string list;
  single_line_exts : string list;
  directly_specified_paths : String_set.t;
  globs : String_set.t;
  single_line_globs : String_set.t;
}

let make_file_constraints
    ~no_pdftotext
    ~no_pandoc
    ~(exts : string list)
    ~(single_line_exts : string list)
    ~(paths : string list)
    ~(paths_from_file_or_stdin : string list option)
    ~(globs : string list)
    ~(single_line_globs : string list)
  : file_constraints =
  match
    paths,
    paths_from_file_or_stdin,
    globs,
    single_line_globs
  with
  | [], None, [], [] -> (
      {
        no_pdftotext;
        no_pandoc;
        paths_were_specified_by_user = false;
        exts;
        single_line_exts;
        directly_specified_paths = String_set.of_list [ "." ];
        globs = String_set.empty;
        single_line_globs = String_set.empty;
      }
    )
  | _, _, _, _ -> (
      let paths_from_file_or_stdin = Option.value ~default:[] paths_from_file_or_stdin in
      let directly_specified_paths = String_set.of_list (paths @ paths_from_file_or_stdin) in
      let globs = String_set.of_list globs in
      let single_line_globs = String_set.of_list single_line_globs in
      {
        no_pdftotext;
        no_pandoc;
        paths_were_specified_by_user = true;
        exts;
        single_line_exts;
        directly_specified_paths;
        globs;
        single_line_globs;
      }
    )

let files_satisfying_constraints
    ~interactive
    (cons : file_constraints)
  : Document_src.file_collection =
  let bar =
    let open Progress.Line in
    list
      [ const "Scanning"
      ; spinner ()
      ]
  in
  progress_with_reporter
    ~interactive
    bar
    (fun report_progress : Document_src.file_collection ->
       let single_line_search_mode_applies file =
         List.mem (extension_of_file file) cons.single_line_exts
       in
       let single_line_search_mode_paths_by_exts, default_search_mode_paths_by_exts =
         cons.directly_specified_paths
         |> String_set.to_seq
         |> list_files_recursive_filter_by_exts
           ~report_progress
           ~exts:(cons.exts @ cons.single_line_exts)
         |> String_set.partition single_line_search_mode_applies
       in
       let paths_from_single_line_globs =
         cons.single_line_globs
         |> String_set.to_seq
         |> compute_paths_from_globs ~report_progress
       in
       let single_line_search_mode_paths_from_globs, default_search_mode_paths_from_globs =
         cons.globs
         |> String_set.to_seq
         |> compute_paths_from_globs ~report_progress
         |> String_set.partition single_line_search_mode_applies
       in
       let single_line_search_mode_files =
         single_line_search_mode_paths_by_exts
         |> String_set.union paths_from_single_line_globs
         |> String_set.union single_line_search_mode_paths_from_globs
       in
       let default_search_mode_files =
         default_search_mode_paths_by_exts
         |> String_set.union default_search_mode_paths_from_globs
         |> (fun s -> String_set.diff s single_line_search_mode_files)
       in
       do_if_debug (fun oc ->
           Printf.fprintf oc "Checking if single line search mode files and default search mode files are disjoint\n";
           if String_set.is_empty
               (String_set.inter
                  single_line_search_mode_files
                  default_search_mode_files)
           then (
             Printf.fprintf oc "Check successful\n"
           ) else (
             failwith "check failed"
           );
           let all_files =
             single_line_search_mode_paths_by_exts
             |> String_set.union default_search_mode_paths_by_exts
             |> String_set.union paths_from_single_line_globs
             |> String_set.union single_line_search_mode_paths_from_globs
             |> String_set.union default_search_mode_paths_from_globs
           in
           let single_line_search_mode_files', default_search_mode_files' =
             String_set.partition (fun s ->
                 single_line_search_mode_applies s
                 ||
                 String_set.mem s paths_from_single_line_globs
               )
               all_files
           in
           Printf.fprintf oc "Checking if efficiently computed and naively computed results for single line search mode files are consistent\n";
           if String_set.equal
               single_line_search_mode_files
               single_line_search_mode_files'
           then (
             Printf.fprintf oc "Check successful\n"
           ) else (
             failwith "check failed"
           );
           Printf.fprintf oc "Checking if efficiently computed and naively computed results for default search mode files are consistent\n";
           if String_set.equal
               default_search_mode_files
               default_search_mode_files'
           then (
             Printf.fprintf oc "Check successful\n"
           ) else (
             failwith "check failed"
           )
         );
       let filter_for_no_pdftotext_or_no_pandoc (s : String_set.t) =
         if cons.no_pdftotext || cons.no_pandoc then (
           String_set.filter
             (fun s ->
                match File_utils.format_of_file s with
                | `PDF -> not cons.no_pdftotext
                | `Pandoc_supported_format -> not cons.no_pandoc
                | `Text | `Other -> true
             )
             s
         ) else (
           s
         )
       in
       let default_search_mode_files =
         filter_for_no_pdftotext_or_no_pandoc default_search_mode_files
       in
       let single_line_search_mode_files =
         filter_for_no_pdftotext_or_no_pandoc single_line_search_mode_files
       in
       {
         default_search_mode_files;
         single_line_search_mode_files;
       }
    )

let init_session_state_of_document_src ~env ~interactive pool (document_src : Document_src.t) =
  let file_bar ~total_file_count =
    let open Progress.Line in
    list
      [ brackets (elapsed ())
      ; bar ~width:(`Fixed 20) total_file_count
      ; percentage_of total_file_count
      ; const "ETA: " ++ eta total_file_count
      ]
  in
  let byte_bar ~total_byte_count =
    let open Progress.Line in
    list
      [ brackets (elapsed ())
      ; bar ~width:(`Fixed 20) total_byte_count
      ; percentage_of total_byte_count
      ; bytes_per_sec
      ; const "ETA: " ++ eta total_byte_count
      ]
  in
  let all_documents : Document.t list list =
    match document_src with
    | Document_src.Stdin path -> (
        match
          Document.of_path
            ~env
            pool
            ~already_in_transaction:false
            !Params.default_search_mode
            path
        with
        | Ok x -> [ [ x ] ]
        | Error msg ->  (
            exit_with_error_msg msg
          )
      )
    | Files { default_search_mode_files; single_line_search_mode_files } -> (
        let print_stage_stats ~file_count ~total_byte_count =
          Printf.printf "- File count: %6d\n" file_count;
          Printf.printf "- MiB:        %8.1f\n"
            (Misc_utils.mib_of_bytes total_byte_count);
        in
        let total_file_count, files =
          Seq.append
            (Seq.map (fun path -> (!Params.default_search_mode, path))
               (String_set.to_seq default_search_mode_files))
            (Seq.map (fun path -> (`Single_line, path))
               (String_set.to_seq single_line_search_mode_files))
          |> Misc_utils.length_and_list_of_seq
        in
        if interactive then (
          Printf.printf "Collecting file stats\n";
          flush stdout;
        );
        let documents_total_byte_count, document_sizes =
          progress_with_reporter
            ~interactive
            (file_bar ~total_file_count)
            (fun report_progress ->
               List.fold_left (fun (total_size, m) (_, path) ->
                   let res =
                     match File_utils.file_size path with
                     | None -> (total_size, m)
                     | Some x -> (total_size + x, String_map.add path x m)
                   in
                   report_progress 1;
                   res
                 )
                 (0, String_map.empty)
                 files
            )
        in
        if interactive then (
          print_stage_stats
            ~file_count:total_file_count
            ~total_byte_count:documents_total_byte_count
        );
        if interactive then (
          Printf.printf "Hashing\n";
          flush stdout;
        );
        let file_and_hash_list =
          match files with
          | [] -> []
          | _ -> (
              files
              |> (fun l ->
                  progress_with_reporter
                    ~interactive
                    (byte_bar ~total_byte_count:documents_total_byte_count)
                    (fun report_progress ->
                       Task_pool.filter_map_list pool (fun (search_mode, path) ->
                           do_if_debug (fun oc ->
                               Printf.fprintf oc "Hashing document: %s\n" (Filename.quote path);
                             );
                           let res =
                             match BLAKE2B.hash_of_file ~env ~path with
                             | Ok hash -> Some (search_mode, path, hash)
                             | Error msg -> (
                                 do_if_debug (fun oc ->
                                     Printf.fprintf oc "Error: %s\n" msg
                                   );
                                 None
                               )
                           in
                           (match String_map.find_opt path document_sizes with
                            | None -> ()
                            | Some x -> report_progress x);
                           res
                         )
                         l
                    )
                )
            )
        in
        if interactive then (
          Printf.printf "Allocating document IDs\n";
          flush stdout;
        );
        progress_with_reporter
          ~interactive
          (file_bar ~total_file_count)
          (fun report_progress ->
             file_and_hash_list
             |> List.to_seq
             |> Seq.map (fun (_, _, doc_hash) ->
                 report_progress 1;
                 doc_hash)
             |> Doc_id_db.allocate_bulk
          );
        let indexed_files, unindexed_files =
          let open Sqlite3_pool in
          with_db (fun db ->
              with_stmt db
                Index.is_indexed_sql
                (fun stmt ->
                   List.partition (fun (_, _, doc_hash) ->
                       Stmt.bind_names stmt [ ("@doc_hash", TEXT doc_hash) ];
                       Stmt.step stmt;
                       let indexed = Stmt.data_count stmt > 0 in
                       Stmt.reset stmt;
                       indexed
                     )
                     file_and_hash_list
                )
            )
        in
        indexed_files
        |> List.map (fun (_, _, doc_hash) ->
            Doc_id_db.doc_id_of_doc_hash doc_hash
          )
        |> Index.refresh_last_used_batch;
        let load_document ~env pool search_mode ~doc_hash path =
          do_if_debug (fun oc ->
              Printf.fprintf oc "Loading document: %s\n" (Filename.quote path);
            );
          do_if_debug (fun oc ->
              Printf.fprintf oc "Using %s search mode for document %s\n"
                (match search_mode with
                 | `Single_line -> "single line"
                 | `Multiline -> "multiline"
                )
                (Filename.quote path)
            );
          match
            Document.of_path
              ~env
              pool
              ~already_in_transaction:false
              search_mode
              ~doc_hash
              path
          with
          | Ok x -> (
              do_if_debug (fun oc ->
                  Printf.fprintf oc "Document %s loaded successfully\n" (Filename.quote path);
                );
              Some x
            )
          | Error msg -> (
              do_if_debug (fun oc ->
                  Printf.fprintf oc "Error: %s\n" msg
                );
              None
            )
        in
        if interactive then (
          Printf.printf "Processing indexed files\n";
          flush stdout;
        );
        let indexed_files =
          indexed_files
          |> List.filter_map (fun (search_mode, path, doc_hash) ->
              load_document ~env pool search_mode ~doc_hash path
            )
        in
        if interactive then (
          Printf.printf "Indexing remaining files\n";
          flush stdout;
        );
        let unindexed_file_count, unindexed_files_byte_count =
          List.fold_left (fun (file_count, byte_count) (_, path, _) ->
              (file_count + 1,
               byte_count + Option.value ~default:0 (String_map.find_opt path document_sizes))
            )
            (0, 0)
            unindexed_files
        in
        if interactive then (
          print_stage_stats
            ~file_count:unindexed_file_count
            ~total_byte_count:unindexed_files_byte_count;
        );
        let pipeline = Document_pipeline.make ~env pool in
        let _, unindexed_files =
          Eio.Fiber.pair
            (fun () ->
               Document_pipeline.run pipeline
            )
            (fun () ->
               (match unindexed_files with
                | [] -> ()
                | _ -> (
                    progress_with_reporter
                      ~interactive
                      (byte_bar ~total_byte_count:unindexed_files_byte_count)
                      (fun report_progress ->
                         unindexed_files
                         |> List.iter (fun (search_mode, path, doc_hash) ->
                             Document_pipeline.feed
                               pipeline
                               search_mode
                               ~doc_hash
                               path;
                             (match String_map.find_opt path document_sizes with
                              | None -> ()
                              | Some x -> report_progress x
                             )
                           )
                      )
                  ));
               if interactive then (
                 Printf.printf "Finalizing index\n";
                 flush stdout;
               );
               Document_pipeline.finalize pipeline
            )
        in
        [ indexed_files; unindexed_files ]
      )
  in
  let state =
    all_documents
    |> List.to_seq
    |> Seq.flat_map List.to_seq
    |> Session.State.of_seq pool
  in
  Gc.compact ();
  state

let parse_sort_by_arg ~no_score (s : string) : Command.Sort_by.t =
  match Command.Sort_by.parse ~no_score s with
  | Ok t -> t
  | Error msg -> (
      let msg = CCString.chop_prefix ~pre:": " msg
        |> Option.value ~default:msg
      in
      exit_with_cli_error_msg
        (Fmt.str "failed to parse --%s argument: %s"
           (if no_score then (
               Args.sort_no_score_arg_name
             ) else (
              Args.sort_arg_name
            ))
           msg
        )
    )

let run
    ~(eio_env : Eio_unix.Stdenv.base)
    ~sw
    (debug_log : string option)
    (no_pdftotext : bool)
    (no_pandoc : bool)
    (scan_hidden : bool)
    (max_depth : int)
    (max_fuzzy_edit_dist : int)
    (max_token_search_dist : int)
    (max_linked_token_search_dist : int)
    (tokens_per_search_scope_level : int)
    (index_chunk_size : int)
    (exts : string)
    (single_line_exts : string)
    (additional_exts : string list)
    (single_line_additional_exts : string list)
    (cache_dir : string)
    (cache_limit : int)
    (data_dir : string)
    (_config : string option)
    (_no_config : bool)
    (index_only : bool)
    (start_with_filter : string option)
    (start_with_search : string option)
    (filter_exp : string option)
    (sample_search_exp : string option)
    (samples_per_doc : int)
    (search_exp : string option)
    (sort_by : string)
    (sort_by_no_score : string)
    (print_color_mode : Params.style_mode)
    (print_underline_mode : Params.style_mode)
    (search_result_print_text_width : int)
    (search_result_print_snippet_min_size : int)
    (search_result_print_max_add_lines : int)
    (start_with_script : string option)
    (script : string option)
    (list_scripts : bool)
    (list_indexed_words : bool)
    (paths_from : string list)
    (globs : string list)
    (single_line_globs : string list)
    (single_line_search_mode_by_default : bool)
    (path_open_specs : string list)
    (print_files_with_match : bool)
    (print_files_without_match : bool)
    (print_links : bool)
    (paths : string list)
  =
  let env = eio_env in
  Args.check
    ~max_depth
    ~max_fuzzy_edit_dist
    ~max_token_search_dist
    ~max_linked_token_search_dist
    ~tokens_per_search_scope_level
    ~index_chunk_size
    ~cache_limit
    ~start_with_filter
    ~start_with_search
    ~filter_exp
    ~sample_search_exp
    ~samples_per_doc
    ~search_exp
    ~search_result_print_text_width
    ~search_result_print_snippet_min_size
    ~search_result_print_max_add_lines
    ~start_with_script
    ~script
    ~index_only
    ~list_scripts
    ~list_indexed_words
    ~paths_from
    ~print_files_with_match
    ~print_files_without_match
    ~print_links;
  Params.debug_output := (match debug_log with
      | None -> None
      | Some "-" -> Some stderr
      | Some debug_log -> (
          try
            Some (
              open_out_gen
                [ Open_append; Open_creat; Open_wronly; Open_text ]
                0o644
                debug_log
            )
          with
          | Sys_error _ -> (
              exit_with_error_msg
                (Fmt.str "failed to open debug log file %s" (Filename.quote debug_log))
            )
        )
    );
  do_if_debug (fun oc ->
      match !Params.config_path with
      | None -> Printf.fprintf oc "No config file used\n"
      | Some s -> Printf.fprintf oc "Using config file: %s\n" (Filename.quote s)
    );
  if list_scripts then (
    Params.data_dir := Some data_dir;
    File_utils.list_script_files ()
    |> String_set.iter (fun s ->
        let s = Filename.basename s in
        Printf.printf "%s\n" s
      );
    flush stdout;
    exit 0
  );
  Params.scan_hidden := scan_hidden;
  Params.max_file_tree_scan_depth := max_depth;
  Params.max_fuzzy_edit_dist := max_fuzzy_edit_dist;
  Params.max_token_search_dist := max_token_search_dist;
  Params.max_linked_token_search_dist := max_linked_token_search_dist;
  Params.tokens_per_search_scope_level := tokens_per_search_scope_level;
  Params.index_chunk_size := index_chunk_size;
  Params.cache_limit := cache_limit;
  Params.search_result_print_text_width := search_result_print_text_width;
  Params.search_result_print_snippet_min_size := search_result_print_snippet_min_size;
  Params.search_result_print_snippet_max_additional_lines_each_direction :=
    search_result_print_max_add_lines;
  Params.samples_per_document := samples_per_doc;
  let sort_by = parse_sort_by_arg ~no_score:false sort_by in
  let sort_by_no_score = parse_sort_by_arg ~no_score:true sort_by_no_score in
  Params.cache_dir := (
    mkdir_recursive cache_dir;
    Some cache_dir
  );
  Params.data_dir := (
    mkdir_recursive data_dir;
    Some data_dir
  );
  Params.default_search_mode := (
    if single_line_search_mode_by_default then (
      `Single_line
    ) else (
      `Multiline
    )
  );
  let interactive =
    Option.is_none filter_exp
    &&
    Option.is_none sample_search_exp
    &&
    Option.is_none search_exp
    &&
    not print_files_with_match
    &&
    not print_files_without_match
    &&
    Option.is_none script
    &&
    not print_links
  in
  List.iter (fun spec ->
      match Path_opening.parse_spec spec with
      | Error msg -> (
          exit_with_cli_error_msg (Fmt.str "failed to parse %s, %s" spec msg)
        )
      | Ok (exts, launch_mode, cmd) -> (
          List.iter (fun ext ->
              Hashtbl.replace Path_opening.specs ext (launch_mode, cmd)
            )
            exts
        )
    ) path_open_specs;
  let script_path =
    match script, start_with_script with
    | None, None -> None
    | Some _, Some _ -> failwith "unexpected case"
    | Some script, None
    | None, Some script -> (
        let exit_with_error_msg path =
          exit_with_error_msg (Fmt.str "script does not exist: %s" path)
        in
        Some (
          if Sys.file_exists script then (
            script
          ) else (
            if Filename.basename script = script then (
              let path = Filename.concat (Params.script_dir ()) script in
              if Sys.file_exists path then (
                path
              ) else (
                if Filename.extension script = "" then (
                  let path = path ^ Params.docfd_script_ext in
                  if Sys.file_exists path then (
                    path
                  ) else (
                    exit_with_error_msg path
                  )
                ) else (
                  exit_with_error_msg path
                )
              )
            ) else (
              exit_with_error_msg script
            )
          )
        )
      )
  in
  let script =
    match script_path with
    | None -> None
    | Some path -> (
        match Script.parse ~path with
        | Error msg -> exit_with_error_msg msg
        | Ok script -> Some script
      )
  in
  let db_path = Filename.concat cache_dir Params.db_file_name in
  (match Docfd_lib.init ~db_path ~document_count_limit:cache_limit with
   | None -> ()
   | Some msg -> exit_with_error_msg msg
  );
  if interactive then (
    Printf.printf "Initializing in-memory index\n";
    flush stdout;
  );
  Word_db.read_from_db ();
  Index.State.read_from_db ();
  (match Sys.getenv_opt "VISUAL", Sys.getenv_opt "EDITOR" with
   | None, None -> (
       exit_with_error_msg
         (Fmt.str "environment variable VISUAL or EDITOR needs to be set")
     )
   | Some editor, _
   | None, Some editor -> (
       Params.text_editor := editor;
     )
  );
  Lwd.unsafe_action_logger := (fun _ -> ());
  let recognized_exts =
    compute_total_recognized_exts ~exts ~additional_exts
  in
  let recognized_single_line_exts =
    compute_total_recognized_exts ~exts:single_line_exts ~additional_exts:single_line_additional_exts
  in
  (match recognized_exts, recognized_single_line_exts, globs, single_line_globs with
   | [], [], [], [] -> (
       exit_with_cli_error_msg
         (Fmt.str "no usable file extensions or glob patterns")
     )
   | _, _, _, _ -> ()
  );
  let paths_from_file_or_stdin =
    match paths_from with
    | [] -> None
    | l -> (
        l
        |> List.to_seq
        |> Seq.map (String.split_on_char ',')
        |> Seq.flat_map List.to_seq
        |> Seq.flat_map (fun paths_from ->
            (match paths_from with
             | "-" -> (
                 CCIO.read_lines_l stdin
               )
             | _ -> (
                 try
                   CCIO.with_in paths_from CCIO.read_lines_l
                 with
                 | Sys_error _ -> (
                     exit_with_error_msg
                       (Fmt.str "failed to read list of paths from %s" (Filename.quote paths_from))
                   )
               )
            )
            |> List.to_seq
          )
        |> List.of_seq
        |> Option.some
      )
  in
  let file_constraints =
    make_file_constraints
      ~no_pdftotext
      ~no_pandoc
      ~exts:recognized_exts
      ~single_line_exts:recognized_single_line_exts
      ~paths
      ~paths_from_file_or_stdin
      ~globs
      ~single_line_globs
  in
  let pool = Task_pool.make ~sw (Eio.Stdenv.domain_mgr env) in
  Atomic.set UI_base.Vars.pool (Some pool);
  String_set.iter (fun path ->
      if not (Sys.file_exists path) then (
        exit_with_error_msg
          (Fmt.str "path %s does not exist" (Filename.quote path))
      )
    )
    file_constraints.directly_specified_paths;
  let compute_if_hide_document_list_initially_and_document_src : unit -> bool * Document_src.t =
    let stdin_tmp_file = ref None in
    (fun () ->
       let file_collection =
         files_satisfying_constraints ~interactive file_constraints
       in
       if file_constraints.paths_were_specified_by_user
       || stdin_is_atty ()
       then (
         let hide_document_list =
           match Document_src.file_collection_size file_collection with
           | 0 -> false
           | 1 -> true
           | _ -> false
         in
         (hide_document_list, Files file_collection)
       ) else (
         match !stdin_tmp_file with
         | None -> (
             match read_in_channel_to_tmp_file stdin with
             | Ok tmp_file -> (
                 stdin_tmp_file := Some tmp_file;
                 (true, Stdin tmp_file)
               )
             | Error msg -> (
                 exit_with_error_msg msg
               )
           )
         | Some tmp_file -> (
             (true, Stdin tmp_file)
           )
       )
    )
  in
  let compute_document_src () =
    snd (compute_if_hide_document_list_initially_and_document_src ())
  in
  let hide_document_list_initially, init_document_src =
    compute_if_hide_document_list_initially_and_document_src ()
  in
  let clean_up () =
    (match init_document_src with
     | Stdin tmp_file -> (
         try
           Sys.remove tmp_file
         with
         | Sys_error _ -> ()
       )
     | Files _ -> ());
    Sqlite3_pool.close_db ();
  in
  do_if_debug (fun oc ->
      Printf.fprintf oc "Scanning completed\n"
    );
  do_if_debug (fun oc ->
      match init_document_src with
      | Stdin _ -> Printf.fprintf oc "Document source: stdin\n"
      | Files file_collection -> (
          Printf.fprintf oc "Document source: files\n";
          Document_src.seq_of_file_collection file_collection
          |> Seq.iter (fun file ->
              Printf.fprintf oc "File: %s\n" (Filename.quote file);
            )
        )
    );
  (match init_document_src with
   | Stdin _ -> ()
   | Files file_collection -> (
       let pdftotext_exists = Proc_utils.command_exists "pdftotext" in
       let pandoc_exists = Proc_utils.command_exists "pandoc" in
       let formats = Document_src.seq_of_file_collection file_collection
         |> Seq.map format_of_file
         |> Seq.fold_left (fun acc x -> File_format_set.add x acc) File_format_set.empty
       in
       if not pdftotext_exists && File_format_set.mem `PDF formats then (
         exit_with_error_msg
           (Fmt.str "command pdftotext not found, use --%s to disable use of pdftotext" Args.no_pdftotext_arg_name)
       );
       if File_format_set.mem `Pandoc_supported_format formats then (
         if not pandoc_exists then (
           exit_with_error_msg
             (Fmt.str "command pandoc not found, use --%s to disable use of pandoc" Args.no_pandoc_arg_name)
         );
       );
     )
  );
  Lwd.set UI_base.Vars.hide_document_list hide_document_list_initially;
  init_session_state_of_document_src ~env pool ~interactive init_document_src
  |> (fun state ->
      Session.run_command pool (`Sort (sort_by, sort_by_no_score)) state
      |> Option.get
      |> snd
    )
  |> Session_manager.update_starting_state;
  if index_only then (
    clean_up ();
    exit 0
  );
  if list_indexed_words then (
    let doc_ids =
      Session_manager.lock_with_view (fun view ->
          Session.Snapshot.state_exn view.cur_snapshot
          |> Session.State.all_documents
          |> Seq.map Document.doc_id
          |> List.of_seq
        )
    in
    Index.word_freq_counts ~doc_ids
    |> List.iter (fun (word, count) ->
        Printf.printf "%d %s\n" count word
      );
    clean_up ();
    exit 0
  );
  let print_oc = stdout in
  let print_with_color =
    match print_color_mode with
    | `Never -> false
    | `Always -> true
    | `Auto -> Out_channel.isatty print_oc
  in
  let print_with_underline =
    match print_underline_mode with
    | `Never -> false
    | `Always -> true
    | `Auto -> not (Out_channel.isatty print_oc)
  in
  let snapshots_from_script =
    match script with
    | None -> None
    | Some script -> (
        let init_state =
          Session_manager.lock_with_view (fun view ->
              view.init_state
            )
        in
        match
          Script.run pool ~init_state script
        with
        | Error msg -> exit_with_error_msg msg
        | Ok snapshots -> Some snapshots
      )
  in
  (match snapshots_from_script with
   | None -> ()
   | Some snapshots -> (
       Session_manager.load_snapshots snapshots;
     ));
  if not interactive then (
    let filter_exp_and_original_string =
      match filter_exp with
      | None -> None
      | Some s ->
        Some (Option.get (Filter_exp.parse s), s)
    in
    let print_limit_per_doc, search_exp_and_original_string =
      match sample_search_exp, search_exp with
      | None, None -> (None, None)
      | Some _, Some _ -> failwith "unexpected case"
      | Some search_exp_string, None
      | None, Some search_exp_string -> (
          let print_limit_per_doc =
            match sample_search_exp with
            | Some _ -> Some samples_per_doc
            | None -> None
          in
          let search_exp =
            Option.get (Search_exp.parse search_exp_string)
          in
          do_if_debug (fun oc ->
              Fmt.pf
                (Format.formatter_of_out_channel oc)
                "Search expression: @[<v>%a@]@." Search_exp.pp search_exp
            );
          (print_limit_per_doc, Some (search_exp, search_exp_string))
        )
    in
    let session_state =
      match snapshots_from_script with
      | None -> (
          Session_manager.lock_with_view (fun view ->
              view.init_state
            )
          |> (fun state ->
              match filter_exp_and_original_string with
              | None -> state
              | Some (filter_exp, filter_exp_string) -> (
                  Option.get
                    (Session.State.update_filter_exp
                       pool
                       (Stop_signal.make ())
                       filter_exp_string
                       filter_exp
                       state
                    )
                )
            )
          |> (fun state ->
              match search_exp_and_original_string with
              | None -> state
              | Some (search_exp, search_exp_string) -> (
                  Option.get
                    (Session.State.update_search_exp
                       pool
                       (Stop_signal.make ())
                       search_exp_string
                       search_exp
                       state
                    )
                )
            )
        )
      | Some _ -> (
          Session_manager.lock_with_view (fun view ->
              Session.Snapshot.state_exn view.cur_snapshot
            )
        )
    in
    let oc = stdout in
    let no_results =
      if print_files_with_match then (
        let arr =
          Session.State.search_result_groups session_state
        in
        Array.iter (fun (doc, _search_result) ->
            Printers.path_image ~color:print_with_color oc (Document.path doc)
          ) arr;
        Array.length arr = 0
      ) else if print_links then (
        let arr =
          Session.State.search_result_groups session_state
        in
        let link_count =
          Array.fold_left (fun count (doc, _search_result) ->
              count + Printers.links oc doc
            )
            0
            arr
        in
        link_count = 0
      ) else if print_files_without_match then (
        let arr =
          Session.State.unusable_documents session_state
          |> Array.of_seq
        in
        let (sort_by_typ, sort_by_order) = sort_by_no_score in
        let f =
          match sort_by_typ with
          | `Path_date -> Document.Compare.path_date sort_by_order
          | `Mod_time -> Document.Compare.mod_time sort_by_order
          | `Path -> Document.Compare.path sort_by_order
          | `Score -> failwith "unexpected case"
        in
        Array.sort f arr;
        Array.iter (fun doc ->
            Printers.path_image ~color:print_with_color oc (Document.path doc)
          ) arr;
        Array.length arr = 0
      ) else (
        let s =
          Session.State.search_result_groups session_state
          |> Array.to_seq
          |> Seq.map (fun (doc, arr) ->
              let arr =
                match print_limit_per_doc with
                | None -> arr
                | Some n -> (
                    Array.sub
                      arr
                      0
                      (min (Array.length arr) n)
                  )
              in
              (doc, arr)
            )
        in
        Printers.search_result_groups
          ~color:print_with_color
          ~underline:print_with_underline
          oc
          s;
        Seq.is_empty s
      )
    in
    clean_up ();
    if no_results then (
      exit 1
    ) else (
      exit 0
    )
  );
  UI_base.Vars.eio_env := Some env;
  let root : Nottui.ui Lwd.t =
    let$* (term_width, term_height) = Lwd.get UI_base.Vars.term_width_height in
    if term_width <= 40 || term_height <= 10 then (
      let msg = Nottui.Ui.atom (Notty.I.strf "Terminal size too small") in
      let keyboard_handler (key : Nottui.Ui.key) =
        match key with
        | (`Escape, [])
        | (`ASCII 'Q', [`Ctrl])
        | (`ASCII 'C', [`Ctrl]) -> (
            Lwd.set UI_base.Vars.quit true;
            UI_base.Vars.action := None;
            `Handled
          )
        | _ -> `Unhandled
      in
      Lwd.return (Nottui.Ui.keyboard_area keyboard_handler msg)
    ) else (
      UI.main
    )
  in
  let get_term, close_term =
    let term_and_tty_fd = ref None in
    ((fun () ->
        match !term_and_tty_fd with
        | None -> (
            if stdin_is_atty () then (
              let term = Notty_unix.Term.create () in
              term_and_tty_fd := Some (term, None);
              term
            ) else (
              let input =
                Unix.(openfile "/dev/tty" [ O_RDONLY ] 0o444)
              in
              let term = Notty_unix.Term.create ~input () in
              term_and_tty_fd := Some (term, Some input);
              term
            )
          )
        | Some (term, _tty_fd) -> term
      ),
     (fun () ->
        match !term_and_tty_fd with
        | None -> ()
        | Some (term, tty_fd) -> (
            Notty_unix.Term.release term;
            (match tty_fd with
             | None -> ()
             | Some fd -> Unix.close fd);
            term_and_tty_fd := None
          )
     )
    )
  in
  let rec loop () =
    Sys.command "clear -x" |> ignore;
    let term = get_term () in
    UI_base.Vars.term := Some term;
    UI_base.Vars.action := None;
    Lwd.set UI_base.Vars.quit false;
    UI_base.ui_loop
      ~quit:UI_base.Vars.quit
      ~term
      root;
    match !UI_base.Vars.action with
    | None -> ()
    | Some action -> (
        Session_manager.stop_filter_and_search_and_restore_input_fields ();
        match action with
        | UI_base.Recompute_document_src -> (
            close_term ();
            if interactive then (
              Printf.printf "Reloading documents\n";
              flush stdout;
            );
            let new_starting_state =
              compute_document_src ()
              |> init_session_state_of_document_src ~env ~interactive pool
            in
            Session_manager.update_starting_state new_starting_state;
            loop ()
          )
        | Open_file_and_search_result (doc, search_result) -> (
            let doc_id = Document.doc_id doc in
            let path = Document.path doc in
            let old_stats = Unix.stat path in
            Path_opening.main
              ~close_term
              ~path
              ~doc_id_and_search_result:(Option.map (fun x -> (doc_id, x)) search_result);
            let new_stats = Unix.stat path in
            if
              Float.abs
                (new_stats.st_mtime -. old_stats.st_mtime) >= Params.float_compare_margin
            then (
              UI.reload_document doc
            );
            loop ()
          )
        | Open_link (doc, link) -> (
            Path_opening.open_link
              ~close_term
              ~doc
              link;
            loop ()
          )
        | Edit_command_history -> (
            let file = Filename.temp_file "" Params.docfd_script_ext in
            let init_commands =
              Session_manager.lock_with_view (fun view ->
                  view.commands
                )
            in
            let init_lines =
              (List.map Command.to_string init_commands)
              @
              [
                "";
                "; You are viewing/editing Docfd command history.";
                "; If any change is made to this file, Docfd will replay the commands from the start.";
                ";";
                "; There are two types of comments:";
                "; - System comments begin with `;`, and are not preserved after editing of command history.";
                ";   These are for communication of error message to user during command history editing.";
                "; - User comments begin with `#`, and are preserved after editing of command history.";
                ";";
                "; If a line is not blank and is not a comment,";
                "; then the line should contain exactly one command.";
                "; A command cannot be written across multiple lines.";
                ";";
                "; Starting point is v0, the state with the full set of documents.";
                "; Each command adds one to the version number.";
                "; Command at the top is oldest, command at bottom is the newest.";
                ";";
                "; Note that for commands that accept text, all text after `:` is trimmed and then used in full.";
                "; This means \" and ' are treated literally and are not used to delimit strings.";
                ";";
                "; Example commands:";
                Fmt.str "; - %a" Command.pp (`Search "search phrase");
                Fmt.str "; - %a" Command.pp (`Search "");
                Fmt.str "; - %a" Command.pp (`Filter "path-fuzzy:\"file txt\"");
                Fmt.str "; - %a" Command.pp (`Filter "");
                Fmt.str "; - %a" Command.pp (`Sort (Command.Sort_by.default, Command.Sort_by.default_no_score));
                Fmt.str "; - %a" Command.pp (`Path_fuzzy_rank ("readme", None));
                Fmt.str "; - %a" Command.pp (`Split_screen `Wide_right);
                Fmt.str "; - %a" Command.pp (`Split_screen `Even);
                Fmt.str "; - %a" Command.pp (`Hide_pane `Key_binding_info);
                Fmt.str "; - %a" Command.pp (`Show_pane `Key_binding_info);
                Fmt.str "; - %a" Command.pp (`Drop "/path/to/document");
                Fmt.str "; - %a" Command.pp (`Drop_all_except "/path/to/document");
                Fmt.str "; - %a" Command.pp `Drop_marked;
                Fmt.str "; - %a" Command.pp `Drop_unmarked;
                Fmt.str "; - %a" Command.pp `Drop_listed;
                Fmt.str "; - %a" Command.pp `Drop_unlisted;
                Fmt.str "; - %a" Command.pp (`Narrow_level 1);
                Fmt.str "; - %a" Command.pp (`Mark "/path/to/document");
                Fmt.str "; - %a" Command.pp `Mark_listed;
                Fmt.str "; - %a" Command.pp (`Unmark "/path/to/document");
                Fmt.str "; - %a" Command.pp `Unmark_listed;
                Fmt.str "; - %a" Command.pp `Unmark_all;
              ]
            in
            let init_state =
              Session_manager.lock_with_view (fun view ->
                  view.init_state
                )
            in
            let rec aux ~rerun ~jump_to_line_num lines : [ `No_changes | `Changes_made of Session.Snapshot.t Dynarray.t ] =
              CCIO.with_out file (fun oc ->
                  CCIO.write_lines_l oc lines;
                );
              let old_stats = Unix.stat file in
              close_term ();
              Path_opening.config_and_cmd_to_open_text_file
                ~path:file
                ~line_num:jump_to_line_num
                ()
              |> (fun (config, cmd) ->
                  Result.get_ok (Path_opening.resolve_cmd config cmd)
                )
              |> Sys.command
              |> ignore;
              let new_stats = Unix.stat file in
              if
                rerun
                ||
                Float.abs
                  (new_stats.st_mtime -. old_stats.st_mtime) >= Params.float_compare_margin
              then (
                let state = ref init_state in
                let snapshots = Dynarray.create () in
                Dynarray.add_last
                  snapshots
                  (Session.Snapshot.make
                     ~last_command:None
                     init_state);
                let rerun = ref false in
                let error_line_num = ref None in
                let record_error ~line_num =
                  rerun := true;
                  error_line_num := (match !error_line_num with
                      | None -> Some line_num
                      | Some x -> Some x);
                in
                let lines =
                  CCIO.with_in file (fun ic ->
                      CCIO.read_lines_l ic
                      |> CCList.flat_map_i (fun line_num line ->
                          if
                            String_utils.line_is_blank_or_system_comment line
                          then (
                            [ line ]
                          ) else (
                            match Command.of_string line with
                            | None -> (
                                record_error ~line_num;
                                [
                                  line;
                                  "; Failed to parse the above command"
                                ]
                              )
                            | Some command -> (
                                match Session.run_command pool command !state with
                                | None -> (
                                    record_error ~line_num;
                                    [
                                      line;
                                      "; Failed to run the above command, check if the arguments are correct"
                                    ]
                                  )
                                | Some (command, x) -> (
                                    state := x;
                                    let snapshot =
                                      Session.Snapshot.make
                                        ~last_command:(Some command)
                                        !state
                                    in
                                    Dynarray.add_last
                                      snapshots
                                      snapshot;
                                    [ line ]
                                  )
                              )
                          )
                        )
                    )
                in
                if !rerun then (
                  let jump_to_line_num =
                    match !error_line_num with
                    | None -> Dynarray.length snapshots
                    | Some x -> x + 1
                  in
                  aux ~rerun:true ~jump_to_line_num lines
                ) else (
                  `Changes_made snapshots
                )
              ) else (
                `No_changes
              )
            in
            (try
               let res =
                 aux ~rerun:false ~jump_to_line_num:(List.length init_commands) init_lines
               in
               (try
                  Sys.remove file;
                with
                | Sys_error _ -> ()
               );
               (match res with
                | `No_changes -> ()
                | `Changes_made snapshots -> (
                    Session_manager.load_snapshots snapshots
                  )
               );
             with
             | Sys_error _ -> (
                 exit_with_error_msg
                   (Fmt.str "failed to read or write temporary command history file %s" (Filename.quote file))
               ));
            loop ()
          )
        | Clear_command_history -> (
            let init_state =
              Session_manager.lock_with_view (fun view ->
                  view.init_state
                )
            in
            let snapshots = Dynarray.create () in
            Dynarray.add_last
              snapshots
              (Session.Snapshot.make
                 ~last_command:None
                 init_state);
            Session_manager.load_snapshots snapshots;
            loop ()
          )
        | Open_script path -> (
            let init_state =
              Session_manager.lock_with_view (fun view ->
                  view.init_state
                )
            in
            match Script.parse ~path with
            | Error msg -> exit_with_error_msg msg
            | Ok script -> (
                match Script.run pool ~init_state script with
                | Error msg -> exit_with_error_msg msg
                | Ok snapshots -> (
                    Session_manager.load_snapshots snapshots;
                    loop ()
                  )
              )
          )
        | Edit_script path -> (
            close_term ();
            Path_opening.config_and_cmd_to_open_text_file
              ~path
              ()
            |> (fun (config, cmd) ->
                Result.get_ok (Path_opening.resolve_cmd config cmd)
              )
            |> Sys.command
            |> ignore;
            loop ()
          )
      )
  in
  let long_running_fiber name f () =
    try
      f ()
    with
    | Eio.Cancel.Cancelled _ as exn -> (
        let backtrace = Printexc.get_raw_backtrace () in
        Printexc.raise_with_backtrace exn backtrace
      )
    | exn -> (
        let backtrace = Printexc.get_raw_backtrace () in
        let log oc =
          Printf.fprintf oc
            "%s crashed: %s\n%s\n%!"
            name
            (Printexc.to_string exn)
            (Printexc.raw_backtrace_to_string backtrace)
        in
        (try
           match !Params.debug_output with
           | None -> log stderr
           | Some oc -> log oc
         with
         | _ -> (
             try
               log stderr
             with
             | _ -> ()
           ));
        Printexc.raise_with_backtrace exn backtrace
      )
  in
  (match Eio.Fiber.any [
       long_running_fiber "Session worker" (fun () ->
           Eio.Domain_manager.run (Eio.Stdenv.domain_mgr env)
             (fun () -> Session_manager.worker_fiber pool)
         );
       long_running_fiber "Session manager" Session_manager.manager_fiber;
       long_running_fiber
         "Key-binding light worker"
         UI_base.Key_binding_info.grid_light_fiber;
       long_running_fiber "UI" (fun () ->
           (match start_with_filter with
            | None -> ()
            | Some start_with_filter -> (
                let start_with_filter_len = String.length start_with_filter in
                Lwd.set UI_base.Vars.filter_field (start_with_filter, start_with_filter_len);
                UI.update_filter ~commit:true ();
              ));
           (match start_with_search with
            | None -> ()
            | Some start_with_search -> (
                let start_with_search_len = String.length start_with_search in
                Lwd.set UI_base.Vars.search_field (start_with_search, start_with_search_len);
                UI.update_search ~commit:true ();
              ));
           loop ()
         );
     ]
   with
   | () -> (
       close_term ();
       clean_up ()
     )
   | exception exn -> (
       let backtrace = Printexc.get_raw_backtrace () in
       (* Neither cleanup failure should hide the exception that terminated a
          long-running fiber. *)
       (try close_term () with _ -> ());
       (try clean_up () with _ -> ());
       Printexc.raise_with_backtrace exn backtrace
     ));
  (match debug_log with
   | Some "-" -> ()
   | _ -> (
       match !Params.debug_output with
       | None -> ()
       | Some oc -> (
           close_out oc
         )
     )
  )

let cmd ~eio_env ~sw =
  let open Term in
  let open Args in
  let doc = "TUI multiline fuzzy document finder" in
  let version = Version_string.s in
  Cmd.v (Cmd.info "docfd" ~version ~doc)
    (const (run ~eio_env ~sw)
     $ debug_log_arg
     $ no_pdftotext_arg
     $ no_pandoc_arg
     $ hidden_arg
     $ max_depth_arg
     $ max_fuzzy_edit_dist_arg
     $ max_token_search_dist_arg
     $ max_linked_token_search_dist_arg
     $ tokens_per_search_scope_level_arg
     $ index_chunk_size_arg
     $ exts_arg
     $ single_line_exts_arg
     $ add_exts_arg
     $ single_line_add_exts_arg
     $ cache_dir_arg
     $ cache_limit_arg
     $ data_dir_arg
     $ config_arg
     $ no_config_arg
     $ index_only_arg
     $ start_with_filter_arg
     $ start_with_search_arg
     $ filter_arg
     $ sample_arg
     $ samples_per_doc_arg
     $ search_arg
     $ sort_arg
     $ sort_no_score_arg
     $ color_arg
     $ underline_arg
     $ search_result_print_text_width_arg
     $ search_result_print_snippet_min_size_arg
     $ search_result_print_snippet_max_add_lines_arg
     $ start_with_script_arg
     $ script_arg
     $ list_scripts_arg
     $ list_indexed_words_arg
     $ paths_from_arg
     $ glob_arg
     $ single_line_glob_arg
     $ single_line_arg
     $ open_with_arg
     $ files_with_match_arg
     $ files_without_match_arg
     $ links_arg
     $ paths_arg)

let read_config ~path : string array =
  let lines =
    try
      CCIO.with_in path CCIO.read_lines_l
    with
    | Sys_error _ -> (
        exit_with_error_msg (Fmt.str "failed to read config %s" (Filename.quote path))
      )
  in
  let config_dir = Filename.dirname path in
  lines
  |> List.to_seq
  |> Seq.map String.trim
  |> Seq.filter (fun line ->
      not (CCString.starts_with ~prefix:"#" line)
      && (String.length line > 0)
    )
  |> Seq.map (fun line ->
      CCString.replace ~which:`All ~sub:Params.Config_file_tokens.config_dir ~by:config_dir line
    )
  |> Seq.map (fun line ->
      CCString.replace ~which:`All ~sub:Params.Config_file_tokens.home ~by:Params.home_dir line
    )
  |> Array.of_seq

let find_closest_config_path () =
  let rec aux parts =
    match parts with
    | [] -> None
    | x :: xs -> (
        let path = path_of_parts (x :: xs) in
        let candidate = Filename.concat path Params.docfd_config_ext in
        if Sys.file_exists candidate then (
          Some candidate
        ) else (
          aux xs
        )
      )
  in
  aux Params.cwd_path_parts

let () =
  Printexc.record_backtrace true;
  if Sys.win32 then (
    exit_with_error_msg "Windows is not supported"
  );
  Random.self_init ();
  let config_path_from_arg = ref None in
  let no_config = ref false in
  let skip_parsing = ref false in
  Array.iteri (fun i arg ->
      if i > 0 && not !skip_parsing then (
        if arg = "--" then (
          skip_parsing := true
        ) else if arg = "--no-config" then (
          no_config := true
        ) else (
          if CCString.starts_with ~prefix:"--config=" arg then (
            match CCString.chop_prefix ~pre:"--config=" arg with
            | None -> ()
            | Some path -> config_path_from_arg := Some path
          ) else if
            i > 1 && Sys.argv.(i-1) = "--config"
            && not (CCString.starts_with ~prefix:"--" arg)
          then (
            config_path_from_arg := Some arg
          )
        )
      )
    ) Sys.argv;
  let config_path =
    (if !no_config then (
        None
      ) else (
       match !config_path_from_arg with
       | None -> (
           match find_closest_config_path () with
           | Some path -> Some path
           | None -> (
               if Sys.file_exists Params.default_config_path then (
                 Some Params.default_config_path
               ) else (
                 None
               )
             )
         )
       | Some path -> Some path
     ))
    |> Option.map Misc_utils.normalize_path_to_absolute
  in
  Params.config_path := config_path;
  let argv =
    match config_path with
    | None -> Sys.argv
    | Some path -> (
        let argv_from_config = read_config ~path in
        Array.concat [
          [| Sys.argv.(0) |];
          argv_from_config;
          Array.sub Sys.argv 1 (Array.length Sys.argv - 1);
        ]
      )
  in
  Eio_posix.run (fun eio_env ->
      Eio.Switch.run (fun sw ->
          let exit_code = Cmd.eval ~argv (cmd ~eio_env ~sw) in
          if exit_code = Cmd.Exit.cli_error then (
            Option.iter (fun config_path ->
                Cli_utils.print_config_path_for_cli_error_msg ~config_path
              )
              config_path
          );
          exit exit_code
        ))
