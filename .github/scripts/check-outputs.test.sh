#!/usr/bin/env bash
# Every Terraform output must be read by a workflow or named in the docs. An output nobody reads is surface to keep
# right for nothing. Run from the repository root.
set -uo pipefail
# Read by another repository (ck-os, CK_IMAGE_PUBLISH_CLIENT_ID), so this repository never names it.
allowed=" image_publisher_client_id "
failed=0
for f in infra/*/outputs.tf; do
  while read -r name; do
    case "$allowed" in *" $name "*) continue ;; esac
    if ! grep -rqw "$name" .github docs README.md; then
      echo "FAIL: output $name in $f is read by no workflow and not in the docs"; failed=1
    fi
  done < <(grep -oE '^output "[a-z_]+"' "$f" | cut -d'"' -f2)
done
[ "$failed" = 0 ] && echo "check-outputs: ok"
exit "$failed"
