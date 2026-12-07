open Docfd_lib

let last_request_timestamp : Mtime.t Atomic.t =
  Atomic.make (Mtime_clock.now ())

let search_request : (bool * string) Lock_protected_cell.t =
  Lock_protected_cell.make ()

let filter_request : (bool * string) Lock_protected_cell.t =
  Lock_protected_cell.make ()

let path_fuzzy_rank_request : (bool * string) Lock_protected_cell.t =
  Lock_protected_cell.make ()

let worker_ping : Ping.t = Ping.make ()

let _requester_lock = Eio.Mutex.create ()

let lock_as_requester : type a. (unit -> a) -> a =
  fun f ->
  Eio.Mutex.use_rw ~protect:false _requester_lock f

(* let requester_ping : Ping.t = Ping.make () *)

type egress_payload =
  | Search_exp_parse_error
  | Searching
  | Search_cancelled
  | Search_done of int * Session.Snapshot.t
  | Filter_parse_error
  | Filtering
  | Filtering_cancelled
  | Filtering_done of int * Session.Snapshot.t
  | Path_fuzzy_rank_done of int * Session.Snapshot.t * bool

let egress : egress_payload Eio.Stream.t =
  Eio.Stream.create 0

let egress_ack : unit Eio.Stream.t =
  Eio.Stream.create 0

let stop_filter_signal = Atomic.make (Stop_signal.make ())

let stop_search_signal = Atomic.make (Stop_signal.make ())

let stop_path_fuzzy_rank_signal = Atomic.make (Stop_signal.make ())

let stop_filter () =
  let x = Atomic.exchange stop_filter_signal (Stop_signal.make ()) in
  Stop_signal.broadcast x

let stop_search () =
  let x = Atomic.exchange stop_search_signal (Stop_signal.make ()) in
  Stop_signal.broadcast x

let stop_path_fuzzy_rank () =
  let x = Atomic.exchange stop_path_fuzzy_rank_signal (Stop_signal.make ()) in
  Stop_signal.broadcast x

let _worker_state_lock = Eio.Mutex.create ()

let lock_worker_state : type a. (unit -> a) -> a =
  fun f ->
  Eio.Mutex.use_rw ~protect:false _worker_state_lock f

let init_state : Session.State.t ref = ref Session.State.empty

let snapshots =
  let arr = Dynarray.create () in
  Dynarray.add_last arr (Session.Snapshot.make_empty ());
  arr

let cur_ver = ref 0

let cur_snapshot_var = Lwd.var (0, Session.Snapshot.make_empty ())

let cur_snapshot = Lwd.get cur_snapshot_var

type view = {
  init_state : Session.State.t;
  commands : Command.t list;
  cur_snapshot : Session.Snapshot.t;
  cur_ver : int;
}

let commands_between_snapshots ?(start = 0) ?end_inc (snapshots : Session.Snapshot.t Dynarray.t) : Command.t list =
  if Dynarray.length snapshots = 0 then (
    []
  ) else (
    let end_inc = Option.value ~default:(Dynarray.length snapshots - 1) end_inc in
    let acc = Dynarray.create () in
    for i = start+1 to end_inc do
      Dynarray.get snapshots i
      |> Session.Snapshot.last_command
      |> Option.iter (fun command ->
          Dynarray.add_last acc command
        )
    done;
    Dynarray.to_list acc
  )

let sync_input_fields_from_snapshot
    (x : Session.Snapshot.t)
  =
  let state = Session.Snapshot.state_exn x in
  Session.State.filter_exp_string state
  |> (fun s ->
      Lwd.set UI_base.Vars.filter_field (s, String.length s));
  Session.State.search_exp_string state
  |> (fun s ->
      Lwd.set UI_base.Vars.search_field (s, String.length s))

let lock_for_external_editing ~clean_up f =
  (* This blocks further requests from being made. *)
  lock_as_requester (fun () ->
      (* We try to get worker to finish ASAP. *)
      stop_filter ();
      stop_search ();
      (* Locking worker also locks the manager, as egress_ack forces
         lock-step progression of the system.
      *)
      lock_worker_state (fun () ->
          (* Clear any outstanding requests. *)
          Lock_protected_cell.unset filter_request;
          Lock_protected_cell.unset search_request;
          let result = f () in
          if clean_up then (
            Lwd.set UI_base.Vars.search_ui_status `Idle;
            Lwd.set UI_base.Vars.filter_ui_status `Idle;
            let snapshot = Dynarray.get snapshots !cur_ver in
            Lwd.set cur_snapshot_var (!cur_ver, snapshot);
            sync_input_fields_from_snapshot snapshot;
          );
          result
        )
    )

let lock_with_view : type a. (view -> a) -> a =
  fun f ->
  lock_for_external_editing ~clean_up:false (fun () ->
      f
        {
          init_state = !init_state;
          commands = commands_between_snapshots snapshots;
          cur_snapshot = Dynarray.get snapshots !cur_ver;
          cur_ver = !cur_ver;
        }
    )

let prune_unused_snapshot_states ?(force_compact = false) () =
  let cleared_some_snapshot_state = ref false in
  for i=0 to Dynarray.length snapshots - 1 do
    if not (Session.should_keep_snapshot_state ~cur_ver:!cur_ver i) then (
      let snapshot = Dynarray.get snapshots i in
      if Option.is_some (Session.Snapshot.state snapshot) then (
        Session.Snapshot.remove_state snapshot
        |> Dynarray.set snapshots i;
        cleared_some_snapshot_state := true;
      )
    )
  done;
  if force_compact || !cleared_some_snapshot_state then (
    Gc.compact ()
  )

let update_starting_state (starting_state : Session.State.t) =
  lock_for_external_editing ~clean_up:true (fun () ->
      let pool = UI_base.task_pool () in
      init_state := starting_state;
      let starting_snapshot =
        Session.Snapshot.make
          ~last_command:None
          starting_state
      in
      Dynarray.set snapshots 0 starting_snapshot;
      let final_ver = Dynarray.length snapshots - 1 in
      let prev_state = ref starting_state in
      for i=1 to final_ver do
        let cur = Dynarray.get snapshots i in
        let state =
          match Session.Snapshot.last_command cur with
          | None -> !prev_state
          | Some command ->
            Session.run_command pool command !prev_state
            |> Option.map snd
            |> Option.value ~default:!prev_state
        in
        let snapshot =
          if Session.should_keep_snapshot_state ~cur_ver:final_ver i then (
            Session.Snapshot.update_state state cur
          ) else (
            Session.Snapshot.remove_state cur
          )
        in
        Dynarray.set snapshots i snapshot;
        prev_state := state
      done;
      cur_ver := final_ver;
    )

let load_snapshots snapshots' =
  assert (Dynarray.length snapshots' > 0);
  lock_for_external_editing ~clean_up:true (fun () ->
      assert
        (Session.State.equal
           (Session.Snapshot.state_exn @@ Dynarray.get snapshots' 0)
           !init_state);
      Dynarray.clear snapshots;
      Dynarray.append snapshots snapshots';
      cur_ver := (Dynarray.length snapshots - 1);
      prune_unused_snapshot_states ~force_compact:true ();
    )

let stop_filter_and_search_and_restore_input_fields () =
  lock_for_external_editing ~clean_up:true (fun () ->
      ()
    )

let recompute_current_state_if_missing pool =
  let cur_ver = !cur_ver in
  let snapshot = Dynarray.get snapshots cur_ver in
  match Session.Snapshot.state snapshot with
  | None -> (
      let last_preceding_ver_with_state =
        let ver = ref None in
        for i = cur_ver downto 0 do
          if Option.is_some (Session.Snapshot.state (Dynarray.get snapshots i)) then (
            match !ver with
            | None -> (
                ver := Some i
              )
            | Some _ -> ()
          )
        done;
        Option.get !ver
      in
      let state =
        ref (Session.Snapshot.state_exn
               (Dynarray.get snapshots last_preceding_ver_with_state))
      in
      for i=last_preceding_ver_with_state+1 to cur_ver do
        let snapshot = Dynarray.get snapshots i in
        state :=
          (match Session.Snapshot.last_command snapshot with
           | None -> !state
           | Some command -> (
               Session.run_command pool command !state
               |> Option.get
               |> snd));
        if Session.should_keep_snapshot_state ~cur_ver i then (
          Dynarray.set
            snapshots
            i
            (Session.Snapshot.update_state !state snapshot)
        )
      done;
    )
  | Some _ -> ()

let shift_ver ~new_ver =
  lock_for_external_editing ~clean_up:true (fun () ->
      let pool = UI_base.task_pool () in
      if 0 <= new_ver && new_ver < Dynarray.length snapshots then (
        cur_ver := new_ver;
        recompute_current_state_if_missing pool;
        prune_unused_snapshot_states ();
      );
    )

let queue_shift_ver ~offset =
  lock_for_external_editing ~clean_up:true (fun () ->
      let new_ver = !cur_ver + offset in
      if 0 <= new_ver && new_ver < Dynarray.length snapshots then (
        Lwd.set UI_base.Vars.overlay_message [
          Fmt.str "Shifting to snapshot version %d" new_ver;
        ];
        UI_base.Vars.overlay_follow_up_action :=
          Some (fun () ->
              Fun.protect
                ~finally:(fun () -> Lwd.set UI_base.Vars.overlay_message [])
                (fun () -> shift_ver ~new_ver)
            )
      )
    )

let update_from_cur_snapshot f =
  lock_for_external_editing ~clean_up:true (fun () ->
      Dynarray.truncate snapshots (!cur_ver + 1);
      let next_snapshot = f (Dynarray.get_last snapshots) in
      Dynarray.add_last snapshots next_snapshot;
      cur_ver := Dynarray.length snapshots - 1;
      prune_unused_snapshot_states ();
    )

let manager_fiber () =
  (* This fiber handles updates of Lwd.var which are not thread-safe,
     and thus cannot be done by worker_fiber directly
  *)
  let update_snapshot ?(reset_document_selected = true) ver snapshot =
    if reset_document_selected then (
      UI_base.reset_document_selected ();
    );
    Lwd.set cur_snapshot_var (ver, snapshot);
  in
  while true do
    let payload = Eio.Stream.take egress in
    (match payload with
     | Search_exp_parse_error -> (
         Lwd.set UI_base.Vars.search_ui_status `Parse_error
       )
     | Searching -> (
         Lwd.set UI_base.Vars.search_ui_status `Searching
       )
     | Filtering -> (
         Lwd.set UI_base.Vars.filter_ui_status `Filtering
       )
     | Search_cancelled -> (
       )
     | Search_done (ver, snapshot) -> (
         update_snapshot ver snapshot;
         Lwd.set UI_base.Vars.search_ui_status `Idle
       )
     | Filter_parse_error -> (
         Lwd.set UI_base.Vars.filter_ui_status `Parse_error
       )
     | Filtering_cancelled -> (
       )
     | Filtering_done (ver, snapshot) -> (
         update_snapshot ver snapshot;
         Lwd.set UI_base.Vars.filter_ui_status `Idle
       )
     | Path_fuzzy_rank_done (ver, snapshot, commit) -> (
         let snapshot =
           if commit then (
             let state =
               Session.Snapshot.state_exn snapshot
               |> Session.State.clear_path_highlights
             in
             Session.Snapshot.update_state state snapshot
           ) else (
             snapshot
           )
         in
         update_snapshot ~reset_document_selected:false ver snapshot;
       )
    );
    Eio.Stream.add egress_ack ();
  done

let worker_fiber pool =
  (* This fiber runs in a background domain to allow the UI code in the main
     domain to immediately continue running after key presses that trigger
     searches or search cancellations.

     This removes the need to make the code of session module always yield
     frequently.
  *)
  let get_cur_snapshot () =
    Dynarray.get snapshots !cur_ver
  in
  let add_snapshot
      ?(overwrite_if_last_snapshot_satisfies = fun _ -> false)
      snapshot
    =
    Dynarray.truncate snapshots (!cur_ver + 1);
    let last_snapshot = Dynarray.get_last snapshots in
    if !cur_ver > 0 && overwrite_if_last_snapshot_satisfies last_snapshot then (
      Dynarray.set snapshots !cur_ver snapshot;
    ) else (
      Dynarray.add_last snapshots snapshot;
      incr cur_ver;
    );
    prune_unused_snapshot_states ();
  in
  let send_to_manager x =
    Eio.Stream.add egress x;
    Eio.Stream.take egress_ack;
  in
  let cancelled_search_request : (bool * string) option ref = ref None in
  let process_search_req stop_signal ~commit (s : string) =
    cancelled_search_request := None;
    match Search_exp.parse s with
    | None -> (
        send_to_manager Search_exp_parse_error
      )
    | Some search_exp -> (
        send_to_manager Searching;
        let state =
          get_cur_snapshot ()
          |> Session.Snapshot.state_exn
          |> Session.State.update_search_exp
            pool
            stop_signal
            s
            search_exp
        in
        match state with
        | None -> (
            send_to_manager Search_cancelled;
            cancelled_search_request := Some (commit, s);
          )
        | Some state -> (
            let command = Some (`Search s) in
            let snapshot =
              Session.Snapshot.make
                ~committed:commit
                ~last_command:command
                state
            in
            add_snapshot
              ~overwrite_if_last_snapshot_satisfies:(fun snapshot ->
                  match Session.Snapshot.last_command snapshot with
                  | Some (`Search s') -> (
                      not (Session.Snapshot.committed snapshot)
                      ||
                      s' = s
                    )
                  | _ -> false
                )
              snapshot;
            send_to_manager (Search_done (!cur_ver, snapshot))
          )
      )
  in
  let process_filter_req stop_signal ~commit (s : string) =
    match Filter_exp.parse s with
    | Some filter_exp -> (
        send_to_manager Filtering;
        let state =
          get_cur_snapshot ()
          |> Session.Snapshot.state_exn
          |> Session.State.update_filter_exp
            pool
            stop_signal
            s
            filter_exp
        in
        match state with
        | None -> (
            send_to_manager Filtering_cancelled
          )
        | Some state -> (
            let command = Some (`Filter s) in
            let snapshot =
              Session.Snapshot.make
                ~committed:commit
                ~last_command:command
                state
            in
            add_snapshot
              ~overwrite_if_last_snapshot_satisfies:(fun snapshot ->
                  match Session.Snapshot.last_command snapshot with
                  | Some (`Filter s') -> (
                      not (Session.Snapshot.committed snapshot)
                      ||
                      s' = s
                    )
                  | _ -> false
                )
              snapshot;
            send_to_manager (Filtering_done (!cur_ver, snapshot))
          )
      )
    | None -> (
        send_to_manager Filter_parse_error
      )
  in
  let process_path_fuzzy_rank_req stop_signal ~commit (s : string) =
    match Search_exp.parse s with
    | None -> ()
    | Some exp -> (
        let state =
          get_cur_snapshot ()
          |> Session.Snapshot.state_exn
          |> Session.State.update_path_fuzzy_ranking
            stop_signal
            exp
        in
        match state with
        | None -> (
          )
        | Some state -> (
            let command = Some (`Path_fuzzy_rank (s, None)) in
            let snapshot =
              Session.Snapshot.make
                ~committed:commit
                ~last_command:command
                state
            in
            add_snapshot
              ~overwrite_if_last_snapshot_satisfies:(fun snapshot ->
                  match Session.Snapshot.last_command snapshot with
                  | Some (`Path_fuzzy_rank (s', _)) -> (
                      not (Session.Snapshot.committed snapshot)
                      ||
                      s' = s
                    )
                  | _ -> false
                )
              snapshot;
            send_to_manager (Path_fuzzy_rank_done (!cur_ver, snapshot, commit))
          )
      )
  in
  let ewma_ns = ref None in
  while true do
    Ping.wait worker_ping;
    (* Note that this is a best-effort implementation of trailing-edge
       debouncing, where the objective is workload reduction (worker is
       allowed to idle during noisy period) rather than strict request
       timing requirement (request is only processed at earliest after
       the debouncing period since arrival).

       Specifically, there is a narrow time-of-check time-of-use race
       condition here that would fail the request timing requirement
       strictly speaking, which may allow the worker to begin
       processing the newest request before the debounce period has
       ended.

       Suppose there are two requests (submit_*_req), r0, r1, with the following sequencing of events:
       - r0 arrives
       - worker wakes up
       - worker computes time_since_last_request_ns
       - worker begins cycle as time_since_last_request_ns >= debounce_interval_ns
       - r1 arrives, and overwrites r0's request contents
       - worker begins reading request contents from cells

       So worker now begins processing request contents from r1, but
       there has not actually been enough time passed since arrival of
       r1 to satisfy the debounce interval for r1.
    *)
    let time_since_last_request_ns =
      Mtime.span
        (Atomic.get last_request_timestamp)
        (Mtime_clock.now ())
      |> Mtime.Span.to_uint64_ns
    in
    let debounce_interval_ns =
      if
        time_since_last_request_ns
        >
        Params.session_manager_request_debounce_reset_interval_ns
      then (
        ewma_ns := None;
        Params.session_manager_request_min_debounce_interval_ns
      ) else (
        let ewma_ns' =
          match !ewma_ns with
          | None -> time_since_last_request_ns
          | Some old_ewma_ns -> (
              Int64.div
                (Int64.add
                   (Int64.mul 8L time_since_last_request_ns)
                   (Int64.mul 2L old_ewma_ns))
                10L
            )
        in
        ewma_ns := Some ewma_ns';
        let use_adaptive_debouncing =
          Atomic.get UI_base.Vars.ewma_rendering_time_ns
          >
          Params.ui_rendering_lag_threshold_ns
        in
        if use_adaptive_debouncing then (
          Int64.max
            Params.session_manager_request_min_debounce_interval_ns
            (Int64.div
               (Int64.mul 12L ewma_ns')
               10L)
        ) else (
          Params.session_manager_request_min_debounce_interval_ns
        )
      )
    in
    if
      time_since_last_request_ns
      <
      debounce_interval_ns
    then (
      let clock = Eio.Stdenv.mono_clock (UI_base.eio_env ()) in
      let sleep_duration_s =
        Int64.abs
          (Int64.sub time_since_last_request_ns debounce_interval_ns)
        |> Int64.add Params.session_manager_request_debounce_wait_buffer_ns
        |> Int64.to_float
        |> (fun x -> x /. 1_000_000_000.0)
      in
      Eio.Time.Mono.sleep clock sleep_duration_s;
      Ping.ping worker_ping
    ) else (
      lock_worker_state (fun () ->
          (match Lock_protected_cell.get filter_request with
           | None -> ()
           | Some (commit, s) -> (
               process_filter_req (Atomic.get stop_filter_signal) ~commit s
             )
          );
          (match Lock_protected_cell.get search_request with
           | None -> !cancelled_search_request
           | Some (commit, s) -> Some (commit, s)
          )
          |> Option.iter (fun (commit, s) ->
              process_search_req (Atomic.get stop_search_signal) ~commit s
            );
          Lock_protected_cell.get path_fuzzy_rank_request
          |> Option.iter (fun (commit, s) ->
              process_path_fuzzy_rank_req (Atomic.get stop_path_fuzzy_rank_signal) ~commit s
            );
        )
    )
  done

let submit_filter_req ~commit (s : string) =
  lock_as_requester (fun () ->
      stop_filter ();
      stop_search ();
      Lock_protected_cell.set filter_request (commit, s);
      Atomic.set last_request_timestamp (Mtime_clock.now ());
      Ping.ping worker_ping
    )

let submit_search_req ~commit (s : string) =
  lock_as_requester (fun () ->
      stop_search ();
      Lock_protected_cell.set search_request (commit, s);
      Atomic.set last_request_timestamp (Mtime_clock.now ());
      Ping.ping worker_ping
    )

let submit_path_fuzzy_rank_req ~commit (s : string) =
  lock_as_requester (fun () ->
      stop_path_fuzzy_rank ();
      Lock_protected_cell.set path_fuzzy_rank_request (commit, s);
      Atomic.set last_request_timestamp (Mtime_clock.now ());
      Ping.ping worker_ping
    )
