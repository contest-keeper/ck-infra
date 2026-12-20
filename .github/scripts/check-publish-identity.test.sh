#!/usr/bin/env bash
# shellcheck disable=SC2016 # the patterns are literal text of bootstrap.sh
# The publish workflow signs in with an upload-only identity when one exists. Run from the repository root.
set -uo pipefail
failed=0
fail() { echo "FAIL: $1"; failed=1; }
b=infra/azure/bootstrap.sh
w=.github/workflows/publish-download.yml

bash -n "$b" || fail "bootstrap.sh does not parse"
grep -q 'publish_app="ck-publish-' "$b" || fail "bootstrap.sh makes no ck-publish identity"
# Blob writes only in the downloads and $web containers. A role on the group would also reach the recordings.
grep -q -- '--role "Reader" --scope "$group_id"' "$b" || fail "the publish identity has no Reader on the group"
grep -qF "for target in 'downloads downloads' 'website \$web'; do" "$b" || fail "the publish identity does not write to exactly the downloads and \$web containers"
grep -qF "[?tags.component=='\$component'].id" "$b" || fail "the publish accounts are not found by their tag"
grep -q -- '--role "Storage Blob Data Contributor" --scope "${account_id}/blobServices/default/containers/${target#\* }"' "$b" || fail "the publish identity's blob role is not scoped to a container"
grep -qE -- '"Storage Blob Data Contributor".*"\$group_id"|for role in "Storage Blob Data Contributor" "Reader"' "$b" && fail "the publish identity gets Blob Data Contributor on the whole group"
# The group-wide grant of earlier runs is removed.
grep -q 'for old in $old_ids; do' "$b" || fail "the old group-wide blob grant is not removed"
# Only ck-forge calls publish-download.yml; no other repository may mint this identity.
grep -q '^publish_repos=("ck-forge")$' "$b" || fail "publish_repos is not just ck-forge"
# The workflow prefers the publish identity and falls back to the deploy one, so a setup without it keeps working.
grep -q "vars\[format('AZURE_PUBLISH_CLIENT_ID_{0}'" "$w" || fail "publish-download.yml does not prefer the publish identity"
grep -q "|| vars\[format('AZURE_CLIENT_ID_{0}'" "$w" || fail "publish-download.yml has no fallback to the deploy identity"

[ "$failed" = 0 ] && echo "check-publish-identity: ok"
exit "$failed"
