SRCFILES = lib/*.ml lib/*.mli bin/*.ml bin/*.mli profiling/*.ml tests/*.ml

OCPINDENT = ocp-indent \
	--inplace \
	$(SRCFILES)

.PHONY: all
all :
	python3 update-version-string.py
	dune build @all

.PHONY: podman-build
podman-build:
	podman build --format docker -t localhost/docfd -f containers/Containerfile.docfd .

.PHONY: podman-build-with-refresh
podman-build-with-refresh:
	podman build --format docker --pull=newer --no-cache -t localhost/docfd -f containers/Containerfile.docfd .

.PHONY: podman-build-demo-vhs
podman-build-demo-vhs:
	podman build --format docker -t localhost/docfd-demo-vhs -f containers/Containerfile.demo-vhs .

.PHONY: podman-build-demo-vhs-with-refresh
podman-build-demo-vhs-with-refresh:
	podman build --format docker --pull=newer --no-cache -t localhost/docfd-demo-vhs -f containers/Containerfile.demo-vhs .

.PHONY: lock
lock:
	opam lock .

.PHONY: opam-file
opam-file:
	dune build docfd.opam

.PHONY: release-build
release-build : opam-file
	python3 update-version-string.py
	dune build --release bin/docfd.exe
	mkdir -p release
	cp -f _build/default/bin/docfd.exe release/docfd
	chmod 755 release/docfd

.PHONY: release-static-build
release-static-build : opam-file
	python3 update-version-string.py
	OCAMLPARAM='_,ccopt=-static' dune build --release bin/docfd.exe
	mkdir -p release
	cp -f _build/default/bin/docfd.exe release/docfd
	chmod 755 release/docfd

.PHONY: release-static-build-arm
release-static-build-arm :
	python3 update-version-string.py
	OCAMLPARAM='_,ccopt=-static,fPIC' dune build --release bin/docfd.exe
	mkdir -p release
	cp -f _build/default/bin/docfd.exe release/docfd
	chmod 755 release/docfd

.PHONY: tests
tests :
	OCAMLRUNPARAM=b dune exec tests/main.exe --no-buffer --force
	dune build @file-collection-tests
	dune build @line-wrapping-tests
	dune build @misc-behavior-tests
	dune build @printing-tests
	dune build @match-type-tests
	dune build @open-with-tests
	dune build @non-interactive-mode-return-code-tests
	dune build @search-scope-narrowing-tests
	dune build @script-tests
	dune build @config-tests

.PHONY: demo-vhs
demo-vhs :
	for file in demo-vhs-tapes/*; do ./demo-vhs.sh $$file; done
	rm dummy.gif

.PHONY: profile
profile :
	OCAMLPARAM='_,ccopt=-static' dune build --release profiling/main.exe

.PHONY: format
format :
	$(OCPINDENT)

.PHONY : clean
clean:
	dune clean

.PHONY: perf-record
perf-record :
	dune build @all
	perf record -F 99 --call-graph dwarf,16384 ./_build/default/bin/docfd.exe

.PHONY: perf-report
perf-report :
	perf script report flamegraph
