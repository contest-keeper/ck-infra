#!/usr/bin/env bash
# Every role that Terraform assigns must be in the list of roles the deploy identity may hand out, which
# infra/azure/bootstrap.sh builds (its RBAC Administrator role is limited to that list by a condition). A role that is
# missing makes the apply fail with a 403 on the role assignment, and only a person with Azure rights can fix that, by
# running bootstrap.sh again. So a PR that adds a role must change bootstrap.sh too, and the change is merged only
# together with that run (the PR gets the label needs-bootstrap, see pr.yml).
# Usage: check-bootstrap-roles.sh [terraform dir] [bootstrap.sh]. Run from the repository root.
set -uo pipefail
tf="${1:-infra/azure}"
bootstrap="${2:-infra/azure/bootstrap.sh}"

# The quoted names of the `for role in ...; do` loop, which may span several lines.
listed=$(awk '/^for role in/ { on = 1 } on { print } on && /; do[[:space:]]*$/ { exit }' "$bootstrap" | grep -oE '"[^"]+"' | tr -d '"')
if [ -z "$listed" ]; then
  echo "FAIL: found no role list in $bootstrap (the check is broken)" >&2; exit 1
fi
used=$(grep -hE '^[[:space:]]*role_definition_name[[:space:]]*=' "$tf"/*.tf | grep -oE '"[^"]+"' | tr -d '"' | sort -u)
if [ -z "$used" ]; then
  echo "FAIL: found no role assignment in $tf (the check is broken)" >&2; exit 1
fi

failed=0
# A role given by a variable or a local cannot be read here, and would be skipped without a word: refuse it.
all_lines=$(cat "$tf"/*.tf | grep -cE '^[[:space:]]*role_definition_name[[:space:]]*=')
literal_lines=$(cat "$tf"/*.tf | grep -cE '^[[:space:]]*role_definition_name[[:space:]]*=[[:space:]]*"[^"]+"[[:space:]]*$')
if [ "$all_lines" != "$literal_lines" ]; then
  echo "FAIL: a role_definition_name in $tf is not a plain quoted name: this check cannot read it. Write the name out." >&2
  failed=1
fi
while IFS= read -r role; do
  if ! grep -qxF "$role" <<< "$listed"; then
    echo "FAIL: Terraform assigns the role \"$role\", which is not in the assignable roles of $bootstrap." >&2
    echo "      Add it to the 'for role in' list there. This PR then needs a bootstrap run before it is merged (label needs-bootstrap)." >&2
    failed=1
  fi
done <<< "$used"
[ "$failed" = 0 ] && echo "check-bootstrap-roles: ok"
exit "$failed"
