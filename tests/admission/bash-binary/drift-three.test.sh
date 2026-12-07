#!/usr/bin/env sh
# The Go admission-bash binary and bin/admission-bash.sh cannot drift (D6): part 3 of 5 of drift.test.sh's payload comparison,
# split for CI time (harbor#1706). The corpus, the comparison and its one named exception: fixture.sh and drift.test.sh.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/admission/bash-binary/fixture.sh"   # the binary, the corpus, fire/same/worker, drift_compare
drift_compare 3 5
t_done
