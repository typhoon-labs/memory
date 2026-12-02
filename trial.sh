#!/usr/bin/env bash
# A rehearsal of the swap on copies: every repository's .git copied under
# trial/run/ws, rebrand.toml's targets filled with sample values, then scan,
# history, the remaps committed, apply --workspace, and the checks. Nothing
# outside trial/run is written; the workspace's repositories are only read.
#
#   ./trial.sh [--config FILE] [--no-contents] [--hk]
#     --config       the configuration to rehearse (default rebrand.toml), such
#                    as rebrand.example.toml; its unset targets take samples
#     --no-contents  leave the files of past commits ([history] contents =
#                    false), in trial/run-no-contents rather than trial/run;
#                    trial-compare.py then compares the two runs' end results
#     --hk           also hk check --all in each copy (about 20 minutes)
# With rebrand.toml's settings, the default removes every old name: the
# rehearsal fails if its search of every object finds one left.
#
# trial/run holds full copies of the old history, personal email included:
# delete it once read. The sample group does not exist, so whatever a copy
# downloads from it fails, as it would before the packages are published.
set -euo pipefail

# Runs a command with a time limit: GNU timeout, Homebrew's gtimeout on
# macOS, or else Python, which the rehearsal needs anyway. Exit 124 when the
# limit is reached, as timeout's.
run_limited() { # <seconds> <command...>
  if command -v timeout >/dev/null 2>&1; then timeout "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$@"
  else python3 -c 'import subprocess, sys
try: sys.exit(subprocess.run(sys.argv[2:], timeout=int(sys.argv[1])).returncode)
except subprocess.TimeoutExpired: sys.exit(124)' "$@"
  fi
}

here="$(cd "$(dirname "$0")" && pwd)"
ws_root="$(cd "$here/.." && pwd)"
hk=false; contents=true; config="$here/rebrand.toml"
while [ $# -gt 0 ]; do
  case "$1" in
    --hk) hk=true ;;
    --no-contents) contents=false ;;
    --config) config="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"; shift ;;
    *) echo "usage: $0 [--config FILE] [--no-contents] [--hk]" >&2; exit 2 ;;
  esac
  shift
done
[ -f "$config" ] || { echo "trial: no configuration $config" >&2; exit 2; }
# The documents' check takes the workspace root to be the nearest directory
# above a checkout holding an AGENTS.md and not itself inside a checkout,
# looking for any .git on the way up. The copies under trial/ need the same.
d="$here"
while [ "$d" != / ]; do
  if [ -e "$d/.git" ]; then
    echo "trial: $d is a Git checkout, and holds the workspace and these copies: the documents' check" >&2
    echo "  finds no workspace root under it (no AGENTS.md outside a checkout). Move the workspace out of it." >&2
    exit 2
  fi
  d="$(dirname "$d")"
done
run="$here/trial/run"; $contents || run="$here/trial/run-no-contents"

rm -rf "$run"; mkdir -p "$run/ws" "$run/tool"
exec > >(tee "$run/summary.txt") 2>&1
echo "Rehearsal of $(date -u +%FT%TZ) on copies of $ws_root, with $(basename "$config"), file contents rewritten: $contents"

# The repositories, as rebrand.py finds them: no hidden directory.
repos=$(cd "$ws_root" && find . -maxdepth 4 -name .git -type d -prune -not -path './.*/*' \
  | sed 's|^\./||; s|/.git$||' | sort)
for d in $repos; do
  mkdir -p "$run/ws/$d"; cp -a "$ws_root/$d/.git" "$run/ws/$d/.git"
  git -C "$run/ws/$d" reset -q --hard
  git -C "$run/ws/$d" stash clear   # the copies only; settle the real stashes by hand
done
for d in $repos; do
  git -C "$run/ws/$d" ls-tree -r HEAD | awk -v d="$d" '{print d "/" $4, $3}'
done > "$run/files-before.txt"
find "$ws_root" -maxdepth 1 -type f -exec cp {} "$run/ws/" \;
[ -d "$ws_root/.mise" ] && cp -a "$ws_root/.mise" "$run/ws/"   # mise.lock's sidecars
# The documents' check finds the workspace by the AGENTS.md above the
# checkouts: the root's copy, or its source in environments' workstation/.
if [ ! -f "$run/ws/AGENTS.md" ]; then
  src="$ws_root/infra/environments/workstation/AGENTS.md"
  [ -f "$src" ] || { echo "trial: no AGENTS.md at $ws_root, nor $src to copy" >&2; exit 2; }
  cp "$src" "$run/ws/AGENTS.md"
  echo "the workspace root has no AGENTS.md: the copies take infra/environments/workstation/'s"
fi
cp "$here/rebrand.py" "$here/rebrand.py.lock" "$run/tool/"
echo "$(echo "$repos" | wc -l | tr -d ' ') repositories copied"

python3 -I - "$config" "$run/tool/rebrand.toml" "$contents" <<'EOF'
import sys
s = open(sys.argv[1]).read()
for old, new in [
    ('root = ".."', 'root = "../ws"'),
    # A group one level deeper than the sandbox's, named like nothing in the
    # repositories' own fixtures, so that neither hides a depth or a name.
    ('from = "typhoon_labs/agentic-platform-sandbox"\nto = ""', 'from = "typhoon_labs/agentic-platform-sandbox"\nto = "northwind/eng/agentic-platform"'),
    ('from = "typhoon_labs"\nto = ""', 'from = "typhoon_labs"\nto = "northwind"'),
    ('from = "typhoon-labs"\nto = ""', 'from = "typhoon-labs"\nto = "platform-eng"'),
    ('names = ["Typhoon"]\nname = ""\nemail = ""', 'names = ["Typhoon"]\nname = "Dev One"\nemail = "dev1@example.com"'),
    ('names = ["Typhoon Labs", "typhoon-labs"]\nname = ""\nemail = ""', 'names = ["Typhoon Labs", "typhoon-labs"]\nname = "Platform Bot"\nemail = "bot@example.com"'),
    ("from = '\"deployer\": \"typhoon-labs\"'\nto = \"\"", "from = '\"deployer\": \"typhoon-labs\"'\nto = '\"deployer\": \"platform-eng\"'"),
    ('from = "gitName: Typhoon"\nto = ""', 'from = "gitName: Typhoon"\nto = "gitName: Dev One"'),
]:
    # a sample fills a target only while it is unset: set ones are rehearsed as they are
    if s.count(old) == 1:
        s = s.replace(old, new)
for old, new in [("contents = true", "contents = false")] if sys.argv[3] == "false" else []:
    if s.count(old) != 1:
        sys.exit(f"trial: rebrand.toml has no {old!r} to turn off")
    s = s.replace(old, new)
open(sys.argv[2], "w").write(s)
EOF
new_group=$(python3 -I -c '
import sys, tomllib
c = tomllib.load(open(sys.argv[1], "rb"))
print(next(n["to"] for n in c["namespace"] if n["from"] == "typhoon_labs/agentic-platform-sandbox" and not n.get("paths")))
' "$run/tool/rebrand.toml")
echo "target group: $new_group"
new_enc=$(printf %s "$new_group" | sed 's|/|%2F|g')
# A repository whose checks fetch from the new group, its tools, packages
# or remote, cannot be checked before the group exists and publishes them.
needs_new_group() { # <log>
  grep -iE '404|not found|failed|could not|unable|unauthori[sz]ed|forbidden|403|denied|does not exist' "$1" |
    grep -qF -e "$new_group" -e "$new_enc"
}

cd "$run/tool"
echo; echo "== scan"; uv run rebrand.py scan > "$run/scan.txt"
sed -n '/^Commit SHAs/,$p' "$run/scan.txt"
echo; echo "== history"; uv run rebrand.py history --yes > "$run/history.txt"
grep -E 'Rewriting|PROBLEMS|Remapped' "$run/history.txt"
export GIT_AUTHOR_NAME="Dev One" GIT_AUTHOR_EMAIL=dev1@example.com \
       GIT_COMMITTER_NAME="Dev One" GIT_COMMITTER_EMAIL=dev1@example.com
for d in $repos; do
  if [ -n "$(git -C "$run/ws/$d" status --porcelain --untracked-files=no)" ]; then
    git -C "$run/ws/$d" commit -qam "chore: remap cited commit shas"
  fi
done
echo; echo "== apply"; uv run rebrand.py apply --workspace > "$run/apply.txt"
tail -1 "$run/apply.txt"
for d in $repos; do
  git -C "$run/ws/$d" add -A
  echo "$(git -C "$run/ws/$d" write-tree) $d"
done > "$run/trees.txt"
for d in $repos; do
  git -C "$run/ws/$d" ls-files -s | awk -v d="$d" '{print d "/" $4, $2}'
done > "$run/files-after.txt"
sort "$run/files-before.txt" "$run/files-after.txt" | uniq -u | cut -d' ' -f1 | sort -u > "$run/files-changed.txt"

cd "$run/ws"
fail=0
echo; echo "== checks"
left=$(for d in $repos; do
  inst=$(sed -n 's/^    path: //p' "$d/.agents/lock.yaml" 2>/dev/null | tr '\n' '|')
  { git -C "$d" grep -lIiE 'typhoon|halcyon' || true; } \
    | { if [ -n "$inst" ]; then grep -vE "^(${inst%|})(/|$)" || true; else cat; fi; } | sed "s|^|$d/|"
done)
[ -z "$left" ] && echo "ok   no old name in tracked files, but installed library artifacts" \
  || { echo "FAIL old names left:"; echo "$left"; fail=1; }
ids=$(for d in $repos; do git -C "$d" log --all --format='%an %ae %cn %ce'
  git -C "$d" for-each-ref refs/tags --format='%(taggername) %(taggeremail)'; done | grep -ciE 'typhoon|halcyon' || true)
[ "$ids" = 0 ] && echo "ok   no old identity on a commit or tag" || { echo "FAIL $ids old identities"; fail=1; }
echo "     files in which an old name is left anywhere in history (commits adding or removing it):"
for d in $repos; do
  git -C "$d" log --all -E -G'[Tt][Yy][Pp][Hh][Oo][Oo][Nn]|[Hh][Aa][Ll][Cc][Yy][Oo][Nn]' --format= --name-only \
    | sort | uniq -c | sort -rn | awk -v d="$d" '{print "       " $1 " commits  " d "/" $2}'
done > "$run/history-names.txt"
head -40 "$run/history-names.txt"
echo "     ($(wc -l < "$run/history-names.txt" | tr -d ' ') files in all; history-names.txt)"
echo "     every git object, ref and .git file, and the workspace files, searched for an old name:"
python3 -I - "$run/ws" <<'EOF' | tee "$run/remnants.txt"
import collections, pathlib, re, subprocess, sys
rx = re.compile(rb"typhoon|halcyon", re.I)
ws = pathlib.Path(sys.argv[1]); total = collections.Counter(); found = collections.Counter()
for g in sorted(ws.glob("**/.git")):
    repo, rel = g.parent, g.parent.relative_to(ws).as_posix()
    data = subprocess.run(["git", "-C", str(repo), "cat-file", "--batch-all-objects", "--batch"],
                          capture_output=True).stdout
    i, blobs = 0, set()
    while i < len(data):
        nl = data.index(b"\n", i); sha, typ, size = data[i:nl].split(); size = int(size)
        body = data[nl + 1:nl + 1 + size]; i = nl + 2 + size
        total[typ.decode()] += 1
        if rx.search(body):
            if typ == b"blob": blobs.add(sha.decode())
            else: found[f"{rel}: {typ.decode()}"] += 1
    if blobs:
        out = subprocess.run(["git", "-C", str(repo), "rev-list", "--all", "--objects"], capture_output=True, text=True).stdout
        for p in sorted({l.split(" ", 1)[1] for l in out.splitlines() if " " in l and l.split(" ", 1)[0] in blobs}):
            found[f"{rel}: file {p}"] += 1
    if rx.search(subprocess.run(["git", "-C", str(repo), "for-each-ref", "--format=%(refname)"], capture_output=True).stdout):
        found[f"{rel}: ref name"] += 1
    for f in g.rglob("*"):
        if f.is_file() and "objects" not in f.parts and rx.search(f.read_bytes()):
            found[f"{rel}: .git/{f.relative_to(g)}"] += 1
for f in ws.iterdir():
    if f.is_file() and rx.search(f.read_bytes()):
        found[f"workspace file {f.name}"] += 1
print(f"       searched {dict(total)}")
for k, n in sorted(found.items()):
    print(f"       {n:5}  {k}")
print(f"       {sum(found.values())} remnant(s)")
EOF
left_n=$(tail -1 "$run/remnants.txt" | awk '{print $1}')
if [ "$left_n" != 0 ]; then
  if $contents; then echo "FAIL $left_n old reference(s) left: remnants.txt"; fail=1
  else echo "     (expected without the file contents rewritten)"; fi
else echo "ok   no old name left anywhere"; fi
broken=0; total=0
for d in $repos; do
  for t in $(git -C "$d" tag); do
    for f in $(git -C "$d" ls-tree -r --name-only "$t" | grep -E '(^|/)(\.gitlab-ci\.yml|ci/[^/]+\.yml)$'); do
      for sha in $(git -C "$d" show "$t:$f" | grep -oE 'ci-components/[a-z-]+@[0-9a-f]{40}' | sed 's/.*@//' | sort -u); do
        total=$((total + 1))
        git -C devkit/ci-components cat-file -e "$sha^{commit}" 2>/dev/null || { broken=$((broken + 1)); echo "       $d tag $t: $f includes ci-components@${sha:0:8}, which is not in the rewritten history"; }
      done
    done
  done
done > "$run/tag-includes.txt"
head -12 "$run/tag-includes.txt"
echo "     tags' ci-components includes: $total checked, $(grep -c . "$run/tag-includes.txt") not in the rewritten history (tag-includes.txt)"
msgs=$(for d in $repos; do git -C "$d" log --all --format=%B; done | grep -iE 'typhoon|halcyon' \
  | grep -vc '^See merge request typhoon_labs/agentic-platform-sandbox/' || true)
[ "$msgs" = 0 ] && echo "ok   no old name in messages but kept merge request references" \
  || { echo "FAIL $msgs message lines"; fail=1; }
for m in $(find . -name go.mod -not -path '*/.*' -not -path '*/testdata/*' | sed 's|/go.mod$||' | sort); do
  if (cd "$m" && MISE_TRUSTED_CONFIG_PATHS="$run" GOFLAGS=-mod=mod mise exec -- go build ./... \
      && MISE_TRUSTED_CONFIG_PATHS="$run" GOFLAGS=-mod=mod mise exec -- go vet ./...) >/dev/null 2>&1; then
    echo "ok   go build and vet: ${m#./}"
  else echo "FAIL go build or vet: ${m#./}"; fail=1; fi
done
python3 -I - "$run/ws" "$run/files-changed.txt" <<'EOF' || fail=1
import json, pathlib, subprocess, sys, tomllib
ws, n, bad = pathlib.Path(sys.argv[1]), 0, 0
for f in pathlib.Path(sys.argv[2]).read_text().split():
        p = ws / f
        if not p.exists():
            continue
        try:
            if f.endswith(".json"): json.loads(p.read_text())
            elif f.endswith((".toml", "uv.lock", "mise.lock")): tomllib.loads(p.read_text())
            elif f.endswith((".yml", ".yaml")):
                r = subprocess.run(["yq", "-e", ".", str(p)], capture_output=True, text=True)
                if r.returncode: raise ValueError(r.stderr[:200])
            else: continue
            n += 1
        except Exception as e:
            bad += 1; print(f"FAIL parse {f}: {str(e)[:120]}")
print(f"ok   {n} changed YAML, JSON and TOML files parse" if not bad else f"FAIL {bad} files")
sys.exit(1 if bad else 0)
EOF

if $hk; then
  echo; echo "== hk check --all"
  mkdir -p "$run/hk"
  for d in $repos; do
    log="$run/hk/$(echo "$d" | tr / _).log"
    if (cd "$d" && run_limited 1500 env MISE_TRUSTED_CONFIG_PATHS="$run" mise exec -- hk check --all) > "$log" 2>&1; then
      echo "ok   hk: $d"
    elif needs_new_group "$log"; then
      echo "skip hk: $d (it needs $new_group on GitLab, which does not exist yet: CUTOVER.md, step 8)"
    elif [ "$d" = infra/conformance ] && [ "$(grep -oE '(FAIL|ERROR): test_[a-z_]+' "$log" | sort -u | tr '\n' ' ')" = "FAIL: test_suites_build " ]; then
      echo "ok   hk: $d, but for test_suites_build, as expected: IC_SUITES_COMMIT names the new commit, and the runner's tag the old build, until take-conformance-suites-build moves the pin"
    else echo "FAIL hk: $d ($(grep -E '^(✗|×) ' "$log" | sort -u | tr '\n' ' ')see $log)"; fail=1; fi
  done
fi
if $hk; then
  # mise installs the copies' tools under the new group's name (from its
  # download cache, when the checksum is one it has): remove those, so that
  # nothing the rehearsal made stays outside trial/.
  slug="gitlab-$(printf %s "$new_group" | sed 's|[/_:]|-|g')-"
  for i in "${MISE_DATA_DIR:-$HOME/.local/share/mise}/installs/$slug"*; do
    [ -e "$i" ] && rm -rf "$i" && echo "     removed the rehearsal's mise install $(basename "$i")"
  done
fi
echo; [ $fail = 0 ] && echo "Rehearsal passed." || echo "Rehearsal FAILED: see above."
exit $fail
