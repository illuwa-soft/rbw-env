#!/usr/bin/env bash
set -eu

ROOT=$(cd "$(dirname "$0")" && pwd)
TMP=${TMPDIR:-/tmp}/rbw-env-test.$$
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
mkdir -p "$TMP/bin" "$TMP/no-jq" "$TMP/no-jq-install" "$TMP/with-deps" "$TMP/home" "$TMP/install" "$TMP/completions"
mkdir -p "$TMP/home/.local/bin"
printf '%s\n' 'PROFILE_SENTINEL' >"$TMP/home/.zshrc"
REAL_JQ=$(command -v jq)
PYTHON3=$(command -v python3)
# The installer deliberately downloads the released artifact, not working-tree bytes.
git -C "$ROOT" show 4e4f1f1571eade3eb7a793f9dcf3794783c1fc34:rbw-env >"$TMP/released-rbw-env"
git -C "$ROOT" show 4e4f1f1571eade3eb7a793f9dcf3794783c1fc34:_rbw-env >"$TMP/released-completion"
export REAL_JQ BW_LOG="$TMP/bw.log" SECURITY_LOG="$TMP/security.log" KEYCHAIN="$TMP/keychain" UNLOCKED_SESSION='c2Vzc2lvbg+/==' RBW_DOWNLOAD_SOURCE="$TMP/released-rbw-env" RBW_COMPLETION_DOWNLOAD_SOURCE="$TMP/released-completion" RBW_CURL_LOG="$TMP/curl.log" PACKAGE_LOG="$TMP/package.log"

cat >"$TMP/bin/jq" <<'SH'
#!/bin/bash
exec "$REAL_JQ" "$@"
SH
cat >"$TMP/bin/curl" <<'SH'
#!/bin/bash
[ "$#" -eq 4 ] && [ "$1" = -fsSL ] && [ "$3" = -o ] || exit 2
printf '%s\n%s\n%s\n' "$2" "$4" "$(umask)" >>"$RBW_CURL_LOG"
[ "$2" = 'https://raw.githubusercontent.com/illuwa-soft/rbw-env/4e4f1f1571eade3eb7a793f9dcf3794783c1fc34/rbw-env' ] ||
  [ "$2" = 'https://raw.githubusercontent.com/illuwa-soft/rbw-env/4e4f1f1571eade3eb7a793f9dcf3794783c1fc34/_rbw-env' ] || exit 22
case "$2:${RBW_CURL_CASE:-ok}" in
  */rbw-env:corrupt) printf '%s\n' SECRET_CORRUPT_DOWNLOAD >"$4" ;;
  */_rbw-env:corrupt_completion) printf '%s\n' SECRET_CORRUPT_COMPLETION_DOWNLOAD >"$4" ;;
  */rbw-env:symlink) rm -f "$4"; ln -s "$RBW_DOWNLOAD_SOURCE" "$4" ;;
  */_rbw-env:symlink_completion) rm -f "$4"; ln -s "$RBW_COMPLETION_DOWNLOAD_SOURCE" "$4" ;;
  */rbw-env:*) cp "$RBW_DOWNLOAD_SOURCE" "$4" ;;
  */_rbw-env:*) cp "$RBW_COMPLETION_DOWNLOAD_SOURCE" "$4" ;;
esac
SH
cat >"$TMP/bin/sha256sum" <<'SH'
#!/bin/bash
[ "$#" -eq 1 ] || exit 2
exec /usr/bin/shasum -a 256 "$1"
SH
cat >"$TMP/bin/mv" <<'SH'
#!/bin/bash
if [ "${RBW_MV_CASE:-}" = completion_fail ] && [ "$#" -eq 3 ] &&
    [ "$1" = -f ] && [ "$3" = "$RBW_TEST_COMPLETION_DEST" ]; then
  case ${2##*/} in ._rbw-env.??????) exit 1;; esac
fi
exec /bin/mv "$@"
SH
cat >"$TMP/bin/show-env" <<'SH'
#!/bin/bash
printf 'TOKEN=%s\nargc=%s\n' "$API_TOKEN" "$#"
for arg in "$@"; do printf '<%s>\n' "$arg"; done
SH
cat >"$TMP/output-contract.py" <<'PY'
import os
import sys

with open(sys.argv[1], "rb") as stream:
    actual = stream.read()
expected = b"API_TOKEN='" + os.environ["EXPECTED"].encode("utf-8") + b"'\n"
assert actual == expected, "output bytes do not match the first-line contract"
PY
cat >"$TMP/pty-run.py" <<'PY'
import os
import pty
import subprocess
import sys

master, slave = pty.openpty()
with open(sys.argv[1], "wb") as stdout, open(sys.argv[2], "wb") as stderr:
    result = subprocess.run(sys.argv[3:], stdin=slave, stdout=stdout, stderr=stderr)
os.close(slave)
os.close(master)
sys.exit(result.returncode)
PY
cat >"$TMP/bin/security" <<'SH'
#!/bin/bash
# Fake macOS keychain. The key must arrive on stdin, never in argv.
printf '%s\n' "$*" >>"$SECURITY_LOG"
case "$1" in
  find-generic-password) [ -f "$KEYCHAIN" ] && printf '%s\n' "$(<"$KEYCHAIN")" ;;
  -i)
    [ "${RBW_CASE:-ok}" != keychain_fail ] || exit 1
    IFS= read -r line; line=${line##*-w \"}; printf '%s\n' "${line%\"}" >"$KEYCHAIN" ;;
  *) exit 2 ;;
esac
SH
cat >"$TMP/bin/bw" <<'SH'
#!/bin/bash
nointeraction=false
if [ "$1" = --nointeraction ]; then nointeraction=true; shift; fi
printf '%s\n' "$*" >>"$BW_LOG"
if [ "$1" = list ] || [ "$1" = sync ]; then
  $nointeraction || [ "${RBW_CASE:-ok}" = passthrough ] || exit 3
  case "${RBW_CASE:-ok}" in
    locked|unlock_fail|recheck_fail|keychain_fail|completion_locked) printf '%s\n' SECRET_LOCKED >&2; exit 1 ;;
    interactive) [ "${BW_SESSION:-}" = "$UNLOCKED_SESSION" ] || exit 1 ;;
    require_session) [ "${BW_SESSION:-}" = "${EXPECTED_SESSION:-}" ] || exit 1 ;;
  esac
fi
fixture() {
    case "${RBW_CASE:-ok}" in
      list_failure) return 1 ;;
      malformed) printf '%s\n' 'not-json' ;;
      list_ok) printf '%s\n' '[{"id":"7","name":"Z_KEY","folder":"team/PROD","type":"Note"},{"id":"8","name":"ignored-name","folder":"team/PROD","type":"Note"},{"id":"9","name":"A_KEY","folder":"alpha","type":"Note"},{"id":"10","name":"LOGIN","folder":"team/PROD","type":"Login"},{"id":"11","name":"NULL_FOLDER","folder":null,"type":"Note"},{"id":"12","name":"PROD","folder":"team","type":"Note"},{"id":"13","name":"ROOT","folder":"zeta","type":"Note"}]' ;;
      list_empty_component) printf '%s\n' '[{"id":"14","name":"ONE","folder":"/team","type":"Note"},{"id":"15","name":"TWO","folder":"team/","type":"Note"},{"id":"16","name":"THREE","folder":"team//prod","type":"Note"}]' ;;
      list_duplicate) printf '%s\n' '[{"id":"12","name":"API_TOKEN","folder":"team/prod","type":"Note"},{"id":"13","name":"API_TOKEN","folder":"team/prod","type":"Note"}]' ;;
      list_duplicate_id) printf '%s\n' '[{"id":"12","name":"API_TOKEN","folder":"team/prod","type":"Note"},{"id":"12","name":"OTHER_KEY","folder":"other","type":"Note"}]' ;;
      list_malformed) printf '%s\n' '[{"id":"14","name":"SECRET_LIST_METADATA_SENTINEL","folder":"team/prod"}]' ;;
      completion) printf '%s\n' '[{"id":"41","name":"API_KEY","folder":"env/prod","type":"Note"},{"id":"42","name":"ROOT","folder":"env","type":"Note"},{"id":"43","name":"CHILD","folder":"env/team space","type":"Note"},{"id":"44","name":"DEEP","folder":"env/team space/deep:slash\\back","type":"Note"},{"id":"45","name":"PROD","folder":"env","type":"Note"},{"id":"46","name":"LEAF","folder":"env/PROD","type":"Note"}]' ;;
      completion_locked) exit 1 ;;
      reserved_internal) printf '%s\n' '[{"id":"47","name":"API_TOKEN","folder":"__complete-show","type":"Note"}]' ;;
      multi_list) printf '%s\n%s\n' '[{"id":"21","name":"API_TOKEN","folder":"team/prod","type":"Note"}]' '[{"id":"21","name":"API_TOKEN","folder":"team/prod","type":"Note"}]' ;;
      folder_multi_list) printf '%s\n%s\n' '[{"id":"1","name":"API_TOKEN","folder":"target","type":"Note"}]' '[{"id":"1","name":"API_TOKEN","folder":"target","type":"Note"}]' ;;
      multi_detail|reserved_*)
        case "${RBW_CASE}" in
          reserved_list) folder=list; id=31 ;;
          reserved_show) folder=show; id=32 ;;
          *) folder=team/prod; id=21 ;;
        esac
        "$REAL_JQ" -cn --arg id "$id" --arg folder "$folder" '[{id:$id,name:"API_TOKEN",folder:$folder,type:"Note"}]'
        ;;
      show_ambiguous) printf '%s\n' '[{"id":"21","name":"API_TOKEN","folder":"team/prod","type":"Note"},{"id":"22","name":"API_TOKEN","folder":"team/prod","type":"Note"}]' ;;
      show_missing) printf '%s\n' '[{"id":"23","name":"OTHER","folder":"team/prod","type":"Note"}]' ;;
      show_wrong_type) printf '%s\n' '[{"id":"21","name":"API_TOKEN","folder":"team/prod","type":"Login"}]' ;;
      show_*) printf '%s\n' '[{"id":"21","name":"API_TOKEN","folder":"team/prod","type":"Note"}]' ;;
      invalid) printf '%s\n' '[{"id":"1","name":"bad-name","folder":"target","type":"Note"}]' ;;
      emptykey) printf '%s\n' '[{"id":"1","name":"","folder":"target","type":"Note"}]' ;;
      duplicate) printf '%s\n' '[{"id":"1","name":"API_TOKEN","folder":"target","type":"Note"},{"id":"2","name":"API_TOKEN","folder":"target","type":"Note"}]' ;;
      empty) printf '%s\n' '[{"id":"3","name":"EMPTY","folder":"target","type":"Note"}]' ;;
      nul) printf '%s\n' '[{"id":"4","name":"NUL_VALUE","folder":"target","type":"Note"}]' ;;
      *) printf '%s\n' '[{"id":"1","name":"API_TOKEN","folder":"target","type":"Note"},{"id":"2","name":"CHILD","folder":"target/child","type":"Note"},{"id":"9","name":"OTHER","folder":"other","type":"Note"}]' ;;
    esac
}
note() {
  case "${RBW_CASE:-ok}" in
    empty|show_empty) printf '%s' $'\nSECRET_SHOW_MEMO_SENTINEL' ;;
    show_*|multi_list) printf '%s' "${RBW_VALUE:-show-value}"$'\nSECRET_SHOW_MEMO_SENTINEL' ;;
    *) printf '%s' "${RBW_VALUE:-fake-value}"$'\nhuman memo SECRET_MEMO_SENTINEL' ;;
  esac
}
case "$1 ${2:-}" in
  'list folders')
    case "${RBW_CASE:-ok}" in
      malformed) printf '[]' ;;
      folders_malformed) printf '%s\n' not-json ;;
      list_failure) printf '%s\n' SECRET_PARTIAL_LIST; printf '%s\n' SECRET_ERROR >&2; exit 1 ;;
      *) fixture | "$REAL_JQ" -sc '[.[][].folder | strings] | unique | map({object:"folder",id:("f:" + .),name:.}) + [{object:"folder",id:null,name:"No Folder"}]' ;;
    esac ;;
  'list items')
    if [ "${RBW_CASE:-ok}" = malformed ]; then fixture; exit 0; fi
    # shellcheck disable=SC2016 # jq variables
    fixture | "$REAL_JQ" -c --arg case "${RBW_CASE:-ok}" --arg notes "$(note)" 'map({object:"item",id,
      folderId:(if .folder == null then null elif $case == "unknown_folder" then "missing" else "f:" + .folder end),
      name,type:(if .type == "Note" then 2 elif .type == null then null else 1 end),
      notes:(if .folder == "other" then "SHOULD_NOT_APPEAR"
        elif $case == "show_notes_wrong" then [$notes]
        elif $case == "nul" or $case == "show_nul" then "before\u0000after\nSECRET_SHOW_MEMO_SENTINEL"
        else $notes end)})' ;;
  'unlock --raw')
    [ -z "${BW_SESSION:-}" ] || exit 4
    printf '%s\n' 'Master password prompt' >&2
    [ "${RBW_CASE:-ok}" != unlock_fail ] || exit 1
    printf '%s' "$UNLOCKED_SESSION" ;;
  'sync '|'get item') printf 'bw-output' ;;
  *) exit 2 ;;
esac
SH
chmod +x "$TMP/bin/"*
ln -s /bin/bash "$TMP/bin/bash"
ln -s "$ROOT/rbw-env" "$TMP/bin/rbw-env"
cp "$TMP/bin/bw" "$TMP/no-jq/bw"
cp "$TMP/bin/bw" "$TMP/bin/curl" "$TMP/no-jq-install/"
for command in brew apt-get apt yum dnf pacman sudo; do
  cat >"$TMP/no-jq-install/$command" <<'SH'
#!/bin/bash
printf '%s\n' "$0 $*" >>"$PACKAGE_LOG"
exit 99
SH
done
chmod +x "$TMP/no-jq-install/"*
cp "$TMP/bin/jq" "$TMP/with-deps/jq"
cp "$TMP/bin/bw" "$TMP/home/.local/bin/bw"

pass=0
fail() { printf 'not ok - %s\n' "$1"; exit 1; }
check() { name=$1; shift; "$@" || fail "$name"; pass=$((pass + 1)); printf 'ok %s - %s\n' "$pass" "$name"; }
run() { out=$1; err=$2; shift 2; PATH="$TMP/bin" /bin/bash "$ROOT/rbw-env" "$@" >"$out" 2>"$err"; }
run_complete() { out=$1; err=$2; shift 2; RBW_ENV_INTERNAL_COMPLETE=1 PATH="$TMP/bin" /bin/bash "$ROOT/rbw-env" __complete-show "$@" >"$out" 2>"$err"; }
run_tty() { out=$1; err=$2; shift 2; PATH="$TMP/bin" "$PYTHON3" "$TMP/pty-run.py" "$out" "$err" /bin/bash "$ROOT/rbw-env" "$@"; }
run_install() { PATH="$TMP/bin:/usr/bin:/bin:/sbin" HOME="$TMP/home" RBW_ENV_INSTALL_DIR="$TMP/install" RBW_ENV_ZSH_COMPLETION_DIR="$TMP/completions" /bin/bash "$ROOT/install.sh" >"$TMP/out" 2>"$TMP/err"; }
equals() { [ "$(cat "$1")" = "$2" ]; }
equals_sorted() { [ "$(sort "$1")" = "$2" ]; }
contains() { case $(cat "$1") in *"$2"*) return 0;; *) return 1;; esac; }
not_contains() { ! contains "$1" "$2"; }
count_log() { [ "$(grep -c "^$2$" "$1" || :)" -eq "$3" ]; }
count_prefix_log() { [ "$(grep -c "^$2" "$1" || :)" -eq "$3" ]; }

for lookup_mode in folder command list show completion; do
  : >"$BW_LOG"
  case $lookup_mode in
    folder) set -- target ;;
    command) set -- target -- show-env ;;
    list) set -- list ;;
    show) set -- show team/prod/API_TOKEN ;;
    completion) set -- __complete-show team/ ;;
  esac
  status=0
  RBW_ENV_INTERNAL_COMPLETE=1 RBW_CASE=list_failure run "$TMP/out" "$TMP/err" "$@" || status=$?
  if [ "$lookup_mode" = completion ]; then
    check "failed completion stays silent" test ! -s "$TMP/err"
    check "failed completion succeeds silently" test "$status" -eq 0
  else
    check "$lookup_mode list failure exits 1" test "$status" -eq 1
    # shellcheck disable=SC2016 # Backticks are literal expected guidance.
    check "$lookup_mode gives unlock guidance" contains "$TMP/err" 'run `rbw-env unlock` interactively'
    check "$lookup_mode hides upstream output" not_contains "$TMP/err" SECRET_
  fi
  check "$lookup_mode list failure emits no stdout or child output" test ! -s "$TMP/out"
  check "$lookup_mode does not retry a failed lookup" equals_sorted "$BW_LOG" $'list folders\nlist items'
done

: >"$BW_LOG"
run "$TMP/out" "$TMP/err" target || fail dotenv
check "bw Secure Note contract and first Notes line" equals "$TMP/out" "API_TOKEN='fake-value'"
check "exact folder only" not_contains "$TMP/out" SHOULD_NOT_APPEAR
check "a lookup makes exactly two bw calls" equals_sorted "$BW_LOG" $'list folders\nlist items'
for bad in unknown_folder folders_malformed; do
  if RBW_CASE=$bad run "$TMP/out" "$TMP/err" target; then fail "$bad accepted"; fi
  check "$bad fails generically" equals "$TMP/err" 'rbw-env: vault results are malformed'
  check "$bad emits no stdout" test ! -s "$TMP/out"
done

: >"$BW_LOG"
RBW_CASE=list_ok run "$TMP/out" "$TMP/err" list || fail "list selectors"
check "list prints a deterministic ASCII tree with a path/leaf collision" equals "$TMP/out" $'.\n|-- alpha/\n|   `-- A_KEY\n|-- team/\n|   |-- PROD/\n|   |   `-- Z_KEY\n|   `-- PROD\n`-- zeta/\n    `-- ROOT'
if RBW_CASE=list_empty_component run "$TMP/out" "$TMP/err" list; then fail "empty slash-separated component accepted"; fi
check "empty slash-separated components fail generically" equals "$TMP/err" 'rbw-env: list results are malformed or ambiguous'
check "empty slash-separated components emit no stdout" test ! -s "$TMP/out"
if RBW_CASE=list_duplicate run "$TMP/out" "$TMP/err" list; then fail "duplicate list selector accepted"; fi
check "duplicate list selector fails with a generic error" equals "$TMP/err" 'rbw-env: list results are malformed or ambiguous'
check "duplicate list selector emits no stdout" test ! -s "$TMP/out"
if RBW_CASE=list_duplicate_id run "$TMP/out" "$TMP/err" list; then fail "duplicate list id accepted"; fi
check "duplicate list id fails with a generic error" equals "$TMP/err" 'rbw-env: list results are malformed or ambiguous'
if RBW_CASE=list_malformed run "$TMP/out" "$TMP/err" list; then fail "malformed list metadata accepted"; fi
check "malformed list metadata fails without leaking metadata" not_contains "$TMP/err" SECRET_LIST_METADATA_SENTINEL
if RBW_CASE=list_ok run "$TMP/out" "$TMP/err" list extra; then fail "list extra argument accepted"; fi
check "list rejects extra arguments without output" test ! -s "$TMP/out"
if RBW_CASE=multi_list run "$TMP/out" "$TMP/err" list; then fail "multiple list documents accepted"; fi
check "list rejects multiple top-level documents without output" test ! -s "$TMP/out"

: >"$BW_LOG"
RBW_CASE=show_ok run "$TMP/out" "$TMP/err" show team/prod/API_TOKEN || fail "show selector"
check "show prints the raw first Notes line" equals "$TMP/out" 'show-value'
# shellcheck disable=SC2016 # Dollar text is literal show output test data.
raw_show_value=' raw $VALUE # = "quotes" '
RBW_CASE=show_ok RBW_VALUE=$raw_show_value run "$TMP/out" "$TMP/err" show team/prod/API_TOKEN || fail "show raw value"
check "show preserves the raw first-line value" equals "$TMP/out" "$raw_show_value"

for show_case in show_ambiguous show_missing show_wrong_type malformed; do
  : >"$BW_LOG"
  if RBW_CASE=$show_case run "$TMP/out" "$TMP/err" show team/prod/API_TOKEN; then fail "$show_case accepted"; fi
  check "$show_case resolution fails without stdout" test ! -s "$TMP/out"
  done
if RBW_CASE=multi_list run "$TMP/out" "$TMP/err" show team/prod/API_TOKEN; then fail "multiple show list documents accepted"; fi
check "show rejects multiple list documents without stdout" test ! -s "$TMP/out"
for show_case in show_notes_wrong show_empty show_nul; do
  if RBW_CASE=$show_case run "$TMP/out" "$TMP/err" show team/prod/API_TOKEN; then fail "$show_case accepted"; fi
  check "$show_case detail fails without stdout" test ! -s "$TMP/out"
  check "$show_case detail error does not leak values" not_contains "$TMP/err" show-value
  check "$show_case detail error does not leak memo content" not_contains "$TMP/err" SECRET_SHOW_MEMO_SENTINEL
done
for bad_selector in API_TOKEN /API_TOKEN team/prod/ team/prod/bad-key; do
  if RBW_CASE=show_ok run "$TMP/out" "$TMP/err" show "$bad_selector"; then fail "invalid show selector accepted"; fi
  check "invalid show selector fails without stdout" test ! -s "$TMP/out"
done
if RBW_CASE=show_ok run "$TMP/out" "$TMP/err" show; then fail "missing show selector accepted"; fi
check "show requires one selector" test ! -s "$TMP/out"
if RBW_CASE=show_ok run "$TMP/out" "$TMP/err" show team/prod/API_TOKEN extra; then fail "show extra argument accepted"; fi
check "show rejects extra arguments" test ! -s "$TMP/out"

# __complete-show is an internal, metadata-only contract used by _rbw-env.
: >"$BW_LOG"
RBW_CASE=completion run_complete "$TMP/out" "$TMP/err" 'env/' || fail "completion metadata projection"
check "completion returns only immediate hierarchical candidates including a folder/leaf collision" equals "$TMP/out" $'env/PROD\nenv/PROD/\nenv/ROOT\nenv/prod/\nenv/team space/'
RBW_CASE=completion run_complete "$TMP/out" "$TMP/err" 'env/team space/' || fail "completion deep prefix"
check "completion preserves spaces and special path characters" equals "$TMP/out" $'env/team space/CHILD\nenv/team space/deep:slash\\back/'
RBW_CASE=completion run_complete "$TMP/out" "$TMP/err" 'env/PROD' || fail "completion exact collision prefix"
check "completion preserves an exact leaf alongside its folder collision" equals "$TMP/out" $'env/PROD\nenv/PROD/'
check "completion uses one raw metadata listing per request" count_log "$BW_LOG" 'list items' 3
check "completion never unlocks" count_prefix_log "$BW_LOG" unlock 0
RBW_CASE=locked run_complete "$TMP/out" "$TMP/err" 'env/' || fail "locked completion should be silent success"
check "locked or unavailable completion returns no candidates" test ! -s "$TMP/out"
check "locked or unavailable completion returns no errors" test ! -s "$TMP/err"
check "locked completion does not retry" count_log "$BW_LOG" 'list items' 4
check "locked completion never invokes unlock" count_prefix_log "$BW_LOG" unlock 0
RBW_CASE=list_malformed run_complete "$TMP/out" "$TMP/err" 'env/' || fail "malformed completion should be silent success"
check "malformed completion returns no candidates" test ! -s "$TMP/out"
check "malformed completion leaks no metadata sentinel" not_contains "$TMP/err" SECRET_LIST_METADATA_SENTINEL
for completion_case in list_empty_component list_duplicate list_duplicate_id multi_list; do
  RBW_CASE=$completion_case run_complete "$TMP/out" "$TMP/err" 'env/' || fail "$completion_case completion should be silent success"
  check "$completion_case completion returns no candidates" test ! -s "$TMP/out"
  check "$completion_case completion returns no errors" test ! -s "$TMP/err"
done
RBW_ENV_INTERNAL_COMPLETE=1 PATH="$TMP/no-jq" /bin/bash "$ROOT/rbw-env" __complete-show env/ >"$TMP/out" 2>"$TMP/err" || fail "missing jq completion should be silent success"
check "missing jq completion returns no output" test ! -s "$TMP/out"
RBW_ENV_INTERNAL_COMPLETE=1 PATH="$TMP/with-deps" /bin/bash "$ROOT/rbw-env" __complete-show env/ >"$TMP/out" 2>"$TMP/err" || fail "missing bw completion should be silent success"
check "missing bw completion returns no output" test ! -s "$TMP/out"
: >"$BW_LOG"
if run_complete "$TMP/out" "$TMP/err"; then fail "completion missing prefix accepted"; fi
check "completion requires exactly one prefix" test ! -s "$TMP/out"
if run_complete "$TMP/out" "$TMP/err" env/ extra; then fail "completion extra argument accepted"; fi
check "completion rejects extra arguments before bw" count_prefix_log "$BW_LOG" '' 0

cat >"$TMP/zsh-completion-test.zsh" <<'ZSH'
source "$ROOT/_rbw-env"
_describe() {
  local array_name=$4
  local -a values=("${(@P)array_name}")
  print -rl -- "${values[@]%%:*}"
}
compadd() {
  while (( $# )) && [[ $1 != -- ]]; do shift; done
  (( $# )) && shift
  print -rl -- "$@"
}
words=(${(Q)${(z)LINE}})
[[ $LINE == *' ' ]] && words+=("")
CURRENT=${#words}
_rbw-env
ZSH
RBW_CASE=completion LINE='rbw-env show env/team\ space/' PATH="$TMP/bin" ROOT="$ROOT" /bin/zsh -f "$TMP/zsh-completion-test.zsh" >"$TMP/out" 2>"$TMP/err" || fail "zsh selector completion"
check "zsh completion passes candidates with spaces and special characters intact" equals "$TMP/out" $'env/team space/deep:slash\\back/\nenv/team space/CHILD'
RBW_CASE=completion LINE='rbw-env show env/ extra' PATH="$TMP/bin" ROOT="$ROOT" /bin/zsh -f "$TMP/zsh-completion-test.zsh" >"$TMP/out" 2>"$TMP/err" || fail "zsh argument scope"
check "zsh completion only completes the show selector argument" test ! -s "$TMP/out"
LINE='rbw-env ' PATH="$TMP/bin" ROOT="$ROOT" /bin/zsh -f "$TMP/zsh-completion-test.zsh" >"$TMP/out" 2>"$TMP/err" || fail "zsh top-level completion"
check "zsh completion exposes only minimal top-level commands" equals "$TMP/out" $'list\nshow\nunlock\nbw\n--folder'

RBW_CASE=reserved_list run "$TMP/out" "$TMP/err" --folder list || fail "reserved list folder escape"
check "reserved list folder remains available explicitly" equals "$TMP/out" "API_TOKEN='fake-value'"
RBW_CASE=reserved_show run "$TMP/out" "$TMP/err" --folder show -- show-env || fail "reserved show folder escape"
check "reserved show folder preserves command mode" equals "$TMP/out" $'TOKEN=fake-value\nargc=0'
RBW_CASE=reserved_internal run "$TMP/out" "$TMP/err" __complete-show || fail "internal command folder compatibility"
check "internal command spelling remains available as a normal folder" equals "$TMP/out" "API_TOKEN='fake-value'"

# shellcheck disable=SC2043 # Kept as a loop for further malformed cases.
for folder_case in folder_multi_list; do
  if RBW_CASE=$folder_case run "$TMP/out" "$TMP/err" target; then fail "$folder_case accepted in folder output mode"; fi
  check "$folder_case folder output fails without stdout" test ! -s "$TMP/out"
  if RBW_CASE=$folder_case run "$TMP/out" "$TMP/err" target -- show-env; then fail "$folder_case accepted in folder command mode"; fi
  check "$folder_case folder command fails before exec" test ! -s "$TMP/out"
  check "$folder_case folder errors do not leak values" not_contains "$TMP/err" fake-value
done

run_home_bin() { HOME="$TMP/home" PATH="$TMP/with-deps" BASH_ENV='' ENV='' REAL_JQ="$REAL_JQ" /bin/bash "$ROOT/rbw-env" target >"$TMP/out" 2>"$TMP/err"; equals "$TMP/out" "API_TOKEN='fake-value'"; }
check "bw resolves from conventional HOME user bin when PATH omits it" run_home_bin

# shellcheck disable=SC2016 # Dollar expressions are literal parser test data.
for value in ' leading' 'trailing ' ' before #' 'attached#' 'a"b' "a'b" '"matching"' "'matching'" 'a\b' '$BARE' '${BRACED}' 'a=b' $'tab\tvalue' '한글🔑'; do
  RBW_VALUE=$value run "$TMP/out" "$TMP/err" target || fail "first-line value output"
  EXPECTED=$value "$PYTHON3" "$TMP/output-contract.py" "$TMP/out" || fail "output byte contract"
done
check "output preserves first-line bytes, outer quotes and exactly one newline" true

# shellcheck disable=SC2016 # Literal argv verifies that no shell expansion occurs.
run "$TMP/out" "$TMP/err" target -- show-env 'two words' 'literal;$HOME' || fail inline
check "inline exec preserves environment and exact argv" equals "$TMP/out" $'TOKEN=fake-value\nargc=2\n<two words>\n<literal;$HOME>'
inline_value=$' raw \'value\' # \\$HOME=a=b '
RBW_VALUE=$inline_value run "$TMP/out" "$TMP/err" target -- show-env || fail "inline raw value"
inline_expected="TOKEN=$inline_value"$'\nargc=0'
check "inline exec preserves exact raw first-line value" equals "$TMP/out" "$inline_expected"

if PATH="$TMP/no-jq" /bin/bash "$ROOT/rbw-env" target >"$TMP/out" 2>"$TMP/err"; then fail "missing jq accepted"; fi
check "runtime missing jq gives actionable install-and-retry guidance" contains "$TMP/err" 'install jq with your system package manager'
check "runtime missing jq guidance names a macOS command" contains "$TMP/err" 'brew install jq'
: >"$PACKAGE_LOG"
if PATH="$TMP/no-jq-install" HOME="$TMP/home" RBW_ENV_INSTALL_DIR="$TMP/install" /bin/bash "$ROOT/install.sh" >"$TMP/out" 2>"$TMP/err"; then fail "installer missing jq accepted"; fi
check "installer missing jq gives actionable install-and-retry guidance" contains "$TMP/err" 'install jq with your system package manager'
check "installer missing jq guidance names a macOS command" contains "$TMP/err" 'brew install jq'
check "missing jq never invokes a package manager or sudo" test ! -s "$PACKAGE_LOG"
rm "$TMP/no-jq/bw"
if PATH="$TMP/no-jq" /bin/bash "$ROOT/rbw-env" target >"$TMP/out" 2>"$TMP/err"; then fail "missing bw accepted"; fi
check "missing bw is rejected" contains "$TMP/err" 'required command not found: bw'
rm -f "$KEYCHAIN"
: >"$BW_LOG"
if RBW_CASE=locked run "$TMP/out" "$TMP/err" target; then fail "noninteractive locked vault accepted"; fi
# shellcheck disable=SC2016 # Backticks are literal expected guidance.
check "noninteractive locked vault instructs explicit unlock" contains "$TMP/err" 'run `rbw-env unlock` interactively'
check "noninteractive locked vault never attempts unlock" count_prefix_log "$BW_LOG" unlock 0
check "noninteractive locked vault hides upstream errors" not_contains "$TMP/err" SECRET_
if RBW_CASE=interactive run "$TMP/out" "$TMP/err" unlock; then fail "noninteractive unlock accepted"; fi
check "unlock requires a terminal" contains "$TMP/err" 'interactive terminal'

: >"$SECURITY_LOG"
RBW_CASE=interactive run_tty "$TMP/out" "$TMP/err" target || fail "interactive locked vault did not unlock"
check "interactive locked vault emits dotenv after unlocking" equals "$TMP/out" "API_TOKEN='fake-value'"
check "interactive locked vault unlocks exactly once" count_log "$BW_LOG" 'unlock --raw' 1
check "unlock saves the session key in the keychain" equals "$KEYCHAIN" "$UNLOCKED_SESSION"
check "unlock keeps the session key out of argv" not_contains "$SECURITY_LOG" "$UNLOCKED_SESSION"
check "unlock keeps the session key out of stdout" not_contains "$TMP/out" "$UNLOCKED_SESSION"
check "unlock keeps the session key out of stderr" not_contains "$TMP/err" "$UNLOCKED_SESSION"
: >"$BW_LOG"
RBW_CASE=interactive run "$TMP/out" "$TMP/err" target || fail "saved session key"
check "a later noninteractive run reuses the saved key" equals "$TMP/out" "API_TOKEN='fake-value'"
check "a later run does not unlock again" count_prefix_log "$BW_LOG" unlock 0
printf 'other\n' >"$KEYCHAIN"
EXPECTED_SESSION=fromenv BW_SESSION=fromenv RBW_CASE=require_session run "$TMP/out" "$TMP/err" target || fail "BW_SESSION"
check "BW_SESSION takes precedence over the keychain" equals "$TMP/out" "API_TOKEN='fake-value'"
cat >"$TMP/bin/session-probe" <<'SH'
#!/bin/bash
printf '<%s>' "${BW_SESSION-unset}"
SH
chmod +x "$TMP/bin/session-probe"
BW_SESSION=fromenv run "$TMP/out" "$TMP/err" target -- session-probe || fail "session probe"
check "the session key never reaches the injected command" equals "$TMP/out" '<unset>'

: >"$BW_LOG"
RBW_CASE=interactive run_tty "$TMP/out" "$TMP/err" unlock || fail "unlock command"
check "unlock command unlocks then syncs" equals "$BW_LOG" $'unlock --raw\nsync'
check "unlock command writes nothing to stdout" test ! -s "$TMP/out"
: >"$BW_LOG"
RBW_CASE=passthrough run "$TMP/out" "$TMP/err" bw get item 'two words' || fail "bw passthrough"
check "bw passthrough preserves arguments" equals "$BW_LOG" 'get item two words'
check "bw passthrough preserves output" equals "$TMP/out" bw-output
status=0; run "$TMP/out" "$TMP/err" bw nope || status=$?
check "bw passthrough preserves the exit status" test "$status" -eq 2
if run "$TMP/out" "$TMP/err" bw; then fail "bare bw accepted"; fi
check "bw requires arguments" contains "$TMP/err" 'bw requires arguments'

for unlock_case in unlock_fail recheck_fail keychain_fail; do
  rm -f "$KEYCHAIN"; : >"$BW_LOG"
  if RBW_CASE=$unlock_case run_tty "$TMP/out" "$TMP/err" target; then fail "$unlock_case accepted"; fi
  case $unlock_case in
    recheck_fail) expected_error='remains locked or unavailable' ;;
    *) expected_error='interactive unlock failed' ;;
  esac
  check "$unlock_case attempts unlock once" count_log "$BW_LOG" 'unlock --raw' 1
  check "$unlock_case reports a generic failure" contains "$TMP/err" "$expected_error"
  check "$unlock_case hides the session key" not_contains "$TMP/err" "$UNLOCKED_SESSION"
  check "$unlock_case emits no secret output" test ! -s "$TMP/out"
done

for case_name in invalid emptykey duplicate empty nul malformed; do
  if RBW_CASE=$case_name run "$TMP/out" "$TMP/err" target; then fail "$case_name accepted"; fi
  check "$case_name input fails without value leakage" not_contains "$TMP/err" 'fake-value'
done
check "memo content never leaks on errors" not_contains "$TMP/err" SECRET_MEMO_SENTINEL

if run "$TMP/out" "$TMP/err" target --; then fail "missing command accepted"; fi
check "command omission after -- is rejected" contains "$TMP/err" 'command required after --'

: >"$RBW_CURL_LOG"
RBW_ENV_VERSION=main run_install || fail "fixed installer ref"
check "installer ignores mutable ref override and uses pinned commit" contains "$RBW_CURL_LOG" '/4e4f1f1571eade3eb7a793f9dcf3794783c1fc34/rbw-env'
check "installer downloads immutable completion" contains "$RBW_CURL_LOG" '/4e4f1f1571eade3eb7a793f9dcf3794783c1fc34/_rbw-env'
check "installer helper is current, not a stale release" cmp -s "$RBW_DOWNLOAD_SOURCE" "$ROOT/rbw-env"
check "installer completion is current, not a stale release" cmp -s "$RBW_COMPLETION_DOWNLOAD_SOURCE" "$ROOT/_rbw-env"
check "installer writes exact checked helper bytes" equals "$TMP/install/rbw-env" "$(cat "$RBW_DOWNLOAD_SOURCE")"
check "installer writes exact checked completion bytes" equals "$TMP/completions/_rbw-env" "$(cat "$RBW_COMPLETION_DOWNLOAD_SOURCE")"
rbw_hash=$(shasum -a 256 "$RBW_DOWNLOAD_SOURCE"); rbw_hash=${rbw_hash%% *}
completion_hash=$(shasum -a 256 "$RBW_COMPLETION_DOWNLOAD_SOURCE"); completion_hash=${completion_hash%% *}
check "installer embeds exact rbw-env checksum" contains "$ROOT/install.sh" "expected=$rbw_hash"
check "installer embeds exact completion checksum" contains "$ROOT/install.sh" "completion_expected=$completion_hash"
cp "$TMP/install/rbw-env" "$TMP/installed-before-failure"
cp "$TMP/completions/_rbw-env" "$TMP/completion-before-failure"
export RBW_TEST_COMPLETION_DEST="$TMP/completions/_rbw-env"
if RBW_CURL_CASE=corrupt run_install; then fail "checksum mismatch accepted"; fi
check "checksum mismatch preserves installed helper" equals "$TMP/install/rbw-env" "$(cat "$TMP/installed-before-failure")"
check "helper checksum mismatch preserves installed completion" equals "$TMP/completions/_rbw-env" "$(cat "$TMP/completion-before-failure")"
check "checksum failure does not leak downloaded bytes" not_contains "$TMP/err" SECRET_CORRUPT_DOWNLOAD
if RBW_CURL_CASE=corrupt_completion run_install; then fail "completion checksum mismatch accepted"; fi
check "completion checksum mismatch preserves installed helper" equals "$TMP/install/rbw-env" "$(cat "$TMP/installed-before-failure")"
check "completion checksum mismatch preserves installed completion" equals "$TMP/completions/_rbw-env" "$(cat "$TMP/completion-before-failure")"
check "completion checksum failure does not leak downloaded bytes" not_contains "$TMP/err" SECRET_CORRUPT_COMPLETION_DOWNLOAD
printf '%s\n' PREVIOUS_HELPER >"$TMP/install/rbw-env"
printf '%s\n' PREVIOUS_COMPLETION >"$TMP/completions/_rbw-env"
if RBW_MV_CASE=completion_fail run_install; then fail "completion replacement failure accepted"; fi
check "completion replacement failure rolls back helper" equals "$TMP/install/rbw-env" PREVIOUS_HELPER
check "completion replacement failure preserves completion" equals "$TMP/completions/_rbw-env" PREVIOUS_COMPLETION
: >"$RBW_CURL_LOG"
run_install || fail "safe staging install"
staging=''
completion_staging=''
staging_umask=''
completion_staging_umask=''
line_number=0
while IFS= read -r line; do
  line_number=$((line_number + 1))
  [ "$line_number" -eq 2 ] && staging=$line
  [ "$line_number" -eq 3 ] && staging_umask=$line
  [ "$line_number" -eq 5 ] && completion_staging=$line
  [ "$line_number" -eq 6 ] && completion_staging_umask=$line
done <"$RBW_CURL_LOG"
case $staging in "$TMP/install/.rbw-env."??????) :;; *) fail "installer staging is not mktemp-generated in install directory";; esac
case $completion_staging in "$TMP/completions/._rbw-env."??????) :;; *) fail "completion staging is not mktemp-generated in completion directory";; esac
check "installer uses private staging umask" test "$staging_umask" = 0077
check "completion installer uses private staging umask" test "$completion_staging_umask" = 0077
check "installed helper mode is executable" test "$(stat -f %Lp "$TMP/install/rbw-env")" = 755
check "installed completion mode is read-only to group and other" test "$(stat -f %Lp "$TMP/completions/_rbw-env")" = 644
if RBW_CURL_CASE=symlink run_install; then fail "symlink download accepted"; fi
check "non-regular download preserves installed helper" equals "$TMP/install/rbw-env" "$(cat "$TMP/installed-before-failure")"
check "temporary staging files are cleaned" test ! -e "$staging"
check "completion staging files are cleaned" test ! -e "$completion_staging"
if RBW_CURL_CASE=symlink_completion run_install; then fail "completion symlink download accepted"; fi
check "non-regular completion preserves installed helper" equals "$TMP/install/rbw-env" "$(cat "$TMP/installed-before-failure")"
check "non-regular completion preserves installed completion" equals "$TMP/completions/_rbw-env" "$(cat "$TMP/completion-before-failure")"
/bin/mv "$TMP/completions/_rbw-env" "$TMP/completion-before-directory"
mkdir "$TMP/completions/_rbw-env"
if run_install; then fail "completion directory destination accepted"; fi
check "completion directory destination fails generically" contains "$TMP/err" 'completion destination is not a regular file'
rmdir "$TMP/completions/_rbw-env"
/bin/mv "$TMP/completion-before-directory" "$TMP/completions/_rbw-env"
check "installer never edits zsh profile" equals "$TMP/home/.zshrc" PROFILE_SENTINEL

printf '1..%s\n' "$pass"
