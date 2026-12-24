#!/usr/bin/env bash
# A release closes the issues its merged requests close. Runs release-path.yml's own release step against a throwaway
# repository and a stand-in gh, so it touches nothing on GitHub: bash test/release-closes-issues.sh
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; fails=0
python3 - "$here/.github/workflows/release-path.yml" > "$t/step.sh" <<'PY'
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["jobs"]["release-path"]["steps"]
print(next(s["run"] for s in steps if s.get("name", "").startswith("Release integration")))
PY
mkdir "$t/bin" "$t/pulls" "$t/issues"
cat > "$t/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "gh $*" >> "$T/calls"
case "$1 $2" in
  "api repos/o/r/pulls/"*) f="$T/pulls/${2##*/}"; [ -f "$f" ] && cat "$f" ;;
  "api repos/o/r/issues/"*) f="$T/issues/${2##*/}"; [ -f "$f" ] && cat "$f" ;;
  "api "*check-runs) echo "completed success Tests" ;;
  "api "*) : ;;
  "pr list") : ;;
  "pr create") while [ $# -gt 0 ]; do [ "$1" = --head ] && echo "$2" > "$T/head"; [ "$1" = --body ] && printf '%s\n' "$2" > "$T/body"; shift; done; echo https://github.com/o/r/pull/99 ;;
  "pr merge") h=$(cat "$T/head"); git fetch -q origin; git push -q origin "origin/$h:refs/heads/main" ;;
  "issue close") [ -n "${REFUSE:-}" ] && exit 1; echo closed > "$T/issues/$3" ;;
esac
GH
chmod +x "$t/bin/gh"
ok() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
g() { git -c user.name=t -c user.email=t@t "$@"; }
fresh() {
  rm -rf "$t/origin" "$t/w" "$t/calls" "$t/body"; rm -f "$t"/pulls/* "$t"/issues/*
  git init -q --bare -b main "$t/origin"; git init -q -b main "$t/w"; cd "$t/w" || exit 1
  git remote add origin "$t/origin"; g commit -q --allow-empty -m start; git push -q origin main main:integration
  git checkout -q -b integration
}
run() { git push -q origin integration; T=$t PATH="$t/bin:$PATH" GITHUB_REPOSITORY=o/r CHECKS="" NAMED_ONLY=false timeout 60 bash "$t/step.sh" > "$t/out" 2>&1; }

fresh
g commit -q --allow-empty -m "Merge pull request #11 from o/a"; printf 'Closes #1\n' > "$t/pulls/11"; echo open > "$t/issues/1"
g commit -q --allow-empty -m "A squashed change (#12)"; printf 'fixes #2, resolves #3\n' > "$t/pulls/12"; echo open > "$t/issues/2"; echo request > "$t/issues/3"
g commit -q --allow-empty -m "Plain work" -m "Closes #4"; echo closed > "$t/issues/4"
g commit -q --allow-empty -m "See #5 for why"; echo open > "$t/issues/5"
g commit -q --allow-empty -m "Merge pull request #13 from o/gone"
run
ok "the release request names what a merged request closes" 'grep -qx -- "- closes #1" "$t/body"'
ok "and what a squashed request closes" 'grep -qx -- "- fixes #2" "$t/body"'
ok "and still what a commit closes" 'grep -qix -- "- closes #4" "$t/body"'
ok "an open issue is closed with the release named" 'grep -q "gh issue close 1 .*pull/99" "$t/calls"'
ok "a request, a closed issue and a bare mention are left alone" '! grep -qE "gh issue close (3|4|5) " "$t/calls"'
ok "a request that cannot be read stops nothing" 'grep -q "could not read #13" "$t/out" && grep -q "^released" "$t/out"'

fresh
g commit -q --allow-empty -m "Merge pull request #11 from o/a"; printf 'Closes #1\n' > "$t/pulls/11"; echo open > "$t/issues/1"
export REFUSE=1; run; unset REFUSE
ok "with no issues: write the release stands and the issue is named" 'grep -q "^released" "$t/out" && grep -q "::warning::#1 " "$t/out"'

fresh
g commit -q --allow-empty -m "Nothing to close"; run
ok "a release that closes nothing still releases" 'grep -q "^released" "$t/out" && ! grep -q "issue close" "$t/calls"'
[ "$fails" -eq 0 ] || { cat "$t/out"; exit 1; }
