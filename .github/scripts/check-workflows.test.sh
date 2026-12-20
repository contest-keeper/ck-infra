#!/usr/bin/env bash
# shellcheck disable=SC2016 # the patterns and fixtures are literal workflow text
# Static rules for the workflows in this repository. Run from the repository root; the rules are also run against
# small bad workflows (the self-test at the end) so a rule that stops catching its case fails here.
#  1. No `${{ inputs.* }}`, `github.event.*` or `github.head_ref` inside a `run:` script: a value reaches the shell
#     only through `env:`.
#  2. Every actions/checkout sets `persist-credentials: false` (the deploy jobs hold an Azure token).
#  3. Every `terraform plan` or `terraform apply` waits for the state lock instead of failing at once, because ck-hub
#     and ck-infra deploy the same state from different repositories.
#  4. publish-download.yml guards the version it writes to the public latest.json (behaviour tested below).
#  5. deploy-website.yml applies the plan it summarised, never a fresh `-auto-approve` one.
#  6. Every job that runs on a runner sets `timeout-minutes`: a hung deploy otherwise holds its environment's
#     concurrency group (and the state lock) for GitHub's default of 6 hours.
set -uo pipefail

# Rule 1 on one file.
untrusted_in_run() {
  awk '
    function indent(s) { match(s, /^ */); return RLENGTH }
    function has_untrusted(s,    rest, end, expr) {
      while (match(s, /\$\{\{/)) {
        rest = substr(s, RSTART + 3)
        end = index(rest, "}}")
        if (end == 0) { expr = rest; s = "" }
        else { expr = substr(rest, 1, end - 1); s = substr(rest, end + 2) }
        if (expr ~ /(inputs\.|inputs\[|github\.event\.|github\.event\[|github\.head_ref|github\[.(event|head_ref).\])/) return 1
      }
      return 0
    }
    inrun && NF && indent($0) <= runindent { inrun = 0 }
    inrun && has_untrusted($0) { print FILENAME ":" NR ": " $0 }
    /^[[:space:]]*(- )?run:/ {
      runindent = indent($0)
      if ($0 ~ /^[[:space:]]*- run:/) runindent += 2
      if ($0 ~ /run:[[:space:]]*[|>]/) { inrun = 1 }
      else if (has_untrusted($0)) { print FILENAME ":" NR ": " $0 }
    }' "$1"
}

# Rule 2 on one file: a checkout is protected only by a setting inside its own step.
unprotected_checkouts() {
  awk '
    function flush() { if (open && !ok) print FILENAME ":" line ": checkout without persist-credentials: false"; open = 0 }
    BEGIN { sq_ch = sprintf("%c", 39) }
    {
      s = $0
      sub(/(^|[[:space:]])#.*/, "", s)
    }
    s ~ /^[[:space:]]*- / { flush() }
    s ~ ("uses:[[:space:]]*[" sq_ch "\"]?actions/checkout@") { open = 1; ok = 0; line = NR }
    open && s ~ /persist-credentials:[[:space:]]*false/ { ok = 1 }
    END { flush() }' "$1"
}

# Rule 3 on one file: logical lines (a trailing backslash joins the next line), comments left out.
terraform_without_lock_timeout() {
  awk '
    function check_cmd(c) {
      if (c ~ /terraform[[:space:]]+(plan|apply)/ && c !~ /(^|[[:space:]])-lock-timeout(=|[[:space:]]|$)/) {
        print c
      }
    }
    BEGIN {
      bs = sprintf("%c", 92)
      sq_ch = sprintf("%c", 39)
      sq = 0; dq = 0; ansi_sq = 0; cmd = ""
    }
    {
      esc = 0; prev = " "; n = length($0)
      for (i = 1; i <= n; i++) {
        ch = substr($0, i, 1)
        if (esc) { cmd = cmd ch; esc = 0; prev = ch; continue }
        if (ansi_sq) {
          if (ch == bs) { esc = 1; cmd = cmd ch; prev = ch; continue }
          if (ch == sq_ch) ansi_sq = 0
          cmd = cmd ch; prev = ch; continue
        }
        if (sq) {
          if (ch == sq_ch) sq = 0
          cmd = cmd ch; prev = ch; continue
        }
        if (dq) {
          if (ch == bs) { esc = 1; cmd = cmd ch; prev = ch; continue }
          if (ch == "\"") dq = 0
          cmd = cmd ch; prev = ch; continue
        }
        if (ch == bs) { esc = 1; cmd = cmd ch; prev = ch; continue }
        if (ch == "$" && i < n && substr($0, i + 1, 1) == sq_ch) {
          ansi_sq = 1; cmd = cmd "$" sq_ch; i++; prev = sq_ch; continue
        }
        if (ch == sq_ch) { sq = 1; cmd = cmd ch; prev = ch; continue }
        if (ch == "\"") { dq = 1; cmd = cmd ch; prev = ch; continue }
        if (ch == "#" && prev ~ /[[:space:];|&]/) break
        if (ch == ";" || ch == "|" || ch == "&") {
          check_cmd(cmd)
          cmd = ""
          nx = (i < n) ? substr($0, i + 1, 1) : ""
          if ((ch == "&" || ch == "|") && nx == ch) i++
          prev = " "
          continue
        }
        cmd = cmd ch
        prev = ch
      }
      if (esc) {
        cmd = substr(cmd, 1, length(cmd) - 1) " "
        next
      }
      check_cmd(cmd)
      cmd = ""; sq = 0; dq = 0; ansi_sq = 0
    }
    END {
      if (cmd != "") check_cmd(cmd)
    }' "$1"
}

# Rule 6 on one file: a job is a two-space key under `jobs:`; a reusable workflow call has no runs-on and is skipped.
job_without_timeout() {
  awk '
    function flush() { if (job != "" && runs && !timeout) print FILENAME ": job " job " has no timeout-minutes"; job = "" }
    /^jobs:/ { injobs = 1; next }
    /^[^ #]/ { flush(); injobs = 0 }
    injobs && /^  [A-Za-z0-9_-]+:/ { flush(); job = $1; sub(/:$/, "", job); runs = 0; timeout = 0 }
    injobs && /^    runs-on:/ { runs = 1 }
    injobs && /^    timeout-minutes:/ { timeout = 1 }
    END { flush() }' "$1"
}

check_file() {
  local f="$1" out
  out=$(untrusted_in_run "$f"); [ -n "$out" ] && { echo "FAIL (1) untrusted expression in a run script:"; echo "$out"; return 1; }
  out=$(unprotected_checkouts "$f"); [ -n "$out" ] && { echo "FAIL (2) $out"; return 1; }
  out=$(terraform_without_lock_timeout "$f"); [ -n "$out" ] && { echo "FAIL (3) $f: terraform without -lock-timeout: $out"; return 1; }
  out=$(job_without_timeout "$f"); [ -n "$out" ] && { echo "FAIL (6) $out"; return 1; }
  return 0
}

failed=0
for f in .github/workflows/*.yml; do check_file "$f" || failed=1; done

# Rule 4: take the guard out of the workflow and run it.
guard=$(grep -o '\[\[ "\$VERSION" =~ .* \]\]' .github/workflows/publish-download.yml | head -1)
if [ -z "$guard" ]; then
  echo "FAIL (4) publish-download.yml does not validate VERSION"; failed=1
else
  try() { # try <ok|fail> <label> <version>
    if VERSION="$3" bash -c "$guard"; then got=ok; else got=fail; fi
    [ "$got" = "$1" ] || { echo "FAIL (4) version guard: $2 gave $got"; failed=1; }
  }
  try ok   "release"        "0.2.0"
  try ok   "build metadata" "1.0.0+build.5"
  try ok   "64 characters"  "$(printf 'a%.0s' $(seq 1 64))"
  try fail "65 characters"  "$(printf 'a%.0s' $(seq 1 65))"
  try fail "empty"          ""
  try fail "space"          "1 2"
  try fail "newline"        "$(printf '1\n2')"
  try fail "semicolon"      '1;id'
  try fail "substitution"   '$(id)'
  try fail "quote"          '1"2'
fi

# Rule 5.
w=.github/workflows/deploy-website.yml
if ! { grep -q "terraform plan .*-out=tfplan" "$w" && grep -qE "terraform apply [^|]*tfplan$" "$w"; }; then
  echo "FAIL (5) $w does not apply the saved plan"; failed=1
fi
grep -q -- "-auto-approve" "$w" && { echo "FAIL (5) $w applies with -auto-approve"; failed=1; }

# Self-test: each rule must catch its own bad case and let the good case through.
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/w"
expect() { # expect <ok|fail> <label> <file>
  if check_file "$3" > /dev/null; then got=ok; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL (self-test) $2: expected $1, got $got"; failed=1; }
}
cat > "$tmp/w/good.yml" <<'YML'
jobs:
  call:
    uses: ./.github/workflows/deploy.yml
  a:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - uses: actions/checkout@abc
        with:
          persist-credentials: false
      - run: |
          echo "$X"
      - name: later
        env:
          VERSION: ${{ inputs.version }}
        run: terraform plan -input=false \
          -lock-timeout=10m -out=tfplan
YML
expect ok "good workflow" "$tmp/w/good.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: |\n          echo ${{ inputs.v }}\n' > "$tmp/w/direct.yml"
expect fail "direct expression in run" "$tmp/w/direct.yml"
printf "jobs:\n  a:\n    steps:\n      - run: |\n          echo \${{ format('{0}', inputs.v) }}\n" > "$tmp/w/brace.yml"
expect fail "expression with braces in run" "$tmp/w/brace.yml"
printf "jobs:\n  a:\n    steps:\n      - run: echo \${{ inputs['version'] }}\n" > "$tmp/w/bracket.yml"
expect fail "bracket-form inputs expression in run" "$tmp/w/bracket.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: |\n          cat "${{ github.workspace }}/inputs.json"\n' > "$tmp/w/safe-filename.yml"
expect ok "safe expression before inputs filename" "$tmp/w/safe-filename.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: echo ${{ github.event.pull_request.title }}\n' > "$tmp/w/oneline.yml"
expect fail "one-line run" "$tmp/w/oneline.yml"
printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@abc\n      - uses: actions/checkout@abc\n        with:\n          persist-credentials: false\n' > "$tmp/w/two.yml"
expect fail "first of two checkouts unprotected" "$tmp/w/two.yml"
printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@abc\n        with:\n          # persist-credentials: false\n' > "$tmp/w/commented-checkout.yml"
expect fail "commented persist-credentials" "$tmp/w/commented-checkout.yml"
printf "jobs:\n  a:\n    steps:\n      - uses: 'actions/checkout@v4'\n" > "$tmp/w/quoted-checkout-bad.yml"
expect fail "quoted checkout without persist-credentials" "$tmp/w/quoted-checkout-bad.yml"
printf "jobs:\n  a:\n    steps:\n      - uses: 'actions/checkout@v4'\n        with:\n          persist-credentials: false\n" > "$tmp/w/quoted-checkout-good.yml"
expect ok "quoted checkout with persist-credentials" "$tmp/w/quoted-checkout-good.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: terraform apply -input=false \\\n          tfplan\n' > "$tmp/w/lock.yml"
expect fail "terraform without lock timeout" "$tmp/w/lock.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: |\n          terraform plan -out=tfplan \\\n            && terraform apply -lock-timeout=10m tfplan\n' > "$tmp/w/chained-lock.yml"
expect fail "terraform plan without lock timeout chained with apply" "$tmp/w/chained-lock.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: terraform plan -out="preview;plan" -lock-timeout=10m\n' > "$tmp/w/quoted-sep.yml"
expect ok "quoted separator in terraform args" "$tmp/w/quoted-sep.yml"
cat > "$tmp/w/ansi-c-quote.yml" <<'YML'
jobs:
  a:
    steps:
      - run: printf '%s\n' $'it\'s # planning'; terraform plan -out=tfplan
YML
expect fail "ansi-c escaped quote before unlocked terraform" "$tmp/w/ansi-c-quote.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: terraform plan -out="preview-lock-timeout=10m"\n' > "$tmp/w/arg-substring-lock.yml"
expect fail "lock timeout substring inside -out value" "$tmp/w/arg-substring-lock.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: terraform plan -out=tfplan # -lock-timeout=10m\n' > "$tmp/w/commented-lock.yml"
expect fail "lock timeout only in inline shell comment" "$tmp/w/commented-lock.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: |\n          echo Planning # example command \\\n          terraform plan -out=tfplan\n' > "$tmp/w/comment-backslash.yml"
expect fail "comment trailing backslash does not swallow next command" "$tmp/w/comment-backslash.yml"

printf 'jobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n  b:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo\n' > "$tmp/w/no-timeout.yml"
expect fail "second job without timeout-minutes" "$tmp/w/no-timeout.yml"
printf 'jobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo\n        timeout-minutes: 5\n' > "$tmp/w/step-timeout.yml"
expect fail "timeout-minutes only on a step" "$tmp/w/step-timeout.yml"

[ "$failed" = 0 ] && echo "check-workflows: ok"
exit "$failed"
