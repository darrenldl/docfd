open Docfd_lib
open Lwd_infix

module Vars = struct
  let script_name_field = Lwd.var UI_base.empty_text_field

  let script_name_field_focus_handle = Nottui.Focus.make ()

  let path_fuzzy_rank_field = Lwd.var UI_base.empty_text_field

  let path_fuzzy_rank_field_focus_handle = Nottui.Focus.make ()

  let script_files : string Dynarray.t Lwd.var = Lwd.var (Dynarray.create ())

  let usable_script_files : (string Dynarray.t * Int_set.t Dynarray.t option) Lwd.t =
    let$* arr = Lwd.get script_files in
    let$* input_mode = Lwd.get UI_base.Vars.input_mode in
    let$ script_name_specified, _ = Lwd.get script_name_field in
    match input_mode with
    | Save_script -> (
        (Dynarray.filter
           (CCString.starts_with ~prefix:script_name_specified)
           arr,
         None)
      )
    | Scripts | Delete_script_confirm (_, _) -> (
        match Search_exp.parse script_name_specified with
        | None -> (
            (Dynarray.filter
               (CCString.starts_with ~prefix:script_name_specified)
               arr,
             None)
          )
        | Some exp -> (
            if Search_exp.is_empty exp then (
              (arr, None)
            ) else (
              let ranking =
                Misc_utils.fuzzy_rank_assoc
                  (Stop_signal.make ())
                  ~get_key:Filename.chop_extension
                  exp
                  (Dynarray.to_seq arr)
              in
              Dynarray.to_seq ranking
              |> Seq.map (fun (path, search_result) ->
                  (path, Misc_utils.highlights_of_search_result search_result)
                )
              |> Seq.split
              |> (fun (s0, s1) ->
                  (Dynarray.of_seq s0, Some (Dynarray.of_seq s1)))
            )
          )
      )
    | _ -> (
        (Dynarray.create (), None)
      )
end

let refresh_script_files () =
  Lwd.set UI_base.Vars.index_of_script_selected 0;
  File_utils.list_script_files ()
  |> String_set.to_seq
  |> Seq.map Filename.basename
  |> Dynarray.of_seq
  |> Lwd.set Vars.script_files

let reload_document (doc : Document.t) =
  let path = Document.path doc in
  Lwd.set UI_base.Vars.overlay_message [
    Fmt.str "Reloading document %s" path;
  ];
  UI_base.Vars.overlay_follow_up_action :=
    Some (fun () ->
        Fun.protect
          ~finally:(fun () -> Lwd.set UI_base.Vars.overlay_message [])
          (fun () ->
             let pool = UI_base.task_pool () in
             let doc =
               match
                 Document.of_path
                   ~env:(UI_base.eio_env ())
                   pool
                   ~already_in_transaction:false
                   (Document.search_mode doc)
                   path
               with
               | Ok doc -> Some doc
               | Error _ -> (
                   None
                 )
             in
             let session_state =
               Session_manager.lock_with_view (fun view ->
                   view.init_state
                 )
               |> (fun state ->
                   match doc with
                   | Some doc -> (
                       Session.State.add_document pool doc state
                     )
                   | None -> (
                       Session.State.drop (`Path path) state
                     )
                 )
             in
             Session_manager.update_starting_state session_state
          )
      )

let reload_document_selected
    ~(search_result_groups : Session.search_result_group array)
  : unit =
  if Array.length search_result_groups > 0 then (
    let index = Lwd.peek UI_base.Vars.index_of_document_selected in
    let doc, _search_results = search_result_groups.(index) in
    reload_document doc;
  )

let toggle_mark ~path =
  Session_manager.update_from_cur_snapshot
    (fun cur_snapshot ->
       let state = Session.Snapshot.state_exn cur_snapshot in
       let new_command =
         if
           String_set.mem
             path
             (Session.State.marked_document_paths state)
         then (
           `Unmark path
         ) else (
           `Mark path
         )
       in
       state
       |> Session.run_command
         (UI_base.task_pool ())
         new_command
       |> Option.get
       |> (fun (new_command, state) ->
           Session.Snapshot.make
             ~last_command:(Some new_command)
             state)
    )

let drop ~document_count (choice : [`Path of string | `All_except of string | `Marked | `Unmarked | `Listed | `Unlisted]) =
  let new_command =
    match choice with
    | `Path path -> (
        let n = Lwd.peek UI_base.Vars.index_of_document_selected in
        UI_base.set_document_selected ~choice_count:(document_count - 1) n;
        `Drop path
      )
    | `All_except path -> (
        UI_base.set_document_selected ~choice_count:1 0;
        `Drop_all_except path
      )
    | `Marked -> (
        UI_base.reset_document_selected ();
        `Drop_marked
      )
    | `Unmarked -> (
        UI_base.reset_document_selected ();
        `Drop_unmarked
      )
    | `Listed -> (
        UI_base.reset_document_selected ();
        `Drop_listed
      )
    | `Unlisted -> (
        UI_base.reset_document_selected ();
        `Drop_unlisted
      )
  in
  Session_manager.update_from_cur_snapshot (fun cur_snapshot ->
      Session.Snapshot.state_exn cur_snapshot
      |> Session.run_command
        (UI_base.task_pool ())
        new_command
      |> Option.get
      |> (fun (new_command, state) ->
          Session.Snapshot.make
            ~last_command:(Some new_command)
            state)
    )

let mark (choice : [`Path of string | `Listed]) =
  let new_command =
    match choice with
    | `Path path -> `Mark path
    | `Listed -> `Mark_listed
  in
  Session_manager.update_from_cur_snapshot (fun cur_snapshot ->
      Session.Snapshot.state_exn cur_snapshot
      |> Session.run_command
        (UI_base.task_pool ())
        new_command
      |> Option.get
      |> (fun (new_command, state) ->
          Session.Snapshot.make
            ~last_command:(Some new_command)
            state)
    )

let unmark (choice : [`Path of string | `Listed | `All]) =
  let new_command =
    match choice with
    | `Path path -> `Unmark path
    | `Listed -> `Unmark_listed
    | `All -> `Unmark_all
  in
  Session_manager.update_from_cur_snapshot (fun cur_snapshot ->
      Session.Snapshot.state_exn cur_snapshot
      |> Session.run_command
        (UI_base.task_pool ())
        new_command
      |> Option.get
      |> (fun (new_command, state) ->
          Session.Snapshot.make
            ~last_command:(Some new_command)
            state)
    )

let sort (sort_by : Command.Sort_by.t) =
  UI_base.reset_document_selected ();
  let new_command = `Sort (sort_by, Command.Sort_by.default_no_score) in
  Session_manager.update_from_cur_snapshot (fun cur_snapshot ->
      Session.Snapshot.state_exn cur_snapshot
      |> Session.run_command
        (UI_base.task_pool ())
        new_command
      |> Option.get
      |> (fun (new_command, state) ->
          Session.Snapshot.make
            ~last_command:(Some new_command)
            state)
    )

let narrow_search_scope_to_level ~level =
  Session_manager.update_from_cur_snapshot (fun cur_snapshot ->
      Session.Snapshot.make
        ~last_command:(Some (`Narrow_level level))
        (Session.State.narrow_search_scope_to_level
           ~level
           (Session.Snapshot.state_exn cur_snapshot))
    )

let update_filter ~commit () =
  let s = fst @@ Lwd.peek UI_base.Vars.filter_field in
  Session_manager.submit_filter_req ~commit s

let update_search ~commit () =
  let s = fst @@ Lwd.peek UI_base.Vars.search_field in
  Session_manager.submit_search_req ~commit s

let update_path_fuzzy_rank ~commit () =
  let s = fst @@ Lwd.peek Vars.path_fuzzy_rank_field in
  Session_manager.submit_path_fuzzy_rank_req ~commit s

let compute_save_script_path base_name =
  let dir = Params.script_dir () in
  File_utils.mkdir_recursive dir;
  Filename.concat
    dir
    (Fmt.str "%s%s" base_name Params.docfd_script_ext)

let save_script ~path =
  Session_manager.stop_filter_and_search_and_restore_input_fields ();
  let lines =
    Session_manager.lock_with_view (fun view ->
        List.map Command.to_string view.commands
      )
  in
  try
    CCIO.with_out path (fun oc ->
        CCIO.write_lines_l oc lines;
      )
  with
  | Sys_error _ -> (
      Misc_utils.exit_with_error_msg
        (Fmt.str "failed to write script %s" path)
    )

module Top_pane = struct
  module Document_list = struct
    let render_document_entry
        ~input_mode
        ~width
        ~documents_marked
        ~(search_result_group : Session.search_result_group)
        ~path_highlights
        ~selected
      : Notty.image =
      let open Notty in
      let open Notty.Infix in
      let (doc, search_results) = search_result_group in
      let search_result_score_image =
        if Option.is_some !Params.debug_output then (
          if Array.length search_results = 0 then
            I.empty
          else (
            let x = search_results.(0) in
            I.strf "(Best search result score: %f)" (Search_result.score x)
          )
        ) else (
          I.empty
        )
      in
      let sub_item_base_left_padding = I.string A.empty "    " in
      let sub_item_width = width - I.width sub_item_base_left_padding - 2 in
      let preview_image =
        let preview_left_padding_per_line =
          I.string A.(bg lightgreen) " "
          <|>
          I.string A.empty " "
        in
        let preview_line_images =
          let line_count =
            min Params.preview_line_count (Index.global_line_count ~doc_id:(Document.doc_id doc))
          in
          OSeq.(0 --^ line_count)
          |> Seq.map (fun global_line_num ->
              Index.words_of_global_line_num ~doc_id:(Document.doc_id doc) global_line_num
              |> Dynarray.to_list
              |> Content_and_search_result_rendering.Text_block_rendering.of_words ~width:sub_item_width
            )
          |> Seq.map (fun img ->
              let left_padding =
                OSeq.(0 --^ I.height img)
                |> Seq.map (fun _ -> preview_left_padding_per_line)
                |> List.of_seq
                |> I.vcat
              in
              left_padding <|> img
            )
          |> List.of_seq
        in
        let img = I.vcat preview_line_images in
        I.vcrop 0 (max 0 (I.height img - Params.preview_line_count)) img
      in
      let path_highlights =
        match input_mode with
        | UI_base.Path_fuzzy_rank -> (
            String_map.find_opt (Document.path doc) path_highlights
          )
        | _ -> (
            None
          )
      in
      let path_image =
        Document.path doc
        |> File_utils.remove_cwd_from_path
        |> Tokenization.tokenize ~drop_spaces:false
        |> List.of_seq
        |> Content_and_search_result_rendering.Text_block_rendering.of_words
          ~width:sub_item_width
          ?highlights:path_highlights
      in
      let path_image_with_prefix =
        (I.string A.(fg lightgreen) "@ ")
        <|>
        path_image
      in
      let path_date_image =
        (match Document.path_date doc with
         | None -> I.void 0 0
         | Some date -> (
             I.string A.(fg lightgreen) "  ⤷ "
             <|>
             I.string A.empty
               (Timedesc.Date.to_rfc3339 date)
           )
        )
      in
      let last_modified_image =
        I.string A.(fg lightgreen) "Last modified: "
        <|>
        I.string A.empty
          (Timedesc.to_string ~format:Params.last_modified_format_string (Document.mod_time doc))
      in
      let marked = String_set.mem (Document.path doc) documents_marked in
      let title =
        let attr =
          if selected then (
            A.(fg lightblue ++ st bold)
          ) else (
            A.(fg lightblue)
          )
        in
        match Document.title doc with
        | None ->
          I.void 0 1
        | Some title -> (
            let img =
              title
              |> Tokenization.tokenize ~drop_spaces:false
              |> List.of_seq
              |> Content_and_search_result_rendering.Text_block_rendering.of_words ~attr ~width
            in
            I.vcrop 0 (max 0 (I.height img - Params.preview_title_max_height)) img
          )
      in
      match input_mode with
      | UI_base.Path_fuzzy_rank -> (
          path_image
        )
      | _ -> (
          (
            (if marked then I.strf "> " else I.void 0 1)
            <|>
            title
          )
          <->
          (
            sub_item_base_left_padding
            <|>
            I.vcat
              [ search_result_score_image;
                path_image_with_prefix;
                path_date_image;
                preview_image;
                last_modified_image;
              ]
          )
        )

    let main
        ~width
        ~height
        ~documents_marked
        ~(search_result_groups : Session.search_result_group array)
        ~(document_selected : int)
      : Nottui.ui Lwd.t =
      let document_count = Array.length search_result_groups in
      let$* input_mode = Lwd.get UI_base.Vars.input_mode in
      let$* (_cur_ver, snapshot) = Session_manager.cur_snapshot in
      let state = Session.Snapshot.state_exn snapshot in
      let render_pane () =
        let rec aux index height_filled acc =
          if index < document_count
          && height_filled < height
          then (
            let selected = Int.equal document_selected index in
            let img =
              render_document_entry
                ~input_mode
                ~width
                ~documents_marked
                ~search_result_group:search_result_groups.(index)
                ~path_highlights:(Session.State.path_highlights state)
                ~selected
            in
            aux (index + 1) (height_filled + Notty.I.height img) (img :: acc)
          ) else (
            List.rev acc
            |> List.map Nottui.Ui.atom
            |> Nottui.Ui.vcat
          )
        in
        if document_count = 0 then (
          Nottui.Ui.empty
        ) else (
          aux document_selected 0 []
        )
      in
      let$ background = UI_base.full_term_sized_background in
      Nottui.Ui.join_z background (render_pane ())
      |> Nottui.Ui.mouse_area
        (UI_base.mouse_handler
           ~f:(fun direction ->
               let offset =
                 match direction with
                 | `Up -> -1
                 | `Down -> 1
               in
               let document_current_choice =
                 Lwd.peek UI_base.Vars.index_of_document_selected
               in
               UI_base.set_document_selected
                 ~choice_count:document_count
                 (document_current_choice + offset);
             )
        )
  end

  module Right_pane = struct
    module Search_result_list = struct
      let main
          ~height
          ~width
          ~(search_result_group : Session.search_result_group)
          ~(index_of_search_result_selected : int Lwd.var)
        : Nottui.ui Lwd.t =
        let (document, search_results) = search_result_group in
        let search_result_selected = Lwd.peek index_of_search_result_selected in
        let result_count = Array.length search_results in
        if result_count = 0 then (
          Lwd.return Nottui.Ui.empty
        ) else (
          let images =
            Misc_utils.array_sub_seq
              ~start:search_result_selected
              ~end_exc:(min result_count (search_result_selected + height / 2))
              search_results
            |> Seq.map (Content_and_search_result_rendering.search_result
                          ~doc_id:(Document.doc_id document)
                          ~render_mode:(UI_base.render_mode_of_document document)
                          ~width
                       )
            |> List.of_seq
          in
          let pane =
            images
            |> CCList.flat_map (fun img ->
                [ img; Notty.I.void 0 1 ]
              )
            |> Notty.I.vcat
            |> Nottui.Ui.atom
          in
          let$ background = UI_base.full_term_sized_background in
          Nottui.Ui.join_z background pane
          |> Nottui.Ui.mouse_area
            (UI_base.mouse_handler
               ~f:(fun direction ->
                   let n = Lwd.peek index_of_search_result_selected in
                   let offset =
                     match direction with
                     | `Up -> -1
                     | `Down -> 1
                   in
                   UI_base.set_search_result_selected
                     ~choice_count:result_count
                     (n + offset)
                 )
            )
        )
    end

    module Link_list = struct
      let main
          ~height
          ~width
          ~(search_result_group : Session.search_result_group)
          ~(index_of_link_selected : int Lwd.var)
        : Nottui.ui Lwd.t =
        let (document, _search_results) = search_result_group in
        let links = Document.links document in
        let link_selected = Lwd.peek index_of_link_selected in
        let link_count = Array.length links in
        if link_count = 0 then (
          Lwd.return Nottui.Ui.empty
        ) else (
          let start = max 0 (link_selected - height / 2) in
          let end_exc = min link_count (start + height) in
          let render ~width s =
            s
            |> Tokenization.tokenize ~drop_spaces:false
            |> List.of_seq
            |> Content_and_search_result_rendering.Text_block_rendering.of_words
              ~width
          in
          let pane =
            Misc_utils.array_sub_seq ~start ~end_exc
              links
            |> Seq.map (fun link -> link.Link.link)
            |> List.of_seq
            |> Content_and_search_result_rendering.centered_list
              ~height
              ~width
              ~render
              (link_selected - start)
            |> Nottui.Ui.atom
          in
          let$ background = UI_base.full_term_sized_background in
          Nottui.Ui.join_z background pane
          |> Nottui.Ui.mouse_area
            (UI_base.mouse_handler
               ~f:(fun direction ->
                   let n = Lwd.peek index_of_link_selected in
                   let offset =
                     match direction with
                     | `Up -> -1
                     | `Down -> 1
                   in
                   UI_base.set_link_selected
                     ~choice_count:link_count
                     (n + offset)
                 )
            )
        )
    end

    let main
        ~width
        ~height
        ~(search_result_groups : Session.search_result_group array)
        ~(document_selected : int)
        ~show_bottom_right_pane
      : Nottui.ui Lwd.t =
      if Array.length search_result_groups = 0 then (
        let blank ~height =
          let _ = height in
          Nottui_widgets.empty_lwd
        in
        if show_bottom_right_pane then (
          UI_base.vpane ~width ~height blank blank
        ) else (
          blank ~height
        )
      ) else (
        let$* input_mode = Lwd.get UI_base.Vars.input_mode in
        let$* search_result_selected = Lwd.get UI_base.Vars.index_of_search_result_selected in
        let$* link_selected = Lwd.get UI_base.Vars.index_of_link_selected in
        let search_result_group = search_result_groups.(document_selected) in
        if show_bottom_right_pane then (
          UI_base.vpane ~width ~height
            (UI_base.Content_view.main
               ~input_mode
               ~width
               ~search_result_group
               ~search_result_selected
               ~link_selected)
            (match input_mode with
             | Links -> (
                 Link_list.main
                   ~width
                   ~search_result_group
                   ~index_of_link_selected:UI_base.Vars.index_of_link_selected
               )
             | _ -> (
                 Search_result_list.main
                   ~width
                   ~search_result_group
                   ~index_of_search_result_selected:UI_base.Vars.index_of_search_result_selected
               ))
        ) else (
          UI_base.Content_view.main
            ~input_mode
            ~width
            ~height
            ~search_result_group
            ~search_result_selected
            ~link_selected
        )
      )
  end

  let item_list
      ~width
      ~height
      ~selected
      ?highlights
      items
    : Nottui.ui Lwd.t =
    let arr = Dynarray.create () in
    Seq.iter (fun i ->
        Dynarray.add_last arr (Dynarray.get items i)
      ) OSeq.(selected --^ Dynarray.length items);
    Dynarray.to_seq arr
    |> Seq.mapi (fun i s ->
        let highlights =
          Option.map (fun highlights ->
              Dynarray.get highlights (selected + i)
            )
            highlights
        in
        s
        |> Tokenization.tokenize ~drop_spaces:false
        |> List.of_seq
        |> Content_and_search_result_rendering.Text_block_rendering.of_words
          ~width
          ?highlights
        |> Nottui.Ui.atom
      )
    |> List.of_seq
    |> Nottui.Ui.vcat
    |> Nottui.Ui.resize ~w:width ~h:height
    |> Lwd.return

  let main
      ~width
      ~height
      ~documents_marked
      ~screen_split
      ~show_bottom_right_pane
      ~(search_result_groups : Session.search_result_group array)
    : Nottui.ui Lwd.t =
    let$* input_mode = Lwd.get UI_base.Vars.input_mode in
    let$* script_selected = Lwd.get UI_base.Vars.index_of_script_selected in
    let$* usable_scripts, usable_script_highlights =
      Vars.usable_script_files
    in
    let file =
      if script_selected < Dynarray.length usable_scripts then (
        Some (Dynarray.get usable_scripts script_selected)
      ) else (
        None
      )
    in
    let$* selected = Lwd.get UI_base.Vars.index_of_script_selected in
    match input_mode with
    | Save_script -> (
        item_list
          ~width
          ~height
          ~selected
          usable_scripts
      )
    | Scripts | Delete_script_confirm (_, _) -> (
        let lines =
          try
            match file with
            | None -> []
            | Some file -> (
                let dir = Params.script_dir () in
                CCIO.with_in (Filename.concat dir file) (fun ic ->
                    CCIO.read_lines_seq ic
                    |> OSeq.take height
                    |> List.of_seq
                  )
              )
          with
          | Sys_error _ -> []
        in
        UI_base.hpane ~l_ratio:0.5 ~width ~height
          (item_list
             ~height
             ~selected
             ?highlights:usable_script_highlights
             usable_scripts)
          (fun ~width ->
             List.map (fun s -> Nottui.Ui.atom (Notty.I.strf "%s" s)) lines
             |> Nottui.Ui.vcat
             |> Nottui.Ui.resize ~w:width ~h:height
             |> Lwd.return
          )
      )
    | _ -> (
        let$* document_selected = Lwd.get UI_base.Vars.index_of_document_selected in
        let l_ratio =
          match screen_split with
          | `Even -> 0.50
          | `Focus_left -> 1.0
          | `Wide_left -> 0.618
          | `Focus_right -> 0.0
          | `Wide_right -> 1.0 -. 0.618
        in
        UI_base.hpane ~l_ratio ~width ~height
          (Document_list.main
             ~height
             ~documents_marked
             ~search_result_groups
             ~document_selected)
          (Right_pane.main
             ~height
             ~search_result_groups
             ~document_selected
             ~show_bottom_right_pane)
      )
end

module Bottom_pane = struct
  let status_bar
      ~width
      ~(search_result_groups : Session.search_result_group array)
      ~(input_mode : UI_base.input_mode)
    : Nottui.Ui.t Lwd.t =
    let open Notty.Infix in
    let input_mode_image =
      UI_base.Input_mode_map.find input_mode UI_base.Status_bar.input_mode_images
    in
    let attr = UI_base.Status_bar.attr in
    let$* usable_scripts, _usable_script_highlights = Vars.usable_script_files in
    let$* script_selected = Lwd.get UI_base.Vars.index_of_script_selected in
    let usable_script_count = Dynarray.length usable_scripts in
    let selected_script_file_and_path =
      if usable_script_count > 0 then (
        let dir = Params.script_dir () in
        let file = Dynarray.get usable_scripts script_selected in
        Some (file, Filename.concat dir file)
      ) else (
        None
      )
    in
    match input_mode with
    | Save_script | Scripts -> (
        let text_field = Vars.script_name_field in
        let prompt =
          match input_mode with
          | Save_script -> "Save as"
          | Scripts -> "Filter"
          | _ -> failwith "unexpected case"
        in
        let on_tab =
          match input_mode with
          | Save_script -> (
              Some (fun (text, _) ->
                  let best_fit =
                    let usable_script_count = Dynarray.length usable_scripts in
                    if usable_script_count = 0 then (
                      text
                    ) else if usable_script_count = 1 then (
                      Filename.chop_extension (Dynarray.get usable_scripts 0)
                    ) else (
                      usable_scripts
                      |> Dynarray.to_seq
                      |> String_utils.longest_common_prefix
                    )
                  in
                  Lwd.set text_field (best_fit, String.length best_fit)
                )
            )
          | _ -> None
        in
        let on_submit =
          match input_mode with
          | Save_script -> (
              (fun (text, _x) ->
                 Lwd.set text_field UI_base.empty_text_field;
                 Nottui.Focus.release Vars.script_name_field_focus_handle;
                 let text = String.trim text in
                 Lwd.set UI_base.Vars.input_mode
                   (if text = ""
                    || text = "."
                    || text = ".."
                    || Filename.basename text <> text then (
                      Save_script_invalid_name text
                    ) else (
                      let path = compute_save_script_path text in
                      if Sys.file_exists path then (
                        Save_script_overwrite_confirm path
                      ) else (
                        save_script ~path;
                        Save_script_edit path
                      )
                    )
                   );
              )
            )
          | Scripts -> (
              (fun (_text, _x) ->
                 Option.iter (fun (_file, path) ->
                     Lwd.set text_field UI_base.empty_text_field;
                     Nottui.Focus.release Vars.script_name_field_focus_handle;
                     Lwd.set UI_base.Vars.quit true;
                     UI_base.Vars.action := Some (Open_script path);
                     Lwd.set UI_base.Vars.input_mode Navigate;
                   ) selected_script_file_and_path;
              )
            )
          | _ -> failwith "unexpected case"
        in
        let on_up_down =
          match input_mode with
          | Save_script -> None
          | Scripts -> (
              Some (fun up_down _ ->
                  UI_base.set_script_selected
                    ~choice_count:usable_script_count
                    (script_selected +
                     (match up_down with
                      | `Up -> (-1)
                      | `Down -> 1)
                    ))
            )
          | _ -> failwith "unexpected case"
        in
        let on_ctrl_prefixed =
          match input_mode with
          | Scripts -> (
              Some (fun key (_text, _x) ->
                  match key with
                  | (`ASCII 'X', [`Ctrl]) -> (
                      Option.iter (fun (file, path) ->
                          Lwd.set UI_base.Vars.input_mode (Delete_script_confirm (file, path))
                        ) selected_script_file_and_path;
                      `Handled
                    )
                  | _ -> (
                      `Unhandled
                    )
                )
            )
          | _ -> None
        in
        let$* content =
          Nottui_widgets.hbox
            [
              Lwd.return
                (Nottui.Ui.atom
                   (Notty.I.hcat
                      [
                        input_mode_image;
                        UI_base.Status_bar.element_spacer;
                        Notty.I.strf ~attr "%s: [ " prompt;
                      ]));
              UI_base.edit_field text_field
                ~focus:Vars.script_name_field_focus_handle
                ~on_cancel:(fun (_, _) ->
                    Lwd.set text_field UI_base.empty_text_field;
                    Nottui.Focus.release Vars.script_name_field_focus_handle;
                    Lwd.set UI_base.Vars.input_mode Navigate
                  )
                ~on_change:(fun (text, x) ->
                    Lwd.set text_field (text, x);
                  )
                ~on_submit
                ?on_tab
                ?on_up_down
                ?on_ctrl_prefixed;
              Lwd.return (Nottui.Ui.atom (Notty.I.strf ~attr " ] + %s" Params.docfd_script_ext));
            ]
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )
    | Save_script_overwrite_confirm path -> (
        let$* content =
          Lwd.return
            (Nottui.Ui.atom
               (Notty.I.hcat
                  [
                    input_mode_image;
                    UI_base.Status_bar.element_spacer;
                    Notty.I.strf ~attr "%s already exists, overwrite?"
                      (Filename.basename path);
                  ]))
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )
    | Save_script_invalid_name name -> (
        let$* content =
          Lwd.return
            (Nottui.Ui.atom
               (Notty.I.hcat
                  [
                    input_mode_image;
                    UI_base.Status_bar.element_spacer;
                    (if name = "" then (
                        Notty.I.strf ~attr "Name cannot be empty"
                      ) else (
                       Notty.I.strf ~attr "Invalid name: %s" name
                     ));
                  ]))
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )
    | Save_script_edit path -> (
        let$* content =
          Lwd.return
            (Nottui.Ui.atom
               (Notty.I.hcat
                  [
                    input_mode_image;
                    UI_base.Status_bar.element_spacer;
                    Notty.I.strf ~attr "Do you want to edit %s to add comments etc?" (Filename.basename path);
                  ]))
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )
    | Delete_script_confirm (script, _) -> (
        let$* content =
          Lwd.return
            (Nottui.Ui.atom
               (Notty.I.hcat
                  [
                    input_mode_image;
                    UI_base.Status_bar.element_spacer;
                    Notty.I.strf ~attr "Confirm deletion of %s?" script;
                  ]))
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )
    | Path_fuzzy_rank -> (
        let text_field = Vars.path_fuzzy_rank_field in
        let document_count = Array.length search_result_groups in
        let$* document_current_choice = Lwd.get UI_base.Vars.index_of_document_selected in
        let$* content =
          Nottui_widgets.hbox
            [
              Lwd.return
                (Nottui.Ui.atom
                   (Notty.I.hcat
                      [
                        input_mode_image;
                        UI_base.Status_bar.element_spacer;
                      ]));
              UI_base.edit_field text_field
                ~focus:Vars.path_fuzzy_rank_field_focus_handle
                ~on_cancel:(fun (_, _) ->
                    Lwd.set UI_base.Vars.input_mode Navigate
                  )
                ~on_change:(fun (text, x) ->
                    Lwd.set text_field (text, x);
                    update_path_fuzzy_rank ~commit:false ();
                  )
                ~on_submit:(fun (text, x) ->
                    Lwd.set text_field (text, x);
                    update_path_fuzzy_rank ~commit:true ();
                    Lwd.set UI_base.Vars.input_mode Navigate
                  )
                ~on_up_down:(fun ud _ ->
                    let offset =
                      match ud with
                      | `Up -> -1
                      | `Down -> 1
                    in
                    UI_base.set_document_selected
                      ~choice_count:document_count
                      (document_current_choice + offset);
                  )
              ;
            ]
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )
    | _ -> (
        let$* index_of_document_selected = Lwd.get UI_base.Vars.index_of_document_selected in
        let document_count = Array.length search_result_groups in
        let$* (_cur_ver, snapshot) = Session_manager.cur_snapshot in
        let content =
          let file_shown_count =
            Notty.I.strf ~attr
              "%5d/%d documents listed"
              document_count
              (Session.Snapshot.state_exn snapshot
               |> Session.State.size)
          in
          let hint =
            Notty.I.strf ~attr "</> to see more key bindings, ? to show/hide"
          in
          let hint_len = Notty.I.width hint in
          let hint_overlay =
            Notty.I.void
              (width - hint_len) 1
            <|>
            hint
          in
          let core =
            if document_count = 0 then (
              [
                UI_base.Status_bar.element_spacer;
                file_shown_count;
              ]
            ) else (
              let index_of_selected =
                Notty.I.strf ~attr
                  "Index of document selected: %d"
                  index_of_document_selected
              in
              [
                file_shown_count;
                UI_base.Status_bar.element_spacer;
                index_of_selected;
              ]
            )
          in
          Notty.I.zcat
            [
              Notty.I.hcat
                (input_mode_image
                 ::
                 UI_base.Status_bar.element_spacer
                 ::
                 core);
              hint_overlay;
            ]
          |> Nottui.Ui.atom
        in
        let$ bar = UI_base.Status_bar.background_bar in
        Nottui.Ui.join_z bar content
      )

  module Key_binding_info = struct
    let grid_contents : UI_base.Key_binding_info.grid_contents =
      let open UI_base.Key_binding_info in
      let empty_row =
        [
          { label = ""; msg = "" };
        ]
      in
      let navigate_grid =
        [
          [
            { label = "Enter"; msg = "open document" };
            { label = "/"; msg = "SEARCH" };
            { label = "↑/↓/j/k"; msg = "select document" };
            { label = "←/→"; msg = "adjust screen split" };
            { label = "s"; msg = "SORT-ASC" };
            { label = "y"; msg = "COPY" };
            { label = "n"; msg = "NARROW" };
            { label = "Space"; msg = "toggle mark" };
            { label = "u/Ctrl+Z"; msg = "undo" };
            { label = "Ctrl+S"; msg = "save session as script" };
          ];
          [
            { label = "Ctrl+C"; msg = "exit" };
            { label = "f"; msg = "FILTER" };
            { label = "Shift+↑/↓/j/k"; msg = "select search result" };
            { label = "v"; msg = "focus content" };
            { label = "Shift+S"; msg = "SORT-DESC" };
            { label = "Shift+Y"; msg = "COPY-PATHS" };
            { label = "d"; msg = "DROP" };
            { label = "m"; msg = "MARK" };
            { label = "Ctrl+R/Ctrl+Y"; msg = "redo" };
            { label = "Ctrl+O"; msg = "SCRIPTS" };
          ];
          [
            { label = ""; msg = "" };
            { label = "x"; msg = "CLEAR" };
            { label = "-/="; msg = "scroll content view" };
            { label = "l"; msg = "LINKS" };
            { label = "Shift+F"; msg = "PATH-FUZZY-RANK" };
            { label = ""; msg = "" };
            { label = "r"; msg = "RELOAD" };
            { label = "Shift+M"; msg = "UNMARK" };
            { label = "h"; msg = "command history" };
            { label = ""; msg = "" };
          ];
        ]
      in
      let search_grid =
        [
          [
            { label = "Enter/Esc"; msg = "exit SEARCH" };
            { label = "Ctrl+V"; msg = "paste from clipboard" };
          ];
          empty_row;
          empty_row;
        ]
      in
      let filter_grid =
        [
          [
            { label = "Enter/Esc"; msg = "exit FILTER" };
            { label = "Tab"; msg = "autocomplete" };
            { label = "Ctrl+V"; msg = "paste from clipboard" };
          ];
        ]
      in
      let save_script_grid =
        [
          [
            { label = "Enter"; msg = "confirm answer" };
            { label = "Tab"; msg = "autocomplete" };
            { label = "Ctrl+V"; msg = "paste from clipboard" };
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
          empty_row;
        ]
      in
      let save_script_overwrite_confirm_grid =
        [
          [
            { label = "y"; msg = "confirm overwrite" };
            { label = "Esc/n"; msg = "cancel" };
          ];
          empty_row;
          empty_row;
        ]
      in
      let save_script_invalid_name_grid =
        [
          [
            { label = "Esc/Enter"; msg = "return" };
          ];
          empty_row;
          empty_row;
        ]
      in
      let save_script_edit_grid =
        [
          [
            { label = "y"; msg = "open in editor" };
            { label = "Esc/n"; msg = "skip" };
          ];
          empty_row;
          empty_row;
        ]
      in
      let scripts_grid =
        [
          [
            { label = "Enter"; msg = "open" };
            { label = "↑/↓"; msg = "select" };
            { label = "Ctrl+X"; msg = "delete" };
            { label = "Ctrl+V"; msg = "paste from clipboard" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
        ]
      in
      let delete_script_confirm_grid =
        [
          [
            { label = "y"; msg = "confirm deletion" };
            { label = "Esc/n"; msg = "cancel" };
          ];
          empty_row;
          empty_row;
        ]
      in
      let clear_grid =
        [
          [
            { label = "/"; msg = "search field" };
            { label = "f"; msg = "filter field" };
            { label = "h"; msg = "command history" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
        ]
      in
      let sort_asc_grid =
        [
          [
            { label = "s"; msg = "score" };
            { label = "p"; msg = "path" };
            { label = "d"; msg = "path date" };
            { label = "m"; msg = "mod time" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
        ]
      in
      let sort_desc_grid =
        [
          [
            { label = "s"; msg = "score" };
            { label = "p"; msg = "path" };
            { label = "d"; msg = "path date" };
            { label = "m"; msg = "mod time" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
        ]
      in
      let drop_grid =
        [
          [
            { label = "d"; msg = "selected" };
            { label = "l"; msg = "listed" };
            { label = "m"; msg = "marked" };
          ];
          [
            { label = "Shift+D"; msg = "unselected" };
            { label = "Shift+L"; msg = "unlisted" };
            { label = "Shift+M"; msg = "unmarked" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
        ]
      in
      let mark_grid =
        [
          [
            { label = "l"; msg = "listed" };
          ];
          empty_row;
          [
            { label = "Esc"; msg = "cancel" };
          ];
        ]
      in
      let unmark_grid =
        [
          [
            { label = "l"; msg = "listed" };
            { label = "a"; msg = "all" };
          ];
          empty_row;
          [
            { label = "Esc"; msg = "cancel" };
          ];
        ]
      in
      let copy_grid =
        [
          [
            { label = "y"; msg = "selected search result" };
            { label = "m"; msg = "results of marked documents" };
            { label = "l"; msg = "results of listed documents" };
          ];
          [
            { label = "a"; msg = "results of selected document" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
        ]
      in
      let copy_paths_grid =
        [
          [
            { label = "y"; msg = "path of selected document" };
            { label = "m"; msg = "paths of marked documents" };
            { label = "l"; msg = "paths of listed documents" };
          ];
          [
            { label = ""; msg = "" };
            { label = "Shift+M"; msg = "paths of unmarked documents" };
            { label = "Shift+L"; msg = "paths of unlisted documents" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
        ]
      in
      let narrow_grid =
        [
          [
            { label = "0-9"; msg = "narrow search scope to level N" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
        ]
      in
      let reload_grid =
        [
          [
            { label = "r"; msg = "selected" };
            { label = "a"; msg = "all" };
          ];
          [
            { label = "Esc"; msg = "cancel" };
          ];
          empty_row;
        ]
      in
      let links_grid =
        [
          [
            { label = "Enter"; msg = "open" };
            { label = "o"; msg = "open and remain in LINKS" };
            { label = "↑/↓/j/k"; msg = "select" };
            { label = "y"; msg = "copy" };
          ];
          [
            { label = "Esc"; msg = "exit" };
          ];
          empty_row;
        ]
      in
      let path_fuzzy_rank_grid =
        [
          [
            { label = "Enter/Esc"; msg = "exit PATH-FUZZY-RANK" };
            { label = "↑/↓"; msg = "select" };
            { label = "Ctrl+V"; msg = "paste from clipboard" };
          ];
          empty_row;
          empty_row;
        ]
      in
      [
        (Navigate, navigate_grid);
        (Search, search_grid);
        (Filter, filter_grid);
        (Clear, clear_grid);
        (Sort `Asc, sort_asc_grid);
        (Sort `Desc, sort_desc_grid);
        (Drop, drop_grid);
        (Mark, mark_grid);
        (Unmark, unmark_grid);
        (Narrow, narrow_grid);
        (Copy, copy_grid);
        (Copy_paths, copy_paths_grid);
        (Reload, reload_grid);
        (Save_script, save_script_grid);
        (Save_script_overwrite_confirm "", save_script_overwrite_confirm_grid);
        (Save_script_invalid_name "", save_script_invalid_name_grid);
        (Save_script_edit "", save_script_edit_grid);
        (Scripts, scripts_grid);
        (Delete_script_confirm ("", ""), delete_script_confirm_grid);
        (Links, links_grid);
        (Path_fuzzy_rank, path_fuzzy_rank_grid);
      ]

    let grid_lookup = UI_base.Key_binding_info.make_grid_lookup grid_contents

    let main ~input_mode ~show_key_binding_info_pane =
      if show_key_binding_info_pane then (
        UI_base.Key_binding_info.main ~grid_lookup ~input_mode
      ) else (
        Lwd.return (Nottui.Ui.atom (Notty.I.void 0 0))
      )
  end

  let autocomplete_grid ~input_mode ~width =
    match input_mode with
    | UI_base.Filter -> (
        let$* l = Lwd.get UI_base.Vars.autocomplete_choices in
        let max_len =
          List.fold_left (fun n x ->
              max n (String.length x)
            ) 0 l
        in
        let cell_len = max_len + 4 in
        let cells_per_row = width / cell_len in
        l
        |> CCList.chunks cells_per_row
        |> (fun rows ->
            let row_count = List.length rows in
            let padding =
              if row_count < 2 then (
                CCList.(0 --^ (2 - row_count))
                |> List.map (fun _ -> [ "" ])
              ) else (
                []
              )
            in
            rows @ padding
          )
        |> List.map (fun row ->
            List.map (fun s ->
                let full_background = Notty.I.void cell_len 1 in
                Notty.I.(strf "%s" s </> full_background)
                |> Nottui.Ui.atom
                |> Lwd.return
              ) row
          )
        |> Nottui_widgets.grid
          ~pad:(Nottui.Gravity.make ~h:`Negative ~v:`Negative)
      )
    | _ -> Lwd.return (Nottui.Ui.atom (Notty.I.void 0 0))

  let filter_bar =
    UI_base.Filter_bar.main
      ~text_field:UI_base.Vars.filter_field
      ~focus_handle:UI_base.Vars.filter_field_focus_handle
      ~on_change:(update_filter ~commit:false)
      ~on_submit:(update_filter ~commit:true)

  let search_bar ~input_mode =
    UI_base.Search_bar.main ~input_mode
      ~text_field:UI_base.Vars.search_field
      ~focus_handle:UI_base.Vars.search_field_focus_handle
      ~on_change:(update_search ~commit:false)
      ~on_submit:(update_search ~commit:true)

  let main ~width ~show_key_binding_info_pane ~search_result_groups =
    let$* input_mode = Lwd.get UI_base.Vars.input_mode in
    Nottui_widgets.vbox
      [
        status_bar ~width ~search_result_groups ~input_mode;
        Key_binding_info.main ~input_mode ~show_key_binding_info_pane;
        autocomplete_grid ~input_mode ~width;
        filter_bar ~input_mode;
        search_bar ~input_mode;
      ]
end

let keyboard_handler
    ~(session_state : Session.State.t)
    ~(search_result_groups : Session.search_result_group array)
    (key : Nottui.Ui.key)
  =
  let document_count =
    Array.length search_result_groups
  in
  let document_current_choice =
    Lwd.peek UI_base.Vars.index_of_document_selected
  in
  let search_result_group =
    if document_count = 0 then
      None
    else
      Some search_result_groups.(document_current_choice)
  in
  let search_result_choice_count =
    match search_result_group with
    | None -> 0
    | Some (_doc, search_results) -> Array.length search_results
  in
  let link_choice_count =
    match search_result_group with
    | None -> 0
    | Some (doc, _search_results) -> Array.length (Document.links doc)
  in
  let search_result_current_choice =
    Lwd.peek UI_base.Vars.index_of_search_result_selected
  in
  let link_current_choice =
    Lwd.peek UI_base.Vars.index_of_link_selected
  in
  match key with
  | (`ASCII '=', []) -> (
      UI_base.incr_content_view_offset ();
      `Handled
    )
  | (`ASCII '-', []) -> (
      UI_base.decr_content_view_offset ();
      `Handled
    )
  | (`ASCII '?', [])
  | (`ASCII 'v', []) -> (
      let pane =
        match key with
        | (`ASCII '?', []) -> `Key_binding_info
        | (`ASCII 'v', []) -> `Bottom_right
        | _ -> failwith "unexpected case"
      in
      Session_manager.update_from_cur_snapshot
        (fun cur_snapshot ->
           let state = Session.Snapshot.state_exn cur_snapshot in
           let cur = Session.State.show_pane state pane in
           let command =
             if cur then (
               `Hide_pane pane
             ) else (
               `Show_pane pane
             ) in
           state
           |> Session.run_command
             (UI_base.task_pool ())
             command
           |> Option.get
           |> (fun (command, state) ->
               Session.Snapshot.make
                 ~last_command:(Some command)
                 state)
        );
      `Handled
    )
  | (`Arrow `Left, [])
  | (`Arrow `Right, []) -> (
      let direction =
        match key with
        | (`Arrow `Left, _) -> `Expand_right
        | (`Arrow `Right, _) -> `Expand_left
        | _ -> failwith "unexpected case"
      in
      Session_manager.update_from_cur_snapshot
        (fun cur_snapshot ->
           let state = Session.Snapshot.state_exn cur_snapshot in
           let cur = Session.State.screen_split state in
           let offset =
             match direction with
             | `Expand_left -> 1
             | `Expand_right -> -1
           in
           let next =
             Command.screen_split_of_int
               (Command.int_of_screen_split cur + offset)
           in
           let command = `Split_screen next in
           state
           |> Session.run_command
             (UI_base.task_pool ())
             command
           |> Option.get
           |> (fun (command, state) ->
               Session.Snapshot.make
                 ~last_command:(Some command)
                 state)
        );
      `Handled
    )
  | _ -> (
      match Lwd.peek UI_base.Vars.input_mode with
      | Navigate -> (
          match key with
          | (`ASCII 'C', [`Ctrl])
          | (`ASCII 'Q', [`Ctrl]) -> (
              Lwd.set UI_base.Vars.quit true;
              UI_base.Vars.action := None;
              `Handled
            )
          | (`ASCII '<', []) -> (
              UI_base.Key_binding_info.decr_rotation ();
              `Handled
            )
          | (`ASCII '>', []) -> (
              UI_base.Key_binding_info.incr_rotation ();
              `Handled
            )
          | (`ASCII ' ', []) -> (
              let index = Lwd.peek UI_base.Vars.index_of_document_selected in
              if index < Array.length search_result_groups then (
                let doc, _ = search_result_groups.(index) in
                toggle_mark ~path:(Document.path doc)
              );
              `Handled
            )
          | (`ASCII 'm', []) -> (
              UI_base.set_input_mode Mark;
              `Handled
            )
          | (`ASCII 'M', []) -> (
              UI_base.set_input_mode Unmark;
              `Handled
            )
          | (`ASCII 'd', []) -> (
              UI_base.set_input_mode Drop;
              `Handled
            )
          | (`ASCII 'n', []) -> (
              UI_base.set_input_mode Narrow;
              `Handled
            )
          | (`ASCII 'r', []) -> (
              UI_base.set_input_mode Reload;
              `Handled
            )
          | (`ASCII 'y', []) -> (
              UI_base.set_input_mode Copy;
              `Handled
            )
          | (`ASCII 'Y', []) -> (
              UI_base.set_input_mode Copy_paths;
              `Handled
            )
          | (`ASCII 'u', [])
          | (`ASCII 'Z', [`Ctrl]) -> (
              Session_manager.queue_shift_ver ~offset:(-1);
              `Handled
            )
          | (`ASCII 'R', [`Ctrl])
          | (`ASCII 'Y', [`Ctrl]) -> (
              Session_manager.queue_shift_ver ~offset:1;
              `Handled
            )
          | (`Page `Down, [`Shift])
          | (`ASCII 'J', [])
          | (`Arrow `Down, [`Shift]) -> (
              UI_base.set_search_result_selected
                ~choice_count:search_result_choice_count
                (search_result_current_choice+1);
              `Handled
            )
          | (`Page `Up, [`Shift])
          | (`ASCII 'K', [])
          | (`Arrow `Up, [`Shift]) -> (
              UI_base.set_search_result_selected
                ~choice_count:search_result_choice_count
                (search_result_current_choice-1);
              `Handled
            )
          | (`Page `Down, [])
          | (`ASCII 'j', [])
          | (`Arrow `Down, []) -> (
              if document_count = 1 then (
                UI_base.set_search_result_selected
                  ~choice_count:search_result_choice_count
                  (search_result_current_choice+1);
                `Handled
              ) else (
                UI_base.set_document_selected
                  ~choice_count:document_count
                  (document_current_choice+1);
                `Handled
              )
            )
          | (`Page `Up, [])
          | (`ASCII 'k', [])
          | (`Arrow `Up, []) -> (
              if document_count = 1 then (
                UI_base.set_search_result_selected
                  ~choice_count:search_result_choice_count
                  (search_result_current_choice-1);
                `Handled
              ) else (
                UI_base.set_document_selected
                  ~choice_count:document_count
                  (document_current_choice-1);
                `Handled
              )
            )
          | (`ASCII 'g', []) -> (
              UI_base.set_document_selected
                ~choice_count:document_count
                0;
              `Handled
            )
          | (`ASCII 'G', []) -> (
              UI_base.set_document_selected
                ~choice_count:document_count
                (document_count - 1);
              `Handled
            )
          | (`ASCII 'f', []) -> (
              Nottui.Focus.request UI_base.Vars.filter_field_focus_handle;
              UI_base.set_input_mode Filter;
              `Handled
            )
          | (`ASCII 'F', []) -> (
              Nottui.Focus.request Vars.path_fuzzy_rank_field_focus_handle;
              Lwd.set Vars.path_fuzzy_rank_field UI_base.empty_text_field;
              UI_base.set_input_mode Path_fuzzy_rank;
              `Handled
            )
          | (`ASCII '/', []) -> (
              Nottui.Focus.request UI_base.Vars.search_field_focus_handle;
              UI_base.set_input_mode Search;
              `Handled
            )
          | (`ASCII 'h', []) -> (
              Lwd.set UI_base.Vars.quit true;
              UI_base.Vars.action := Some UI_base.Edit_command_history;
              `Handled
            )
          | (`ASCII 'S', [`Ctrl]) -> (
              UI_base.set_input_mode Save_script;
              refresh_script_files ();
              Nottui.Focus.request Vars.script_name_field_focus_handle;
              `Handled
            )
          | (`ASCII 'O', [`Ctrl]) -> (
              UI_base.set_input_mode Scripts;
              refresh_script_files ();
              Nottui.Focus.request Vars.script_name_field_focus_handle;
              `Handled
            )
          | (`ASCII 'x', []) -> (
              UI_base.set_input_mode Clear;
              `Handled
            )
          | (`ASCII 'l', []) -> (
              UI_base.set_input_mode Links;
              if search_result_choice_count > 0  then (
                let (doc, search_results) = Option.get search_result_group in
                let search_result = search_results.(search_result_current_choice) in
                let links = Document.links doc in
                let avg_pos =
                  List.fold_left (fun min_max_pos search_result ->
                      let { Search_result.pos; _ } = search_result in
                      match min_max_pos with
                      | None -> Some (pos, pos)
                      | Some (min_pos, max_pos) -> (
                          Some (min pos min_pos,
                                max pos max_pos)
                        )
                    )
                    None
                    (Search_result.found_phrase search_result)
                  |> (fun x ->
                      let (x, y) = Option.get x in
                      (x + y) / 2)
                in
                let before, exact, after = Int_map.split avg_pos (Document.link_index_of_start_pos doc) in
                let index =
                  match exact with
                  | Some index -> Some index
                  | None -> (
                      match
                        Int_map.max_binding_opt before,
                        Int_map.min_binding_opt after
                      with
                      | Some (pos_x, index_x), Some (pos_y, index_y) -> (
                          let diff_x = Int.to_float (Int.abs (pos_x - avg_pos)) in
                          let diff_y = Int.to_float (Int.abs (pos_y - avg_pos)) in
                          (* We prefer picking y (link after search result)
                             over x (link before search result), as it usually feels more
                             intuitive to jump forward than backward.

                             But if distance to x is <= 50% the distance
                             to y, then we resort to x.
                          *)
                          if diff_x /. diff_y <= 0.5 then (
                            Some index_x
                          ) else (
                            let link_x = links.(index_x) in
                            let end_inc_pos_x = link_x.Link.end_inc_pos in
                            if pos_x <= avg_pos && avg_pos <= end_inc_pos_x then (
                              Some index_x
                            ) else (
                              Some index_y
                            )
                          )
                        )
                      | Some (_pos, index), None
                      | None, Some (_pos, index) -> Some index
                      | None, None -> None
                    )
                in
                match index with
                | None -> ()
                | Some index -> (
                    UI_base.set_link_selected
                      ~choice_count:link_choice_count
                      index
                  )
              );
              `Handled
            )
          | (`ASCII 's', []) -> (
              UI_base.set_input_mode (Sort `Asc);
              `Handled
            )
          | (`ASCII 'S', []) -> (
              UI_base.set_input_mode (Sort `Desc);
              `Handled
            )
          | (`Enter, []) -> (
              Option.iter (fun (doc, search_results) ->
                  let search_result =
                    if search_result_current_choice < Array.length search_results then
                      Some search_results.(search_result_current_choice)
                    else
                      None
                  in
                  Lwd.set UI_base.Vars.quit true;
                  UI_base.Vars.action :=
                    Some (UI_base.Open_file_and_search_result (doc, search_result));
                )
                search_result_group;
              `Handled
            )
          | _ -> `Handled
        )
      | Sort order -> (
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII 's', []) -> (
                sort (`Score, order);
                true
              )
            | (`ASCII 'p', []) -> (
                sort (`Path, order);
                true
              )
            | (`ASCII 'd', []) -> (
                sort (`Path_date, order);
                true
              )
            | (`ASCII 'm', []) -> (
                sort (`Mod_time, order);
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Clear -> (
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '/', []) -> (
                Lwd.set UI_base.Vars.search_field UI_base.empty_text_field;
                update_search ~commit:true ();
                true
              )
            | (`ASCII 'f', []) -> (
                Lwd.set UI_base.Vars.filter_field UI_base.empty_text_field;
                update_filter ~commit:true ();
                true
              )
            | (`ASCII 'h', []) -> (
                Lwd.set UI_base.Vars.quit true;
                UI_base.Vars.action := Some UI_base.Clear_command_history;
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Drop -> (
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '>', []) -> (
                UI_base.Key_binding_info.incr_rotation ();
                false
              )
            | (`ASCII 'd', []) -> (
                Option.iter (fun (doc, _search_results) ->
                    drop ~document_count (`Path (Document.path doc))
                  ) search_result_group;
                true
              )
            | (`ASCII 'D', []) -> (
                Option.iter (fun (doc, _search_results) ->
                    drop ~document_count (`All_except (Document.path doc))
                  ) search_result_group;
                true
              )
            | (`ASCII 'l', []) -> (
                drop ~document_count `Listed;
                true
              )
            | (`ASCII 'L', []) -> (
                drop ~document_count `Unlisted;
                true
              )
            | (`ASCII 'm', []) -> (
                drop ~document_count `Marked;
                true
              )
            | (`ASCII 'M', []) -> (
                drop ~document_count `Unmarked;
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Mark -> (
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '>', []) -> (
                UI_base.Key_binding_info.incr_rotation ();
                false
              )
            | (`ASCII 'l', []) -> (
                mark `Listed;
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Unmark -> (
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '>', []) -> (
                UI_base.Key_binding_info.incr_rotation ();
                false
              )
            | (`ASCII 'l', []) -> (
                unmark `Listed;
                true
              )
            | (`ASCII 'a', []) -> (
                unmark `All;
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Narrow -> (
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '>', []) -> (
                UI_base.Key_binding_info.incr_rotation ();
                false
              )
            | (`ASCII c, []) -> (
                let code_0 = Char.code '0' in
                let code_9 = Char.code '9' in
                let code_c = Char.code c in
                if code_0 <= code_c && code_c <= code_9 then (
                  let level = code_c - code_0 in
                  narrow_search_scope_to_level ~level;
                  true
                ) else (
                  false
                )
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Copy -> (
          let copy_search_result_groups (s : Session.search_result_group Seq.t) =
            Clipboard.pipe_to_clipboard (fun oc ->
                Printers.search_result_groups
                  ~color:false
                  ~underline:true
                  oc
                  s
              )
          in
          let copy_search_result_group x =
            copy_search_result_groups (Seq.return x)
          in
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '>', []) -> (
                UI_base.Key_binding_info.incr_rotation ();
                false
              )
            | (`ASCII 'y', []) -> (
                Option.iter (fun (doc, search_results) ->
                    copy_search_result_group
                      (doc,
                       (if search_result_current_choice < Array.length search_results then
                          [|search_results.(search_result_current_choice)|]
                        else
                          [||])
                      )
                  )
                  search_result_group;
                true
              )
            | (`ASCII 'a', []) -> (
                Option.iter
                  copy_search_result_group
                  search_result_group;
                true
              )
            | (`ASCII 'm', []) -> (
                let marked =
                  Session.State.marked_document_paths session_state
                in
                search_result_groups
                |> Array.to_seq
                |> Seq.filter (fun (doc, _) ->
                    String_set.mem (Document.path doc) marked)
                |> copy_search_result_groups;
                true
              )
            | (`ASCII 'l', []) -> (
                search_result_groups
                |> Array.to_seq
                |> copy_search_result_groups;
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Copy_paths -> (
          let copy_paths s =
            Clipboard.pipe_to_clipboard (fun oc ->
                Seq.iter (Printers.path_image ~color:false oc) s
              )
          in
          let exit =
            match key with
            | (`Escape, []) -> true
            | (`ASCII '>', []) -> (
                UI_base.Key_binding_info.incr_rotation ();
                false
              )
            | (`ASCII 'y', []) -> (
                Option.iter (fun (doc, _search_results) ->
                    copy_paths (Seq.return (Document.path doc))
                  )
                  search_result_group;
                true
              )
            | (`ASCII 'm', []) -> (
                String_set.inter
                  (Session.State.usable_document_paths session_state)
                  (Session.State.marked_document_paths session_state)
                |> String_set.to_seq
                |> copy_paths;
                true
              )
            | (`ASCII 'M', []) -> (
                String_set.diff
                  (Session.State.usable_document_paths session_state)
                  (Session.State.marked_document_paths session_state)
                |> String_set.to_seq
                |> copy_paths;
                true
              )
            | (`ASCII 'l', []) -> (
                Session.State.usable_document_paths session_state
                |> String_set.to_seq
                |> copy_paths;
                true
              )
            | (`ASCII 'L', []) -> (
                Session.State.unusable_document_paths session_state
                |> copy_paths;
                true
              )
            | _ -> false
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Reload -> (
          let exit =
            (match key with
             | (`Escape, []) -> true
             | (`ASCII '>', []) -> (
                 UI_base.Key_binding_info.incr_rotation ();
                 false
               )
             | (`ASCII 'r', []) -> (
                 reload_document_selected ~search_result_groups;
                 true
               )
             | (`ASCII 'a', []) -> (
                 UI_base.reset_document_selected ();
                 Lwd.set UI_base.Vars.quit true;
                 UI_base.Vars.action := Some UI_base.Recompute_document_src;
                 true
               )
             | _ -> false
            );
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Links -> (
          let doc_and_link =
            if link_choice_count > 0 then (
              Option.map (fun (doc, _search_results) ->
                  (doc, (Document.links doc).(link_current_choice))
                ) search_result_group
            ) else (
              None
            )
          in
          let set_action_to_open_link () =
            Option.iter (fun (doc, link) ->
                Lwd.set UI_base.Vars.quit true;
                UI_base.Vars.action :=
                  Some (UI_base.Open_link (doc, link))
              ) doc_and_link
          in
          let exit =
            (match key with
             | (`Escape, []) -> true
             | (`Enter, []) -> (
                 set_action_to_open_link ();
                 true
               )
             | (`ASCII 'o', []) -> (
                 set_action_to_open_link ();
                 false
               )
             | (`Page `Down, [])
             | (`ASCII 'j', [])
             | (`Arrow `Down, []) -> (
                 UI_base.set_link_selected
                   ~choice_count:link_choice_count
                   (link_current_choice+1);
                 false
               )
             | (`Page `Up, [])
             | (`ASCII 'k', [])
             | (`Arrow `Up, []) -> (
                 UI_base.set_link_selected
                   ~choice_count:link_choice_count
                   (link_current_choice-1);
                 false
               )
             | (`ASCII 'y', []) -> (
                 Option.iter (fun (_doc, link) ->
                     Clipboard.pipe_to_clipboard (fun oc ->
                         output_string oc link.Link.link
                       );
                   ) doc_and_link;
                 true
               )
             | _ -> false
            );
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Save_script_overwrite_confirm path -> (
          (match key with
           | (`Escape, [])
           | (`ASCII 'n', []) -> (
               UI_base.set_input_mode Navigate;
             )
           | (`ASCII 'y', []) -> (
               save_script ~path;
               UI_base.set_input_mode (Save_script_edit path);
             )
           | _ -> ()
          );
          `Handled
        )
      | Save_script_invalid_name name -> (
          let exit =
            (match key with
             | (`Escape, [])
             | (`Enter, []) -> true
             | _ -> false
            );
          in
          if exit then (
            UI_base.set_input_mode Save_script;
            Lwd.set Vars.script_name_field (name, String.length name);
            Nottui.Focus.request Vars.script_name_field_focus_handle;
          );
          `Handled
        )
      | Save_script_edit path -> (
          let exit =
            (match key with
             | (`Escape, [])
             | (`ASCII 'n', []) -> true
             | (`ASCII 'y', []) -> (
                 Lwd.set UI_base.Vars.quit true;
                 UI_base.Vars.action := Some (UI_base.Edit_script path);
                 true
               )
             | _ -> false
            );
          in
          if exit then (
            UI_base.set_input_mode Navigate;
          );
          `Handled
        )
      | Delete_script_confirm (_script, path) -> (
          (match key with
           | (`Escape, [])
           | (`ASCII 'n', []) -> (
               UI_base.set_input_mode Scripts;
             )
           | (`ASCII 'y', []) -> (
               (try
                  Sys.remove path;
                with
                | Sys_error _ -> ());
               refresh_script_files ();
               UI_base.set_input_mode Scripts;
             )
           | _ -> ()
          );
          `Handled
        )
      | _ -> `Unhandled
    )

let main : Nottui.ui Lwd.t =
  let$* (_, snapshot) =
    Session_manager.cur_snapshot
  in
  let session_state =
    Session.Snapshot.state_exn snapshot
  in
  let search_result_groups =
    Session.State.search_result_groups session_state
  in
  let document_count = Array.length search_result_groups in
  UI_base.set_document_selected
    ~choice_count:document_count
    (Lwd.peek UI_base.Vars.index_of_document_selected);
  if document_count > 0 then (
    UI_base.set_search_result_selected
      ~choice_count:(Array.length
                       (snd search_result_groups.(Lwd.peek UI_base.Vars.index_of_document_selected)))
      (Lwd.peek UI_base.Vars.index_of_search_result_selected)
  );
  if document_count > 0 then (
    UI_base.set_link_selected
      ~choice_count:(search_result_groups.(Lwd.peek UI_base.Vars.index_of_document_selected)
                     |> fst
                     |> Document.links
                     |> Array.length)
      (Lwd.peek UI_base.Vars.index_of_link_selected)
  );
  let$* (term_width, term_height) = Lwd.get UI_base.Vars.term_width_height in
  let show_key_binding_info_pane = Session.State.show_pane session_state `Key_binding_info in
  let$* bottom_pane =
    Bottom_pane.main
      ~width:term_width
      ~search_result_groups
      ~show_key_binding_info_pane
  in
  let bottom_pane_height = Nottui.Ui.layout_height bottom_pane in
  let top_pane_height = term_height - bottom_pane_height in
  let screen_split = Session.State.screen_split session_state in
  let show_bottom_right_pane = Session.State.show_pane session_state `Bottom_right in
  let$* top_pane =
    Top_pane.main
      ~width:term_width
      ~height:top_pane_height
      ~documents_marked:(Session.State.marked_document_paths session_state)
      ~screen_split
      ~show_bottom_right_pane
      ~search_result_groups
  in
  let$* overlay_message = Lwd.get UI_base.Vars.overlay_message in
  let overlay =
    let img =
      match overlay_message with
      | [] -> Notty.I.void 0 0
      | lines -> (
          let attr = Notty.A.(fg black ++ bg white) in
          let max_line_len = List.fold_left (fun acc s -> max acc (String.length s)) 0 lines in
          ("" :: lines @ [ "" ])
          |> List.map (fun s ->
              Notty.I.(
                crop ~l:(-2) ~r:(-2) (strf ~attr "%s" s)
                </>
                char attr ' ' (max_line_len + 4) 1
              )
            )
          |> Notty.I.vcat
        )
    in
    let img_h = Notty.I.height img in
    let img_w = Notty.I.width img in
    Notty.I.crop ~l:(-(term_width - img_w) / 2) ~t:(-(term_height - img_h) / 2) img
    |> Nottui.Ui.atom
  in
  Nottui_widgets.zbox
    [
      Nottui_widgets.vbox
        [
          Lwd.return (Nottui.Ui.keyboard_area
                        (keyboard_handler ~session_state ~search_result_groups)
                        top_pane);
          Lwd.return bottom_pane;
        ];
      Lwd.return overlay;
    ]
