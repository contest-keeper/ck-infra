#!/usr/bin/env bash
# Every Terraform output must be read by a workflow or named in the docs. An output nobody reads is surface to keep
# right for nothing. Run from the repository root. Outputs are looked for in every .tf file of both stacks, and the
# references only in workflows and docs (not in this checker, which would name anything it declares).
set -uo pipefail
# Read by another repository (ck-os, CK_IMAGE_PUBLISH_CLIENT_ID), so this repository never names it.
allowed=" image_publisher_client_id "

# unreferenced <root>: prints outputs declared under root/infra that nothing under root/.github/workflows, root/docs or
# root/README.md names. Returns 2 when there is nothing to scan (the check must not pass on an empty scan).
unreferenced() {
  local root="$1" tf found=0 name
  for tf in "$root"/infra/*/*.tf; do
    [ -f "$tf" ] || continue
    while read -r name; do
      found=1
      case "$allowed" in *" $name "*) continue ;; esac
      grep -rqw "$name" "$root/.github/workflows" "$root/docs" "$root/README.md" 2> /dev/null || echo "output $name in $tf"
    done < <(grep -oE '^output "[a-z_]+"' "$tf" | cut -d'"' -f2)
  done
  [ "$found" = 1 ] || return 2
}

failed=0
out=$(unreferenced .); rc=$?
if [ "$rc" = 2 ]; then echo "FAIL: no output found: the scan is empty"; failed=1; fi
if [ -n "$out" ]; then echo "FAIL: read by no workflow and not in the docs:"; echo "$out"; failed=1; fi

# Self-test: an unused output outside outputs.tf, and one that only the checker names, must both be caught.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/infra/azure" "$tmp/.github/workflows" "$tmp/.github/scripts" "$tmp/docs"
printf 'output "used_one" {\n  value = 1\n}\n' > "$tmp/infra/azure/outputs.tf"
printf 'output "unused_elsewhere" {\n  value = 1\n}\noutput "failed" {\n  value = 1\n}\n' > "$tmp/infra/azure/main.tf"
echo 'uses used_one' > "$tmp/.github/workflows/w.yml"
echo 'failed=0' > "$tmp/.github/scripts/x.test.sh"
echo '# docs' > "$tmp/README.md"
out=$(unreferenced "$tmp")
grep -q "unused_elsewhere" <<< "$out" || { echo "FAIL (self-test): an unused output outside outputs.tf was not caught"; failed=1; }
grep -q "output failed" <<< "$out" || { echo "FAIL (self-test): an output named only in a script was not caught"; failed=1; }
grep -q "used_one" <<< "$out" && { echo "FAIL (self-test): a read output was reported"; failed=1; }
unreferenced "$tmp/empty" > /dev/null; [ "$?" = 2 ] || { echo "FAIL (self-test): an empty scan passed"; failed=1; }

[ "$failed" = 0 ] && echo "check-outputs: ok"
exit "$failed"
