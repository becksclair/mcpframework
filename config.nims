#!/usr/bin/env -S nim e --hints:off --verbosity:0

# build or run with ORC
# nimble build --mm:orc
# nimble run   --mm:orc

# NimScript config
switch("mm", "orc")
