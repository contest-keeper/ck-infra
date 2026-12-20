#!/usr/bin/env bash
# shellcheck disable=SC2016 # the patterns are literal text of bootstrap.sh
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
# The name recipe is taken from the script itself and must give 10 characters after the prefix.
recipe=$(grep -o 'ckhubtf$(.*)' "$f" | head -1 | sed 's/^ckhubtf//')
[ -n "$recipe" ] || fail "the name recipe was not found in bootstrap.sh"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  name=$(bash -c "echo $recipe")
  [ "${#name}" = 10 ] || { fail "the recipe in bootstrap.sh gave '${name}' (${#name} characters)"; break; }
done
# An early exit puts the lock back (the clean-up may have taken it off).
grep -q '^trap lock_state EXIT' "$f" || fail "no exit trap restores the state lock"
# The lock is made after the clean-up of the old state role, and the clean-up takes it off first.
lock_line=$(grep -n '^lock_state$' "$f" | head -1 | cut -d: -f1)
clean_line=$(grep -n 'az role assignment delete --ids "$old"' "$f" | tail -1 | cut -d: -f1)
[ "$lock_line" -gt "$clean_line" ] || fail "the lock is made before the old state role clean-up"
grep -q 'az lock delete --name keep-state' "$f" || fail "the clean-up does not take the lock off first"

# Terraform gives the Hub Crypto User on org-data-kek and the deployer Crypto Officer to make it (secrets.tf, main.tf).
# The deploy identity may hand out only the roles listed in bootstrap.sh: a missing one stops the apply.
for role in "Key Vault Crypto Officer" "Key Vault Crypto User"; do
  grep -q "\"$role\"" "$f" || fail "bootstrap.sh does not let the deploy identity hand out $role"
done

# Versioning and soft delete were set only on a new state account, so develop's older one had neither.
grep -qE '^az storage account blob-service-properties update' "$f" || fail "versioning is not set on an existing state account"
grep -q -- '--enable-delete-retention true' "$f" || fail "the state account keeps no deleted blobs"
# Terraform cannot lock (the deploy identity is a Contributor), so bootstrap.sh locks production's data stores.
grep -q 'az lock create --name keep-data --lock-type CanNotDelete --resource "\$id"' "$f" || fail "production's data stores are not locked"
# A failed listing must stop the run, not lock nothing.
grep -q 'data_ids=$(az resource list' "$f" || fail "the data stores are listed inside the for loop"

[ "$failed" = 0 ] && echo "check-bootstrap: ok"
exit "$failed"
