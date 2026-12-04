#!/usr/bin/env bash

podman run -it \
  -v ~/docfd:/home/docfd \
  --workdir /home/docfd \
  --env VISUAL=nano \
  --cap-add=PERFMON \
  --cap-add=SYSLOG \
  --rm \
  localhost/docfd \
  /bin/bash --login
