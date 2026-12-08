#!/usr/bin/env bash
# Runs check-bootstrap-roles.sh on the repository and on a copy with a role added that bootstrap.sh does not list.
# Run from the repository root.
set -uo pipefail
script=.github/scripts/check-bootstrap-roles.sh
failed=0

bash "$script" > /dev/null 2>&1 || { echo "FAIL: the repository's roles are not all in bootstrap.sh"; failed=1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp infra/azure/*.tf "$tmp"/
printf 'resource "azurerm_role_assignment" "x" {\n  role_definition_name = "Owner"\n}\n' > "$tmp/zz_extra.tf"
if bash "$script" "$tmp" infra/azure/bootstrap.sh > /dev/null 2>&1; then
  echo "FAIL: an unlisted role (Owner) was not caught"; failed=1
fi
# A role given by a local is not readable, so it must fail too.
printf 'resource "azurerm_role_assignment" "y" {
  role_definition_name = local.extra_role
}
' > "$tmp/zz_extra.tf"
if bash "$script" "$tmp" infra/azure/bootstrap.sh > /dev/null 2>&1; then
  echo "FAIL: a role given by a local was skipped"; failed=1
fi
rm "$tmp/zz_extra.tf"
# A bootstrap.sh without the list must fail, not pass.
printf '#!/usr/bin/env bash\n' > "$tmp/bootstrap.sh"
if bash "$script" infra/azure "$tmp/bootstrap.sh" > /dev/null 2>&1; then
  echo "FAIL: a missing role list passed"; failed=1
fi

[ "$failed" = 0 ] && echo "check-bootstrap-roles test: all cases passed"
exit "$failed"
