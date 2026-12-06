#!/usr/bin/env bash
# Static checks of infra/azure/bootstrap.sh (it cannot run without an Azure subscription). Run from the repository root.
set -uo pipefail
f=infra/azure/bootstrap.sh
failed=0
fail() { echo "FAIL: $1"; failed=1; }

bash -n "$f" || fail "bootstrap.sh does not parse"
# The state group is locked, so the identity that deploys (a Contributor) cannot delete it with the state.
grep -q 'az lock create --name keep-state --lock-type CanNotDelete --resource-group "\$state_group"' "$f" || fail "the state group is not locked"
# The budget needs this provider and the deploy identity cannot register providers.
grep -qE 'Microsoft\.Consumption' "$f" || fail "Microsoft.Consumption is not registered"
# Names made from only 100 random bytes came out shorter than 10 characters about one run in nine.
grep -q 'head -c 100 /dev/urandom' "$f" && fail "the state account name is made from too few random bytes"
# A name of 10 characters must come out of the recipe.
name=$(head -c 2000 /dev/urandom | tr -dc 'a-z0-9' | head -c 10)
[ "${#name}" = 10 ] || fail "the random recipe gave '${name}'"

[ "$failed" = 0 ] && echo "check-bootstrap: ok"
exit "$failed"
