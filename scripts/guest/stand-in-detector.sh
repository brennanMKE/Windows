#!/bin/bash
# TEMPORARY stand-in for the prompt detector, until 0021 adds a real one.
#
# It calls every UserNotificationCenter window a prompt. It cannot tell the kind
# or the asking program, and says so with an empty "checks" list, so that
# scenarios do not compare them. A real detector leaves "checks" out.

windows --json --bundle-id com.apple.UserNotificationCenter | jq '{
    detector: "stand-in",
    checks: [],
    prompts: map({ kind: null, program: null, owner: .bundleID, windowID })
}'
