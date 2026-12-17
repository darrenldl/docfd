include Docfd_lib.Params'

let config_path : string option ref = ref None

module Config_file_tokens = struct
  let config_dir = "<CONFIG_DIR>"

  let home = "<HOME>"
end

let debug_output : out_channel option ref = ref None

let scan_hidden = ref false

let default_max_file_tree_scan_depth = 100

let max_file_tree_scan_depth = ref default_max_file_tree_scan_depth

let preview_line_count = 5

let preview_title_max_height = 2

let default_tokens_per_search_scope_level = 100

let tokens_per_search_scope_level = ref default_tokens_per_search_scope_level

let docfd_config_ext = ".docfd-config"

let docfd_script_ext = ".docfd-script"

let pandoc_supported_exts =
  [ ".epub"
  ; ".odt"
  ; ".docx"
  ; ".fb2"
  ; ".ipynb"
  ; ".html"
  ; ".htm"
  ]

let common_text_file_exts =
  String_set.of_list
    [ ".txt"
    ; ".md"
    ; ".markdown"
    ; ".rst"
    ; ".adoc"
    ; ".org"
    ; ".json"
    ; ".yaml"
    ; ".yml"
    ; ".toml"
    ; ".xml"
    ; ".csv"
    ; ".tsv"
    ; ".conf"
    ; ".cfg"
    ; ".ini"
    ; ".env"
    ; ".log"
    ]

let common_code_file_exts =
  String_set.of_list
    [ ".sh"
    ; ".bash"
    ; ".zsh"
    ; ".fish"
    ; ".ksh"
    ; ".csh"
    ; ".tcsh"
    ; ".ps1"
    ; ".psm1"
    ; ".psd1"
    ; ".cmd"
    ; ".bat"
    ; ".py"
    ; ".pyi"
    ; ".pyw"
    ; ".ipynb"
    ; ".pxd"
    ; ".pxi"
    ; ".js"
    ; ".mjs"
    ; ".cjs"
    ; ".jsx"
    ; ".ts"
    ; ".tsx"
    ; ".vite"
    ; ".webpack"
    ; ".html"
    ; ".htm"
    ; ".xhtml"
    ; ".css"
    ; ".scss"
    ; ".sass"
    ; ".less"
    ; ".vue"
    ; ".svelte"
    ; ".svg"
    ; ".c"
    ; ".h"
    ; ".i"
    ; ".cpp"
    ; ".cc"
    ; ".cxx"
    ; ".hpp"
    ; ".hh"
    ; ".hxx"
    ; ".m"
    ; ".mm"
    ; ".java"
    ; ".kt"
    ; ".kts"
    ; ".scala"
    ; ".groovy"
    ; ".clj"
    ; ".cljs"
    ; ".cljc"
    ; ".edn"
    ; ".go"
    ; ".rs"
    ; ".zig"
    ; ".nim"
    ; ".nims"
    ; ".hs"
    ; ".lhs"
    ; ".ml"
    ; ".mli"
    ; ".re"
    ; ".rei"
    ; ".elm"
    ; ".idr"
    ; ".agda"
    ; ".lua"
    ; ".pl"
    ; ".pm"
    ; ".rb"
    ; ".tcl"
    ; ".raku"
    ; ".jl"
    ; ".r"
    ; ".cs"
    ; ".csx"
    ; ".fs"
    ; ".fsi"
    ; ".fsx"
    ; ".vb"
    ; ".asm"
    ; ".s"
    ; ".S"
    ; ".ll"
    ; ".bc"
    ; ".wat"
    ; ".wasm"
    ; ".swift"
    ; ".storyboard"
    ; ".xib"
    ; ".json"
    ; ".jsonc"
    ; ".json5"
    ; ".yaml"
    ; ".yml"
    ; ".toml"
    ; ".xml"
    ; ".ini"
    ; ".cfg"
    ; ".conf"
    ; ".env"
    ; ".properties"
    ; ".sql"
    ; ".psql"
    ; ".cql"
    ; ".gql"
    ; ".graphql"
    ; ".mk"
    ; ".make"
    ; ".cmake"
    ; ".gradle"
    ; ".gradle.kts"
    ; ".bazel"
    ; ".bzl"
    ; ".ninja"
    ; ".build"
    ; ".Dockerfile"
    ; ".dockerignore"
    ; ".compose"
    ; ".compose.yml"
    ; ".tf"
    ; ".tfvars"
    ; ".hcl"
    ; ".ansible"
    ; ".playbook"
    ; ".md"
    ; ".markdown"
    ; ".rst"
    ; ".adoc"
    ; ".org"
    ; ".tex"
    ; ".vim"
    ; ".vimrc"
    ; ".emacs"
    ; ".editorconfig"
    ; ".awk"
    ; ".sed"
    ; ".pug"
    ; ".jade"
    ; ".haml"
    ; ".qs"
    ; ".kql"
    ]

let default_recognized_exts =
  ([ "txt"; "md"; "pdf" ]
   @
   pandoc_supported_exts
  )
  |> List.map String_utils.remove_leading_dots
  |> String.concat ","

let default_recognized_single_line_exts =
  [ "log"; "csv"; "tsv" ]
  |> List.map String_utils.remove_leading_dots
  |> String.concat ","

let default_search_mode : Search_mode.t ref = ref `Multiline

let default_sort_by_arg = "score,desc"

let default_sort_by_no_score_arg = "path,asc"

let index_file_ext = ".index"

let db_file_name = "index.db"

let hash_chunk_size = 4096

let text_editor = ref ""

let default_samples_per_document = 5

let samples_per_document = ref default_samples_per_document

type style_mode = [ `Never | `Always | `Auto ]

let default_search_result_print_text_width = 80

let search_result_print_text_width = ref default_search_result_print_text_width

let default_search_result_print_snippet_min_size = 10

let search_result_print_snippet_min_size = ref default_search_result_print_snippet_min_size

let default_search_result_print_snippet_max_additional_lines_each_direction = 2

let search_result_print_snippet_max_additional_lines_each_direction =
  ref default_search_result_print_snippet_max_additional_lines_each_direction

let default_cache_limit = 10_000

let cache_limit = ref default_cache_limit

let cache_dir : string option ref = ref None

let data_dir : string option ref = ref None

let os_typ : [ `Darwin | `Linux ] =
  let s = CCUnix.call_stdout "uname"
    |> String.trim
    |> String.lowercase_ascii
  in
  match s with
  | "darwin" -> `Darwin
  | _ -> `Linux

let home_dir =
  match Sys.getenv_opt "HOME" with
  | None -> (
      Misc_utils.exit_with_error_msg "environment variable HOME is not set";
    )
  | Some home -> Misc_utils.normalize_path_to_absolute home

let xdg_data_home =
  match os_typ with
  | `Linux -> (
      match Sys.getenv_opt "XDG_DATA_HOME" with
      | None -> Filename.concat home_dir ".local/share"
      | Some x -> x
    )
  | `Darwin -> (
      Filename.concat home_dir
        (Filename.concat "Library" "Application Support")
    )

let xdg_config_home =
  match os_typ with
  | `Linux -> (
      match Sys.getenv_opt "XDG_CONFIG_HOME" with
      | None -> Filename.concat home_dir ".config"
      | Some x -> x
    )
  | `Darwin -> (
      Filename.concat home_dir
        (Filename.concat "Library" "Application Support")
    )

let xdg_cache_home =
  match os_typ with
  | `Linux -> (
      match Sys.getenv_opt "XDG_CACHE_HOME" with
      | None -> Filename.concat home_dir ".cache"
      | Some x -> x
    )
  | `Darwin -> (
      Filename.concat home_dir
        (Filename.concat "Library" "Caches")
    )

let default_data_dir = Filename.concat xdg_data_home "docfd"

let default_cache_dir = Filename.concat xdg_cache_home "docfd"

let default_config_dir = Filename.concat xdg_config_home "docfd"

let default_config_path = Filename.concat default_config_dir "config"

let script_dir () =
  Filename.concat
    (Option.get !data_dir)
    "scripts"

let tz : Timedesc.Time_zone.t =
  Option.value ~default:Timedesc.Time_zone.utc
    (Timedesc.Time_zone.local ())

let last_scan_format_string =
  "{year}-{mon:0X}-{day:0X} {hour:0X}:{min:0X}:{sec:0X}"
  ^
  (match Timedesc.Time_zone.local () with
   | None -> "Z"
   | Some _ -> "")

let last_modified_format_string =
  "{year}-{mon:0X}-{day:0X} {hour:0X}:{min:0X}"
  ^
  (match Timedesc.Time_zone.local () with
   | None -> "Z"
   | Some _ -> "")

let blink_on_duration : Mtime.span = Mtime.Span.(140 * ms)

let session_manager_request_min_debounce_interval_ns =
  Mtime.Span.(10 * ms)
  |> Mtime.Span.to_uint64_ns

let session_manager_request_debounce_reset_interval_ns =
  Mtime.Span.(1000 * ms)
  |> Mtime.Span.to_uint64_ns

let session_manager_request_debounce_wait_buffer_ns =
  Mtime.Span.(5 * ms)
  |> Mtime.Span.to_uint64_ns

let adaptive_input_debouncing_cooldown_span =
  Mtime.Span.(5 * s)

let nottui_step_timeout_ms = 50

let nottui_step_timeout_float_s =
  Int.to_float nottui_step_timeout_ms /. 1000.0

let ui_rendering_lag_threshold_ns =
  let x =
    Mtime.Span.(nottui_step_timeout_ms * ms)
    |> Mtime.Span.to_uint64_ns
  in
  Int64.div
    (Int64.mul x 12L)
    10L

let clipboard_copy_cmd_and_args =
  match os_typ with
  | `Darwin -> Some ("pbcopy", [||])
  | `Linux -> (
      if Proc_utils.command_exists "clip.exe" then (
        Some ("clip.exe", [||])
      ) else (
        match Sys.getenv_opt "XDG_SESSION_TYPE" with
        | None -> None
        | Some s -> (
            match String.lowercase_ascii s with
            | "x11" -> Some ("xclip", [| "-sel"; "clip" |])
            | "wayland" -> Some ("wl-copy", [|"-n"|])
            | _ -> None
          )
      )
    )

let clipboard_paste_cmd_and_args =
  match os_typ with
  | `Darwin -> Some ("pbpaste", [||])
  | `Linux -> (
      match Sys.getenv_opt "XDG_SESSION_TYPE" with
      | None -> None
      | Some s -> (
          match String.lowercase_ascii s with
          | "x11" -> Some ("xclip", [| "-sel"; "clip"; "-o" |])
          | "wayland" -> Some ("wl-paste", [|"-n"|])
          | _ -> None
        )
    )
