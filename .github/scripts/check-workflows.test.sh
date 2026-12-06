#!/usr/bin/env bash
# Static rules for the workflows in this repository. Run from the repository root.
#  1. No `${{ inputs.* }}`, `github.event.*` or `github.head_ref` inside a `run:` script: a value reaches the shell
#     only through `env:`.
#  2. Every actions/checkout sets `persist-credentials: false` (the deploy jobs hold an Azure token).
#  3. Every `terraform plan` or `terraform apply` waits for the state lock instead of failing at once, because ck-hub
#     and ck-infra deploy the same state from different repositories.
set -uo pipefail
failed=0

for f in .github/workflows/*.yml; do
  # Lines inside a run: block (the block is every following line indented deeper than the key).
  hits=$(awk '
    function indent(s) { match(s, /^ */); return RLENGTH }
    inrun && NF && indent($0) <= runindent { inrun = 0 }
    inrun && /\$\{\{[^}]*(inputs\.|github\.event\.|github\.head_ref)/ { print FILENAME ":" NR ": " $0 }
    /^[[:space:]]*(- )?run:/ {
      line = $0
      sub(/^[[:space:]]*- /, "  ", line)
      runindent = indent(line)
      if (line ~ /run:[[:space:]]*[|>]/) { inrun = 1 }
      else if (line ~ /\$\{\{[^}]*(inputs\.|github\.event\.|github\.head_ref)/) { print FILENAME ":" NR ": " $0 }
    }' "$f")
  if [ -n "$hits" ]; then echo "FAIL (1) untrusted expression in a run script:"; echo "$hits"; failed=1; fi

  # persist-credentials must appear within 8 lines after each checkout.
  while IFS=: read -r n _; do
    if ! grep -q "persist-credentials: false" <<< "$(sed -n "$((n + 1)),$((n + 8))p" "$f")"; then
      echo "FAIL (2) $f:$n checkout without persist-credentials: false"; failed=1
    fi
  done < <(grep -n "uses: actions/checkout@" "$f")

  while IFS=: read -r n line; do
    case "$line" in *"-lock-timeout="*) ;; *) echo "FAIL (3) $f:$n terraform plan/apply without -lock-timeout"; failed=1 ;; esac
  done < <(grep -nE "terraform (plan|apply)" "$f" | grep -v "^[0-9]*:[[:space:]]*#")
done

# 4. publish-download.yml checks the version it writes to the public latest.json.
# shellcheck disable=SC2016 # the pattern is literal text of the workflow
if ! grep -q '"\$VERSION" =~' .github/workflows/publish-download.yml; then
  echo "FAIL (4) publish-download.yml does not validate VERSION"; failed=1
fi

[ "$failed" = 0 ] && echo "check-workflows: ok"
exit "$failed"
