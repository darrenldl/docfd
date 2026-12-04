Error case tests:
  $ docfd --cache-dir . --index-only --open-with pdf:term='okular {path}'
  docfd: failed to parse pdf:term=okular {path}, invalid launch mode
  [124]
  $ docfd --cache-dir . --index-only --open-with pdf='okular {path}'
  docfd: failed to parse pdf=okular {path}, expected char :
  [124]
  $ docfd --cache-dir . --index-only --open-with pdfterminal='okular {path}'
  docfd: failed to parse pdfterminal=okular {path}, expected char :
  [124]
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular {path'
  docfd: failed to parse pdf:terminal=okular {path, expected char }
  [124]
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular {abc}'
  docfd: failed to parse pdf:terminal=okular {abc}, invalid placeholder
  [124]

PDF parsing test, terminal launch mode:
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular {page_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular {line_num}'
  docfd: failed to parse pdf:terminal=okular {line_num}, line_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with pdf:terminal='okular {search_word}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h

PDF parsing test, detached launch mode:
  $ docfd --cache-dir . --index-only --open-with pdf:detached='okular {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with pdf:detached='okular {page_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with pdf:detached='okular {line_num}'
  docfd: failed to parse pdf:detached=okular {line_num}, line_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with pdf:detached='okular {search_word}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h

Pandoc supported extensions parsing test, terminal launch mode:
  $ docfd --cache-dir . --index-only --open-with odt:terminal='xdg-open {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with odt:terminal='xdg-open {page_num}'
  docfd: failed to parse odt:terminal=xdg-open {page_num}, page_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with odt:terminal='xdg-open {line_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with odt:terminal='xdg-open {search_word}'
  docfd: failed to parse odt:terminal=xdg-open {search_word}, search_word not available
  [124]

Pandoc supported extensions parsing test, detached launch mode:
  $ docfd --cache-dir . --index-only --open-with odt:detached='xdg-open {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with odt:detached='xdg-open {page_num}'
  docfd: failed to parse odt:detached=xdg-open {page_num}, page_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with odt:detached='xdg-open {line_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with odt:detached='xdg-open {search_word}'
  docfd: failed to parse odt:detached=xdg-open {search_word}, search_word not available
  [124]

Text parsing test, terminal launch mode:
  $ docfd --cache-dir . --index-only --open-with txt:terminal='nano {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with txt:terminal='nano {page_num}'
  docfd: failed to parse txt:terminal=nano {page_num}, page_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with txt:terminal='nano {line_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with txt:terminal='nano {search_word}'
  docfd: failed to parse txt:terminal=nano {search_word}, search_word not available
  [124]

Text parsing test, detached launch mode:
  $ docfd --cache-dir . --index-only --open-with txt:detached='nano {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with txt:detached='nano {page_num}'
  docfd: failed to parse txt:detached=nano {page_num}, page_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with txt:detached='nano {line_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with txt:detached='nano {search_word}'
  docfd: failed to parse txt:detached=nano {search_word}, search_word not available
  [124]

Unrecognized extensions parsing test, terminal launch mode:
  $ docfd --cache-dir . --index-only --open-with abc:terminal='nano {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with abc:terminal='nano {page_num}'
  docfd: failed to parse abc:terminal=nano {page_num}, page_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with abc:terminal='nano {line_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with abc:terminal='nano {search_word}'
  docfd: failed to parse abc:terminal=nano {search_word}, search_word not available
  [124]

Unrecognized extensions parsing test, detached launch mode:
  $ docfd --cache-dir . --index-only --open-with abc:detached='nano {path}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with abc:detached='nano {page_num}'
  docfd: failed to parse abc:detached=nano {page_num}, page_num not available
  [124]
  $ docfd --cache-dir . --index-only --open-with abc:detached='nano {line_num}'
  Initializing in-memory index
  [?25lScanning ⠋Scanning ✔️
  [?25h
  $ docfd --cache-dir . --index-only --open-with abc:detached='nano {search_word}'
  docfd: failed to parse abc:detached=nano {search_word}, search_word not available
  [124]
