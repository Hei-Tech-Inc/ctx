#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/core.sh
source "$ROOT_DIR/lib/core.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

pass() {
  echo "PASS: $*"
}

test_valid_env_keys() {
  is_valid_env_key "AWS_PROFILE" || fail "expected AWS_PROFILE to be valid"
  is_valid_env_key "_TOKEN1" || fail "expected _TOKEN1 to be valid"
  ! is_valid_env_key "1TOKEN" || fail "expected 1TOKEN to be invalid"
  ! is_valid_env_key "BAD-NAME" || fail "expected BAD-NAME to be invalid"
  pass "env key validation"
}

test_timeout_helper() {
  run_with_timeout 1 sleep 2 && fail "timeout should have failed"
  run_with_timeout 2 sleep 1 || fail "short command should complete"
  pass "timeout helper"
}

test_clone_extra_args_drop_url() {
  # Mirrors cmd_clone (non --): git clone <rewritten-url> only gets optional args after URL.
  local rest=(git@github.com:Org/repo.git my-dir)
  local url="${rest[0]}"
  local after=() _i
  for ((_i = 1; _i < ${#rest[@]}; _i++)); do
    after+=("${rest[_i]}")
  done
  [[ "$url" == "git@github.com:Org/repo.git" ]] || fail "url token"
  [[ ${#after[@]} -eq 1 && "${after[0]}" == "my-dir" ]] || fail "after argv: ${after[*]}"
  pass "clone extra args (drop URL)"
}

test_github_clone_url_for_profile() {
  local o
  o="$(github_clone_url_for_profile "acme" "git@github.com:Org/repo.git" "n")"
  [[ "$o" == "git@github-acme:Org/repo.git" ]] || fail "scp-style rewrite: $o"

  o="$(github_clone_url_for_profile "acme" "ssh://git@github.com/Org/repo" "n")"
  [[ "$o" == "git@github-acme:Org/repo.git" ]] || fail "ssh:// rewrite: $o"

  o="$(github_clone_url_for_profile "acme" "https://github.com/Org/repo" "y")"
  [[ "$o" == "git@github-acme:Org/repo.git" ]] || fail "https rewrite: $o"

  o="$(github_clone_url_for_profile "acme" "https://github.com/Org/repo" "n")"
  [[ "$o" == "https://github.com/Org/repo" ]] || fail "https passthrough: $o"

  o="$(github_clone_url_for_profile "acme" "https://example.com/x" "y")"
  [[ "$o" == "https://example.com/x" ]] || fail "non-github passthrough: $o"
  pass "github_clone_url_for_profile"
}

test_parse_ctx_version_from_core_sh_file() {
  local f v
  f="$(mktemp)"
  printf '# stub\nCTX_VERSION="9.8.7"\n' > "$f"
  v="$(parse_ctx_version_from_core_sh_file "$f")"
  rm -f "$f"
  [[ "$v" == "9.8.7" ]] || fail "version parse: expected 9.8.7 got '$v'"

  f="$(mktemp)"
  printf 'CTX_VERSION="1.2.3"\r\n' > "$f"
  v="$(parse_ctx_version_from_core_sh_file "$f")"
  rm -f "$f"
  [[ "$v" == "1.2.3" ]] || fail "CRLF version parse: got '$v'"
  pass "parse_ctx_version_from_core_sh_file"
}

test_secret_file_path() {
  (
    set -euo pipefail
    local ROOT td p
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    export CTX_DIR="$td"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    p="$(_secret_file "p1" "MY_KEY")"
    [[ "$p" == "$CTX_DIR/secrets/p1/MY_KEY" ]] || exit 1
    rm -rf "$td"
  ) || fail "secret file path"
  pass "secret file path (_secret_file)"
}

test_secret_provider_resolution() {
  (
    set -euo pipefail
    local ROOT td p
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    export CTX_DIR="$td"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    ctx_init_dirs
    p="$(ctx_secret_provider)"
    [[ "$p" == "auto" ]] || exit 1
    echo "secret_provider=file" >> "$CTX_CONFIG"
    p="$(ctx_secret_provider)"
    [[ "$p" == "file" ]] || exit 1
    echo "secret_provider=pass" > "$CTX_CONFIG"
    p="$(ctx_secret_provider)"
    [[ "$p" == "pass" ]] || exit 1
    rm -rf "$td"
  ) || fail "secret provider resolution"
  pass "secret provider resolution"
}

test_ctx_profile_read_work_dir() {
  local f wd
  f="$(mktemp)"
  {
    printf 'PROFILE_NAME=%q\n' "acme"
    printf 'WORK_DIR=%q\n' "/tmp/clients/acme corp"
  } > "$f"
  wd="$(ctx_profile_read_work_dir "$f")"
  rm -f "$f"
  [[ "$wd" == "/tmp/clients/acme corp" ]] || fail "ctx_profile_read_work_dir: got '$wd'"
  pass "ctx_profile_read_work_dir"
}

# VERSION is the Go build's version source; until lib/core.sh is deleted the
# two must agree.
test_version_file_matches_core_sh() {
  local file core
  file="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
  core="$(parse_ctx_version_from_core_sh_file "$ROOT_DIR/lib/core.sh")"
  [[ "$file" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail "VERSION is not a version: '$file'"
  [[ "$file" == "$core" ]] || fail "VERSION ($file) != CTX_VERSION in lib/core.sh ($core)"
  pass "VERSION matches lib/core.sh CTX_VERSION"
}

test_ctx_cli_version() {
  local out want
  want="$CTX_VERSION"
  out="$("$ROOT_DIR/bin/ctx" version 2>&1)" || fail "bin/ctx version exited non-zero"
  [[ "$out" == *"$want"* ]] || fail "ctx version output missing $want (got: $out)"
  pass "ctx CLI (bin/ctx version)"
}

test_ctx_rel_path_depth_under() {
  (
    set -euo pipefail
    local ROOT d
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    d="$(ctx_rel_path_depth_under "/tmp/a" "/tmp/a")"
    [[ "$d" == "0" ]] || exit 1
    d="$(ctx_rel_path_depth_under "/tmp/a/b" "/tmp/a")"
    [[ "$d" == "1" ]] || exit 1
    d="$(ctx_rel_path_depth_under "/tmp/a/b/c" "/tmp/a")"
    [[ "$d" == "2" ]] || exit 1
    d="$(ctx_rel_path_depth_under "/tmp/a/b/c/d" "/tmp/a")"
    [[ "$d" == "3" ]] || exit 1
    d="$(ctx_rel_path_depth_under "/tmp/other" "/tmp/a")"
    [[ "$d" == "-1" ]] || exit 1
  ) || fail "ctx_rel_path_depth_under"
  pass "ctx_rel_path_depth_under"
}

test_ctx_resolve_path_profile() {
  (
    set -euo pipefail
    local ROOT td prof want got _git_tpl
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    _git_tpl="$(mktemp -d)"
    mkdir -p "$_git_tpl/hooks"
    export GIT_TEMPLATE_DIR="$_git_tpl"
    prof="$td/profiles"
    mkdir -p "$prof"
    printf 'WORK_DIR=%q\n' "$td/root" >"$prof/short.conf"
    printf 'WORK_DIR=%q\n' "$td/root/client" >"$prof/long.conf"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    got="$(ctx_resolve_path_profile "$td/root/client/app" "$prof")"
    [[ "$got" == "long" ]] || exit 1

    mkdir -p "$td/w/repo/sub"
    git -C "$td/w/repo" init -q
    printf 'profile=short\n' >"$td/w/repo/.ctx"
    printf 'WORK_DIR=%q\n' "$td/w" >"$prof/short.conf"
    printf 'WORK_DIR=%q\n' "$td/w/repo" >"$prof/long.conf"
    got="$(ctx_resolve_path_profile "$td/w/repo/sub" "$prof")"
    [[ "$got" == "short" ]] || exit 1

    mkdir -p "$td/m/repo/deep"
    git -C "$td/m/repo" init -q
    printf 'profile=long\n' >"$td/m/repo/.ctx"
    printf 'profile=short\n' >"$td/m/repo/deep/.ctx"
    printf 'WORK_DIR=%q\n' "$td/m" >"$prof/short.conf"
    printf 'WORK_DIR=%q\n' "$td/m/repo" >"$prof/long.conf"
    got="$(ctx_resolve_path_profile "$td/m/repo/deep" "$prof")"
    [[ "$got" == "short" ]] || exit 1

    rm -f "$prof"/*.conf
    mkdir -p "$td/clients/hubtel/deep"
    printf 'WORK_DIR=%q\n' "$td/clients" >"$prof/deladetech.conf"
    printf 'PROFILE_NAME=hubtel\n' >"$prof/hubtel.conf"
    got="$(ctx_resolve_path_profile "$td/clients/hubtel/deep" "$prof")"
    [[ "$got" == "hubtel" ]] || exit 1

    got="$(ctx_resolve_path_profile "/nonexistent/nope/zz" "$prof")"
    [[ -z "$got" ]] || exit 1

    line="$(ctx_resolve_path_with_root "$td/clients/hubtel/deep" "$prof")"
    got="${line%%$'\t'*}"
    root="${line#*$'\t'}"
    [[ "$got" == "hubtel" ]] || exit 1
    [[ "$root" == "$td/clients/hubtel" ]] || exit 1

    rm -rf "$td" "${_git_tpl:-}"
  ) || fail "ctx_resolve_path_profile"
  pass "ctx_resolve_path_profile (prefix, sibling, .ctx, no match, with_root)"
}

test_cmd_workdir_prompt() {
  (
    set -euo pipefail
    local ROOT td out
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    export CTX_DIR="$td"
    mkdir -p "$td/profiles" "$td/clients/hubtel/deep"
    printf 'prompt_workdir_max_depth=5\n' >"$td/config"
    printf 'WORK_DIR=%q\n' "$td/clients" >"$td/profiles/deladetech.conf"
    printf 'PROFILE_NAME=hubtel\n' >"$td/profiles/hubtel.conf"
    cd "$td/clients/hubtel/deep"
    out="$("$ROOT/bin/ctx" workdir-prompt)"
    [[ "$out" == "work_dir='WORK_DIR=$td/clients/hubtel'" ]] || exit 1
    cd /
    out="$("$ROOT/bin/ctx" workdir-prompt)"
    [[ -z "$out" ]] || exit 1
    # R5: the last prompt_extra_paths entry counts (no trailing colon needed).
    mkdir -p "$td/x1" "$td/x2/sub"
    printf 'prompt_extra_paths=%s:%s\n' "$td/x1" "$td/x2" >"$td/config"
    cd "$td/x2/sub"
    out="$("$ROOT/bin/ctx" workdir-prompt)"
    [[ "$out" == "work_dir='WORK_DIR=$td/x2'" ]] || { echo "got: $out" >&2; exit 1; }
    cd "$td/x1"
    out="$("$ROOT/bin/ctx" workdir-prompt)"
    [[ "$out" == "work_dir='WORK_DIR=$td/x1'" ]] || exit 1
    rm -rf "$td"
  ) || fail "cmd_workdir_prompt"
  pass "workdir-prompt"
}

test_generate_mise_toml_matches_fixture() {
  (
    set -euo pipefail
    local ROOT td want got
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    mkdir -p "$td/w"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    generate_mise_toml "snap" "$td/w" "Test User" "test@example.com" "" "" "" "" "" ""
    want="$ROOT/test/fixtures/mise_generated_minimal.toml"
    got="$td/w/mise.toml"
    cmp -s "$want" "$got" || {
      diff -u "$want" "$got" >&2 || true
      exit 1
    }
    rm -rf "$td"
  ) || fail "generate_mise_toml golden mismatch"
  pass "generate_mise_toml matches fixture"
}

test_autoswitch_notify_default_off() {
  (
    set -euo pipefail
    local ROOT td
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    export CTX_DIR="$td"
    mkdir -p "$td"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    unset CTX_AUTOSWITCH_NOTIFY
    [[ "$(ctx_config_autoswitch_notify)" == "0" ]] || exit 1
    echo "autoswitch_notify=on" >"$td/config"
    [[ "$(ctx_config_autoswitch_notify)" == "1" ]] || exit 1
    echo "autoswitch_notify=off" >"$td/config"
    [[ "$(ctx_config_autoswitch_notify)" == "0" ]] || exit 1
    CTX_AUTOSWITCH_NOTIFY=1
    export CTX_AUTOSWITCH_NOTIFY
    [[ "$(ctx_config_autoswitch_notify)" == "1" ]] || exit 1
    rm -rf "$td"
  ) || fail "autoswitch_notify default/config/env"
  pass "autoswitch_notify default off"
}

test_base64_decode_gnu_style() {
  (
    set -euo pipefail
    local td
    td="$(mktemp -d)"
    # A strict decoder rejects stray padding and may print partial output on failure.
    mkdir -p "$td/bin"
    cat >"$td/bin/base64" <<'STUB'
#!/bin/sh
case "$1" in
  -d|--decode)
    case "$(cat)" in
      L3RtcC94) printf '/tmp/x' ;;
      L2E=) printf '/a' ;;
      *) printf partial; exit 1 ;;
    esac ;;
  *) exit 1 ;;
esac
STUB
    chmod +x "$td/bin/base64"
    [[ "$(PATH="$td/bin:$PATH" ctx_base64_decode 'L3RtcC94==')" == /tmp/x ]] || { echo "decoded twice or not at all"; exit 1; }
    [[ "$(PATH="$td/bin:$PATH" ctx_base64_decode L2E)" == /a ]] || exit 1
    [[ -z "$(PATH="$td/bin:$PATH" ctx_base64_decode invalid)" ]] || exit 1
    export CTX_DIR="$td/ctx" CTX_CONFIG="$td/ctx/config"
    mkdir -p "$CTX_DIR"
    printf 'manual_pwd=L3RtcC94\r\n' >"$CTX_CONFIG"
    [[ "$(PATH="$td/bin:$PATH" ctx_activation_get_manual_pwd)" == /tmp/x ]] || { echo "manual_pwd with CRLF"; exit 1; }
    rm -rf "$td"
  ) || fail "base64 decode (GNU style)"
  pass "manual_pwd decodes once with GNU base64 and CRLF config"
}

test_config_upsert_literal_values() {
  (
    set -euo pipefail
    local ROOT td got
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    export CTX_DIR="$td"
    # shellcheck source=../lib/core.sh
    source "$ROOT/lib/core.sh"
    printf 'active=x\nprompt_extra_paths=old\nprompt_extra_paths=dup\nwork_root=/w\n' >"$CTX_CONFIG"
    _ctx_config_upsert_line prompt_extra_paths '/a|b:/c&d:/e\f'
    [[ "$(grep -c '^prompt_extra_paths=' "$CTX_CONFIG")" == "1" ]] || exit 1
    got="$(grep '^prompt_extra_paths=' "$CTX_CONFIG")"
    [[ "$got" == 'prompt_extra_paths=/a|b:/c&d:/e\f' ]] || { echo "got: $got" >&2; exit 1; }
    grep -qx 'active=x' "$CTX_CONFIG" || exit 1
    grep -qx 'work_root=/w' "$CTX_CONFIG" || exit 1
    set_active_profile 'acme' 2>/dev/null
    grep -qx 'active=acme' "$CTX_CONFIG" || exit 1
    ! _ctx_config_upsert_line work_root $'two\nlines' 2>/dev/null || exit 1
    grep -qx 'work_root=/w' "$CTX_CONFIG" || exit 1
    rm -rf "$td"
  ) || fail "_ctx_config_upsert_line literal values"
  pass "config upsert writes values literally"
}

# The sourced-hook tests run in two modes: legacy (`CTX_CORE=off source
# lib/ctx_autoswitch.bash`, the shell hook) and, with bin/ctx-core built and CTX_CORE not
# off, core (a plain source: the shim evals ctx-core activate, the Go hook-env).
_t_hook_modes() {
  echo legacy
  if [[ "${CTX_CORE:-}" != off && -x "$ROOT_DIR/bin/ctx-core" ]]; then echo core; fi
}

# _t_source_hook MODE: source the autoswitch lib in MODE (in the calling shell).
_t_source_hook() {
  if [[ "$1" == legacy ]]; then
    # shellcheck source=../lib/ctx_autoswitch.bash
    CTX_CORE=off source "$ROOT_DIR/lib/ctx_autoswitch.bash"
    declare -F _ctx_profile_autoswitch >/dev/null || { echo "legacy hook not defined" >&2; return 1; }
  else
    # shellcheck source=../lib/ctx_autoswitch.bash
    source "$ROOT_DIR/lib/ctx_autoswitch.bash"
    declare -F _ctx_hook >/dev/null || { echo "the shim did not eval ctx-core activate" >&2; return 1; }
  fi
}

# _t_hook: one run of whichever hook _t_source_hook installed (as a prompt would).
_t_hook() {
  if declare -F _ctx_hook >/dev/null; then _ctx_hook; else _ctx_profile_autoswitch; fi
}

test_autoswitch_hook_resolution() {
  local mode
  for mode in $(_t_hook_modes); do
  (
    set -euo pipefail
    local td used
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/ctx"
    mkdir -p "$CTX_DIR/profiles" "$HOME/b/sub" "$td/w/a/deep" "$td/w/c d" "$td/w/clients/acme" "$td/w/mono/.git" "$td/w/mono/svc"
    : >"$CTX_DIR/config"
    printf 'WORK_DIR=%s\nGITHUB_USER=alice\n' "$td/w/a" >"$CTX_DIR/profiles/a.conf"
    # shellcheck disable=SC2016
    printf 'WORK_DIR="$HOME/b"\n' >"$CTX_DIR/profiles/b.conf"
    printf 'WORK_DIR=%q\n' "$td/w/c d" >"$CTX_DIR/profiles/c.conf"
    printf 'WORK_DIR=%s\n' "$td/w/clients" >"$CTX_DIR/profiles/broad.conf"
    printf 'PROFILE_NAME=acme\n' >"$CTX_DIR/profiles/acme.conf"
    printf 'WORK_DIR=%s\nGITHUB_USER="bob"\n' "$td/w/mono" >"$CTX_DIR/profiles/mono.conf"
    printf 'profile= a \r\n' >"$td/w/mono/svc/.ctx"
    used="$td/used"
    unset GH_TOKEN _CTX_GH_PROFILE CTX_ACTIVE_PROFILE
    # Stub binary on PATH: the legacy hook runs `command ctx use --eval bash <name>`, never a
    # shell function (the Go hook runs use in-process). gh is a stub binary for both.
    mkdir -p "$td/bin"
    cat >"$td/bin/ctx" <<'STUB'
#!/bin/sh
[ "$1" = use ] || exit 0
for a; do last=$a; done
printf '%s\n' "$last" >>"$CTX_TEST_USED"
STUB
    printf '#!/bin/sh\n[ "$1 $2 $3" = "auth token -u" ] && printf "tok-%%s" "$4"\n' >"$td/bin/gh"
    chmod +x "$td/bin/ctx" "$td/bin/gh"
    export PATH="$td/bin:$PATH" CTX_TEST_USED="$used"
    _t_source_hook "$mode" || exit 1
    _expect() {
      cd "$1"
      : >"$used"
      _t_hook 2>"$td/stderr"
      [[ "${CTX_ACTIVE_PROFILE:-}" == "$2" ]] || { echo "in $1: CTX_ACTIVE_PROFILE='${CTX_ACTIVE_PROFILE:-}' want '$2'" >&2; exit 1; }
      if [[ "$mode" == legacy ]]; then
        [[ "$(cat "$used")" == "$2" ]] || { echo "in $1: used='$(cat "$used")' want '$2'" >&2; exit 1; }
      fi
      [[ ! -s "$td/stderr" ]] || { echo "unexpected stderr: $(cat "$td/stderr")" >&2; exit 1; }
    }
    _expect "$td/w/a/deep" a
    [[ "$CTX_PROMPT_SHOW" == 1 && "$CTX_PROMPT_PROFILE" == a && "$CTX_PROMPT_WORK_DIR" == "$td/w/a" ]] || exit 1
    [[ "${GH_TOKEN:-}" == tok-alice ]] || { echo "GH_TOKEN in a: '${GH_TOKEN:-}'" >&2; exit 1; }
    _expect "$HOME/b/sub" b
    [[ -z "${GH_TOKEN:-}" && -z "${_CTX_GH_PROFILE:-}" ]] || { echo "GH_TOKEN kept in b" >&2; exit 1; }
    _expect "$td/w/c d" c
    _expect "$td/w/clients/acme" acme
    _expect "$td/w/mono/svc" a
    [[ "${GH_TOKEN:-}" == tok-alice ]] || exit 1
    _expect "$td/w/mono" mono
    [[ "${GH_TOKEN:-}" == tok-bob ]] || { echo "GH_TOKEN in mono: '${GH_TOKEN:-}'" >&2; exit 1; }
    cd "$td"
    _t_hook
    [[ -z "${GH_TOKEN:-}" && -z "${CTX_ACTIVE_PROFILE:-}" ]] || { echo "GH_TOKEN or CTX_ACTIVE_PROFILE kept outside profiles" >&2; exit 1; }
    export GH_TOKEN=mine
    _expect "$td/w/a/deep" a
    [[ "$GH_TOKEN" == mine ]] || { echo "user GH_TOKEN overwritten" >&2; exit 1; }
    rm -rf "$td"
  ) || fail "autoswitch hook resolution ($mode)"
  done
  pass "autoswitch hook resolution (plain, \$HOME, escaped, sibling, .ctx, per-shell GH_TOKEN; legacy hook and ctx-core)"
}

test_trailing_slash_work_dir() {
  (
    set -euo pipefail
    local td mode out rc used
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
    unset GIT_COMMITTER_EMAIL CTX_GUARD
    mkdir -p "$CTX_DIR/profiles" "$td/w/acme/r"
    : >"$CTX_DIR/config"
    printf 'GIT_EMAIL=dev@acme.com\nWORK_DIR="%s/"\n' "$td/w/acme" >"$CTX_DIR/profiles/acme.conf"
    git -C "$td/w/acme/r" init -q
    # Library resolvers
    [[ "$(ctx_profile_read_work_dir "$CTX_DIR/profiles/acme.conf")" == "$td/w/acme" ]] || { echo "read_work_dir keeps slash"; exit 1; }
    [[ "$(ctx_resolve_path_with_root "$td/w/acme/r" "$CTX_DIR/profiles")" == "acme"$'\t'"$td/w/acme" ]] || { echo "resolve keeps slash"; exit 1; }
    printf 'WORK_DIR=/\n' >"$td/root.conf"
    [[ "$(ctx_profile_read_work_dir "$td/root.conf")" == "/" ]] || { echo "root WORK_DIR trimmed"; exit 1; }
    # Guard in both modes
    for mode in off default; do
      rc=0
      if [[ $mode == off ]]; then
        out="$(cd "$td/w/acme/r" && GIT_AUTHOR_EMAIL=x@y.z CTX_CORE=off "$ROOT_DIR/bin/ctx" guard check pre-commit 2>&1)" || rc=$?
      else
        out="$(cd "$td/w/acme/r" && env -u CTX_CORE GIT_AUTHOR_EMAIL=x@y.z "$ROOT_DIR/bin/ctx" guard check pre-commit 2>&1)" || rc=$?
      fi
      [[ $rc -ne 0 && "$out" == *"commit blocked"* ]] || { echo "guard ($mode): rc=$rc out=$out"; exit 1; }
    done
    # Autoswitch hook (legacy: a stub ctx on PATH logs the use; ctx-core: use runs in-process)
    used="$td/used"
    # Stub binary on PATH: the hook runs `command ctx use --eval bash <name>`, never a shell function.
    mkdir -p "$td/bin"
    cat >"$td/bin/ctx" <<'STUB'
#!/bin/sh
[ "$1" = use ] || exit 0
for a; do last=$a; done
printf '%s\n' "$last" >>"$CTX_TEST_USED"
STUB
    chmod +x "$td/bin/ctx"
    export PATH="$td/bin:$PATH" CTX_TEST_USED="$used"
    for mode in $(_t_hook_modes); do
      (
        unset CTX_ACTIVE_PROFILE
        _t_source_hook "$mode" || exit 1
        cd "$td/w/acme/r"
        : >"$used"
        _t_hook 2>/dev/null
        [[ "${CTX_ACTIVE_PROFILE:-}" == acme ]] || { echo "autoswitch ($mode): CTX_ACTIVE_PROFILE='${CTX_ACTIVE_PROFILE:-}'"; exit 1; }
        [[ "$mode" != legacy || "$(cat "$used")" == acme ]] || { echo "autoswitch: '$(cat "$used")'"; exit 1; }
      ) || exit 1
    done
    rm -rf "$td"
  ) || fail "trailing-slash WORK_DIR"
  pass "trailing-slash WORK_DIR matches in Bash and Go (resolver, guard, autoswitch)"
}

test_dashboard_and_diagnostics() {
  (
    local td rc=0
    td="$(mktemp -d)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td" CTX_DIR="$td/.ctx"
    mkdir -p "$CTX_DIR/profiles"
    "$ROOT_DIR/bin/ctx" dashboard | grep -q 'No profiles yet' || exit 1
    printf 'PROFILE_NAME=acme\nGIT_EMAIL=dev@example.test\nKUBE_CONTEXT=staging\n' >"$CTX_DIR/profiles/acme.conf"
    printf 'active=acme\n' >"$CTX_DIR/config"
    "$ROOT_DIR/bin/ctx" dashboard >"$td/view" || exit 1
    grep -Fqx 'acme  [active]' "$td/view" && grep -Fqx '  Kubernetes  staging' "$td/view" || exit 1
    "$ROOT_DIR/bin/ctx" -q verify --json >"$td/json" || rc=$?
    [[ "$rc" == 1 ]] || exit 1
    python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); assert (r["version"],r["command"])==(1,"verify"); assert {"pass","warning"}=={c["level"] for c in r["checks"]}' "$td/json" || exit 1
    _t_doctor_tools "$td/tools"
    PATH="$td/tools:$PATH" "$ROOT_DIR/bin/ctx" --json doctor >"$td/json" || exit 1
    python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); assert (r["version"],r["command"])==(1,"doctor"); assert any(c["level"]=="warning" for c in r["checks"])' "$td/json"
  ) || fail "dashboard and diagnostic JSON"
  pass "dashboard and diagnostic JSON"
}

test_config_write_contract() {
  (
    local td
    td="$(mktemp -d)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td" CTX_DIR="$td/.ctx"
    mkdir -p "$CTX_DIR"
    printf '# user settings\nautoswitch_notify=off\n\nwork_root=/work\nautoswitch_notify=off\n' >"$CTX_DIR/config"
    "$ROOT_DIR/bin/ctx" config autoswitch-notify on >/dev/null || exit 1
    "$ROOT_DIR/bin/ctx" config secret-provider file >/dev/null || exit 1
    diff -u "$ROOT_DIR/test/fixtures/config_after_updates" "$CTX_DIR/config"
  ) || fail "config write contract"
  pass "config replaces duplicate keys and appends new keys while preserving user lines"
}

test_setup_scope_clone_batch() {
  (
    set -euo pipefail
    local ROOT td home cfg
    ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    td="$(mktemp -d)"
    home="$td/home"
    mkdir -p "$home/.ssh"
    chmod 700 "$home/.ssh"
    ssh-keygen -t ed25519 -f "$home/.ssh/id_testclone" -N "" -q
    export HOME="$home"
    export CTX_DIR="$home/.ctx"
    printf 'Host personal\n  User developer\n' >"$home/.ssh/config"
    cfg="$td/clone.conf"
    cat >"$cfg" <<EOF
SETUP_SCOPE=clone
PROFILE_NAME=cloneonly
SSH_MODE=existing
SSH_KEY_PATH=$home/.ssh/id_testclone
AUTO_CONFIRM=true
EOF
    "$ROOT/bin/ctx" setup --config "$cfg" --yes </dev/null >/dev/null || exit 1
    [[ -f "$CTX_DIR/profiles/cloneonly.conf" ]] || exit 1
    local file
    for file in config ctx_config; do
      # Expand only the HOME placeholder in the golden SSH files.
      awk -F '@HOME@' 'NF == 2 { print $1 ENVIRON["HOME"] $2; next } { print }' \
        "$ROOT/test/fixtures/ssh_$file" >"$td/expected" || exit 1
      diff -u "$td/expected" "$home/.ssh/$file" || exit 1
    done
    # Only the profile-rewritten SSH URL can reach the local fixture.
    export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$home/.gitconfig" GIT_ALLOW_PROTOCOL=file
    git init -q "$td/source" || exit 1
    git -C "$td/source" -c user.name=Fixture -c user.email=fixture@example.test \
      commit -q --allow-empty -m fixture || exit 1
    git config --global url."file://$td/source".insteadOf 'git@github-cloneonly:Org/repo.git' || exit 1
    "$ROOT/bin/ctx" clone -p cloneonly 'git@github.com:Org/repo.git' "$td/checkout" </dev/null || exit 1
    [[ "$(git -C "$td/checkout" rev-parse HEAD)" == "$(git -C "$td/source" rev-parse HEAD)" ]] || exit 1
    [[ "$(git -C "$td/checkout" config remote.origin.url)" == 'git@github-cloneonly:Org/repo.git' ]] || exit 1
    rm -rf "$td"
  ) || fail "setup SETUP_SCOPE=clone batch"
  pass "setup scope clone (batch)"
}

test_ctx_json_list_and_status() {
  (
    set -euo pipefail
    local td out
    td="$(mktemp -d)"
    export CTX_DIR="$td"
    mkdir -p "$td/profiles"
    {
      printf 'PROFILE_NAME=%q\n' "alpha"
      printf 'GIT_NAME=%q\n' "A User"
      printf 'GIT_EMAIL=%q\n' "a@example.com"
      printf 'WORK_DIR=%q\n' "$td/w"
    } >"$td/profiles/alpha.conf"
    : >"$td/config"
    out="$("$ROOT_DIR/bin/ctx" list --json 2>&1)" || exit 1
    echo "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["command"]=="list" and "version" in d and len(d["profiles"])==1 and d["profiles"][0]["name"]=="alpha" and d["profiles"][0]["active"] is False' || exit 1
    out="$("$ROOT_DIR/bin/ctx" --json status 2>&1)" || exit 1
    echo "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["command"]=="status" and d["active"] is None' || exit 1
    echo "active=alpha" >>"$td/config"
    out="$("$ROOT_DIR/bin/ctx" --json status 2>&1)" || exit 1
    echo "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["command"]=="status" and d["active"]=="alpha" and d["git_email"]=="a@example.com"' || exit 1
    rm -rf "$td"
  ) || fail "ctx --json list / status"
  pass "ctx JSON list and status"
}

test_guard_git_hooks() {
  (
    set -euo pipefail
    local td hooks repo out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
    export PATH="$ROOT_DIR/bin:$PATH"
    unset GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL CTX_GUARD
    mkdir -p "$CTX_DIR/profiles" "$td/w/acme/r" "$td/w/other" "$td/elsewhere"
    printf 'GIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "$td/w/acme" >"$CTX_DIR/profiles/acme.conf"
    printf 'WORK_DIR=%s\n' "$td/w/other" >"$CTX_DIR/profiles/other.conf"
    : >"$CTX_DIR/config"
    git config --global user.name Tester
    git config --global user.email me@personal.com

    ctx guard install >/dev/null
    hooks="$(git config --global --get core.hooksPath)"
    [[ "$hooks" == "$CTX_DIR/git-hooks" && -x "$hooks/pre-commit" && -x "$hooks/commit-msg" ]] \
      || { echo "install: hooksPath=$hooks"; exit 1; }

    repo="$td/w/acme/r"
    git -C "$repo" init -q
    if out="$(git -C "$repo" commit -q --allow-empty -m wrong 2>&1)"; then
      echo "wrong-email commit was allowed"; exit 1
    fi
    [[ "$out" == *"commit blocked"*"dev@acme.com"*"git config user.email"* ]] || { echo "message: $out"; exit 1; }
    git -C "$repo" config user.email other@corp.com
    out="$(git -C "$repo" commit -q --allow-empty -m wrong 2>&1)" && { echo "local override allowed"; exit 1; }
    [[ "$out" == *"--unset user.email"* ]] || { echo "local hint: $out"; exit 1; }
    CTX_GUARD=off git -C "$repo" commit -q --allow-empty -m bypass || { echo "CTX_GUARD=off"; exit 1; }

    git -C "$repo" config user.email DEV@acme.com
    printf '#!/bin/sh\ntouch "%s/chained"\n' "$td" >"$repo/.git/hooks/pre-commit"
    chmod +x "$repo/.git/hooks/pre-commit"
    git -C "$repo" commit -q --allow-empty -m ok || { echo "matching email blocked"; exit 1; }
    [[ -f "$td/chained" ]] || { echo "repo hook not chained"; exit 1; }

    (cd "$repo" && ctx guard check pre-push origin git@github-acme:org/r.git) || { echo "own alias blocked"; exit 1; }
    (cd "$repo" && ctx guard check pre-push origin git@github-other:org/r.git 2>/dev/null) && { echo "other alias allowed"; exit 1; }
    (cd "$repo" && "$hooks/pre-push" origin ssh://git@github-other/org/r.git </dev/null 2>/dev/null) \
      && { echo "pre-push stub did not block"; exit 1; }

    git -C "$td/elsewhere" init -q
    git -C "$td/elsewhere" commit -q --allow-empty -m free || { echo "repo outside profiles blocked"; exit 1; }

    ctx guard uninstall >/dev/null
    [[ -z "$(git config --global --get core.hooksPath || true)" && ! -e "$hooks" ]] || { echo "uninstall"; exit 1; }
    git config --global core.hooksPath "$td/mine"
    ctx guard install >/dev/null 2>&1 && { echo "overwrote foreign hooksPath"; exit 1; }
    [[ "$(git config --global --get core.hooksPath)" == "$td/mine" ]] || exit 1
    rm -rf "$td"
  ) || fail "ctx guard git hooks"
  pass "ctx guard (commit email, push alias, chaining, bypass, uninstall)"
}

test_git_identity_github_rewrite() {
  (
    set -euo pipefail
    local td id
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
    # shellcheck source=../lib/core.sh
    source "$ROOT_DIR/lib/core.sh"
    CTX_SSH_CONFIG="$HOME/.ssh/ctx_config"
    mkdir -p "$HOME/.ssh" "$HOME/.config/git" "$td/w/acme/r" "$td/out/r"
    id="$HOME/.config/git/ctx-acme"
    git config --file "$id" user.email dev@acme.com
    printf '[includeIf "gitdir:%s/"]\n\tpath = %s\n' "$td/w/acme" "$id" >"$HOME/.gitconfig"

    ctx_git_identity_set_rewrite acme
    [[ -z "$(git config --file "$id" --get-all url.git@github-acme:.insteadOf || true)" ]] \
      || { echo "rewrite added without SSH host"; exit 1; }

    printf 'Host github-acme\n  HostName github.com\n' >"$CTX_SSH_CONFIG"
    ctx_git_identity_set_rewrite acme
    ctx_git_identity_set_rewrite acme
    [[ "$(git config --file "$id" --get-all url.git@github-acme:.insteadOf | wc -l | tr -d ' ')" == 2 ]] \
      || { echo "rewrite not idempotent"; exit 1; }

    git -C "$td/w/acme/r" init -q
    git -C "$td/w/acme/r" remote add origin git@github.com:org/r.git
    [[ "$(git -C "$td/w/acme/r" ls-remote --get-url origin)" == "git@github-acme:org/r.git" ]] \
      || { echo "inside: $(git -C "$td/w/acme/r" ls-remote --get-url origin)"; exit 1; }
    git -C "$td/w/acme/r" remote set-url origin ssh://git@github.com/org/r.git
    [[ "$(git -C "$td/w/acme/r" ls-remote --get-url origin)" == "git@github-acme:org/r.git" ]] \
      || { echo "ssh:// form not rewritten"; exit 1; }

    git -C "$td/out/r" init -q
    git -C "$td/out/r" remote add origin git@github.com:org/r.git
    [[ "$(git -C "$td/out/r" ls-remote --get-url origin)" == "git@github.com:org/r.git" ]] \
      || { echo "rewrite leaked outside WORK_DIR"; exit 1; }
    rm -rf "$td"
  ) || fail "git identity github.com rewrite"
  pass "git identity rewrites github.com to github-<profile> inside WORK_DIR only"
}

test_ctx_run_env_agent_rules() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" PATH="$td/bin:$ROOT_DIR/bin:$PATH"
    unset GH_TOKEN AWS_PROFILE GIT_AUTHOR_EMAIL
    mkdir -p "$CTX_DIR/profiles" "$CTX_DIR/secrets/acme" "$td/bin" "$HOME/.ssh" "$td/w/acme/r"
    : >"$HOME/.ssh/id_acme"
    printf '#!/bin/sh\n[ "$1 $2 $3" = "auth token -u" ] && printf "tok-%%s" "$4"\n' >"$td/bin/gh"
    chmod +x "$td/bin/gh"
    {
      printf 'GIT_NAME=%q\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "Dev One" "$td/w/acme"
      printf 'GITHUB_USER=acme-dev\nAWS_PROFILE_NAME=acme-prod\nSSH_KEY_PATH=%s\n' "$HOME/.ssh/id_acme"
      printf 'SECRET_KEYS=API_KEY\nEXTRA_ENVS=%q\n' $'FOO=bar baz\n'
    } >"$CTX_DIR/profiles/acme.conf"
    printf 'secret_provider=file\n' >"$CTX_DIR/config"
    printf 's3cret' >"$CTX_DIR/secrets/acme/API_KEY"
    cd "$td/w/acme/r"

    out="$(ctx run -- env)"
    for want in CTX_ACTIVE_PROFILE=acme "GIT_AUTHOR_NAME=Dev One" GIT_COMMITTER_EMAIL=dev@acme.com \
      GH_TOKEN=tok-acme-dev AWS_PROFILE=acme-prod "FOO=bar baz" API_KEY=s3cret; do
      grep -qxF "$want" <<<"$out" || { echo "run env missing: $want"; exit 1; }
    done
    grep -q '^GIT_SSH_COMMAND=ssh -i .*id_acme -o IdentitiesOnly=yes$' <<<"$out" || { echo "GIT_SSH_COMMAND"; exit 1; }
    [[ "$(ctx run -- printf '%s,' --json -q --dry-run)" == "--json,-q,--dry-run," ]] || { echo "flags not passed through"; exit 1; }
    (cd "$td" && ctx run -p acme -- sh -c 'printf %s "$AWS_PROFILE"' | grep -qx acme-prod) || { echo "-p outside folder"; exit 1; }

    printf '#!/bin/sh\necho rel-ran\n' >reltool && chmod +x reltool
    [[ "$(PATH=".:$PATH" ctx run -- reltool)" == rel-ran ]] || { echo "run: relative PATH entry"; exit 1; }
    printf 'echo ns-ran "$1"\n' >ns.sh && chmod +x ns.sh
    [[ "$(ctx run -- ./ns.sh a)" == "ns-ran a" ]] || { echo "run: script without shebang"; exit 1; }
    rm -f reltool ns.sh

    out="$(ctx env)"
    grep -q API_KEY <<<"$out" && { echo "env printed secrets without --secrets"; exit 1; }
    (eval "$out"; [[ "$GIT_AUTHOR_NAME" == "Dev One" && "$FOO" == "bar baz" ]]) || { echo "env eval"; exit 1; }
    grep -qxF "set -gx GIT_AUTHOR_NAME 'Dev One'" <<<"$(ctx env --fish)" || { echo "env --fish"; exit 1; }
    grep -q '^export API_KEY=s3cret$' <<<"$(ctx env --secrets)" || { echo "env --secrets"; exit 1; }

    printf '# Project\n\nKeep me.\n' >"$td/w/acme/r/AGENTS.md"
    git -C "$td/w/acme/r" init -q
    ctx agent-rules --write >/dev/null
    ctx agent-rules --write >/dev/null
    [[ "$(grep -c 'BEGIN ctx agent rules' AGENTS.md)" == 1 ]] || { echo "agent rules duplicated"; exit 1; }
    grep -q 'Keep me.' AGENTS.md && grep -q 'ctx run -- <command>' AGENTS.md || { echo "agent rules content"; exit 1; }
    rm -rf "$td"
  ) || fail "ctx run / env / agent-rules"
  pass "ctx run, env (bash, fish, secrets opt-in) and agent-rules"
}

test_setup_commit_signing() {
  (
    set -euo pipefail
    local td id cfg
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
    mkdir -p "$HOME/.ssh" "$td/w/acme/r"
    chmod 700 "$HOME/.ssh"
    ssh-keygen -t ed25519 -f "$HOME/.ssh/id_acme" -N "" -q
    cfg="$td/s.conf"
    {
      printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "$td/w/acme"
      printf 'IMPORT_MODE=manual\nSSH_MODE=existing\nSSH_KEY_PATH=%s\n' "$HOME/.ssh/id_acme"
      printf 'SIGNING_FORMAT=ssh\nAUTO_CONFIRM=true\n'
    } >"$cfg"
    "$ROOT_DIR/bin/ctx" --no-gum setup --config "$cfg" --yes >/dev/null 2>&1 || { echo "setup failed"; exit 1; }
    id="$HOME/.config/git/ctx-acme"
    [[ "$(git config --file "$id" gpg.format)" == ssh \
      && "$(git config --file "$id" user.signingkey)" == "$HOME/.ssh/id_acme" \
      && "$(git config --file "$id" commit.gpgsign)" == true ]] || { echo "identity file: $(cat "$id")"; exit 1; }
    grep -q '^SIGNING_FORMAT=ssh$' "$CTX_DIR/profiles/acme.conf" || { echo "profile conf"; exit 1; }

    git -C "$td/w/acme/r" init -q
    git -C "$td/w/acme/r" commit -q --allow-empty -m signed || { echo "signed commit failed"; exit 1; }
    git -C "$td/w/acme/r" cat-file -p HEAD | grep -q '^gpgsig -----BEGIN SSH SIGNATURE' || { echo "commit not signed"; exit 1; }

    sed -i.bak 's/^SIGNING_FORMAT=ssh$/SIGNING_FORMAT=gpg/' "$cfg"
    printf 'OVERWRITE=true\n' >>"$cfg"
    "$ROOT_DIR/bin/ctx" --no-gum setup --config "$cfg" --yes >/dev/null 2>&1 && { echo "gpg without key accepted"; exit 1; }
    sed -i.bak 's/^SIGNING_FORMAT=gpg$/SIGNING_FORMAT=none/' "$cfg"
    "$ROOT_DIR/bin/ctx" --no-gum setup --config "$cfg" --yes >/dev/null 2>&1 || { echo "re-setup failed"; exit 1; }
    [[ -z "$(git config --file "$id" --get commit.gpgsign || true)" ]] || { echo "signing not removed"; exit 1; }
    rm -rf "$td"
  ) || fail "setup commit signing"
  pass "setup commit signing (ssh signs commits, gpg needs a key, none removes it)"
}

test_use_keeps_user_agent_keys() {
  (
    set -euo pipefail
    local td k
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" PATH="$ROOT_DIR/bin:$PATH" CTX_QUIET=1
    mkdir -p "$CTX_DIR/profiles" "$HOME/.ssh"
    eval "$(ssh-agent -s -a "/tmp/ctx-agent.$$")" >/dev/null
    trap 'ssh-agent -k >/dev/null 2>&1; rm -rf "$td" "/tmp/ctx-agent.$$"' EXIT
    for k in own acme beta; do
      ssh-keygen -t ed25519 -f "$HOME/.ssh/id_$k" -N "" -q
      mkdir -p "$td/w/$k"
      printf 'GIT_NAME=Dev\nGIT_EMAIL=dev@%s.com\nWORK_DIR=%s\nSSH_KEY_PATH=%s\n' \
        "$k" "$td/w/$k" "$HOME/.ssh/id_$k" >"$CTX_DIR/profiles/$k.conf"
    done
    in_agent() { ssh-add -l 2>/dev/null | grep -qF "$(ssh-keygen -lf "$HOME/.ssh/id_$1.pub" | awk '{print $2}')"; }
    ssh-add -q "$HOME/.ssh/id_own" 2>/dev/null

    ctx use acme >/dev/null 2>&1
    in_agent own && in_agent acme || { echo "use acme: $(ssh-add -l)"; exit 1; }
    ctx use beta >/dev/null 2>&1
    in_agent own && in_agent beta && ! in_agent acme || { echo "use beta: $(ssh-add -l)"; exit 1; }
    ctx deactivate >/dev/null 2>&1
    in_agent own && ! in_agent beta || { echo "deactivate: $(ssh-add -l)"; exit 1; }
    ctx use own >/dev/null 2>&1
    ctx deactivate >/dev/null 2>&1
    in_agent own || { echo "removed the user's own key"; exit 1; }
  ) || fail "ctx use keeps user agent keys"
  pass "ctx use adds the profile SSH key without flushing the agent; deactivate removes only ctx's key"
}

test_core_forward_fallback() {
  (
    set -euo pipefail
    local td out want rc
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export CTX_DIR="$td/ctx" HOME="$td/home"
    unset CTX_CORE # the suite may run with CTX_CORE=off; this test sets it where needed
    mkdir -p "$CTX_DIR/profiles" "$HOME"
    printf 'PROFILE_NAME=alpha\nGIT_NAME=A\nGIT_EMAIL=a@example.com\n' >"$CTX_DIR/profiles/alpha.conf"
    : >"$CTX_DIR/config"
    want="$(CTX_CORE=off "$ROOT_DIR/bin/ctx" --json list)"
    [[ "$want" == *'"command"'*'list'* ]] || { echo "bash json: $want"; exit 1; }
    # implements exits 1: Bash runs, silently
    cat >"$td/fakeno" <<EOS
#!/usr/bin/env bash
echo "\$*" >>"$td/calls"
exit 1
EOS
    chmod +x "$td/fakeno"
    out="$(CTX_CORE_BIN="$td/fakeno" "$ROOT_DIR/bin/ctx" --json list 2>"$td/err")"
    [[ "$out" == "$want" ]] || { echo "fallback: $out"; exit 1; }
    [[ ! -s "$td/err" ]] || { echo "fallback stderr: $(cat "$td/err")"; exit 1; }
    [[ "$(cat "$td/calls")" == "implements list --json" ]] || { echo "calls: $(cat "$td/calls")"; exit 1; }
    # CTX_CORE=off: Bash JSON and the fake is never called
    rm -f "$td/calls"
    out="$(CTX_CORE=off CTX_CORE_BIN="$td/fakeno" "$ROOT_DIR/bin/ctx" --json list)"
    [[ "$out" == "$want" ]] || { echo "off: $out"; exit 1; }
    [[ ! -e "$td/calls" ]] || { echo "CTX_CORE=off still called ctx-core"; exit 1; }
    # Non-executable CTX_CORE_BIN: Bash
    printf '#!/usr/bin/env bash\necho GO\n' >"$td/noexec"
    chmod -x "$td/noexec"
    out="$(CTX_CORE_BIN="$td/noexec" "$ROOT_DIR/bin/ctx" --json list 2>/dev/null)"
    [[ "$out" == "$want" ]] || { echo "noexec: $out"; exit 1; }
    # implements exits 0: ctx-core runs with the exported env
    cat >"$td/fakego" <<'EOS'
#!/usr/bin/env bash
[[ "$1" == implements ]] && exit 0
echo "GO $*"
echo "env $CTX_VERSION|$CTX_DIR|$CTX_BIN_PATH" >&2
EOS
    chmod +x "$td/fakego"
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" --json list 2>"$td/err")"
    [[ "$out" == "GO list --json" ]] || { echo "go list: $out"; exit 1; }
    [[ "$(cat "$td/err")" == "env "*"|$CTX_DIR|$ROOT_DIR/bin/ctx" ]] || { echo "env: $(cat "$td/err")"; exit 1; }
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" guard check pre-commit 2>/dev/null </dev/null)"
    [[ "$out" == "GO guard check pre-commit" ]] || { echo "go guard: $out"; exit 1; }
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" env -p alpha 2>/dev/null)"
    [[ "$out" == "GO env -p alpha" ]] || { echo "go env: $out"; exit 1; }
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" deactivate --eval bash 2>/dev/null)"
    [[ "$out" == "GO deactivate --eval bash" ]] || { echo "go deactivate: $out"; exit 1; }
    # deactivate falls back to Bash when ctx-core does not implement it
    rm -f "$td/calls"
    out="$(CTX_CORE_BIN="$td/fakeno" "$ROOT_DIR/bin/ctx" deactivate --eval bash 2>"$td/err")"
    [[ -z "$out" && "$(cat "$td/err")" == "No active profile." ]] || { echo "deactivate fallback: $out / $(cat "$td/err")"; exit 1; }
    [[ "$(cat "$td/calls")" == "implements deactivate --eval bash" ]] || { echo "deactivate calls: $(cat "$td/calls")"; exit 1; }
    # setup and its aliases forward as setup, with every argument
    rm -f "$td/calls"
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" --dry-run import --config "$td/s conf" -y 2>/dev/null)"
    [[ "$out" == "GO setup --config $td/s conf -y" ]] || { echo "go setup: $out"; exit 1; }
    CTX_CORE_BIN="$td/fakeno" "$ROOT_DIR/bin/ctx" --no-gum add --config "$td/missing" --yes >/dev/null 2>&1 || true
    [[ "$(head -1 "$td/calls")" == "implements setup --config $td/missing --yes" ]] || { echo "setup calls: $(cat "$td/calls")"; exit 1; }
    # The wizard and help forward too (bare setup, --scope, --help)
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" setup </dev/null 2>/dev/null)"
    [[ "$out" == "GO setup" ]] || { echo "go wizard: $out"; exit 1; }
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" add --scope full --help 2>/dev/null)"
    [[ "$out" == "GO setup --scope full --help" ]] || { echo "go help: $out"; exit 1; }
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" setup --extend acme -y </dev/null 2>/dev/null)"
    [[ "$out" == "GO setup --extend acme -y" ]] || { echo "go extend: $out"; exit 1; }
    # The real ctx-core takes every setup shape, --extend NAME included
    if [[ -x "$ROOT_DIR/bin/ctx-core" ]]; then
      local shape
      for shape in "" "--scope full" "--scope clone" "--help" "-y" "--config $td/missing" "--bogus" "--extend" \
        "--extend acme" "-y --extend acme"; do
        # shellcheck disable=SC2086 # shape is a list of words
        "$ROOT_DIR/bin/ctx-core" implements setup $shape || { echo "implements setup $shape: no"; exit 1; }
      done
    fi
    # implements 0 but the command exits 127: that is the answer, Bash must not run
    cat >"$td/fake127" <<'EOS'
#!/usr/bin/env bash
[[ "$1" == implements ]] && exit 0
exit 127
EOS
    chmod +x "$td/fake127"
    set +e
    out="$(CTX_CORE_BIN="$td/fake127" "$ROOT_DIR/bin/ctx" --json list 2>/dev/null)"
    rc=$?
    set -e
    [[ $rc -eq 127 && -z "$out" ]] || { echo "rc127: rc=$rc out=$out"; exit 1; }
    # Text list and its ls alias forward as the canonical name
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" ls 2>/dev/null)"
    [[ "$out" == "GO list" ]] || { echo "text list not forwarded: $out"; exit 1; }
    out="$(CTX_CORE_BIN="$td/fakego" "$ROOT_DIR/bin/ctx" st 2>/dev/null)"
    [[ "$out" == "GO status" ]] || { echo "text status not forwarded: $out"; exit 1; }
    # Any exit code is ctx-core's answer
    printf '#!/usr/bin/env bash\n[[ "$1" == implements ]] && exit 0\necho nope\nexit 3\n' >"$td/fake3"
    chmod +x "$td/fake3"
    set +e
    out="$(CTX_CORE_BIN="$td/fake3" "$ROOT_DIR/bin/ctx" --json list)"
    rc=$?
    set -e
    [[ $rc -eq 3 && "$out" == nope ]] || { echo "rc3: rc=$rc out=$out"; exit 1; }
  ) || fail "ctx-core forward fallback"
  pass "read-only commands forward to ctx-core and run only when ctx-core implements them; otherwise Bash (also CTX_CORE=off)"
}

test_ctx_core_dispatch() {
  (
    set -euo pipefail
    local td out err
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    printf '#!/usr/bin/env bash\necho "$*"\n' >"$td/ctx-core"
    chmod +x "$td/ctx-core"
    out="$(CTX_CORE_BIN="$td/ctx-core" "$ROOT_DIR/bin/ctx" mcp --x)"
    [[ "$out" == "mcp --x" ]] || { echo "mcp dispatch: $out"; exit 1; }
    out="$(CTX_CORE_BIN="$td/ctx-core" "$ROOT_DIR/bin/ctx" knowledge list)"
    [[ "$out" == "knowledge list" ]] || { echo "knowledge dispatch: $out"; exit 1; }
    # CTX_CORE_BIN set but missing: no fall-through
    set +e
    err="$(CTX_CORE_BIN="$td/missing" "$ROOT_DIR/bin/ctx" mcp 2>&1 >/dev/null)"
    local rc=$?
    set -e
    [[ $rc -eq 1 ]] || { echo "missing: rc=$rc"; exit 1; }
    [[ "$err" == *"ctx-core not found"* ]] || { echo "missing msg: $err"; exit 1; }
  ) || fail "ctx-core dispatch"
  pass "ctx mcp/knowledge dispatch to ctx-core; missing binary exits 1 with guidance"
}

test_install_builds_ctx_core() {
  command -v go >/dev/null 2>&1 || { echo "SKIP: test_install_builds_ctx_core (go not installed)"; return 0; }
  (
    set -euo pipefail
    local td out want
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    mkdir -p "$td/bin" "$td/lib"
    out="$(CTX_INSTALL_BIN="$td/bin" CTX_INSTALL_LIB="$td/lib" CTX_UPGRADE_ONLY=1 \
      bash "$ROOT_DIR/install.sh" 2>&1)" || { echo "$out"; exit 1; }
    [[ -x "$td/lib/ctx-core" ]] || { echo "no executable $td/lib/ctx-core: $out"; exit 1; }
    want="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
    out="$("$td/lib/ctx-core" version)"
    [[ "$out" == "ctx-core $want" ]] || { echo "version: '$out' want 'ctx-core $want'"; exit 1; }
    [[ -x "$td/bin/ctx" ]] || exit 1
  ) || fail "install builds ctx-core"
  pass "install.sh builds ctx-core next to the libs with the ctx version"
}

# Fake tools for a doctor run in DIR: every tool doctor probes (so it never reaches a real
# az or gcloud on the machine, which can go to the network) and a bash that drops the -l of
# doctor's `bash -lc` (a login shell's path_helper would put the machine's tool dirs first).
# Use with PATH="DIR:/usr/bin:/bin".
_t_doctor_tools() {
  local d="$1" t real
  real="$(command -v bash)"
  mkdir -p "$d"
  for t in git mise gum gh aws az gcloud kubectl; do
    printf '#!/bin/sh\necho "%s 1.0"\n' "$t" >"$d/$t"
    chmod +x "$d/$t"
  done
  printf '#!/bin/sh\nif [ "$1" = -lc ]; then exec "%s" -c "$2"; fi\nexec "%s" "$@"\n' "$real" "$real" >"$d/bash"
  chmod +x "$d/bash"
}

# The Bash doctor (CTX_CORE=off); the Go one is covered by internal/cli/doctor_test.go.
test_doctor_reports_ctx_core() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    mkdir -p "$td/home" "$td/ctx"
    printf '#!/usr/bin/env bash\necho "ctx-core 9.9.9"\n' >"$td/ctx-core"
    chmod +x "$td/ctx-core"
    _t_doctor_tools "$td/tools"
    out="$(PATH="$td/tools:/usr/bin:/bin" HOME="$td/home" CTX_DIR="$td/ctx" CTX_CORE=off CTX_CORE_BIN="$td/ctx-core" "$ROOT_DIR/bin/ctx" doctor 2>&1 || true)"
    [[ "$out" == *"ctx-core: 9.9.9 ($td/ctx-core)"* ]] || { echo "present: $out"; exit 1; }
    [[ "$out" == *"Azure CLI: az 1.0"* && "$out" == *"gcloud: gcloud 1.0"* ]] || { echo "doctor did not use the fake cloud CLIs: $out"; exit 1; }
    out="$(PATH="$td/tools:/usr/bin:/bin" HOME="$td/home" CTX_DIR="$td/ctx" CTX_CORE=off CTX_CORE_BIN="$td/missing" "$ROOT_DIR/bin/ctx" doctor 2>&1 || true)"
    [[ "$out" == *"ctx-core missing"*"ctx mcp unavailable"* ]] || { echo "missing: $out"; exit 1; }
  ) || fail "doctor reports ctx-core"
  pass "ctx doctor reports ctx-core version/path or a warning"
}

# R4: a profile warning must not be followed by "Everything looks good.". Everything else
# is made healthy (fake tools, hooks, SSH, secret provider) so only the profile can warn.
test_doctor_profile_warning_is_not_all_good() {
  (
    set -euo pipefail
    local td out t
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    mkdir -p "$td/home/.ctx/profiles" "$td/home/.ssh" "$td/bin" "$td/work"
    chmod 700 "$td/home/.ssh"
    for t in git mise gum gh aws az gcloud kubectl; do
      printf '#!/bin/sh\necho "%s 1.0"\n' "$t" >"$td/bin/$t"
      chmod +x "$td/bin/$t"
    done
    # doctor probes versions with `bash -lc`; a login shell puts the machine's own tool dirs
    # (path_helper) before the fakes, so this bash drops the -l.
    printf '#!/bin/sh\nif [ "$1" = -lc ]; then exec /bin/bash -c "$2"; fi\nexec /bin/bash "$@"\n' >"$td/bin/bash"
    chmod +x "$td/bin/bash"
    printf '#!/bin/sh\necho "ctx-core 9.9.9"\n' >"$td/ctx-core"
    chmod +x "$td/ctx-core"
    printf 'eval "$(mise activate bash)"\n# BEGIN ctx profile autoswitch\n' >"$td/home/.bashrc"
    printf 'Include %s\n' "$td/home/.ssh/ctx_config" >"$td/home/.ssh/config"
    printf 'WORK_DIR=%s\n' "$td/work" >"$td/work.conf"
    touch "$td/work/mise.toml"
    local run='env HOME="$td/home" CTX_DIR="$td/home/.ctx" SHELL=/bin/bash PATH="$td/bin:/usr/bin:/bin" CTX_CORE=off CTX_CORE_BIN="$td/ctx-core" CTX_SECRET_PROVIDER=file "$ROOT_DIR/bin/ctx" --no-gum doctor'
    cp "$td/work.conf" "$td/home/.ctx/profiles/good.conf"
    out="$(eval "$run" 2>&1 || true)"
    [[ "$out" == *"Everything looks good."* ]] || { echo "healthy fixture is not all good: $out"; exit 1; }
    printf 'WORK_DIR=%s\nSSH_KEY_PATH=%s\n' "$td/work" "$td/nokey" >"$td/home/.ctx/profiles/acme.conf"
    out="$(eval "$run" 2>&1 || true)"
    [[ "$out" == *"Profile 'acme': SSH key missing: $td/nokey"* ]] || { echo "no profile warning: $out"; exit 1; }
    [[ "$out" != *"Everything looks good."* ]] || { echo "all good after a warning: $out"; exit 1; }
    [[ "$out" == *"Fix the issues above."* ]] || { echo "no closing warning: $out"; exit 1; }
  ) || fail "doctor profile warning is not all good"
  pass "ctx doctor never says all good after a profile warning"
}
test_doctor_profile_warning_is_not_all_good

# Coverage guard: with CTX_CORE enabled, make sure the suite really exercises the Go
# path. Without it a missing or unfound bin/ctx-core silently turns the default-mode
# run into a second Bash-only run. CTX_CORE_OPTIONAL=1 skips it for local runs without Go.
test_ctx_core_is_exercised() {
  if [[ "${CTX_CORE:-}" == "off" ]]; then
    pass "ctx-core coverage guard skipped (CTX_CORE=off)"
    return 0
  fi
  if [[ ! -x "$ROOT_DIR/bin/ctx-core" ]]; then
    if [[ "${CTX_CORE_OPTIONAL:-}" == "1" ]]; then
      pass "ctx-core coverage guard skipped (bin/ctx-core missing, CTX_CORE_OPTIONAL=1)"
      return 0
    fi
    fail "bin/ctx-core is missing: build it (go build -ldflags \"-X main.version=\$(cat VERSION)\" -o bin/ctx-core ./cmd/ctx) or set CTX_CORE_OPTIONAL=1 to run Bash-only locally"
  fi
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    mkdir -p "$td/home" "$td/ctx"
    # bin/ctx must find the repo's bin/ctx-core before any ctx-core on PATH and hand over to it:
    # a ctx-core on PATH that records being asked would otherwise be consulted ("implements").
    mkdir -p "$td/path"
    printf '#!/bin/sh\necho asked >"%s/asked"\nexit 1\n' "$td" >"$td/path/ctx-core"
    chmod +x "$td/path/ctx-core"
    out="$(env -u CTX_CORE_BIN PATH="$td/path:$PATH" HOME="$td/home" CTX_DIR="$td/ctx" "$ROOT_DIR/bin/ctx" list --json 2>&1)" \
      || { echo "ctx list --json failed: $out"; exit 1; }
    [[ ! -e "$td/asked" ]] || { echo "bin/ctx consulted the ctx-core on PATH instead of $ROOT_DIR/bin/ctx-core"; exit 1; }
    [[ "$("$ROOT_DIR/bin/ctx-core" version)" == "ctx-core "* ]] || { echo "bin/ctx-core version"; exit 1; }
    "$ROOT_DIR/bin/ctx-core" implements list --json >/dev/null || { echo "ctx-core implements list --json failed"; exit 1; }
    "$ROOT_DIR/bin/ctx-core" implements doctor >/dev/null || { echo "ctx-core implements doctor failed"; exit 1; }
    # bin/ctx must hand over to ctx-core: a wrapper around the real binary logs every call,
    # and the forwarded commands must show up as "implements <cmd>" followed by "<cmd>".
    printf '#!/bin/sh\necho "$*" >>"%s/core-calls"\nexec "%s" "$@"\n' "$td" "$ROOT_DIR/bin/ctx-core" >"$td/core"
    chmod +x "$td/core"
    : >"$td/core-calls"
    env CTX_CORE_BIN="$td/core" HOME="$td/home" CTX_DIR="$td/ctx" "$ROOT_DIR/bin/ctx" list --json >/dev/null 2>&1 || { echo "list --json failed"; exit 1; }
    _t_doctor_tools "$td/tools"
    out="$(env PATH="$td/tools:/usr/bin:/bin" CTX_CORE_BIN="$td/core" HOME="$td/home" CTX_DIR="$td/ctx" "$ROOT_DIR/bin/ctx" --no-gum doctor 2>&1 || true)"
    env CTX_CORE_BIN="$td/core" HOME="$td/home" CTX_DIR="$td/ctx" "$ROOT_DIR/bin/ctx" version >/dev/null 2>&1 || { echo "version failed"; exit 1; }
    env CTX_CORE_BIN="$td/core" HOME="$td/home" CTX_DIR="$td/ctx" SHELL=/bin/zsh "$ROOT_DIR/bin/ctx" --no-gum --dry-run install-hook "$td/home/rc" </dev/null >/dev/null 2>&1 \
      || { echo "install-hook --dry-run failed"; exit 1; }
    env CTX_CORE_BIN="$td/core" HOME="$td/home" CTX_DIR="$td/ctx" SHELL=/bin/zsh "$ROOT_DIR/bin/ctx" --no-gum --dry-run init </dev/null >/dev/null 2>&1 \
      || { echo "init --dry-run failed"; exit 1; }
    # dry-run never downloads; the repo is a local path all the same
    env CTX_CORE_BIN="$td/core" HOME="$td/home" CTX_DIR="$td/ctx" CTX_UPGRADE_REPO="file://$td/none" "$ROOT_DIR/bin/ctx" --no-gum --dry-run upgrade </dev/null >/dev/null 2>&1 || true
    local want
    for want in 'implements list --json' 'list --json' 'implements doctor' 'doctor' 'implements ctx-version' 'ctx-version' \
      "implements install-hook $td/home/rc" "install-hook $td/home/rc" 'implements init' 'init' 'implements upgrade' 'upgrade'; do
      grep -qx -- "$want" "$td/core-calls" || { echo "ctx-core was not asked '$want'; calls: $(cat "$td/core-calls")"; exit 1; }
    done
    [[ "$out" == *"ctx-core: "*"($td/core)"* || "$out" == *"ctx-core: "*"/ctx-core)"* ]] || { echo "doctor does not report ctx-core: $out"; exit 1; }
    [[ "$out" != *"ctx-core missing"* ]] || { echo "doctor says ctx-core is missing: $out"; exit 1; }
    [[ "$out" == *"Azure CLI: az 1.0"* && "$out" == *"gcloud: gcloud 1.0"* ]] || { echo "doctor did not use the fake cloud CLIs: $out"; exit 1; }
  ) || fail "ctx-core coverage guard"
  pass "bin/ctx finds the repo's bin/ctx-core before PATH and forwards list, doctor, version, install-hook, init and upgrade to it"
}

test_ctx_core_is_exercised
# Profile "demo" with AWS_PROFILE_NAME and a file-provider secret full of shell metacharacters.
# Sets td and exports CTX_TEST_SECRET in the calling subshell.
_use_eval_fixture() {
  td="$(cd "$(mktemp -d)" && pwd -P)"
  export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1 PATH="$ROOT_DIR/bin:$PATH"
  unset AWS_PROFILE API_KEY CTX_ACTIVE_PROFILE CTX_ACTIVATION_TRIGGER CTX_QUIET GH_TOKEN
  mkdir -p "$CTX_DIR/profiles" "$CTX_DIR/secrets/demo" "$td/w/demo/r"
  {
    printf 'PROFILE_NAME=demo\nGIT_NAME=Dev\nGIT_EMAIL=dev@demo.com\nWORK_DIR=%s\n' "$td/w/demo"
    printf 'AWS_PROFILE_NAME="demo-prod"\nSECRET_KEYS=API_KEY\n'
  } >"$CTX_DIR/profiles/demo.conf"
  printf 'secret_provider=file\n' >"$CTX_DIR/config"
  # Literal quotes, $, backticks, a backslash and a newline are the point of this value.
  # shellcheck disable=SC2089,SC2090
  CTX_TEST_SECRET=$'a b \'q\' $x `id` "dq" \\\nline2'
  # shellcheck disable=SC2090
  export CTX_TEST_SECRET
  printf '%s' "$CTX_TEST_SECRET" >"$CTX_DIR/secrets/demo/API_KEY"
}

test_use_eval_exports() {
  (
    set -euo pipefail
    local td out err
    _use_eval_fixture
    cd "$td"
    out="$(ctx --no-gum use demo --eval bash 2>"$td/err")" || { echo "use --eval failed: $(cat "$td/err")"; exit 1; }
    grep -q 'Switching to' "$td/err" || { echo "human messages not on stderr"; exit 1; }
    if grep -vq '^export [A-Za-z_][A-Za-z0-9_]*=' <<<"$out"; then echo "non-export stdout: $out"; exit 1; fi
    (
      [[ -z "$(eval "$out")" ]] || { echo "eval printed output"; exit 1; }
      eval "$out"
      [[ "$AWS_PROFILE" == demo-prod && "$CTX_ACTIVE_PROFILE" == demo ]] || { echo "AWS/active: $out"; exit 1; }
      [[ "$API_KEY" == "$CTX_TEST_SECRET" ]] || { echo "secret did not round-trip: '$API_KEY'"; exit 1; }
      eval "$(ctx deactivate --eval bash 2>/dev/null)"
      [[ -z "${AWS_PROFILE+x}${API_KEY+x}${CTX_ACTIVE_PROFILE+x}" ]] || { echo "deactivate left vars set"; exit 1; }
    ) || exit 1
    [[ "$(ctx -q use --eval bash demo 2>/dev/null)" == "$out" ]] || { echo "--eval before name"; exit 1; }

    out="$(ctx use demo --eval fish 2>/dev/null)"
    grep -qxF "set -gx AWS_PROFILE 'demo-prod'" <<<"$out" || { echo "fish output: $out"; exit 1; }
    grep -qxF "set -gx CTX_ACTIVE_PROFILE 'demo'" <<<"$out" || { echo "fish active: $out"; exit 1; }
    if command -v fish >/dev/null 2>&1; then
      # shellcheck disable=SC2016
      fish -c 'source; test "$API_KEY" = "$CTX_TEST_SECRET"; and test "$AWS_PROFILE" = demo-prod' <<<"$out" \
        || { echo "fish source"; exit 1; }
    fi

    err="$(ctx --no-gum use demo 2>&1 >/dev/null)"
    grep -q 'not applied to this shell' <<<"$err" || { echo "no plain-use warning: $err"; exit 1; }
    # shellcheck disable=SC2016
    grep -qF 'eval "$(ctx use demo --eval bash)"' <<<"$err" || { echo "warning lacks fix: $err"; exit 1; }
    [[ -z "$(ctx -q use demo 2>&1 >/dev/null)" ]] || { echo "quiet use warned"; exit 1; }
    rm -rf "$td"
  ) || fail "ctx use --eval"
  pass "ctx use --eval bash|fish prints only shell code; plain use warns the vars did not reach the shell"
}

test_shell_wrapper_applies_use() {
  local sh glue
  # legacy: lib/ctx_autoswitch.bash with CTX_CORE=off; shim: the same lib sourced plainly
  # (it evals ctx-core activate); activate: the glue of ctx-core activate (when built).
  for glue in legacy shim activate; do
    if [[ "$glue" != legacy && ! -x "$ROOT_DIR/bin/ctx-core" ]]; then continue; fi
    if [[ "$glue" == shim && "${CTX_CORE:-}" == off ]]; then continue; fi
    for sh in bash zsh; do
      command -v "$sh" >/dev/null 2>&1 || continue
      (
        set -euo pipefail
        local td
        _use_eval_fixture
        cd "$td"
        # shellcheck disable=SC2016
        "$sh" -c '
          if [[ "$2" == activate ]]; then
            eval "$("$1/bin/ctx-core" activate "$3")"
          elif [[ "$2" == shim ]]; then
            source "$1/lib/ctx_autoswitch.bash"
            typeset -f _ctx_hook >/dev/null || { echo "shim did not activate"; exit 1; }
          else
            CTX_CORE=off source "$1/lib/ctx_autoswitch.bash"
            typeset -f _ctx_profile_autoswitch >/dev/null || { echo "legacy hook not defined"; exit 1; }
          fi
          ctx --no-gum use demo >/dev/null 2>&1 || { echo "use failed"; exit 1; }
          [[ "$AWS_PROFILE" == demo-prod && "$API_KEY" == "$CTX_TEST_SECRET" && "$CTX_ACTIVE_PROFILE" == demo ]] || { echo "use: AWS=${AWS_PROFILE:-}"; exit 1; }
          ctx deactivate >/dev/null 2>&1
          [[ -z "${AWS_PROFILE+x}${API_KEY+x}${CTX_ACTIVE_PROFILE+x}" ]] || { echo "deactivate left vars"; exit 1; }
          ctx -q use demo || { echo "-q use failed"; exit 1; }
          [[ "$AWS_PROFILE" == demo-prod ]] || { echo "-q use: AWS unset"; exit 1; }
          ctx deactivate >/dev/null 2>&1
          ctx --dry-run use demo >/dev/null 2>&1 || true
          [[ -z "${AWS_PROFILE+x}" ]] || { echo "--dry-run use changed the shell"; exit 1; }
          [[ "$(ctx list 2>&1)" == "$(command ctx list 2>&1)" ]] || { echo "list passthrough"; exit 1; }
          ctx version | grep -q "^ctx version" || { echo "version passthrough"; exit 1; }
          ctx use nosuch >/dev/null 2>&1 && { echo "bad profile exit 0"; exit 1; }
          ctx nosuchcmd >/dev/null 2>&1 && { echo "bad command exit 0"; exit 1; }
          exit 0
        ' _ "$ROOT_DIR" "$glue" "$sh" || exit 1
        rm -rf "$td"
      ) || fail "shell wrapper ($glue, $sh)"
    done
  done
  pass "ctx shell wrapper applies use/deactivate to the current shell (bash, zsh; legacy hook, lib shim and ctx activate)"
}

test_autoswitch_exports_profile_env() {
  local mode
  for mode in $(_t_hook_modes); do
  (
    set -euo pipefail
    local td
    _use_eval_fixture
    cd "$td"
    # $3: legacy sources with CTX_CORE=off (the shell hook); core lets the shim eval
    # ctx-core activate. hook runs whichever hook that installed, as a prompt would.
    # shellcheck disable=SC2016
    bash -c '
      if [[ "$3" == legacy ]]; then CTX_CORE=off source "$1/lib/ctx_autoswitch.bash"; else source "$1/lib/ctx_autoswitch.bash"; fi
      hook() { if declare -F _ctx_hook >/dev/null; then _ctx_hook; else _ctx_profile_autoswitch; fi; }
      [[ "$3" == legacy ]] || declare -F _ctx_hook >/dev/null || { echo "shim did not activate"; exit 1; }
      cd "$2/w/demo/r" && hook
      [[ "${AWS_PROFILE:-}" == demo-prod && "${API_KEY:-}" == "$CTX_TEST_SECRET" ]] || { echo "hook did not export: AWS=${AWS_PROFILE:-}"; exit 1; }
      cd "$2" && hook
      [[ -z "${AWS_PROFILE+x}${API_KEY+x}" ]] || { echo "hook left vars after leaving"; exit 1; }
      cd "$2/w/demo/r" && hook
    ' _ "$ROOT_DIR" "$td" "$mode" || exit 1
    grep -qx 'active=demo' "$CTX_DIR/config" || { echo "not active"; exit 1; }
    # A new terminal opened in the folder while demo is already active still gets the env.
    # shellcheck disable=SC2016
    bash -c '
      cd "$2/w/demo/r"
      if [[ "$3" == legacy ]]; then CTX_CORE=off source "$1/lib/ctx_autoswitch.bash"; else source "$1/lib/ctx_autoswitch.bash"; fi
      [[ "${AWS_PROFILE:-}" == demo-prod ]] || { echo "new shell: AWS unset"; exit 1; }
    ' _ "$ROOT_DIR" "$td" "$mode" || exit 1
    rm -rf "$td"
  ) || fail "autoswitch exports profile env ($mode)"
  done
  pass "autoswitch hook applies AWS_PROFILE and secrets to the shell (legacy hook and ctx-core)"
}

# lib/ctx_autoswitch.bash is a shim: with ctx-core it evals `ctx-core activate`, else (or
# CTX_CORE=off, or activate failing or printing nothing) the legacy hook runs. Re-sourcing,
# also across a CTX_CORE flip, leaves exactly one hook (bash 3.2, bash, zsh).
test_autoswitch_shim() {
  if [[ "${CTX_CORE:-}" == off || ! -x "$ROOT_DIR/bin/ctx-core" ]]; then
    pass "autoswitch lib shim check skipped (CTX_CORE=off or no bin/ctx-core)"
    return 0
  fi
  local sh
  for sh in /bin/bash bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    (
      set -euo pipefail
      local td d
      td="$(cd "$(mktemp -d)" && pwd -P)"
      export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
      unset CTX_CORE_BIN CTX_ACTIVE_PROFILE CTX_AUTOSWITCH_NOTIFY GH_TOKEN _CTX_GH_PROFILE
      mkdir -p "$CTX_DIR/profiles" "$td/w/p/r" "$td/alone" "$td/syspath"
      printf 'secret_provider=file\n' >"$CTX_DIR/config"
      printf 'PROFILE_NAME=p\nWORK_DIR=%s\nAWS_PROFILE_NAME=pa\n' "$td/w/p" >"$CTX_DIR/profiles/p.conf"
      cp "$ROOT_DIR/lib/ctx_autoswitch.bash" "$td/alone/"
      for d in noexec fail empty log; do mkdir -p "$td/$d"; done
      printf '#!/bin/sh\nexit 0\n' >"$td/noexec/ctx-core"
      printf '#!/bin/sh\necho "_ctx_hook() { :; }"\nexit 1\n' >"$td/fail/ctx-core"
      printf '#!/bin/sh\nexit 0\n' >"$td/empty/ctx-core"
      printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/log/calls"\nexec "%s/bin/ctx-core" "$@"\n' "$td" "$ROOT_DIR" >"$td/log/ctx-core"
      chmod +x "$td/fail/ctx-core" "$td/empty/ctx-core" "$td/log/ctx-core"
      # A PATH without ctx-core (and without ctx, so the legacy hook just returns).
      for d in /usr/bin /bin; do ln -sf "$d"/* "$td/syspath/" 2>/dev/null || true; done
      rm -f "$td/syspath/ctx" "$td/syspath/ctx-core"
      # shellcheck disable=SC2016
      "$sh" -c '
        set -u
        R=$1 T=$2 SH=$3
        fail() { echo "$SH: $*"; exit 1; }
        kind() {
          local h=0 l=0
          typeset -f _ctx_hook >/dev/null 2>&1 && h=1
          typeset -f _ctx_profile_autoswitch >/dev/null 2>&1 && l=1
          case $h$l in 10) echo core ;; 01) echo legacy ;; 11) echo both ;; *) echo none ;; esac
        }
        # regs: registrations of the new and the legacy hook, "new legacy".
        regs() {
          local n=0 l=0 x
          if [[ -n "${ZSH_VERSION:-}" ]]; then
            for x in ${chpwd_functions[@]+"${chpwd_functions[@]}"} ${precmd_functions[@]+"${precmd_functions[@]}"}; do
              case $x in _ctx_hook) n=$((n+1)) ;; _ctx_profile_autoswitch) l=$((l+1)) ;; esac
            done
          else
            x=";${PROMPT_COMMAND[*]:-};"
            x=${x//$'"'"'\n'"'"'/;}
            while [[ $x == *";_ctx_hook keep && :;"* ]]; do x=${x/;_ctx_hook keep && :;/;}; n=$((n+1)); done
            while [[ $x == *_ctx_profile_autoswitch* ]]; do x=${x/_ctx_profile_autoswitch/}; l=$((l+1)); done
            [[ $x != *_ctx_hook* ]] || n=99
          fi
          echo "$n $l"
        }
        prompt() {
          if [[ -n "${ZSH_VERSION:-}" ]]; then local f; for f in ${precmd_functions[@]+"${precmd_functions[@]}"}; do "$f"; done
          else eval "${PROMPT_COMMAND:-}"; fi
        }
        leftovers() {
          typeset -f _ctx_shim_core _ctx_shim_drop >/dev/null 2>&1 && fail "shim functions left"
          [[ -z "${_ctx_shim_out+x}" ]] || fail "_ctx_shim_out left"
          return 0
        }
        ONE_NEW="1 0" ONE_OLD="1 0"
        [[ -n "${ZSH_VERSION:-}" ]] && ONE_NEW="2 0"
        ONE_OLD="0 ${ONE_NEW% *}"
        if [[ -n "${ZSH_VERSION:-}" ]]; then precmd_functions=(user1); else PROMPT_COMMAND=user1; fi
        user_kept() {
          if [[ -n "${ZSH_VERSION:-}" ]]; then [[ " ${precmd_functions[*]} " == *" user1 "* ]] || fail "user precmd lost";
          else [[ ";$PROMPT_COMMAND;" == *";user1;"* ]] || fail "user PROMPT_COMMAND lost: $PROMPT_COMMAND"; fi
        }
        user1() { :; }

        # Fallbacks: CTX_CORE_BIN not executable, activate failing, activate printing nothing.
        for d in noexec fail empty; do
          (
            [[ $d == noexec ]] && chmod -x "$T/noexec/ctx-core"
            CTX_CORE_BIN="$T/$d/ctx-core" source "$R/lib/ctx_autoswitch.bash"
            [[ $(kind) == legacy ]] || fail "CTX_CORE_BIN=$d: $(kind)"
            leftovers
          ) || exit 1
        done
        # No ctx-core next to the lib, in ../bin or on PATH: legacy. On PATH: core.
        ( PATH="$T/syspath"; source "$T/alone/ctx_autoswitch.bash"; [[ $(kind) == legacy ]] || fail "no ctx-core: $(kind)"; leftovers ) || exit 1
        ( PATH="$R/bin:$T/syspath"; source "$T/alone/ctx_autoswitch.bash"; [[ $(kind) == core ]] || fail "ctx-core on PATH: $(kind)"; leftovers ) || exit 1

        # The repo lib finds ../bin/ctx-core; CTX_CORE_BIN wins.
        CTX_CORE_BIN="$T/log/ctx-core" source "$R/lib/ctx_autoswitch.bash"
        [[ $(kind) == core ]] || fail "CTX_CORE_BIN: $(kind)"
        grep -qx "activate $SH" "$T/log/calls" || fail "activate not run by CTX_CORE_BIN: $(cat "$T/log/calls")"
        export PATH="$R/bin:$PATH"
        # Re-source: core, core, off, off, core. One hook each time; user hooks kept.
        for m in core core off off core; do
          if [[ $m == off ]]; then
            CTX_CORE=off source "$R/lib/ctx_autoswitch.bash"; want=legacy; wr=$ONE_OLD
          else
            source "$R/lib/ctx_autoswitch.bash"; want=core; wr=$ONE_NEW
          fi
          [[ $(kind) == "$want" ]] || fail "after $m: $(kind)"
          [[ $(regs) == "$wr" ]] || fail "after $m: registrations $(regs), want $wr (PROMPT_COMMAND=${PROMPT_COMMAND:-})"
          user_kept
          leftovers
          # The hook that is registered works: enter and leave the profile.
          cd "$T/w/p/r" && prompt 2>/dev/null
          [[ "${CTX_ACTIVE_PROFILE:-}" == p ]] || fail "after $m: enter: CTX_ACTIVE_PROFILE=${CTX_ACTIVE_PROFILE:-}"
          cd "$T" && prompt 2>/dev/null
          [[ -z "${CTX_ACTIVE_PROFILE:-}" ]] || fail "after $m: leave: CTX_ACTIVE_PROFILE=${CTX_ACTIVE_PROFILE:-}"
        done
        # Core in p, flip to the legacy hook, leave p there, set a variable of
        # the user, flip back: activate starts clean, without a stale
        # __CTX_STATE that would "leave" p again, unset AWS_PROFILE and notify.
        # The notify output is checked both ways: entering p notifies (the capture works).
        CTX_AUTOSWITCH_NOTIFY=1
        source "$R/lib/ctx_autoswitch.bash"
        { cd "$T/w/p/r" && prompt; } 2>"$T/enter.err"
        grep -q "→ p" "$T/enter.err" || fail "flip: enter did not notify: $(cat "$T/enter.err")"
        [[ "${CTX_ACTIVE_PROFILE:-}" == p ]] || fail "flip: enter: CTX_ACTIVE_PROFILE=${CTX_ACTIVE_PROFILE:-}"
        [[ "${AWS_PROFILE:-}" == pa ]] || fail "flip: enter: AWS_PROFILE=${AWS_PROFILE:-}"
        CTX_CORE=off source "$R/lib/ctx_autoswitch.bash"
        { cd "$T" && prompt; } 2>/dev/null
        [[ -z "${CTX_ACTIVE_PROFILE:-}" ]] || fail "flip: legacy leave: CTX_ACTIVE_PROFILE=${CTX_ACTIVE_PROFILE:-}"
        export AWS_PROFILE=mine
        # The source itself runs the hook once: a phantom leave would show there, too.
        { source "$R/lib/ctx_autoswitch.bash" && prompt; } 2>"$T/flip.err"
        unset CTX_AUTOSWITCH_NOTIFY
        [[ "${AWS_PROFILE-<unset>}" == mine ]] || fail "flip: AWS_PROFILE=${AWS_PROFILE-<unset>}, want mine"
        ! grep -q "←" "$T/flip.err" || fail "flip: phantom leave: $(cat "$T/flip.err")"
        unset AWS_PROFILE
        # bash 5.1+: an array PROMPT_COMMAND keeps the user entries across flips.
        if [[ -n "${BASH_VERSION:-}" ]] && (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1) )); then
          PROMPT_COMMAND=(user1 user2)
          source "$R/lib/ctx_autoswitch.bash"
          [[ "${PROMPT_COMMAND[*]}" == "_ctx_hook keep && : user1 user2" ]] || fail "array core: ${PROMPT_COMMAND[*]}"
          CTX_CORE=off source "$R/lib/ctx_autoswitch.bash"
          [[ "${PROMPT_COMMAND[*]}" == "_ctx_profile_autoswitch;user1 user2" ]] || fail "array off: ${PROMPT_COMMAND[*]}"
          source "$R/lib/ctx_autoswitch.bash"
          [[ "${PROMPT_COMMAND[*]}" == "_ctx_hook keep && : user1 user2" ]] || fail "array core again: ${PROMPT_COMMAND[*]}"
        fi
        exit 0
      ' _ "$ROOT_DIR" "$td" "$(basename "$sh")" || exit 1
      rm -rf "$td"
    ) || fail "autoswitch lib shim ($sh)"
  done
  if command -v fish >/dev/null 2>&1; then
    (
      set -euo pipefail
      local td d k
      td="$(cd "$(mktemp -d)" && pwd -P)"
      export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1 PATH="$ROOT_DIR/bin:$PATH"
      unset CTX_CORE_BIN CTX_ACTIVE_PROFILE CTX_AUTOSWITCH_NOTIFY GH_TOKEN _CTX_GH_PROFILE
      mkdir -p "$CTX_DIR/profiles" "$td/w/p/r" "$td/fail" "$td/empty"
      printf 'secret_provider=file\n' >"$CTX_DIR/config"
      printf 'PROFILE_NAME=p\nWORK_DIR=%s\nAWS_PROFILE_NAME=pa\n' "$td/w/p" >"$CTX_DIR/profiles/p.conf"
      printf '#!/bin/sh\necho "function _ctx_hook; end"\nexit 1\n' >"$td/fail/ctx-core"
      printf '#!/bin/sh\nexit 0\n' >"$td/empty/ctx-core"
      chmod +x "$td/fail/ctx-core" "$td/empty/ctx-core"
      export CTX_T_LIB="$ROOT_DIR/lib/ctx_autoswitch.fish" CTX_T_TD="$td"
      # kind: 10 = activate's hook only, 01 = the legacy hook only.
      # shellcheck disable=SC2016
      local kind='function kind; set -l h 0; set -l l 0; functions -q _ctx_hook; and set h 1; functions -q _ctx_profile_autoswitch; and set l 1; echo $h$l; end'
      for d in fail empty; do
        k="$(CTX_CORE_BIN="$td/$d/ctx-core" fish --no-config -c "$kind"'; source $CTX_T_LIB; kind')"
        [[ "$k" == 01 ]] || { echo "fish CTX_CORE_BIN=$d: $k"; exit 1; }
      done
      # shellcheck disable=SC2016
      fish --no-config -c "$kind"'
        function fail; echo "fish: $argv"; exit 1; end
        set -l lib $CTX_T_LIB
        for m in core core off off core
          if test $m = off
            set -gx CTX_CORE off
            source $lib
            test (kind) = 01; or fail "after $m:" (kind)
            set -e CTX_CORE
          else
            source $lib
            test (kind) = 10; or fail "after $m:" (kind)
            functions -q _ctx_profile_autoswitch_postexec; and fail "legacy postexec left"
          end
          set -q _ctx_shim_ok; and fail "_ctx_shim_ok left"
          set -q _ctx_c; and fail "_ctx_c left"
          cd $CTX_T_TD/w/p/r
          emit fish_postexec
          test "$CTX_ACTIVE_PROFILE" = p; or fail "after $m: enter: $CTX_ACTIVE_PROFILE"
          cd $CTX_T_TD
          emit fish_postexec
          test -z "$CTX_ACTIVE_PROFILE"; or fail "after $m: leave: $CTX_ACTIVE_PROFILE"
        end
        # Core in p, legacy leaves p, the user sets AWS_PROFILE, core again:
        # no stale __CTX_STATE "leave" (unsetting it, notifying) on the prompt.
        # The notify output goes to the shell stderr (a redirection on emit need not
        # reach the handlers): test.sh checks it between markers, both ways.
        set -g CTX_AUTOSWITCH_NOTIFY 1
        source $lib
        echo M-enter-start >&2
        cd $CTX_T_TD/w/p/r
        emit fish_postexec
        echo M-enter-end >&2
        test "$CTX_ACTIVE_PROFILE" = p; or fail "flip: enter: $CTX_ACTIVE_PROFILE"
        test "$AWS_PROFILE" = pa; or fail "flip: enter: AWS_PROFILE=$AWS_PROFILE"
        set -gx CTX_CORE off
        source $lib
        set -e CTX_CORE
        cd $CTX_T_TD
        emit fish_postexec
        test -z "$CTX_ACTIVE_PROFILE"; or fail "flip: legacy leave: $CTX_ACTIVE_PROFILE"
        set -gx AWS_PROFILE mine
        echo M-flip-start >&2
        source $lib
        emit fish_postexec
        echo M-flip-end >&2
        set -e CTX_AUTOSWITCH_NOTIFY
        test "$AWS_PROFILE" = mine; or fail "flip: AWS_PROFILE=$AWS_PROFILE, want mine"
        echo FISH-OK
      ' >"$td/out" 2>"$td/err" || true
      [[ "$(cat "$td/out")" == FISH-OK ]] || { echo "fish: $(cat "$td/out") $(cat "$td/err")"; exit 1; }
      sed -n '/^M-enter-start$/,/^M-enter-end$/p' "$td/err" | grep -q "→ p" || { echo "fish: enter did not notify: $(cat "$td/err")"; exit 1; }
      ! sed -n '/^M-flip-start$/,/^M-flip-end$/p' "$td/err" | grep -q "←" || { echo "fish: phantom leave: $(cat "$td/err")"; exit 1; }
      rm -rf "$td"
    ) || fail "autoswitch lib shim (fish)"
    pass "autoswitch lib evals ctx-core activate, falls back to the legacy hook, and keeps one hook across re-sources (bash, zsh, fish)"
  else
    pass "autoswitch lib evals ctx-core activate, falls back to the legacy hook, and keeps one hook across re-sources (bash, zsh; fish not installed, skipped)"
  fi
}

# _hook_it_fixture: profiles a (a secret) and b under $td/w, and $td/log/ctx-core, a
# canary that logs every call to $td/log/calls and runs the real ctx-core. For
# `activate` it bakes its own path into the glue, so the hook's calls are logged too.
_hook_it_fixture() {
  td="$(cd "$(mktemp -d)" && pwd -P)"
  export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1 LC_ALL=C
  unset CTX_CORE_BIN CTX_ACTIVE_PROFILE CTX_ACTIVATION_TRIGGER CTX_AUTOSWITCH_NOTIFY CTX_QUIET GH_TOKEN _CTX_GH_PROFILE AWS_PROFILE A_SECRET
  mkdir -p "$CTX_DIR/profiles" "$CTX_DIR/secrets/a" "$td/w/a/r" "$td/w/b/r" "$td/x" "$td/log" "$td/syspath"
  printf 'secret_provider=file\nprompt_extra_paths=%s\n' "$td/x" >"$CTX_DIR/config"
  printf 'PROFILE_NAME=a\nWORK_DIR=%s\nAWS_PROFILE_NAME=pa\nSECRET_KEYS=A_SECRET\nEXTRA_ENVS=\n' "$td/w/a" >"$CTX_DIR/profiles/a.conf"
  printf 'PROFILE_NAME=b\nWORK_DIR=%s\nAWS_PROFILE_NAME=pb\nSECRET_KEYS=\nEXTRA_ENVS=\n' "$td/w/b" >"$CTX_DIR/profiles/b.conf"
  printf 'sa' >"$CTX_DIR/secrets/a/A_SECRET"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/log/calls"\nif [ "$1" = activate ]; then\n  out="$("%s/bin/ctx-core" "$@")" || exit $?\n  printf "%%s\\n" "$out" | sed "s|%s/bin/ctx-core|%s/log/ctx-core|g"\n  exit 0\nfi\nexec "%s/bin/ctx-core" "$@"\n' \
    "$td" "$ROOT_DIR" "$ROOT_DIR" "$td" "$ROOT_DIR" >"$td/log/ctx-core"
  chmod +x "$td/log/ctx-core"
  # A hermetic PATH: ctx from this checkout, then only the system dirs (no cloud CLIs).
  for d in /usr/bin /bin; do ln -sf "$d"/* "$td/syspath/" 2>/dev/null || true; done
  rm -f "$td/syspath/ctx" "$td/syspath/ctx-core"
  export PATH="$ROOT_DIR/bin:$td/syspath"
}

# The plan's Review Focus 1-5 end to end, through lib/ctx_autoswitch.bash and the real
# ctx-core (real bash 3.2, bash, zsh; fish when installed, required in CI):
#   1. 50 prompts without a change run no ctx-core (the logging canary) and the guard has
#      no command substitution (a $(…) fork the canary cannot see);
#   2. `ctx use` / `ctx deactivate` in another terminal: the next prompt here runs
#      hook-env once and ends as the legacy hook does (SNAP lines, compared), also when a
#      third shell's hook ran first (per-shell stamps, R12);
#   3. leaving a profile whose .conf was deleted unsets what it exported;
#   4. an old rc block (legacy hook), the upgraded lib and an added `ctx activate` line,
#      each sourced twice, leave one hook that runs once per prompt; user hooks kept;
#      re-sourcing in a hooked shell changes nothing;
#   5. bash 5.1+ with PROMPT_COMMAND as an array.
test_hook_integration() {
  local sh v out want got
  if [[ -n "${CI:-}" ]]; then
    command -v zsh >/dev/null 2>&1 || fail "CI must install zsh (the hook tests would skip it)"
    command -v fish >/dev/null 2>&1 || fail "CI must install fish (the hook tests would skip it)"
  fi
  if [[ "${CTX_CORE:-}" == off || ! -x "$ROOT_DIR/bin/ctx-core" ]]; then
    pass "hook integration check skipped (CTX_CORE=off or no bin/ctx-core)"
    return 0
  fi
  for sh in /bin/bash bash zsh; do
    command -v "$sh" >/dev/null 2>&1 || continue
    for v in legacy string array; do
      [[ "$v" != array || "$sh" != zsh ]] || continue
      out="$(
        set -euo pipefail
        local td
        _hook_it_fixture
        _hook_it_session >"$td/session.sh"
        cd "$td"
        "$sh" "$td/session.sh" "$ROOT_DIR" "$td" "$(basename "$sh")" "$v" 2>&1 || true
        rm -rf "$td"
      )"
      case "$out" in
        *$'\n'SKIP | SKIP) continue ;;
        *$'\n'OK) ;;
        *) fail "hook integration ($sh, $v): $out" ;;
      esac
      got="$(grep '^SNAP ' <<<"$out")"
      if [[ "$v" == legacy ]]; then
        want="$got"
        [[ -n "$want" ]] || fail "hook integration ($sh): no legacy snapshots"
        # Absolute anchors, so the reference itself cannot drift: after another
        # terminal's `use b` the extra-path prompt shows b; its deactivate puts this
        # shell back on a, with the notify.
        grep -q '^SNAP f2 .* prof=b ' <<<"$want" || fail "hook integration ($sh): legacy f2 lacks prof=b:"$'\n'"$want"
        grep -q '^SNAP m3 .* err=.*→ a' <<<"$want" || fail "hook integration ($sh): legacy m3 lacks the → a notify:"$'\n'"$want"
      elif [[ "$got" != "$want" ]]; then
        fail "hook integration ($sh, $v): another terminal's change differs from the legacy hook:"$'\n'"legacy:"$'\n'"$want"$'\n'"core:"$'\n'"$got"
      fi
    done
  done
  if command -v fish >/dev/null 2>&1; then
    # The notify output of a step is the stderr between its markers (event handlers
    # write to the shell's own stderr, whatever a redirection on `emit` says): entering
    # a notifies, re-applying the other terminal's lock does not (as legacy, m1 and m2).
    out="$(
      set -euo pipefail
      local td
      _hook_it_fixture
      _hook_it_session_fish >"$td/session.fish"
      cd "$td"
      fish --no-config "$td/session.fish" "$ROOT_DIR" "$td" 2>"$td/err" || echo "fish exited $?; stderr: $(cat "$td/err")"
      sed -n '/^M-enter-start$/,/^M-enter-end$/p' "$td/err" | grep -qF '[ctx] → a' || echo "enter notify: $(cat "$td/err")"
      [[ "$(sed -n '/^M-reapply-start$/,/^M-reapply-end$/p' "$td/err")" == $'M-reapply-start\nM-reapply-end' ]] \
        || echo "re-apply notified: $(cat "$td/err")"
      rm -rf "$td"
    )"
    [[ "$(grep -v '^SNAP ' <<<"$out")" == FISH-OK ]] || fail "hook integration (fish): $out"
    # The fish snapshots, against the bash legacy hook's of the same steps.
    got="$(grep '^SNAP ' <<<"$out" | sed 's/ err=.*$//')"
    want="$(sed 's/ err=.*$//' <<<"$want")"
    [[ -n "$got" && "$got" == "$want" ]] || fail "hook integration (fish): differs from the legacy hook:"$'\n'"legacy:"$'\n'"$want"$'\n'"fish:"$'\n'"$got"
    pass "hook integration: no fork on unchanged prompts, other terminals as legacy, deleted profile, re-source, array PROMPT_COMMAND (bash 3.2, bash, zsh, fish)"
  else
    pass "hook integration: no fork on unchanged prompts, other terminals as legacy, deleted profile, re-source, array PROMPT_COMMAND (bash 3.2, bash, zsh; fish not installed, skipped)"
  fi
}

# _hook_it_session: test_hook_integration's script for bash and zsh, run as
# SHELL script R T SH V (V: legacy = the legacy hook; string, array = the core hook with
# that PROMPT_COMMAND). Prints SNAP lines and OK, or the failure.
_hook_it_session() {
  cat <<'EOF'
R=$1 T=$2 SH=$3 V=$4
fail() { echo "$SH ($V): $*"; exit 1; }
CORE=$T/log/ctx-core LOG=$T/log/calls
count() { N=0; if [ -f "$LOG" ]; then while IFS= read -r _l; do N=$((N+1)); done <"$LOG"; fi; }
settle() { count; _base=$N; }
delta() {
  [ "$V" != legacy ] || return 0
  count; [ $((N-_base)) = "$1" ] || fail "$2: $((N-_base)) ctx-core calls, want $1"; _base=$N
}
ran1=0 ran2=0
user1() { ran1=$((ran1+1)); }
user2() { ran2=$((ran2+1)); }
# prompt: one prompt's hooks, run as the shell runs them. regs: the hook is registered
# once (zsh: chpwd and precmd), the legacy one not at all, the user's hooks kept.
if [ -n "${ZSH_VERSION-}" ]; then
  precmd_functions=(user1 user2)
  prompt() { local _f; for _f in $precmd_functions; do "$_f"; done; }
  regs() {
    local _f n=0 l=0
    for _f in $precmd_functions $chpwd_functions; do
      case $_f in _ctx_hook) n=$((n+1)) ;; _ctx_profile_autoswitch|_ctx_auto_switch) l=$((l+1)) ;; esac
    done
    [ "$n $l" = "2 0" ] && [ "${precmd_functions[*]}" = "user1 user2 _ctx_hook" ] || fail "$1: hooks $n $l, precmd_functions=(${precmd_functions[*]})"
  }
elif [ "$V" = array ]; then
  if (( BASH_VERSINFO[0] < 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] < 1) )); then echo SKIP; exit 0; fi
  PROMPT_COMMAND=(user1 user2)
  prompt() { local _c; for _c in "${PROMPT_COMMAND[@]}"; do eval "$_c"; done; }
  regs() {
    [[ "$(declare -p PROMPT_COMMAND)" == "declare -a"* && "${#PROMPT_COMMAND[@]}" == 3 && "${PROMPT_COMMAND[*]}" == "_ctx_hook keep && : user1 user2" ]] \
      || fail "$1: PROMPT_COMMAND=(${PROMPT_COMMAND[*]})"
  }
else
  PROMPT_COMMAND='user1;user2'
  prompt() { eval "$PROMPT_COMMAND"; }
  regs() { [ "$PROMPT_COMMAND" = '_ctx_hook keep && :;user1;user2' ] || fail "$1: PROMPT_COMMAND=$PROMPT_COMMAND"; }
fi
# indir DIR CMD...: CMD in another process with cwd DIR (a cd here would run zsh's chpwd hook).
indir() { sh -c 'cd "$1" && shift && exec "$@"' _ "$@"; }
# other DIR ARGS: ctx in another terminal (cwd DIR), with the real ctx-core.
other() { CTX_CORE_BIN="$R/bin/ctx-core" CTX_QUIET=1 indir "$1" "$R/bin/ctx" "${@:2}" --eval bash >/dev/null 2>&1; }
# snap STEP: what a prompt shows after STEP (paths relative to @T, notify without ESC).
snap() {
  local _a _e
  _a="$(sed -n 's/^active=//p' "$CTX_DIR/config" | tail -n 1)"
  _e="$(tr -d '\033' <"$T/err" | tr '\n' '|')"
  printf 'SNAP %s active=%s aws=%s show=%s prof=%s wd=%s cfg=%s err=%s|\n' "$1" "${CTX_ACTIVE_PROFILE-<u>}" "${AWS_PROFILE-<u>}" \
    "${CTX_PROMPT_SHOW-<u>}" "${CTX_PROMPT_PROFILE-<u>}" "${CTX_PROMPT_WORK_DIR-<u>}" "$_a" "$_e" | sed "s|$T|@T|g"
}
# stale: this shell's stamp is from a while ago (-nt has 1 s resolution in bash 3.2 and
# zsh), the profiles older still: only the other terminal's config write is newer.
stale() {
  [ -n "${__CTX_STAMP-}" ] || return 0
  touch -t 200001010000 "$CTX_DIR/profiles" "$CTX_DIR/profiles/"*.conf && touch -t 200001010001 "$__CTX_STAMP"
}

if [ "$V" = legacy ]; then
  CTX_CORE=off source "$R/lib/ctx_autoswitch.bash"
  typeset -f _ctx_profile_autoswitch >/dev/null || fail "legacy hook not installed"
else
  export CTX_CORE_BIN="$CORE"
  # 4. An old rc block (CTX_CORE=off: the legacy hook), the same block after the
  # upgrade (the lib evals activate) and an added eval line; then both again.
  CTX_CORE=off source "$R/lib/ctx_autoswitch.bash"
  typeset -f _ctx_profile_autoswitch >/dev/null || fail "legacy hook not installed"
  source "$R/lib/ctx_autoswitch.bash"
  eval "$("$CORE" activate "$SH")"
  source "$R/lib/ctx_autoswitch.bash"
  eval "$("$CORE" activate "$SH")"
  typeset -f _ctx_profile_autoswitch >/dev/null 2>&1 && fail "legacy hook still defined"
  regs "after sourcing"
  grep -qx "activate $SH" "$LOG" || fail "the lib did not run the canary's activate"
  settle
  cd "$T/w/a/r" && prompt
  delta 1 "cd into a and a prompt"
  [ "$ran1 $ran2" = "1 1" ] || fail "user hooks ran $ran1/$ran2 times in one prompt"
  [ "${CTX_ACTIVE_PROFILE-}/${AWS_PROFILE-}/${A_SECRET-}/${CTX_PROMPT_SHOW-}" = "a/pa/sa/1" ] \
    || fail "enter: ${CTX_ACTIVE_PROFILE-}/${AWS_PROFILE-}/${A_SECRET-}/${CTX_PROMPT_SHOW-}"

  # 1. Unchanged prompts: no ctx-core call; the guard is builtins only.
  for _i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 \
    26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50; do prompt; done
  delta 0 "50 unchanged prompts"
  [ "$ran1 $ran2" = "51 51" ] || fail "user hooks ran $ran1/$ran2 times in 51 prompts"
  # The guard as the shell loaded it: _ctx_hook from after its header to the ctx-core
  # check (-x), plus _ctx_bp_live (bash), which it calls on every prompt. No $( or
  # backtick, no pipe (| once || is removed), no ( subshell and so no <( either.
  # What this cannot see: an external command run by name (it forks with none of these
  # characters, and the canary only logs ctx-core), and the body of any other helper
  # the guard calls (only _ctx_bp_live is checked). And it can over-match: the ( check
  # also rejects non-forking [[ ( … ) ]] grouping and $((…)) arithmetic, so a failure
  # here means look at the guard, not that it forks.
  _g="$(typeset -f _ctx_hook)"
  _g="${_g#*'{'}"
  _g="${_g%%-x *}"
  _h="$(typeset -f _ctx_bp_live 2>/dev/null)" && _g="$_g ${_h#*'{'}"
  case $_g in *' -nt '*) ;; *) fail "guard not found in: $_g" ;; esac
  case $_g in *'$('*|*'`'*|*'('*) fail "the guard forks: $_g" ;; esac
  case ${_g//'||'/} in *'|'*) fail "the guard pipes: $_g" ;; esac
  cd "$T" && prompt 2>/dev/null
  [ -z "${CTX_ACTIVE_PROFILE+x}${A_SECRET+x}" ] || fail "leave a: ${CTX_ACTIVE_PROFILE-}/${A_SECRET-}"
fi

# 2. Other terminals, each followed by one prompt here. f*: in an extra prompt path
# (CTX_PROMPT_PROFILE is the machine-wide profile); m*: in a's folder, where the other
# terminal's manual lock takes effect.
CTX_AUTOSWITCH_NOTIFY=1
settle
{ cd "$T/x" && prompt; } 2>"$T/err"; delta 1 "cd x"; snap f1
stale; other "$T/w/b" use b
# A third shell's hook runs first: it has its own stamp and leaves ours alone.
[ "$V" = legacy ] || __CTX_STATE= __CTX_STAMP= indir "$T/w/b" "$R/bin/ctx-core" hook-env "$SH" >/dev/null 2>&1
settle; prompt 2>"$T/err"; delta 1 "the prompt after another terminal's use b"; snap f2
stale; other "$T" deactivate
settle; prompt 2>"$T/err"; delta 1 "the prompt after another terminal's deactivate"; snap f3
{ cd "$T/w/a/r" && prompt; } 2>"$T/err"; delta 1 "cd into a"; snap m1  # zsh: the chpwd hook, too
stale; other "$T/w/a/r" use b
settle; prompt 2>"$T/err"; delta 1 "the prompt after another terminal's use b in a"; snap m2
prompt 2>"$T/err"; delta 0 "the next prompt"
stale; other "$T" deactivate
settle; prompt 2>"$T/err"; delta 1 "the prompt after another terminal's deactivate"; snap m3
unset CTX_AUTOSWITCH_NOTIFY
[ "$V" != legacy ] || { echo OK; exit 0; }

# 3. Leave a after its .conf was deleted: what the hook exported is unset.
[ "${CTX_ACTIVE_PROFILE-}/${A_SECRET-}" = a/sa ] || fail "before the delete: ${CTX_ACTIVE_PROFILE-}/${A_SECRET-}"
mv "$CTX_DIR/profiles/a.conf" "$T/a.conf"
cd "$T" && prompt 2>/dev/null
[ -z "${A_SECRET+x}${AWS_PROFILE+x}${CTX_ACTIVE_PROFILE+x}${CTX_ACTIVATION_TRIGGER+x}" ] \
  || fail "deleted profile left: A_SECRET=${A_SECRET-} AWS_PROFILE=${AWS_PROFILE-} CTX_ACTIVE_PROFILE=${CTX_ACTIVE_PROFILE-}"
[ "${CTX_PROMPT_SHOW-}" = 0 ] || fail "CTX_PROMPT_SHOW=${CTX_PROMPT_SHOW-}"
grep -qx active=a "$CTX_DIR/config" && fail "the deleted profile is still active"
mv "$T/a.conf" "$CTX_DIR/profiles/a.conf"
cd "$T/w/a/r" && prompt
[ "${CTX_ACTIVE_PROFILE-}/${A_SECRET-}" = a/sa ] || fail "re-enter: ${CTX_ACTIVE_PROFILE-}/${A_SECRET-}"

# 4. Re-sourcing the rc in the hooked shell: still one hook, no extra ctx-core run.
source "$R/lib/ctx_autoswitch.bash"
eval "$("$CORE" activate "$SH")"
regs "after re-sourcing"
settle
_r=$ran1
prompt
delta 0 "a prompt after re-sourcing"
[ $((ran1 - _r)) = 1 ] || fail "user hook ran $((ran1 - _r)) times after re-sourcing"
[ "${CTX_ACTIVE_PROFILE-}/${A_SECRET-}" = a/sa ] || fail "after re-sourcing: ${CTX_ACTIVE_PROFILE-}/${A_SECRET-}"
cd "$T/w/b/r" && prompt
delta 1 "switch to b"
[ "${CTX_ACTIVE_PROFILE-}/${AWS_PROFILE-}/${A_SECRET-unset}" = b/pb/unset ] || fail "switch: ${CTX_ACTIVE_PROFILE-}/${AWS_PROFILE-}/${A_SECRET-unset}"
echo OK
EOF
}

# _hook_it_session_fish: the same with fish (the core hook only), run as
# fish script R T. Prints the f* and m* SNAP lines and FISH-OK, or the failure.
_hook_it_session_fish() {
  cat <<'EOF'
set -g R $argv[1]
set -g T $argv[2]
set -g CORE $T/log/ctx-core
function fail; echo "fish: $argv"; exit 1; end
function calls; if test -f $T/log/calls; wc -l <$T/log/calls | string trim; else; echo 0; end; end
function settle; set -g base (calls); end
function delta -a want what
    set -l n (calls)
    test (math $n - $base) = $want; or fail "$what: "(math $n - $base)" ctx-core calls, want $want"
    set -g base $n
end
function prompt; emit fish_postexec; end
set -g ran 0
function user1 --on-event fish_postexec; set -g ran (math $ran + 1); end
function other -a dir
    env CTX_CORE_BIN=$R/bin/ctx-core CTX_QUIET=1 sh -c 'cd "$1" && shift && exec "$@" >/dev/null 2>&1' _ $dir $R/bin/ctx $argv[2..-1] --eval fish
end
function handlers; functions --handlers | string match '*_ctx_hook*' | count; end
function v -a name; if set -q $name; echo $$name; else; echo '<u>'; end; end
function snap
    set -l a (sed -n 's/^active=//p' $CTX_DIR/config | tail -n 1)
    printf 'SNAP %s active=%s aws=%s show=%s prof=%s wd=%s cfg=%s err=|\n' $argv[1] (v CTX_ACTIVE_PROFILE) (v AWS_PROFILE) \
        (v CTX_PROMPT_SHOW) (v CTX_PROMPT_PROFILE) (v CTX_PROMPT_WORK_DIR) "$a" | string replace -a $T @T
end
function stale; touch -t 200001010000 $CTX_DIR/profiles $CTX_DIR/profiles/*.conf; and touch -t 200001010001 $__CTX_STAMP; end
set -gx CTX_CORE_BIN $CORE

# 4. The old block (legacy), the upgraded lib, an activate line; then both again.
set -gx CTX_CORE off; source $R/lib/ctx_autoswitch.fish; set -e CTX_CORE
functions -q _ctx_profile_autoswitch; or fail "legacy hook not installed"
source $R/lib/ctx_autoswitch.fish
set -g h (handlers)
$CORE activate fish | source
source $R/lib/ctx_autoswitch.fish
$CORE activate fish | source
functions -q _ctx_profile_autoswitch; and fail "legacy hook still defined"
functions -q _ctx_profile_autoswitch_postexec; and fail "legacy postexec still defined"
test $h -ge 1; and test (handlers) = $h; or fail "handlers: $h, then "(handlers)
grep -qx "activate fish" $T/log/calls; or fail "the lib did not run the canary's activate"
settle
cd $T/w/a/r; prompt
delta 1 "cd into a and a prompt"
test $ran = 1; or fail "user hook ran $ran times"
test "$CTX_ACTIVE_PROFILE/$AWS_PROFILE/$A_SECRET/$CTX_PROMPT_SHOW" = a/pa/sa/1; or fail "enter: $CTX_ACTIVE_PROFILE/$AWS_PROFILE/$A_SECRET"

# 1. Unchanged prompts.
for i in (seq 50); prompt; end
delta 0 "50 unchanged prompts"
test $ran = 51; or fail "user hook ran $ran times in 51 prompts"
cd $T; prompt

# 2. Other terminals (the notify output between the markers is checked by test.sh).
set -g CTX_AUTOSWITCH_NOTIFY 1
settle
cd $T/x; prompt; delta 1 "cd x"; snap f1
stale; other $T/w/b use b
settle; prompt; delta 1 "the prompt after another terminal's use b"; snap f2
stale; other $T deactivate
settle; prompt; delta 1 "the prompt after another terminal's deactivate"; snap f3
echo M-enter-start >&2
cd $T/w/a/r; prompt; delta 1 "cd into a"; snap m1
echo M-enter-end >&2
stale; other $T/w/a/r use b
settle
echo M-reapply-start >&2
prompt; delta 1 "the prompt after another terminal's use b in a"; snap m2
echo M-reapply-end >&2
stale; other $T deactivate
settle; prompt; delta 1 "the prompt after another terminal's deactivate"; snap m3
set -e CTX_AUTOSWITCH_NOTIFY

# 3. Leave a deleted profile.
mv $CTX_DIR/profiles/a.conf $T/a.conf
cd $T; prompt
set -q A_SECRET; or set -q AWS_PROFILE; or set -q CTX_ACTIVE_PROFILE; or set -q CTX_ACTIVATION_TRIGGER
and fail "deleted profile left: A_SECRET=$A_SECRET AWS_PROFILE=$AWS_PROFILE CTX_ACTIVE_PROFILE=$CTX_ACTIVE_PROFILE CTX_ACTIVATION_TRIGGER=$CTX_ACTIVATION_TRIGGER"
test "$CTX_PROMPT_SHOW" = 0; or fail "CTX_PROMPT_SHOW=$CTX_PROMPT_SHOW"
grep -qx active=a $CTX_DIR/config; and fail "the deleted profile is still active"
mv $T/a.conf $CTX_DIR/profiles/a.conf
cd $T/w/a/r; prompt
test "$CTX_ACTIVE_PROFILE/$A_SECRET" = a/sa; or fail "re-enter: $CTX_ACTIVE_PROFILE/$A_SECRET"

# 4. Re-source in the hooked shell.
source $R/lib/ctx_autoswitch.fish
$CORE activate fish | source
test (handlers) = $h; or fail "handlers after re-sourcing: "(handlers)
settle
set -l r $ran
prompt
delta 0 "a prompt after re-sourcing"
test (math $ran - $r) = 1; or fail "user hook ran "(math $ran - $r)" times"
echo FISH-OK
EOF
}

test_autoswitch_keeps_manual_lock() {
  (
    set -euo pipefail
    local td
    _use_eval_fixture
    cd "$td"
    ctx --no-gum use demo >/dev/null 2>&1
    grep -qx 'active_source=manual' "$CTX_DIR/config" || { echo "manual use did not lock"; exit 1; }
    # The hook re-applying the same profile (a new terminal) must not downgrade the lock.
    CTX_QUIET=1 CTX_AUTO_SWITCH=1 ctx use demo --eval bash >/dev/null 2>&1
    grep -qx 'active_source=manual' "$CTX_DIR/config" || { echo "lock downgraded to auto"; exit 1; }
    rm -rf "$td"
  ) || fail "autoswitch keeps manual lock"
  pass "autoswitch re-applying the active profile keeps a manual lock"
}

# Bash deactivate (bin/ctx runs under set -u) on a profile without a SECRET_KEYS= line.
test_deactivate_without_secret_keys() {
  (
    set -euo pipefail
    local td out mode
    _use_eval_fixture
    printf 'PROFILE_NAME=plain\nWORK_DIR=%s\n' "$td/w/demo" >"$CTX_DIR/profiles/plain.conf"
    unset SECRET_KEYS
    for mode in off default; do
      printf 'secret_provider=file\nactive=plain\n' >"$CTX_DIR/config"
      if [[ $mode == off ]]; then
        out="$(CTX_CORE=off "$ROOT_DIR/bin/ctx" deactivate --eval bash 2>"$td/err")" || { echo "deactivate ($mode) failed: $(cat "$td/err")"; exit 1; }
      else
        out="$("$ROOT_DIR/bin/ctx" deactivate --eval bash 2>"$td/err")" || { echo "deactivate ($mode) failed: $(cat "$td/err")"; exit 1; }
      fi
      grep -q '^unset AWS_PROFILE ' <<<"$out" || { echo "deactivate ($mode) unsets: $out"; exit 1; }
      ! grep -qx 'active=plain' "$CTX_DIR/config" || { echo "deactivate ($mode) kept active="; exit 1; }
    done
    rm -rf "$td"
  ) || fail "deactivate without SECRET_KEYS"
  pass "ctx deactivate works on a profile without SECRET_KEYS (Bash and Go)"
}

test_quiet_use_cloud_tools_succeed() {
  (
    set -euo pipefail
    local td t err rc=0
    _use_eval_fixture
    mkdir -p "$td/bin"
    for t in az gcloud kubectl; do
      printf '#!/bin/sh\nexit 0\n' >"$td/bin/$t"
      chmod +x "$td/bin/$t"
    done
    printf 'AZURE_SUBSCRIPTION=sub\nGCP_PROJECT=proj\nKUBE_CONTEXT=kc\n' >>"$CTX_DIR/profiles/demo.conf"
    export PATH="$td/bin:$PATH"
    cd "$td"
    ctx -q use demo --eval bash >/dev/null 2>"$td/err" || rc=$?
    err="$(cat "$td/err")"
    [[ $rc -eq 0 ]] || { echo "quiet use exit $rc: $err"; exit 1; }
    [[ -z "$err" ]] || { echo "quiet use warned on success: $err"; exit 1; }
    rm -rf "$td"
  ) || fail "quiet use with az/gcloud/kubectl"
  pass "quiet ctx use treats az/gcloud/kubectl success as success"
}

test_inherited_quiet_use() {
  (
    set -euo pipefail
    local td out mode
    _use_eval_fixture
    cd "$td"
    # The autoswitch hook runs `CTX_QUIET=1 CTX_AUTO_SWITCH=1 command ctx use --eval bash <p>`.
    for mode in off on; do
      out="$(CTX_CORE="$mode" CTX_QUIET=1 ctx use demo --eval bash 2>"$td/err")" || { echo "use failed ($mode): $(cat "$td/err")"; exit 1; }
      [[ -z "$(cat "$td/err")" ]] || { echo "inherited CTX_QUIET=1 not quiet ($mode): $(cat "$td/err")"; exit 1; }
      grep -qx 'export AWS_PROFILE=demo-prod' <<<"$out" || { echo "exports ($mode): $out"; exit 1; }
    done
    # With ctx-core installed, quiet use runs in Go; non-quiet use runs there too.
    if [[ "${CTX_CORE:-}" != off && -x "$ROOT_DIR/bin/ctx-core" ]]; then
      printf '#!/bin/sh\necho "$*" >>"%s/core-calls"\nexec "%s" "$@"\n' "$td" "$ROOT_DIR/bin/ctx-core" >"$td/core"
      chmod +x "$td/core"
      : >"$td/core-calls"
      CTX_CORE_BIN="$td/core" CTX_QUIET=1 ctx use demo --eval bash >/dev/null 2>&1
      grep -qx 'use demo --eval bash' "$td/core-calls" || { echo "quiet use not forwarded: $(cat "$td/core-calls")"; exit 1; }
      : >"$td/core-calls"
      CTX_CORE_BIN="$td/core" ctx --no-gum use demo --eval bash >/dev/null 2>&1
      grep -qx 'use demo --eval bash' "$td/core-calls" || { echo "non-quiet use not forwarded: $(cat "$td/core-calls")"; exit 1; }
    fi
    rm -rf "$td"
  ) || fail "inherited CTX_QUIET"
  pass "ctx use honors an inherited CTX_QUIET=1 (the autoswitch hook); quiet use runs in ctx-core"
}

# With the real bin/ctx-core, quiet use and deactivate are served by Go (a wrapper logs each ctx-core argv).
test_use_deactivate_served_by_go() {
  if [[ "${CTX_CORE:-}" == off || ! -x "$ROOT_DIR/bin/ctx-core" ]]; then
    pass "Go use/deactivate check skipped (CTX_CORE=off or no bin/ctx-core)"
    return 0
  fi
  (
    set -euo pipefail
    local td out
    _use_eval_fixture
    cd "$td"
    printf '#!/bin/sh\necho "$*" >>"%s/core-calls"\nexec "%s" "$@"\n' "$td" "$ROOT_DIR/bin/ctx-core" >"$td/core"
    chmod +x "$td/core"
    : >"$td/core-calls"
    export CTX_CORE_BIN="$td/core"
    out="$(CTX_QUIET=1 CTX_AUTO_SWITCH=1 ctx use demo --eval bash 2>/dev/null)"
    grep -qx 'export AWS_PROFILE=demo-prod' <<<"$out" || { echo "use exports: $out"; exit 1; }
    out="$(CTX_QUIET=1 ctx deactivate --eval bash 2>/dev/null)"
    grep -q '^unset AWS_PROFILE ' <<<"$out" || { echo "deactivate unsets: $out"; exit 1; }
    grep -qx 'use demo --eval bash' "$td/core-calls" || { echo "use not run by ctx-core: $(cat "$td/core-calls")"; exit 1; }
    grep -qx 'deactivate --eval bash' "$td/core-calls" || { echo "deactivate not run by ctx-core: $(cat "$td/core-calls")"; exit 1; }
    rm -rf "$td"
  ) || fail "use/deactivate served by ctx-core"
  pass "quiet ctx use and ctx deactivate run in ctx-core"
}

test_plain_prompts_use_stderr() {
  (
    set -euo pipefail
    local td out err
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" PATH="$ROOT_DIR/bin:$PATH"
    mkdir -p "$CTX_DIR/profiles" "$CTX_DIR/secrets/p"
    printf 'PROFILE_NAME=p\nGIT_NAME=Dev\nGIT_EMAIL=d@p.com\n' >"$CTX_DIR/profiles/p.conf"
    printf 'secret_provider=file\n' >"$CTX_DIR/config"

    out="$(printf 'hunter2\n' | ctx --no-gum secret set p API_KEY 2>/dev/null)"
    [[ "$(cat "$CTX_DIR/secrets/p/API_KEY")" == hunter2 ]] || { echo "secret value: $(cat "$CTX_DIR/secrets/p/API_KEY")"; exit 1; }
    ! grep -q '?' <<<"$out" || { echo "prompt leaked to stdout: $out"; exit 1; }

    # shellcheck disable=SC2034 # read by pick_one/pick_many from core.sh
    HAS_GUM=false
    out="$(printf '2\n' | pick_one "Pick" a b c 2>/dev/null)"
    [[ "$out" == b ]] || { echo "pick_one captured: '$out'"; exit 1; }
    out="$(printf '1,3\n' | pick_many "Pick" a b c 2>/dev/null)"
    [[ "$out" == $'a\nc' ]] || { echo "pick_many captured: '$out'"; exit 1; }

    # The label sub-check needs a PATH without a real `pass`; skip it when /usr/bin:/bin has one.
    if [[ -z "$(PATH="/usr/bin:/bin" type -P pass)" ]]; then
      printf 'secret_provider=pass\n' >"$CTX_DIR/config"
      err="$(printf 'x\n' | PATH="$ROOT_DIR/bin:/usr/bin:/bin" ctx --no-gum secret set p API_KEY 2>&1 >/dev/null || true)"
      grep -q "provider 'pass password store'" <<<"$err" || { echo "error label: $err"; exit 1; }
      ! grep -q 'command not found' <<<"$err" || { echo "command not found in: $err"; exit 1; }
    fi
    rm -rf "$td"
  ) || fail "plain prompts write to stderr"
  pass "plain prompts keep stdout clean"
}

test_remove_gitconfig_symlink_and_nomatch() {
  (
    set -euo pipefail
    local td m
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" PATH="$ROOT_DIR/bin:$PATH"
    mkdir -p "$CTX_DIR/profiles" "$HOME/.config/git" "$HOME/dotfiles"
    printf 'secret_provider=file\n' >"$CTX_DIR/config"
    printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=d@p.com\n' >"$CTX_DIR/profiles/acme.conf"
    printf '[user]\n\tname = Dev\n' >"$HOME/.config/git/ctx-acme"
    printf '[user]\n\tname = Me\n\n[includeIf "gitdir:~/w/acme/"]\n  path = %s/.config/git/ctx-acme\n' "$HOME" >"$HOME/dotfiles/gitconfig"
    chmod 644 "$HOME/dotfiles/gitconfig"
    ln -s "$HOME/dotfiles/gitconfig" "$HOME/.gitconfig"
    printf 'y\n' | ctx --no-gum remove acme >/dev/null 2>&1 || { echo "remove failed"; exit 1; }
    [[ -L "$HOME/.gitconfig" ]] || { echo ".gitconfig no longer a symlink"; exit 1; }
    ! grep -q includeIf "$HOME/dotfiles/gitconfig" || { echo "target not updated"; exit 1; }
    m="$(stat -c %a "$HOME/dotfiles/gitconfig" 2>/dev/null || stat -f %Lp "$HOME/dotfiles/gitconfig")"
    [[ "$m" == 644 ]] || { echo "target mode $m"; exit 1; }
    # Nothing to drop: the file stays as it is.
    printf '[user]\n\tname = Me\n' >"$HOME/dotfiles/gitconfig"
    printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=d@p.com\n' >"$CTX_DIR/profiles/acme.conf"
    rm -rf "$CTX_DIR/backups"
    printf 'y\n' | ctx --no-gum remove acme >/dev/null 2>&1 || { echo "second remove failed"; exit 1; }
    [[ -L "$HOME/.gitconfig" && "$(cat "$HOME/dotfiles/gitconfig")" == $'[user]\n\tname = Me' ]] || { echo "no-match changed the file"; exit 1; }
    ! grep -rq gitconfig "$CTX_DIR/backups" 2>/dev/null || { echo "backup made without a rewrite"; exit 1; }
    rm -rf "$td"
  ) || fail "remove keeps a symlinked gitconfig and leaves it alone when nothing matches"
  pass "remove writes through a symlinked ~/.gitconfig and skips no-match files"
}

test_remove_only_own_include() {
  (
    set -euo pipefail
    local td gc
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" PATH="$ROOT_DIR/bin:$PATH"
    mkdir -p "$CTX_DIR/profiles" "$HOME/.config/git" "$HOME/.ssh"
    printf 'secret_provider=file\n' >"$CTX_DIR/config"
    local n
    for n in acme acme-old; do
      mkdir -p "$CTX_DIR/mcp/$n/homes/ado"
      printf 'PROFILE_NAME=%s\nGIT_NAME=Dev\nGIT_EMAIL=d@p.com\n' "$n" >"$CTX_DIR/profiles/$n.conf"
      printf '[user]\n\tname = Dev\n' >"$HOME/.config/git/ctx-$n"
    done
    printf '[user]\n\tname = Me\n\n[includeIf "gitdir:~/w/acme/"]\n  path = %s/.config/git/ctx-acme\n\n[includeIf "gitdir:~/w/acme-old/"]\n  path = %s/.config/git/ctx-acme-old\n[alias]\n\tco = checkout\n' \
      "$HOME" "$HOME" >"$HOME/.gitconfig"
    printf '\nHost github-acme\n  HostName github.com\n  User git\n  IdentityFile k\n  IdentitiesOnly yes\n\nHost github-acme-old\n  HostName github.com\n  User git\n  IdentityFile k2\n  IdentitiesOnly yes\n' >"$HOME/.ssh/ctx_config"
    printf 'y\n' | ctx --no-gum remove acme >/dev/null 2>&1 || { echo "remove failed"; exit 1; }
    [[ ! -e "$CTX_DIR/mcp/acme" && -d "$CTX_DIR/mcp/acme-old/homes/ado" ]] || exit 1
    gc="$(cat "$HOME/.gitconfig")"
    grep -q 'ctx-acme-old' <<<"$gc" || { echo "acme-old include lost: $gc"; exit 1; }
    ! grep -q 'ctx-acme$' <<<"$gc" || { echo "acme path left: $gc"; exit 1; }
    [[ "$(grep -c 'includeIf' <<<"$gc")" == 1 ]] || { echo "includeIf headers: $gc"; exit 1; }
    grep -q 'name = Me' <<<"$gc" && grep -q 'co = checkout' <<<"$gc" || { echo "user sections lost: $gc"; exit 1; }
    grep -q 'Host github-acme-old' "$HOME/.ssh/ctx_config" || { echo "acme-old host lost"; exit 1; }
    ! grep -qx 'Host github-acme' "$HOME/.ssh/ctx_config" || { echo "acme host left"; exit 1; }
    [[ ! -e "$CTX_DIR/profiles/acme.conf" && -e "$CTX_DIR/profiles/acme-old.conf" ]] || { echo "profile files wrong"; exit 1; }
    rm -rf "$td"
  ) || fail "remove deletes only the profile's own include"
  pass "remove keeps other profiles' includes and user sections"
}

# ── Interactive setup wizard (plain mode, answers on stdin) ─────────────────
# _wizard_sandbox TD: fake HOME under TD, file secrets, CTX_CORE=off, and fake
# ssh-keygen/gh/mise/kubectl/az/gcloud on PATH that append argv to TD/argv.log.
# gh auth status prints TD/gh_status. The caller cds into the work dir.
_wizard_sandbox() {
  local td="$1" t
  # CTX_CORE follows the suite: with ctx-core built, these wizard runs are
  # served by Go; under CTX_CORE=off by Bash.
  export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
  export CTX_SECRET_PROVIDER=file
  unset XDG_CONFIG_HOME CTX_WORK_ROOT CTX_NO_GUM
  mkdir -p "$HOME/.ssh" "$td/fake" "$td/w/acme"
  : >"$td/argv.log"
  : >"$td/gh_status"
  cat >"$td/fake/ssh-keygen" <<EOS
#!/bin/sh
{ printf 'ssh-keygen'; printf ' [%s]' "\$@"; echo; } >>"$td/argv.log"
f=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -lf) echo "256 SHA256:fake x (ED25519)"; exit 0 ;;
    -f) f="\$2"; shift ;;
  esac
  shift
done
[ -n "\$f" ] && { echo key >"\$f"; echo "ssh-ed25519 AAAAfake ctx" >"\$f.pub"; }
exit 0
EOS
  cat >"$td/fake/gh" <<EOS
#!/bin/sh
{ printf 'gh'; printf ' [%s]' "\$@"; echo; } >>"$td/argv.log"
[ "\$1 \$2" = "auth status" ] && cat "$td/gh_status"
exit 0
EOS
  for t in mise kubectl az gcloud; do
    printf '#!/bin/sh\n{ printf %s; printf " [%%s]" "$@"; echo; } >>"%s"\nexit 0\n' "$t" "$td/argv.log" >"$td/fake/$t"
  done
  chmod +x "$td/fake/"*
  export PATH="$td/fake:$ROOT_DIR/bin:$PATH"
}

# Setup writes ~/.ctx/shortcuts.sh (ctx on PATH + one alias per workspace) and
# one rc block; Go and Bash write the same file; remove and rename refresh it.
test_setup_shortcuts() {
  (
    set -euo pipefail
    local td mode out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    for mode in on off; do
      export HOME="$td/$mode/home" CTX_DIR="$td/$mode/home/.ctx" GIT_CONFIG_NOSYSTEM=1 CTX_SECRET_PROVIDER=file SHELL=/bin/bash CTX_CORE=$mode
      mkdir -p "$HOME" "$td/$mode/w/acme" "$td/$mode/w/ls"
      for n in acme beta ls; do
        printf 'PROFILE_NAME=%s\nGIT_NAME=Dev\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "$n" "$td/$mode/w/$n" >"$td/$mode/$n.cfg"
      done
      out="$(cd "$td/$mode/w" && "$ROOT_DIR/bin/ctx" --no-gum setup --config "$td/$mode/acme.cfg" -y 2>&1)" || { echo "setup $mode: $out"; exit 1; }
      [[ "$out" == *"Shortcut: type 'acme' in a new terminal to go to $td/$mode/w/acme"* ]] || { echo "message $mode: $out"; exit 1; }
      grep -qxF "alias acme='cd \"$td/$mode/w/acme\"'" "$CTX_DIR/shortcuts.sh" || { echo "alias $mode"; cat "$CTX_DIR/shortcuts.sh"; exit 1; }
      grep -qF "PATH=\"$ROOT_DIR/bin:\$PATH\"" "$CTX_DIR/shortcuts.sh" || { echo "PATH $mode"; exit 1; }
      grep -qxF "alias acme 'cd \"$td/$mode/w/acme\"'" "$CTX_DIR/shortcuts.fish" || { echo "fish $mode"; exit 1; }
      (cd "$td/$mode/w" && "$ROOT_DIR/bin/ctx" --no-gum setup --config "$td/$mode/beta.cfg" -y >/dev/null 2>&1) || { echo "setup beta $mode"; exit 1; }
      [[ "$(grep -c '^# BEGIN ctx shortcuts$' "$HOME/.bashrc")" == 1 ]] || { echo "rc block $mode"; cat "$HOME/.bashrc"; exit 1; }
      grep -q "^alias beta=" "$CTX_DIR/shortcuts.sh" || { echo "beta $mode"; exit 1; }
      # A name that is already a command gets no alias.
      out="$(cd "$td/$mode/w" && "$ROOT_DIR/bin/ctx" --no-gum setup --config "$td/$mode/ls.cfg" -y 2>&1)" || { echo "setup ls $mode: $out"; exit 1; }
      [[ "$out" == *"No shortcut for 'ls': a command named 'ls' already exists."* ]] || { echo "ls msg $mode: $out"; exit 1; }
      ! grep -q '^alias ls=' "$CTX_DIR/shortcuts.sh" || { echo "ls alias $mode"; exit 1; }
      # The alias works in a shell that sources the rc block.
      out="$(HOME="$HOME" bash -c 'shopt -s expand_aliases; source "$HOME/.bashrc"
beta
pwd')"
      [[ "$out" == "$td/$mode/w/beta" ]] || { echo "cd $mode: $out"; exit 1; }
      printf 'y\n' | "$ROOT_DIR/bin/ctx" --no-gum remove beta >/dev/null 2>&1 || { echo "remove $mode"; exit 1; }
      ! grep -q '^alias beta=' "$CTX_DIR/shortcuts.sh" || { echo "beta kept $mode"; exit 1; }
    done
    diff <(sed "s#$td/on#X#g" "$td/on/home/.ctx/shortcuts.sh") <(sed "s#$td/off#X#g" "$td/off/home/.ctx/shortcuts.sh") \
      || { echo "Go and Bash shortcuts differ"; exit 1; }
    diff <(sed "s#$td/on#X#g" "$td/on/home/.bashrc") <(sed "s#$td/off#X#g" "$td/off/home/.bashrc") \
      || { echo "Go and Bash rc blocks differ"; exit 1; }
    # shortcuts=off: no files, no rc block.
    export HOME="$td/no/home" CTX_DIR="$td/no/home/.ctx" CTX_CORE=on
    mkdir -p "$CTX_DIR" "$td/no/w/acme"
    printf 'shortcuts=off\n' >"$CTX_DIR/config"
    printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "$td/no/w/acme" >"$td/no/acme.cfg"
    (cd "$td/no/w" && "$ROOT_DIR/bin/ctx" --no-gum setup --config "$td/no/acme.cfg" -y >/dev/null 2>&1) || { echo "setup off"; exit 1; }
    [[ ! -e "$CTX_DIR/shortcuts.sh" && ! -e "$HOME/.bashrc" ]] || { echo "shortcuts=off ignored"; exit 1; }
    rm -rf "$td"
  ) || fail "setup shortcuts"
  pass "setup adds client shortcuts and ctx to PATH once; Go and Bash agree; off is respected"
}

# A sandbox profile acme with every piece rename touches.
_rename_sandbox() {
  local td="$1"
  export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1 CTX_SECRET_PROVIDER=file SHELL=/bin/bash
  mkdir -p "$HOME/.ssh" "$td/w/acme" "$td/elsewhere"
  echo key >"$HOME/.ssh/id_acme"
  printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\nSSH_KEY_PATH=%s\n' "$td/w/acme" "$HOME/.ssh/id_acme" >"$td/cfg"
  (cd "$td/w" && "$ROOT_DIR/bin/ctx" --no-gum setup --config "$td/cfg" -y >/dev/null 2>&1) || { echo "setup"; exit 1; }
  printf 'sekrit\n' | "$ROOT_DIR/bin/ctx" --no-gum secret set acme API_KEY >/dev/null 2>&1 || { echo "secret"; exit 1; }
  git init -q "$td/w/acme/svc"
  git -C "$td/w/acme/svc" remote add origin git@github-acme:org/svc.git
  git -C "$td/w/acme/svc" remote add mirror git@github-acmex:org/svc.git
  git init -q "$td/elsewhere/tool"
  git -C "$td/elsewhere/tool" remote add origin ssh://git@github-acme/org/tool.git
  "$ROOT_DIR/bin/ctx" organize adopt acme "$td/elsewhere/tool" >/dev/null || { echo "adopt"; exit 1; }
  mkdir -p "$td/w/acme/svc/api/.codex" "$CTX_DIR/mcp/acme" "$CTX_DIR/knowledge/acme"
  printf '{"mcpServers": {"ado": {"command": "/x/ctx-core", "args": ["mcp", "launch", "acme", "ado"]}}}\n' >"$td/w/acme/svc/api/.mcp.json"
  printf '# keep\n[mcp_servers.ado]\ncommand = "/x/ctx-core"\nargs = ["mcp", "launch", "acme", "ado"]\n' >"$td/w/acme/svc/api/.codex/config.toml"
  printf 'profile=acme\n' >"$td/elsewhere/tool/.ctx"
  "$ROOT_DIR/bin/ctx" use acme >/dev/null 2>&1 || { echo "use"; exit 1; }
}

test_rename_profile() {
  (
    set -euo pipefail
    local td out before
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _rename_sandbox "$td"
    before="$(_tree_digest "$td")"
    out="$("$ROOT_DIR/bin/ctx" --no-gum --dry-run rename acme acme-corp 2>&1)" || { echo "dry-run: $out"; exit 1; }
    [[ "$out" == *"git@github-acme:org/svc.git → git@github-acme-corp:org/svc.git"* && "$out" == *"$td/elsewhere/tool/.ctx"* ]] || { echo "preview: $out"; exit 1; }
    [[ "$(_tree_digest "$td")" == "$before" ]] || { echo "dry-run changed files"; exit 1; }
    printf 'n\n' | "$ROOT_DIR/bin/ctx" --no-gum rename acme acme-corp >/dev/null 2>&1 && { echo "decline succeeded"; exit 1; }
    [[ "$(_tree_digest "$td")" == "$before" ]] || { echo "decline changed files"; exit 1; }
    for bad in "acme Acme" "acme acme" "ghost new" "acme a/b"; do
      # shellcheck disable=SC2086
      "$ROOT_DIR/bin/ctx" --no-gum rename $bad </dev/null >/dev/null 2>&1 && { echo "accepted: $bad"; exit 1; }
    done
    mkdir -p "$CTX_DIR/knowledge/taken"
    out="$("$ROOT_DIR/bin/ctx" --no-gum rename acme taken </dev/null 2>&1)" && { echo "collision accepted"; exit 1; }
    [[ "$out" == *"still in use by: $CTX_DIR/knowledge/taken"* ]] || { echo "collision: $out"; exit 1; }
    rmdir "$CTX_DIR/knowledge/taken"

    printf 'y\n' | "$ROOT_DIR/bin/ctx" --no-gum rename acme acme-corp >"$td/out" 2>&1 || { echo "rename: $(cat "$td/out")"; exit 1; }
    [[ -f "$CTX_DIR/profiles/acme-corp.conf" && ! -e "$CTX_DIR/profiles/acme.conf" ]] || { echo "conf"; exit 1; }
    grep -qx 'PROFILE_NAME=acme-corp' "$CTX_DIR/profiles/acme-corp.conf" || { echo "PROFILE_NAME"; exit 1; }
    [[ -f "$HOME/.config/git/ctx-acme-corp" && ! -e "$HOME/.config/git/ctx-acme" ]] || { echo "identity"; exit 1; }
    grep -qxF "  path = $HOME/.config/git/ctx-acme-corp" "$HOME/.gitconfig" || { echo "gitconfig include"; exit 1; }
    ! grep -qxF "  path = $HOME/.config/git/ctx-acme" "$HOME/.gitconfig" && ! grep -q 'projects/acme\.gitconfig' "$HOME/.gitconfig" || { echo "old include"; exit 1; }
    [[ "$(git config --file "$HOME/.config/git/ctx-acme-corp" --get-all url.git@github-acme-corp:.insteadOf | head -1)" == git@github.com: ]] || { echo "insteadOf"; exit 1; }
    grep -qx 'Host github-acme-corp' "$HOME/.ssh/ctx_config" && ! grep -qx 'Host github-acme' "$HOME/.ssh/ctx_config" || { echo "ssh"; exit 1; }
    [[ "$(git -C "$td/w/acme/svc" remote get-url origin)" == git@github-acme-corp:org/svc.git ]] || { echo "remote"; exit 1; }
    [[ "$(git -C "$td/w/acme/svc" remote get-url mirror)" == git@github-acmex:org/svc.git ]] || { echo "other remote changed"; exit 1; }
    [[ "$(git -C "$td/elsewhere/tool" remote get-url origin)" == ssh://git@github-acme-corp/org/tool.git ]] || { echo "adopted remote"; exit 1; }
    [[ "$(cd "$td/elsewhere/tool" && git var GIT_AUTHOR_IDENT)" == "Dev <dev@acme.com>"* ]] || { echo "adopted identity"; exit 1; }
    [[ "$("$ROOT_DIR/bin/ctx" secret get acme-corp API_KEY)" == sekrit ]] || { echo "secret moved"; exit 1; }
    [[ ! -e "$CTX_DIR/secrets/acme" ]] || { echo "old secret kept"; exit 1; }
    [[ -d "$CTX_DIR/mcp/acme-corp" && -d "$CTX_DIR/knowledge/acme-corp" && ! -e "$CTX_DIR/mcp/acme" ]] || { echo "dirs"; exit 1; }
    grep -q '"acme-corp"' "$td/w/acme/svc/api/.mcp.json" || { echo "mcp json"; exit 1; }
    grep -qx 'args = \["mcp", "launch", "acme-corp", "ado"\]' "$td/w/acme/svc/api/.codex/config.toml" || { echo "mcp toml"; exit 1; }
    grep -qx '# keep' "$td/w/acme/svc/api/.codex/config.toml" || { echo "toml comment"; exit 1; }
    grep -qx 'profile=acme' "$td/elsewhere/tool/.ctx" || { echo ".ctx changed"; exit 1; }
    grep -qx 'active=acme-corp' "$CTX_DIR/config" || { echo "active"; exit 1; }
    grep -q "^alias acme-corp=" "$CTX_DIR/shortcuts.sh" && ! grep -q "^alias acme=" "$CTX_DIR/shortcuts.sh" || { echo "shortcuts"; exit 1; }
    rm -rf "$td"
  ) || fail "rename profile"
  pass "rename moves config, Git, SSH, secrets, remotes, MCP configs, shortcuts; dry-run and decline change nothing"
}

# Paths and file hashes under a directory (for "nothing changed" checks).
_tree_digest() {
  (cd "$1" && find . -print | LC_ALL=C sort && find . -type f -exec shasum {} + | LC_ALL=C sort)
}

test_setup_extend_reaches_flow() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    mkdir -p "$CTX_DIR/profiles"
    echo key >"$HOME/.ssh/id_acme"
    printf '# keep\n' >"$td/w/acme/mise.toml"
    {
      printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "$td/w/acme"
      printf 'SSH_KEY_PATH=%s\nGITHUB_USER=octo\nAWS_PROFILE_NAME=dev\n' "$HOME/.ssh/id_acme"
    } >"$CTX_DIR/profiles/acme.conf"
    cd "$td/w/acme"
    # identity? n, secrets? n, env vars? n, write? y
    out="$(printf '%s\n' n n n y | ctx --no-gum setup --extend acme 2>&1)" || { echo "extend failed: $out"; exit 1; }
    grep -q 'Extend profile: acme' <<<"$out" || { echo "extend flow not reached: $out"; exit 1; }
    grep -q "Profile 'acme' updated." <<<"$out" || { echo "no update summary: $out"; exit 1; }
    # R7: an existing mise.toml is kept and says so.
    grep -qF "mise.toml kept (already exists): $td/w/acme/mise.toml" <<<"$out" || { echo "kept line missing: $out"; exit 1; }
    ! grep -q 'mise.toml generated' <<<"$out" || { echo "claims generated: $out"; exit 1; }
    [[ "$(cat "$td/w/acme/mise.toml")" == '# keep' ]] || { echo "mise.toml overwritten"; exit 1; }
    rm -rf "$td"
  ) || fail "setup --extend reaches the extend flow"
  pass "setup --extend works on an existing profile (and keeps mise.toml)"
}

# R26: extend never duplicates SECRET_KEYS: a key already listed (or entered
# twice) is kept once; new keys are appended.
test_setup_extend_secret_keys_once() {
  (
    set -euo pipefail
    local td out conf
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    mkdir -p "$CTX_DIR/profiles"
    echo key >"$HOME/.ssh/id_acme"
    {
      printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nGIT_EMAIL=dev@acme.com\nWORK_DIR=%s\n' "$td/w/acme"
      printf 'SSH_KEY_PATH=%s\nGITHUB_USER=octo\nAWS_PROFILE_NAME=dev\nSECRET_KEYS=GH_TOKEN\n' "$HOME/.ssh/id_acme"
    } >"$CTX_DIR/profiles/acme.conf"
    cd "$td/w/acme"
    # identity? n, secrets? y, GH_TOKEN? y + value, another? y NEW_KEY + value,
    # another? y GH_TOKEN + value, another? n, env vars? n, write? y
    out="$(printf '%s\n' n y y tok1 y NEW_KEY v2 y GH_TOKEN tok3 n n y | ctx --no-gum setup --extend acme 2>&1)" \
      || { echo "extend failed: $out"; exit 1; }
    conf="$(cat "$CTX_DIR/profiles/acme.conf")"
    grep -qxF 'SECRET_KEYS=GH_TOKEN\ NEW_KEY' <<<"$conf" || { echo "SECRET_KEYS wrong: $conf"; exit 1; }
    [[ "$(cat "$CTX_DIR/secrets/acme/GH_TOKEN")" == tok3 ]] || { echo "GH_TOKEN not updated"; exit 1; }
    rm -rf "$td"
  ) || fail "setup --extend keeps each SECRET_KEYS entry once (R26)"
  pass "setup --extend keeps each SECRET_KEYS entry once (R26)"
}

test_setup_dry_run_changes_nothing() {
  (
    set -euo pipefail
    local td out before
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    cd "$td/w/acme"
    before="$(_tree_digest "$td/home"; _tree_digest "$td/w")"
    # Full, acme, name, email, no signing, existing path (missing → create? y), auto import,
    # generate key? y, gh login? y, user octo, upload? y, aws/azure/gcp/kube blank,
    # secrets: add, GH_TOKEN y + value, NPM n, DOCKER n, another n, env vars n.
    out="$(printf '%s\n' 2 acme Dev dev@acme.com 1 2 "$td/w/newdir" y 1 y y octo y '' '' '' '' 2 y s3cr3tval n n n n \
      | ctx --no-gum --dry-run setup 2>&1)" || { echo "dry-run failed: $out"; exit 1; }
    [[ "$(_tree_digest "$td/home"; _tree_digest "$td/w")" == "$before" ]] || { echo "dry-run changed files"; find "$td/home" "$td/w"; exit 1; }
    [[ ! -e "$CTX_DIR" ]] || { echo "dry-run created CTX_DIR"; exit 1; }
    ! grep -q '^ssh-keygen' "$td/argv.log" || { echo "ssh-keygen ran: $(cat "$td/argv.log")"; exit 1; }
    ! grep -v '^gh \[auth\] \[status\]$' "$td/argv.log" | grep -q '^gh' || { echo "gh changed state: $(cat "$td/argv.log")"; exit 1; }
    local want
    for want in \
      "[dry-run] would create $CTX_DIR" \
      "[dry-run] would create directory $td/w/newdir" \
      "[dry-run] would generate SSH key $HOME/.ssh/ctx_acme" \
      "[dry-run] would run gh auth login" \
      "[dry-run] would upload SSH key to GitHub (octo)" \
      "[dry-run] would store secret GH_TOKEN" \
      "$td/w/newdir/mise.toml" \
      "(host block: github-acme)" \
      "(includeIf block)"; do
      grep -qF -- "$want" <<<"$out" || { echo "missing '$want' in: $out"; exit 1; }
    done
    ! grep -q s3cr3tval <<<"$out" || { echo "secret value echoed"; exit 1; }

    # Clone scope, existing key, no folder: only files that would be written are listed.
    echo key >"$HOME/.ssh/id_c"
    before="$(_tree_digest "$td/home")"
    out="$(printf '%s\n' c1 1 "$HOME/.ssh/id_c" '' 1 | ctx --no-gum --dry-run setup --scope clone 2>&1)" \
      || { echo "clone dry-run failed: $out"; exit 1; }
    [[ "$(_tree_digest "$td/home")" == "$before" ]] || { echo "clone dry-run changed files"; exit 1; }
    grep -qF '(host block: github-c1)' <<<"$out" || { echo "no host line: $out"; exit 1; }
    ! grep -qF 'mise.toml' <<<"$out" || { echo "mise.toml listed without WORK_DIR: $out"; exit 1; }
    ! grep -qF 'includeIf' <<<"$out" || { echo "includeIf listed without WORK_DIR: $out"; exit 1; }
    rm -rf "$td"
  ) || fail "setup --dry-run changes nothing"
  pass "setup --dry-run leaves HOME untouched and lists what it would do"
}

test_setup_gh_accounts_both_formats() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    printf 'github.com\n  X Failed to log in to github.com account carol (keyring)\n  ✓ Logged in to github.com account alice (keyring)\n  - Active account: true\n  ✓ Logged in to github.com as bob (/x/hosts.yml)\n' >"$td/gh_status"
    cd "$td/w/acme"
    # ... generate key? n, gh login? n, pick account 3 (bob), aws/azure/gcp/kube, skip secrets, env n, write y
    out="$(printf '%s\n' 2 acme Dev dev@acme.com 1 1 1 n n 3 '' '' '' '' 1 n y | ctx --no-gum setup 2>&1)" \
      || { echo "setup failed: $out"; exit 1; }
    grep -q '^  2  alice$' <<<"$out" && grep -q '^  3  bob$' <<<"$out" || { echo "picker items: $out"; exit 1; }
    ! grep -q carol <<<"$out" || { echo "failed login listed: $out"; exit 1; }
    grep -q '^GITHUB_USER=bob$' "$CTX_DIR/profiles/acme.conf" || { echo "conf: $(cat "$CTX_DIR/profiles/acme.conf")"; exit 1; }
    rm -rf "$td"
  ) || fail "detect_gh_accounts parses both gh formats"
  pass "setup GitHub picker lists 'account USER' and 'as USER' logins"
}

test_setup_secrets_wait_for_confirm() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    cd "$td/w/acme"
    # ... secrets: add, GH_TOKEN y + value, NPM n, DOCKER n, another n, env n, write? <last>
    local -a ans=(2 acme Dev dev@acme.com 1 1 1 n n '' '' '' '' '' 2 y s3cr3tval n n n n)
    out="$(printf '%s\n' "${ans[@]}" n | ctx --no-gum setup 2>&1)" && { echo "abort exited 0: $out"; exit 1; }
    [[ ! -e "$CTX_DIR/secrets/acme/GH_TOKEN" ]] || { echo "secret stored before confirm"; exit 1; }
    [[ ! -e "$CTX_DIR/profiles/acme.conf" ]] || { echo "profile written on abort"; exit 1; }

    out="$(printf '%s\n' "${ans[@]}" y | ctx --no-gum setup 2>&1)" || { echo "confirm failed: $out"; exit 1; }
    [[ "$(cat "$CTX_DIR/secrets/acme/GH_TOKEN")" == s3cr3tval ]] || { echo "secret not stored"; exit 1; }
    grep -q '^SECRET_KEYS=GH_TOKEN$' "$CTX_DIR/profiles/acme.conf" || { echo "conf: $(cat "$CTX_DIR/profiles/acme.conf")"; exit 1; }
    grep -q 'GH_TOKEN → file store' <<<"$out" || { echo "no stored line: $out"; exit 1; }
    ! grep -q s3cr3tval <<<"$out" || { echo "secret value echoed"; exit 1; }

    # A store that fails warns and leaves the key out of SECRET_KEYS.
    mkdir -p "$td/w/acme2" && cd "$td/w/acme2"
    printf 'x' >"$CTX_DIR/secrets/acme2"
    ans[1]=acme2
    out="$(printf '%s\n' "${ans[@]}" y | ctx --no-gum setup 2>&1)" || { echo "failing-store run failed: $out"; exit 1; }
    grep -q 'Could not store GH_TOKEN' <<<"$out" || { echo "no warning: $out"; exit 1; }
    grep -q "^SECRET_KEYS=''$" "$CTX_DIR/profiles/acme2.conf" || { echo "conf: $(cat "$CTX_DIR/profiles/acme2.conf")"; exit 1; }
    rm -rf "$td"
  ) || fail "setup stores secrets only after the review"
  pass "setup stores secrets only after confirm, and only lists stored keys"
}

test_setup_key_comment_never_empty() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    cd "$td/w/acme"
    # empty email; generate key? y, passphrase? n, Enter after adding; gh login n; user blank; ...
    out="$(printf '%s\n' 2 acme Dev '' 1 1 1 y n '' n '' '' '' '' '' 1 n y | ctx --no-gum setup 2>&1)" \
      || { echo "setup failed: $out"; exit 1; }
    grep -qF 'ssh-keygen [-t] [ed25519] [-C] [ctx-acme@local]' "$td/argv.log" || { echo "argv: $(cat "$td/argv.log")"; exit 1; }
    ! grep -qF '[-C] []' "$td/argv.log" || { echo "empty comment: $(cat "$td/argv.log")"; exit 1; }
    rm -rf "$td"
  ) || fail "generated key comment falls back to ctx-<profile>@local"
  pass "setup never runs ssh-keygen -C \"\""
}

# A generated key on a HOME with no ~/.ssh: the wizard creates ~/.ssh (0700).
test_setup_generate_creates_ssh_dir() {
  (
    set -euo pipefail
    local td out mode
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    rm -rf "$HOME/.ssh"
    cd "$td/w/acme"
    # import mode; "No SSH keys found. Generate one?" y, passphrase? n, Enter; gh login n; ...
    out="$(printf '%s\n' 2 acme Dev dev@acme.com 1 1 1 y n '' n '' '' '' '' '' 1 n y | ctx --no-gum setup 2>&1)" \
      || { echo "setup failed: $out"; exit 1; }
    mode="$(ls -ld "$HOME/.ssh" | cut -c1-10)"
    [[ "$mode" == drwx------ ]] || { echo "$HOME/.ssh mode: $mode"; exit 1; }
    [[ -f "$HOME/.ssh/ctx_acme" ]] || { echo "no key: $out"; exit 1; }
    rm -rf "$td"
  ) || fail "setup creates ~/.ssh before generating a key"
  pass "setup creates ~/.ssh (0700) before generating a key"
}

test_setup_pick_existing_key_index() {
  (
    set -euo pipefail
    local td out k
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    for k in id_a id_b; do echo key >"$HOME/.ssh/$k"; echo pub >"$HOME/.ssh/$k.pub"; done
    cd "$td/w/acme"
    # key picker: 1 Generate, 2 [1] id_a, 3 [2] id_b
    out="$(printf '%s\n' 2 acme Dev dev@acme.com 1 1 1 3 n '' '' '' '' '' 1 n y | ctx --no-gum setup 2>&1)" \
      || { echo "setup failed: $out"; exit 1; }
    grep -qx "SSH_KEY_PATH=$HOME/.ssh/id_b" "$CTX_DIR/profiles/acme.conf" || { echo "conf: $(cat "$CTX_DIR/profiles/acme.conf")"; exit 1; }
    [[ ! -e "$HOME/.ssh/ctx_acme" ]] || { echo "generated a key instead"; exit 1; }
    rm -rf "$td"
  ) || fail "SSH key choice [2] uses key 2"
  pass "setup existing-key choice is parsed portably"
}

test_setup_mise_toml_escaping() {
  (
    set -euo pipefail
    local td out name
    if ! python3 -c 'import tomllib' 2>/dev/null; then
      pass "setup mise.toml escaping (skipped: python3 has no tomllib)"
      exit 0
    fi
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    cd "$td/w/acme"
    name='Dev "Q" \ $HOME `x`'
    # ... env vars? y, FOO=a"b\c, stop, write y
    out="$(printf '%s\n' 2 acme "$name" dev@acme.com 1 1 1 n n '' '' '' '' '' 1 y FOO 'a"b\c' '' y | ctx --no-gum setup 2>&1)" \
      || { echo "setup failed: $out"; exit 1; }
    out="$(python3 -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[1],"rb")); print(d["env"]["FOO"])' "$td/w/acme/mise.toml")" \
      || { echo "mise.toml does not parse: $(cat "$td/w/acme/mise.toml")"; exit 1; }
    [[ "$out" == 'a"b\c' ]] || { echo "FOO parsed as: $out"; exit 1; }
    # The enter hook passes the git name to git unchanged.
    mkdir -p "$td/gitlog"
    printf '#!/bin/sh\nprintf "%%s\\n" "$3" >>"%s"\n' "$td/gitlog/out" >"$td/gitlog/git"
    chmod +x "$td/gitlog/git"
    python3 -c 'import sys,tomllib; print(tomllib.load(open(sys.argv[1],"rb"))["hooks"]["enter"]["script"])' "$td/w/acme/mise.toml" \
      | PATH="$td/gitlog:/usr/bin:/bin" bash
    [[ "$(head -1 "$td/gitlog/out")" == "$name" ]] || { echo "hook git name: $(cat "$td/gitlog/out")"; exit 1; }
    rm -rf "$td"
  ) || fail "mise.toml values are escaped"
  pass "setup mise.toml escapes TOML strings and the hook's git name"
}

test_setup_no_secrets_bash32() {
  (
    set -euo pipefail
    local td out
    [[ -x /bin/bash ]] || { pass "setup under /bin/bash (skipped: no /bin/bash)"; exit 0; }
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    echo key >"$HOME/.ssh/id_c"
    cd "$td/w/acme"
    out="$(printf '%s\n' c1 1 "$HOME/.ssh/id_c" '' 1 y | /bin/bash "$ROOT_DIR/bin/ctx" --no-gum setup --scope clone 2>&1)" \
      || { echo "setup failed: $out"; exit 1; }
    ! grep -q 'unbound variable' <<<"$out" || { echo "unbound: $out"; exit 1; }
    [[ -f "$CTX_DIR/profiles/c1.conf" ]] || { echo "no profile: $out"; exit 1; }
    rm -rf "$td"
  ) || fail "setup with no secrets under /bin/bash"
  pass "setup with no secrets works on /bin/bash ($(/bin/bash -c 'echo $BASH_VERSION' 2>/dev/null))"
}

test_edit_editor_with_args() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx"
    unset EDITOR VISUAL CTX_NO_GUM
    mkdir -p "$CTX_DIR/profiles" "$td/fake"
    echo 'GIT_EMAIL=a@b.co' >"$CTX_DIR/profiles/acme.conf"
    cat >"$td/fake/ed1" <<EOS
#!/bin/sh
{ printf 'ed'; printf ' [%s]' "\$@"; echo; } >>"$td/argv.log"
EOS
    cat >"$td/fake/ed2" <<EOS
#!/bin/sh
{ printf 'ed2'; printf ' [%s]' "\$@"; echo; } >>"$td/argv.log"
EOS
    mkdir "$td/sp ace"
    cp "$td/fake/ed1" "$td/sp ace/ed"
    chmod +x "$td/fake/ed1" "$td/fake/ed2" "$td/sp ace/ed"
    : >"$td/argv.log"
    EDITOR="$td/fake/ed1 -w" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum edit acme \
      || { echo "edit failed"; exit 1; }
    grep -qx "ed \[-w\] \[$CTX_DIR/profiles/acme.conf\]" "$td/argv.log" \
      || { echo "EDITOR with args: $(cat "$td/argv.log")"; exit 1; }
    : >"$td/argv.log"
    VISUAL="$td/fake/ed2" EDITOR="$td/fake/ed1" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum edit acme \
      || { echo "edit failed"; exit 1; }
    out="$(cat "$td/argv.log")"
    [[ "$out" == "ed2 [$CTX_DIR/profiles/acme.conf]" ]] || { echo "VISUAL should win: $out"; exit 1; }
    : >"$td/argv.log"
    EDITOR="\"$td/sp ace/ed\" -w" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum edit acme \
      || { echo "edit failed"; exit 1; }
    grep -qx "ed \[-w\] \[$CTX_DIR/profiles/acme.conf\]" "$td/argv.log" \
      || { echo "quoted path with a space: $(cat "$td/argv.log")"; exit 1; }
    # a failing editor: the exit status is the editor's
    printf '#!/bin/sh\nexit 7\n' >"$td/fake/bad"; chmod +x "$td/fake/bad"
    rc=0; EDITOR="$td/fake/bad" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum edit acme || rc=$?
    [[ $rc -eq 7 ]] || { echo "exit status $rc, want 7"; exit 1; }
    rm -rf "$td"
  ) || fail "edit runs EDITOR/VISUAL like git"
  pass "edit honors VISUAL, EDITOR with arguments"
}

test_clone_no_extra_args_bash32() {
  (
    set -euo pipefail
    local td
    [[ -x /bin/bash ]] || { pass "clone under /bin/bash (skipped: no /bin/bash)"; exit 0; }
    td="$(cd "$(mktemp -d)" && pwd -P)"
    export HOME="$td/home" CTX_DIR="$td/home/.ctx"
    unset CTX_NO_GUM
    mkdir -p "$CTX_DIR/profiles" "$td/fake"
    echo 'GIT_EMAIL=a@b.co' >"$CTX_DIR/profiles/acme.conf"
    printf '#!/bin/sh\n{ printf "git"; printf " [%%s]" "$@"; echo; } >>"%s/argv.log"\n' "$td" >"$td/fake/git"
    chmod +x "$td/fake/git"
    : >"$td/argv.log"
    out="$(PATH="$td/fake:$PATH" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum clone -p acme git@gitlab.com:o/r.git 2>&1)" \
      || { echo "clone failed: $out"; exit 1; }
    ! grep -q 'unbound variable' <<<"$out" || { echo "unbound: $out"; exit 1; }
    grep -qx 'git \[clone\] \[git@gitlab.com:o/r.git\]' "$td/argv.log" || { echo "argv: $(cat "$td/argv.log")"; exit 1; }
    : >"$td/argv.log"
    out="$(PATH="$td/fake:$PATH" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum clone -p acme -- git@gitlab.com:o/r.git 2>&1)" \
      || { echo "clone -- failed: $out"; exit 1; }
    grep -qx 'git \[clone\] \[git@gitlab.com:o/r.git\]' "$td/argv.log" || { echo "argv --: $(cat "$td/argv.log")"; exit 1; }
    out="$(PATH="$td/fake:$PATH" CTX_CORE=off /bin/bash "$ROOT_DIR/bin/ctx" --no-gum clone -p acme -- 2>&1)" && { echo "clone -- without url succeeded: $out"; exit 1; }
    [[ "$out" == *"Could not find a repo URL in: ctx clone ... -- "* && "$out" != *unbound* ]] || { echo "clone --: $out"; exit 1; }
    rm -rf "$td"
  ) || fail "clone with no extra git args under /bin/bash"
  pass "clone with no extra args works on /bin/bash ($(/bin/bash -c 'echo $BASH_VERSION' 2>/dev/null))"
}

test_verify_gh_account_and_exit_code() {
  (
    set -euo pipefail
    local td out rc
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx"
    unset CTX_NO_GUM
    mkdir -p "$HOME/.ssh" "$HOME/work" "$CTX_DIR/profiles" "$td/fake"
    : >"$HOME/.ssh/id_acme"
    printf 'Host github-acme\n  HostName github.com\n' >"$HOME/.ssh/ctx_config"
    printf 'GIT_EMAIL=a@b.co\nGITHUB_USER=alice\nWORK_DIR=%s\nSSH_KEY_PATH=%s\n' "$HOME/work" "$HOME/.ssh/id_acme" >"$CTX_DIR/profiles/acme.conf"
    # ssh hangs (sleeps) unless it is told never to prompt
    cat >"$td/fake/ssh" <<'EOS'
#!/bin/sh
printf '%s\n' "$*" >>"$FAKE_LOG/ssh.log"
case " $* " in *" BatchMode=yes "*) ;; *) sleep 30 ;; esac
echo "Hi acme! You've successfully authenticated, but GitHub does not provide shell access."
exit 1
EOS
    cat >"$td/fake/gh" <<'EOS'
#!/bin/sh
cat <<EOT
github.com
  X Failed to log in to github.com account carol (keyring)
  - Active account: false
  ✓ Logged in to github.com account ${GH_FIRST:-bob} (keyring)
  - Active account: ${GH_FIRST_ACTIVE:-false}
  ✓ Logged in to github.com account ${GH_SECOND:-alice} (keyring)
  - Active account: ${GH_SECOND_ACTIVE:-true}
EOT
EOS
    chmod +x "$td/fake/ssh" "$td/fake/gh"
    export FAKE_LOG="$td" PATH="$td/fake:$PATH"

    rc=0; out="$("$ROOT_DIR/bin/ctx" --no-gum verify acme </dev/null 2>&1)" || rc=$?
    [[ $rc -eq 0 ]] || { echo "all ok: exit $rc: $out"; exit 1; }
    [[ "$out" == *"gh active user matches: alice"* && "$out" == *"verification passed"* ]] || { echo "all ok: $out"; exit 1; }
    grep -qx -- '-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -T git@github-acme' "$td/ssh.log" \
      || { echo "ssh argv: $(cat "$td/ssh.log")"; exit 1; }

    rc=0; out="$(GH_SECOND_ACTIVE=false GH_FIRST_ACTIVE=true "$ROOT_DIR/bin/ctx" --no-gum verify acme </dev/null 2>&1)" || rc=$?
    [[ $rc -eq 1 ]] || { echo "gh mismatch: exit $rc, want 1: $out"; exit 1; }
    [[ "$out" == *"gh active: 'bob', profile expects: 'alice'"* && "$out" == *"found issues"* ]] || { echo "gh mismatch: $out"; exit 1; }
  ) || fail "verify reads the active gh account and exits 1 on failure"
  pass "verify reads the active gh account and exits 1 on failure"
}

test_clone_dry_run() {
  (
    set -euo pipefail
    local td out
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx"
    unset CTX_NO_GUM
    mkdir -p "$CTX_DIR/profiles" "$td/fake"
    echo 'GIT_EMAIL=a@b.co' >"$CTX_DIR/profiles/acme.conf"
    printf '#!/bin/sh\necho ran >>"%s/git.ran"\n' "$td" >"$td/fake/git"
    chmod +x "$td/fake/git"
    out="$(PATH="$td/fake:$PATH" "$ROOT_DIR/bin/ctx" --no-gum --dry-run clone -p acme git@github.com:o/r.git 'my dir' 2>&1)" \
      || { echo "dry-run failed: $out"; exit 1; }
    [[ "$out" == *"[dry-run] would run: git clone git@github-acme:o/r.git my\\ dir"* ]] || { echo "dry-run: $out"; exit 1; }
    [[ ! -e "$td/git.ran" ]] || { echo "git ran"; exit 1; }
    out="$(PATH="$td/fake:$PATH" "$ROOT_DIR/bin/ctx" --no-gum --dry-run clone -p ghost git@github.com:o/r.git 2>&1)" && { echo "ghost: $out"; exit 1; }
    [[ ! -e "$td/git.ran" ]] || { echo "git ran"; exit 1; }
  ) || fail "clone --dry-run prints the git command and changes nothing"
  pass "clone --dry-run prints the git command and changes nothing"
}

test_setup_cancel_exits_130() {
  (
    set -euo pipefail
    local td before rc n input
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    cd "$td/w/acme"
    before="$(_tree_digest "$td/home"; _tree_digest "$td/w")"
    # EOF at: the first prompt (scope picker), the profile name (ask in $(…)),
    # and a later ask_yn ("No SSH keys found. Generate one…?", main shell).
    for input in '' $'2\n' $'2\nacme\nDev\ndev@acme.com\n1\n1\n1\n'; do
      rc=0
      printf '%s' "$input" | ctx --no-gum setup >"$td/out" 2>"$td/err" || rc=$?
      [[ "$rc" == 130 ]] || { echo "rc=$rc for input $(printf %q "$input"): $(cat "$td/err")"; exit 1; }
      n="$(grep -c 'Cancelled by user\.' "$td/err" || true)"
      [[ "$n" == 1 ]] || { echo "message printed $n times: $(cat "$td/err")"; exit 1; }
      [[ "$(_tree_digest "$td/home"; _tree_digest "$td/w")" == "$before" ]] || { echo "files changed"; find "$td/home" "$td/w"; exit 1; }
    done
    rm -rf "$td"
  ) || fail "EOF at a setup prompt exits 130"
  pass "setup EOF at a prompt prints one cancel line, exits 130, writes nothing"
}

# user_cancelled in $(…) when the main shell is already waiting for the
# subshell (its stdout closed first): bash drops a SIGINT that arrives then if
# the child exits normally, so the child must die by SIGINT for the trap to run.
test_user_cancelled_while_main_waits() {
  local rc out sh
  for sh in bash /bin/bash; do
    [[ "$sh" == bash || -x "$sh" ]] || continue
    rc=0
    out="$("$sh" -c 'source "$1/lib/core.sh"; trap "exit 130" INT
      x="$(exec >&-; sleep 0.3; user_cancelled 2>/dev/null)"
      echo "continued with x=[$x]"' _ "$ROOT_DIR" 2>&1)" || rc=$?
    [[ "$rc" == 130 && -z "$out" ]] || fail "user_cancelled in \$(…) while main waits ($sh): rc=$rc out=$out"
  done
  pass "user_cancelled in \$(…) stops the main shell even when it is already waiting"
}

# R25: a failing ssh-keygen in the wizard stops setup (doctor hint, exit 1).
test_setup_keygen_failure_dies() {
  (
    set -euo pipefail
    local td out rc=0
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    printf '#!/bin/sh\necho "ssh-keygen: boom" >&2\nexit 1\n' >"$td/fake/ssh-keygen"
    cd "$td/w/acme"
    # clone scope: name, generate, passphrase? n
    out="$(printf '%s\n' acme 2 n '' '' 1 y | ctx --no-gum setup --scope clone 2>&1)" || rc=$?
    [[ "$rc" == 1 ]] || { echo "rc=$rc: $out"; exit 1; }
    grep -qF "ssh-keygen failed for $HOME/.ssh/ctx_acme" <<<"$out" || { echo "no die line: $out"; exit 1; }
    grep -qF 'ctx doctor' <<<"$out" || { echo "no doctor hint: $out"; exit 1; }
    ! grep -q 'SSH key generated' <<<"$out" || { echo "claims generated: $out"; exit 1; }
    [[ ! -e "$CTX_DIR" ]] || { echo "wrote ~/.ctx"; exit 1; }
    rm -rf "$td"
  ) || fail "ssh-keygen failure in the wizard dies"
  pass "setup wizard stops with a doctor hint when ssh-keygen fails"
}

# R17: a rejected --config leaves no WORK_DIR and no generated key behind.
test_setup_batch_checks_before_side_effects() {
  (
    set -euo pipefail
    local td cfg core="${CTX_CORE:-}" rc
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    export CTX_CORE="$core"
    cfg="$td/s.conf"
    printf 'PROFILE_NAME=acme\nGIT_NAME=Dev\nWORK_DIR=%s\nSSH_MODE=generate\nSIGNING_FORMAT=zzz\n' "$td/w/new" >"$cfg"
    set +e
    ctx --no-gum setup --config "$cfg" --yes >/dev/null 2>"$td/err"
    rc=$?
    set -e
    [[ $rc -eq 1 ]] || { echo "rc=$rc"; exit 1; }
    grep -q 'SIGNING_FORMAT must be ssh|gpg|none' "$td/err" || { echo "err: $(cat "$td/err")"; exit 1; }
    [[ ! -e "$td/w/new" ]] || { echo "WORK_DIR created"; exit 1; }
    [[ ! -e "$HOME/.ssh/ctx_acme" ]] || { echo "key generated"; exit 1; }
    ! grep -q ssh-keygen "$td/argv.log" || { echo "ssh-keygen ran"; exit 1; }
    rm -rf "$td"
  ) || fail "setup --config checks before side effects"
  pass "setup --config validates the whole file before creating WORK_DIR or a key"
}

# R18: quoted --config values work on bash 3.2 (no negative substring length).
test_setup_cfg_quoted_bash32() {
  (
    set -euo pipefail
    local td cfg out
    [[ -x /bin/bash ]] || { pass "quoted --config values (skipped: no /bin/bash)"; exit 0; }
    td="$(cd "$(mktemp -d)" && pwd -P)"
    _wizard_sandbox "$td"
    cfg="$td/s.conf"
    printf 'PROFILE_NAME='"'"'acme'"'"'\nGIT_NAME="Jane Doe"\nGIT_EMAIL="jane@acme.com"\nWORK_DIR="%s"\nSSH_MODE=skip\n' "$td/w/acme" >"$cfg"
    out="$(/bin/bash "$ROOT_DIR/bin/ctx" --no-gum setup --config "$cfg" --yes 2>&1)" || { echo "setup failed: $out"; exit 1; }
    grep -qx 'GIT_NAME=Jane\\ Doe' "$CTX_DIR/profiles/acme.conf" || { echo "conf: $(cat "$CTX_DIR/profiles/acme.conf")"; exit 1; }
    grep -qx "WORK_DIR=$td/w/acme" "$CTX_DIR/profiles/acme.conf" || { echo "conf: $(cat "$CTX_DIR/profiles/acme.conf")"; exit 1; }
    rm -rf "$td"
  ) || fail "quoted --config values on /bin/bash"
  pass "quoted --config values work on /bin/bash ($(/bin/bash -c 'echo $BASH_VERSION' 2>/dev/null))"
}

test_mise_hook_comment_no_injection() {
  (
    set -euo pipefail
    local td
    td="$(cd "$(mktemp -d)" && pwd -P)"
    mkdir -p "$td/w" "$td/run"
    # shellcheck source=../lib/core.sh
    source "$ROOT_DIR/lib/core.sh"
    generate_mise_toml "acme" "$td/w" "Dev" $'bad\ntouch PWNED\r\ttouch PWNED2' "" "" "" "" "" ""
    if python3 -c 'import tomllib' 2>/dev/null; then
      python3 -c 'import sys,tomllib; print(tomllib.load(open(sys.argv[1],"rb"))["hooks"]["enter"]["script"])' "$td/w/mise.toml" >"$td/hook.sh" \
        || { echo "mise.toml does not parse: $(cat "$td/w/mise.toml")"; exit 1; }
    else
      awk '/^script = """/{f=1; next} f && /^"""/{exit} f' "$td/w/mise.toml" | sed 's/\\u000A/\n/g' >"$td/hook.sh"
    fi
    (cd "$td/run" && PATH="/usr/bin:/bin" bash "$td/hook.sh" >/dev/null 2>&1) || true
    [[ ! -e "$td/run/PWNED" && ! -e "$td/run/PWNED2" ]] || { echo "comment injection ran: $(cat "$td/hook.sh")"; exit 1; }
    grep -q 'address): "bad touch PWNED  touch PWNED2"' "$td/hook.sh" || { echo "comment text: $(cat "$td/hook.sh")"; exit 1; }
    rm -rf "$td"
  ) || fail "mise hook comment lines cannot inject commands"
  pass "mise.toml hook comments flatten control characters"
}


# Octal mode of a file (GNU stat, else BSD stat).
_t_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

test_undo_lists_backs_up_and_keeps_mode() {
  (
    set -euo pipefail
    local td out rc b1 nb
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_NOSYSTEM=1
    unset CTX_NO_GUM
    mkdir -p "$HOME/.ssh" "$CTX_DIR/backups"
    b1="$CTX_DIR/backups/20200101-000000"
    mkdir -p "$b1"
    printf 'new git\n' >"$HOME/.gitconfig"
    printf 'new secret\n' >"$HOME/.secret"; chmod 644 "$HOME/.secret"
    printf 'old git\n' >"$b1/.gitconfig"
    printf 'old secret\n' >"$b1/.secret"; chmod 600 "$b1/.secret"
    printf 'gone\n' >"$b1/file.txt"
    printf '%s\n' "$HOME/.gitconfig" "$HOME/.secret" "$HOME/gone/file.txt" "$HOME/.missing" >"$b1/manifest.txt"

    # dry-run: lists, changes nothing, exits 0
    out="$("$ROOT_DIR/bin/ctx" --no-gum --dry-run undo </dev/null 2>&1)" || { echo "dry-run exit: $out"; exit 1; }
    [[ "$out" == *"  $HOME/.gitconfig"* && "$out" == *"[dry-run] would restore $HOME/.secret"* ]] || { echo "dry-run: $out"; exit 1; }
    [[ "$(cat "$HOME/.gitconfig")" == "new git" && "$(ls "$CTX_DIR/backups")" == 20200101-000000 ]] || { echo "dry-run changed files"; exit 1; }

    rc=0; out="$(printf 'y\n' | "$ROOT_DIR/bin/ctx" --no-gum undo 2>&1)" || rc=$?
    [[ $rc -eq 1 ]] || { echo "exit $rc, want 1 (skipped files): $out"; exit 1; }
    [[ "$out" == *"Cannot restore $HOME/gone/file.txt: $HOME/gone no longer exists; skipped"* ]] || { echo "gone dir: $out"; exit 1; }
    [[ "$out" == *"Not in backup: $HOME/.missing"* ]] || { echo "missing: $out"; exit 1; }
    # the list comes before the prompt
    [[ "$out" == *"  $HOME/.secret"*"Restore these files?"* ]] || { echo "list before prompt: $out"; exit 1; }
    [[ "$(cat "$HOME/.gitconfig")" == "old git" && "$(cat "$HOME/.secret")" == "old secret" ]] || { echo "not restored"; exit 1; }
    [[ "$(_t_mode "$HOME/.secret")" == 600 ]] || { echo "mode $(_t_mode "$HOME/.secret"), want 600"; exit 1; }
    [[ ! -e "$HOME/gone" ]] || { echo "created gone/"; exit 1; }
    nb="$(ls -1t "$CTX_DIR/backups" | head -1)"
    [[ "$nb" != 20200101-000000 && "$(cat "$CTX_DIR/backups/$nb/.gitconfig")" == "new git" ]] || { echo "no pre-restore backup: $nb"; exit 1; }
    [[ "$out" == *"The replaced versions are in $CTX_DIR/backups/$nb"* ]] || { echo "backup hint: $out"; exit 1; }

    # the undo can be undone
    printf 'y\n' | "$ROOT_DIR/bin/ctx" --no-gum undo >/dev/null 2>&1 || { echo "second undo failed"; exit 1; }
    [[ "$(cat "$HOME/.gitconfig")" == "new git" && "$(_t_mode "$HOME/.secret")" == 644 ]] || { echo "undo of undo"; exit 1; }
  ) || fail "undo lists files, backs up the current versions and keeps the backup's mode"
  pass "undo lists files, backs up the current versions and keeps the backup's mode"
}

test_undo_ambiguous_and_same_second() {
  (
    set -euo pipefail
    local td out rc b1 fake
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx"
    unset CTX_NO_GUM
    mkdir -p "$HOME/.ssh" "$CTX_DIR" "$td/fake"
    b1="$CTX_DIR/backups/20261020-101010"
    mkdir -p "$b1"
    printf 'ssh now\n' >"$HOME/.ssh/config"
    printf 'ctx now\n' >"$CTX_DIR/config"
    printf 'git now\n' >"$HOME/.gitconfig"
    printf 'one of them\n' >"$b1/config"
    printf 'git old\n' >"$b1/.gitconfig"
    printf '%s\n' "$HOME/.ssh/config" "$CTX_DIR/config" "$HOME/.gitconfig" "$HOME/.gitconfig" >"$b1/manifest.txt"
    # a date frozen at the backup's own stamp: the new backup must not land in it
    printf '#!/bin/sh\nif [ "$1" = "+%%Y%%m%%d-%%H%%M%%S" ]; then echo 20261020-101010; exit 0; fi\nexec /bin/date "$@"\n' >"$td/fake/date"
    chmod +x "$td/fake/date"
    rc=0; out="$(printf 'y\n' | PATH="$td/fake:$PATH" "$ROOT_DIR/bin/ctx" --no-gum undo 2>&1)" || rc=$?
    [[ $rc -eq 1 ]] || { echo "exit $rc: $out"; exit 1; }
    [[ "$out" == *"Ambiguous backup for $HOME/.ssh/config"* && "$out" == *"Ambiguous backup for $CTX_DIR/config"* ]] || { echo "ambiguous: $out"; exit 1; }
    [[ "$(cat "$HOME/.ssh/config")" == "ssh now" && "$(cat "$CTX_DIR/config")" == "ctx now" ]] || { echo "ambiguous file overwritten"; exit 1; }
    [[ "$(cat "$HOME/.gitconfig")" == "git old" ]] || { echo "gitconfig not restored"; exit 1; }
    [[ "$(grep -c . "$b1/manifest.txt")" -eq 4 ]] || { echo "restored backup was written into"; exit 1; }
    # Bash's date is frozen (-2 suffix); Go's clock is not, so accept any new dir.
    fake="$(ls -1t "$CTX_DIR/backups" | head -1)"
    [[ "$fake" != 20261020-101010 ]] || { echo "pre-restore backup went into the restored dir"; exit 1; }
    [[ "${CTX_CORE:-}" != off ]] || [[ "$fake" == 20261020-101010-2 ]] || { echo "same-second dir: $fake"; exit 1; }
    fake="$CTX_DIR/backups/$fake"
    [[ "$(cat "$fake/.gitconfig")" == "git now" && "$(cat "$fake/manifest.txt")" == "$HOME/.gitconfig" ]] || { echo "same-second backup dir: $(ls "$CTX_DIR/backups")"; exit 1; }
    [[ "$(echo "$out" | grep -c "Restored: $HOME/.gitconfig")" -eq 1 ]] || { echo "duplicate manifest line restored twice: $out"; exit 1; }
  ) || fail "undo skips same-name files and never writes into the backup it restores"
  pass "undo skips same-name files and never writes into the backup it restores"
}

# _t_fake_install DIR: a ctx install like install.sh makes (bin/ctx with the
# CTX_LIB line rewritten, lib/ctx with the scripts). ctx-core goes next to the
# binary: the real build when there is one and CTX_CORE is not off (so the Go
# command runs), else a stub that implements nothing.
_t_fake_install() {
  local d="$1"
  mkdir -p "$d/bin" "$d/lib/ctx"
  sed "9s|^CTX_LIB=.*|CTX_LIB=\"$d/lib/ctx\"|" "$ROOT_DIR/bin/ctx" >"$d/bin/ctx"
  chmod 755 "$d/bin/ctx"
  cp "$ROOT_DIR"/lib/*.sh "$ROOT_DIR"/lib/*.bash "$ROOT_DIR"/lib/*.fish "$d/lib/ctx/"
  if [[ "${CTX_CORE:-}" != off && -x "$ROOT_DIR/bin/ctx-core" ]]; then
    cp "$ROOT_DIR/bin/ctx-core" "$d/bin/ctx-core"
  else
    printf '#!/bin/sh\nexit 1\n' >"$d/bin/ctx-core"
    chmod 755 "$d/bin/ctx-core"
  fi
}

test_uninstall_removes_install_and_purges() {
  (
    set -euo pipefail
    local td out p
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_GLOBAL="$td/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    export CTX_SECRET_PROVIDER=file PATH="/usr/bin:/bin:/usr/sbin:/sbin"
    unset CTX_NO_GUM CTX_CORE_BIN
    p="$td/prefix"
    _t_fake_install "$p"
    mkdir -p "$CTX_DIR/profiles" "$CTX_DIR/secrets/acme"
    printf 'PROFILE_NAME=acme\n' >"$CTX_DIR/profiles/acme.conf"
    printf 's3cret' >"$CTX_DIR/secrets/acme/API_KEY"
    export PATH="$p/bin:$PATH"
    [[ "$(command -v ctx)" == "$p/bin/ctx" ]] || { echo "ctx on PATH: $(command -v ctx)"; exit 1; }

    out="$(ctx --no-gum --dry-run uninstall --purge </dev/null 2>&1)" || { echo "dry-run: $out"; exit 1; }
    [[ "$out" == *"[dry-run] would remove $p/lib/ctx"* && "$out" == *"[dry-run] would delete 1 secret(s) of acme from the file store"* ]] || { echo "dry-run: $out"; exit 1; }
    [[ -f "$p/bin/ctx" && -d "$p/lib/ctx" && -d "$CTX_DIR" ]] || { echo "dry-run removed files"; exit 1; }

    out="$(printf 'n\n' | ctx --no-gum uninstall 2>&1)" && { echo "No should fail: $out"; exit 1; }
    [[ -f "$p/bin/ctx" ]] || { echo "No removed files"; exit 1; }

    # a secret that cannot be deleted stops everything
    chmod 500 "$CTX_DIR/secrets/acme"
    out="$(printf 'y\n' | ctx --no-gum uninstall --purge 2>&1)" && { echo "left secret should fail: $out"; exit 1; }
    [[ "$out" == *"Could not delete from the file store for acme: API_KEY"* && -f "$p/bin/ctx" && -d "$CTX_DIR" ]] \
      || { echo "secret failure: $out"; exit 1; }
    chmod 700 "$CTX_DIR/secrets/acme"
    # a store that cannot be listed stops everything too
    chmod 000 "$CTX_DIR/secrets/acme"
    out="$(printf 'y\n' | ctx --no-gum uninstall --purge 2>&1)" && { echo "unlistable store should fail: $out"; exit 1; }
    [[ "$out" == *"Could not list the secrets of acme in the file store"* && -f "$p/bin/ctx" && -d "$CTX_DIR" ]] \
      || { echo "list failure: $out"; exit 1; }
    chmod 700 "$CTX_DIR/secrets/acme"

    out="$(printf 'y\n' | ctx --no-gum uninstall --purge 2>&1)" || { echo "uninstall: $out"; exit 1; }
    [[ ! -e "$p/bin/ctx" && ! -e "$p/bin/ctx-core" && ! -e "$p/lib/ctx" && ! -e "$CTX_DIR" ]] || { echo "left behind: $(find "$td" | head -20)"; exit 1; }
    [[ -d "$p/lib" && -d "$HOME" ]] || { echo "removed too much"; exit 1; }
    [[ "$out" == *"Deleted 1 secret(s) of acme from the file store"* ]] || { echo "secrets: $out"; exit 1; }
    [[ "$out" == *"# BEGIN ctx profile autoswitch"* ]] || { echo "hint: $out"; exit 1; }
  ) || fail "uninstall removes ctx, ctx-core and the lib dir; --purge the data and secrets"
  pass "uninstall removes ctx, ctx-core and the lib dir; --purge the data and secrets"
}

test_uninstall_refuses_unsafe_paths() {
  (
    set -euo pipefail
    local td out rc p before
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" GIT_CONFIG_GLOBAL="$td/home/.gitconfig" GIT_CONFIG_NOSYSTEM=1
    export PATH="/usr/bin:/bin:/usr/sbin:/sbin" CTX_SECRET_PROVIDER=file # never the real install
    unset CTX_NO_GUM CTX_CORE_BIN
    p="$td/prefix"
    _t_fake_install "$p"
    mkdir -p "$CTX_DIR/profiles" "$td/links" "$td/checkout/bin" "$td/checkout/.git" "$td/x" "$td/z/home"
    ln -s "$p/bin/ctx" "$td/links/ctx"
    cp "$ROOT_DIR/bin/ctx" "$td/checkout/bin/ctx"; cp -R "$ROOT_DIR/lib" "$td/checkout/lib"
    # z/l/../home is z/home (a ctx dir) lexically, but HOME for the kernel (l -> x).
    ln -s "$td/x" "$td/z/l"; : >"$td/z/home/config"
    ln -s "$CTX_DIR" "$HOME/link.ctx"
    before="$(cd "$td" && find . | LC_ALL=C sort)"
    # _refuse ANSWER WANT CTX PATH-DIR [VAR=value...]: a refusal before any
    # prompt, the list of what to remove by hand, and no change. Inside the
    # sandbox it answers y (typed ahead: the refusal must come before any
    # deletion); a CTX_DIR outside it answers n, so a missing guard would stop
    # at the prompt instead of deleting (CTX_DIR=/).
    _refuse() {
      local answer="$1" want="$2" bin="$3" pre="$4"; shift 4
      rc=0; out="$(printf '%s\n' "$answer" | env PATH="$pre:$PATH" "$@" "$bin" --no-gum uninstall --purge 2>&1)" || rc=$?
      [[ $rc -eq 1 && "$out" == *"$want"* ]] || { echo "want refusal '$want', exit $rc: $out"; exit 1; }
      [[ "$out" != *"Continue?"* ]] || { echo "asked before refusing: $out"; exit 1; }
      local on_path; on_path="$(PATH="$pre:$PATH" command -v ctx)"
      [[ "$out" == *"To uninstall by hand, remove:"$'\n'"  $on_path"$'\n'*"ctx secret delete <profile> <KEY>"* ]] \
        || { echo "manual list: $out"; exit 1; }
      [[ "$(cd "$td" && find . | LC_ALL=C sort)" == "$before" ]] || { echo "files changed after: $want"; exit 1; }
    }
    _refuse y "is a symlink" "$td/links/ctx" "$td/links"
    _refuse y "no installer CTX_LIB line" "$td/checkout/bin/ctx" "$td/checkout/bin"
    _refuse y "is not the one running" "$td/checkout/bin/ctx" "$p/bin"
    _refuse n "Refusing to remove /: it is /" "$p/bin/ctx" "$p/bin" CTX_DIR=/
    _refuse y "Refusing to remove $HOME: it is your home directory" "$p/bin/ctx" "$p/bin" CTX_DIR="$HOME"
    _refuse y "does not look like a ctx data directory" "$p/bin/ctx" "$p/bin" CTX_DIR="$td/checkout"
    _refuse y "it has a . or .. component" "$p/bin/ctx" "$p/bin" CTX_DIR="$td/z/l/../home"
    _refuse y "it is a symlink" "$p/bin/ctx" "$p/bin" CTX_DIR="$HOME/link.ctx//"
    _refuse y "the pass password store (pass) is not available here" "$p/bin/ctx" "$p/bin" CTX_SECRET_PROVIDER=pass
    # a data dir that holds the install; a newline in CTX_DIR; and, on a
    # case-insensitive file system (macOS default), HOME spelled another way
    mkdir -p "$p/profiles" "$HOME/profiles" "$HOME/nl"$'\n'
    before="$(cd "$td" && find . | LC_ALL=C sort)"
    _refuse y "it holds the ctx install ($p/bin)" "$p/bin/ctx" "$p/bin" CTX_DIR="$p"
    _refuse y "it contains a newline" "$p/bin/ctx" "$p/bin" CTX_DIR="$HOME/nl"$'\n'
    if [[ -e "$td/HOME" ]]; then
      _refuse y "Refusing to remove $td/HOME: it is your home directory or holds it" "$p/bin/ctx" "$p/bin" CTX_DIR="$td/HOME"
    fi
    # a hand-edited CTX_LIB pointing at HOME (with the scripts in it, so ctx runs)
    cp "$ROOT_DIR"/lib/*.sh "$HOME/"
    sed -i.bak "9s|^CTX_LIB=.*|CTX_LIB=\"$HOME\"|" "$p/bin/ctx" && rm -f "$p/bin/ctx.bak"
    before="$(cd "$td" && find . | LC_ALL=C sort)"
    _refuse y "Refusing to remove $HOME: it is your home directory" "$p/bin/ctx" "$p/bin"
  ) || fail "uninstall refuses symlinks, checkouts, .., /, HOME and odd data dirs"
  pass "uninstall refuses symlinks, checkouts, .., /, HOME and odd data dirs"
}

test_install_hook_keeps_rc() {
  (
    set -euo pipefail
    local td out rc rule before want
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'chmod -R u+w "$td" 2>/dev/null; rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" SHELL=/bin/bash
    mkdir -p "$HOME/.ssh" "$HOME/dots" "$td/fake"
    printf '#!/bin/sh\nexit 0\n' >"$td/fake/mise"; chmod +x "$td/fake/mise"
    export PATH="$td/fake:$PATH"
    rule='# ─────────────────────────────────────────────'
    _hook() { "$ROOT_DIR/bin/ctx" --no-gum install-hook "$@" </dev/null 2>&1; }

    # a legacy pasted block ends at its closing rule: what follows stays
    printf 'top\n%s\n_ctx_auto_switch() { :; }\n%s\nafter=1\n\nlast=2\n' '# ── ctx auto-switch ───────────────────────────────────────────────────────────' "$rule" >"$HOME/.zshrc"
    out="$(_hook "$HOME/.zshrc")" || { echo "legacy rule: $out"; exit 1; }
    grep -q '^after=1$' "$HOME/.zshrc" && grep -q '^last=2$' "$HOME/.zshrc" || { echo "lost the rest: $(cat "$HOME/.zshrc")"; exit 1; }
    ! grep -q '_ctx_auto_switch()' "$HOME/.zshrc" || { echo "legacy kept: $(cat "$HOME/.zshrc")"; exit 1; }
    # the mise line follows the rc file's shell (zsh), not $SHELL (bash)
    grep -qx 'eval "$(mise activate zsh)"' "$HOME/.zshrc" || { echo "mise line: $(cat "$HOME/.zshrc")"; exit 1; }
    [[ "$(grep -c '^# BEGIN ctx profile autoswitch$' "$HOME/.zshrc")" == 1 ]] || { echo "block count"; exit 1; }

    # a legacy block without a closing rule ends at the next blank line
    printf 'top\n%s\nold=1\n\nkeep=1\n' '# ctx profile autoswitch — appended to shell rc by install.sh / ctx install-hook' >"$HOME/.bashrc"
    out="$(_hook "$HOME/.bashrc")" || { echo "legacy blank: $out"; exit 1; }
    grep -q '^keep=1$' "$HOME/.bashrc" && ! grep -q '^old=1$' "$HOME/.bashrc" || { echo "blank end: $(cat "$HOME/.bashrc")"; exit 1; }
    grep -qx 'eval "$(mise activate bash)"' "$HOME/.bashrc" || { echo "bash mise line"; exit 1; }
    # rerun: one block, the mise line once
    out="$(_hook "$HOME/.bashrc")" || { echo "rerun: $out"; exit 1; }
    [[ "$(grep -c '^# BEGIN ctx profile autoswitch$' "$HOME/.bashrc")" == 1 && "$(grep -c 'mise activate' "$HOME/.bashrc")" == 1 ]] \
      || { echo "rerun: $(cat "$HOME/.bashrc")"; exit 1; }

    # a partial old paste: a later user `fi` is not its end (only "  _ctx_profile_autoswitch" + "fi" is)
    printf 'export A=1\n%s\n# stub\n_ctx_profile_autoswitch() { :; }\nPROMPT_COMMAND=x\n\nexport MYVAR=keep\nalias ll=ls\nif [ -f ~/.aliases ]; then\n  . ~/.aliases\nfi\nexport AFTER=1\n' \
      '# ctx profile autoswitch — appended to shell rc by install.sh / ctx install-hook' >"$HOME/.partial"
    out="$(_hook "$HOME/.partial")" || { echo "partial paste: $out"; exit 1; }
    want=$'export A=1\n\nexport MYVAR=keep\nalias ll=ls\nif [ -f ~/.aliases ]; then\n  . ~/.aliases\nfi\nexport AFTER=1\n'
    [[ "$(head -8 "$HOME/.partial")"$'\n' == "$want" ]] || { echo "partial paste lost user lines: $(cat "$HOME/.partial")"; exit 1; }
    # a leftover header, body gone, above a user block that ends like a paste (no PROMPT_COMMAND line)
    printf 'export A=1\n%s\n\nexport MYVAR=keep\nif [ -n "$X" ]; then\n  _ctx_profile_autoswitch\nfi\nexport AFTER=1\n' \
      '# ctx profile autoswitch — appended to shell rc by install.sh / ctx install-hook' >"$HOME/.leftover"
    out="$(_hook "$HOME/.leftover")" || { echo "leftover header: $out"; exit 1; }
    want=$'export A=1\n\nexport MYVAR=keep\nif [ -n "$X" ]; then\n  _ctx_profile_autoswitch\nfi\nexport AFTER=1'
    [[ "$(head -7 "$HOME/.leftover")" == "$want" ]] || { echo "leftover header lost user lines: $(cat "$HOME/.leftover")"; exit 1; }
    # a comment that only starts like a legacy header is the user's
    printf '# ctx profile autoswitch notes\nmine=1\n' >"$HOME/.notes"
    out="$(_hook "$HOME/.notes")" || { echo "notes: $out"; exit 1; }
    [[ "$(head -2 "$HOME/.notes")" == $'# ctx profile autoswitch notes\nmine=1' ]] || { echo "user comment removed: $(cat "$HOME/.notes")"; exit 1; }

    # BEGIN without END: refused, nothing changed, no backup
    printf 'a\n# BEGIN ctx profile autoswitch\nb\n' >"$HOME/.zshrc"
    rm -rf "$CTX_DIR/backups"
    rc=0; out="$(_hook "$HOME/.zshrc")" || rc=$?
    [[ $rc -eq 1 && "$out" == *"Unterminated ctx block in $HOME/.zshrc"* ]] || { echo "unterminated: $rc $out"; exit 1; }
    [[ "$(cat "$HOME/.zshrc")" == $'a\n# BEGIN ctx profile autoswitch\nb' && ! -d "$CTX_DIR/backups" ]] || { echo "unterminated changed"; exit 1; }

    # symlinked rc: the link stays, the target is written, its mode kept; CRLF lines stay
    printf 'one\r\n# BEGIN ctx profile autoswitch\r\nold\r\n# END ctx profile autoswitch\r\ntwo\r\n' >"$HOME/dots/zshrc"
    chmod 640 "$HOME/dots/zshrc"
    ln -sf dots/zshrc "$HOME/.zshrc"
    out="$(_hook "$HOME/.zshrc")" || { echo "symlink: $out"; exit 1; }
    [[ -L "$HOME/.zshrc" && "$(readlink "$HOME/.zshrc")" == dots/zshrc ]] || { echo "link replaced"; exit 1; }
    [[ "$(_t_mode "$HOME/dots/zshrc")" == 640 ]] || { echo "mode $(_t_mode "$HOME/dots/zshrc")"; exit 1; }
    [[ "$(head -1 "$HOME/dots/zshrc")" == $'one\r' && "$(grep -c $'\r$' "$HOME/dots/zshrc")" == 2 ]] && grep -q $'^two\r$' "$HOME/dots/zshrc" || { echo "crlf: $(od -c "$HOME/dots/zshrc" | head)"; exit 1; }
    ! grep -q '^old' "$HOME/dots/zshrc" || { echo "old block kept"; exit 1; }

    # read-only rc: refused, untouched
    printf 'ro\n' >"$HOME/ro.zshrc"; chmod 444 "$HOME/ro.zshrc"
    rc=0; out="$(_hook "$HOME/ro.zshrc")" || rc=$?
    [[ $rc -eq 1 && "$out" == *"Cannot write $HOME/ro.zshrc"* && "$(cat "$HOME/ro.zshrc")" == ro ]] || { echo "read-only: $rc $out"; exit 1; }

    # a read-only ~/.ssh/config: the rc step still succeeds, but no "SSH config isolated" after the warning
    printf 'Host a\n' >"$HOME/.ssh/config"; chmod 400 "$HOME/.ssh/config"
    out="$(_hook "$HOME/.zshrc.ssh")" || { echo "ro ssh config: $out"; exit 1; }
    [[ "$out" == *"Could not add Include"* && "$out" != *"SSH config isolated"* && "$out" == *"Reload your shell"* ]] \
      || { echo "ro ssh config out: $out"; exit 1; }
    chmod 600 "$HOME/.ssh/config"; rm -f "$HOME/.ssh/config"

    # config.fish gets the fish mise line and the fish block
    mkdir -p "$HOME/.config/fish"
    out="$(_hook "$HOME/.config/fish/config.fish")" || { echo "fish: $out"; exit 1; }
    grep -qx 'mise activate fish | source' "$HOME/.config/fish/config.fish" || { echo "fish mise"; exit 1; }
    grep -q 'ctx_autoswitch.fish' "$HOME/.config/fish/config.fish" || { echo "fish block"; exit 1; }

    # dry-run: says what it would do, changes nothing
    printf 'x\n' >"$HOME/.zshrc.dry"
    before="$(cd "$HOME" && find . -exec ls -ld {} + | LC_ALL=C sort; cat "$HOME/.zshrc.dry")"
    out="$("$ROOT_DIR/bin/ctx" --no-gum --dry-run install-hook "$HOME/.zshrc.dry" </dev/null 2>&1)" || { echo "dry: $out"; exit 1; }
    [[ "$out" == *"[dry-run] would add mise activation to $HOME/.zshrc.dry"* && "$out" == *"[dry-run] would refresh the ctx profile autoswitch hook in $HOME/.zshrc.dry"* ]] || { echo "dry out: $out"; exit 1; }
    [[ "$(cd "$HOME" && find . -exec ls -ld {} + | LC_ALL=C sort; cat "$HOME/.zshrc.dry")" == "$before" ]] || { echo "dry-run changed files"; exit 1; }
    # init --dry-run asks nothing and changes nothing
    out="$("$ROOT_DIR/bin/ctx" --no-gum --dry-run init </dev/null 2>&1)" || { echo "init dry: $out"; exit 1; }
    [[ "$out" != *"?"*"[Y/n]"* && "$out" == *"[dry-run] would"* ]] || { echo "init dry out: $out"; exit 1; }
    [[ "$(cd "$HOME" && find . -exec ls -ld {} + | LC_ALL=C sort; cat "$HOME/.zshrc.dry")" == "$before" ]] || { echo "init dry-run changed files"; exit 1; }

    # a missing autoswitch lib stops it before any edit
    mkdir -p "$td/inst/bin"; cp "$ROOT_DIR/bin/ctx" "$td/inst/bin/"; cp -R "$ROOT_DIR/lib" "$td/inst/lib"
    rm -f "$td/inst/lib/ctx_autoswitch.bash"
    printf 'keep\n' >"$HOME/.nolib"; rm -rf "$CTX_DIR/backups"
    # the copy has no ctx-core next to it: point it at the repo's (when that mode runs)
    local core=()
    [[ "${CTX_CORE:-}" != off && -x "$ROOT_DIR/bin/ctx-core" ]] && core=(CTX_CORE_BIN="$ROOT_DIR/bin/ctx-core")
    rc=0; out="$(env "${core[@]+"${core[@]}"}" "$td/inst/bin/ctx" --no-gum install-hook "$HOME/.nolib" </dev/null 2>&1)" || rc=$?
    want="Missing $td/inst/lib/ctx_autoswitch.bash — reinstall ctx."
    [[ $rc -eq 1 && "$out" == *"$want"* && "$out" != *"mise activation added"* ]] || { echo "missing lib: $rc $out"; exit 1; }
    [[ "$(cat "$HOME/.nolib")" == keep && ! -d "$CTX_DIR/backups" ]] || { echo "missing lib edited: $(cat "$HOME/.nolib")"; exit 1; }
  ) || fail "install-hook keeps the rest of the rc file, its link and mode"
  pass "install-hook keeps the rest of the rc file, its link and mode"
}

test_rc_writes_checked() {
  (
    set -euo pipefail
    local td out rc i sum
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" SHELL=/bin/zsh TMPDIR="$td/tmp"
    mkdir -p "$HOME/.ssh" "$TMPDIR"
    for i in $(seq 1 300); do printf 'export LINE_%03d=xxxxxxxxxxxxxxxxx\n' "$i"; done >"$HOME/.zshrc"
    cp "$HOME/.zshrc" "$HOME/AGENTS.md"
    sum="$(cksum <"$HOME/.zshrc")"
    # A short write into the temp file (TMPDIR full) must not replace the ~9 KB
    # file: exit 1, file as it was, no temp left. Modelled by a 4 KiB soft file
    # size limit (SIGXFSZ ignored) for the shell, while cp and cat lift it again,
    # as writes to the target's own file system would still succeed.
    local tool
    mkdir -p "$td/lift"
    for tool in cp cat; do
      printf '#!/bin/bash\nulimit -S -f unlimited\nexec %s "$@"\n' "$(command -v "$tool")" >"$td/lift/$tool"
      chmod +x "$td/lift/$tool"
    done
    export PATH="$td/lift:$PATH"
    rc=0; out="$(trap '' XFSZ; ulimit -S -f 4; "$ROOT_DIR/bin/ctx" --no-gum install-hook "$HOME/.zshrc" </dev/null 2>&1)" || rc=$?
    [[ $rc -eq 1 && "$out" == *"Cannot write $HOME/.zshrc"* ]] || { echo "install-hook short write: exit $rc: $out"; exit 1; }
    [[ "$(cksum <"$HOME/.zshrc")" == "$sum" ]] || { echo "rc changed after a failed write"; exit 1; }
    rc=0; out="$(cd "$HOME" && trap '' XFSZ; ulimit -S -f 4; "$ROOT_DIR/bin/ctx" --no-gum agent-rules --write AGENTS.md </dev/null 2>&1)" || rc=$?
    [[ $rc -eq 1 && "$out" == *"Cannot write AGENTS.md"* ]] || { echo "agent-rules short write: exit $rc: $out"; exit 1; }
    [[ "$(cksum <"$HOME/AGENTS.md")" == "$sum" ]] || { echo "AGENTS.md changed after a failed write"; exit 1; }
    [[ -z "$(ls -A "$TMPDIR")" ]] || { echo "temp files left: $(ls -A "$TMPDIR")"; exit 1; }
    local left
    left="$(cd "$HOME" && find . -mindepth 1 -maxdepth 1 ! -name .zshrc ! -name AGENTS.md ! -name .ssh ! -name .ctx)"
    [[ -z "$left" ]] || { echo "temp next to target: $left"; exit 1; }
    # a refusal (die) also removes the temp file
    printf '# BEGIN ctx profile autoswitch\n' >"$HOME/.zshrc"
    "$ROOT_DIR/bin/ctx" --no-gum install-hook "$HOME/.zshrc" </dev/null >/dev/null 2>&1 && { echo "unterminated accepted"; exit 1; }
    [[ -z "$(ls -A "$TMPDIR")" ]] || { echo "temp left after die: $(ls -A "$TMPDIR")"; exit 1; }
  ) || fail "install-hook and agent-rules never replace a file after a short write"
  pass "install-hook and agent-rules never replace a file after a short write"
}

# upgrade against a file:// repo (never the network): a fake curl logs every call and refuses
# anything but file:// URLs; the stub installer records its env and exits CTX_TEST_INSTALL_EXIT.
test_upgrade_dry_run_and_temp_cleanup() {
  (
    set -euo pipefail
    local td out p real
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" TMPDIR="$td/tmp" PATH="/usr/bin:/bin:/usr/sbin:/sbin"
    unset CTX_NO_GUM CTX_CORE_BIN CTX_INSTALL_BIN CTX_INSTALL_LIB
    mkdir -p "$HOME" "$TMPDIR" "$td/repo/lib" "$td/fake"
    real="$(command -v curl)" || { echo "curl is needed for this test"; exit 1; }
    p="$td/prefix"
    _t_fake_install "$p"
    cat >"$td/fake/curl" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$td/curl.log"
case "\$*" in *file://*) exec "$real" "\$@" ;; esac
echo "test curl: refusing a non-file URL" >&2
exit 99
EOF
    chmod 755 "$td/fake/curl"
    # CRLF payloads: the installer only runs once normalized
    printf '%s\r\n' 'printf "ran %s %s %s %s\n" "$CTX_REPO" "$CTX_UPGRADE_ONLY" "${CTX_INSTALL_BIN:-}" "${CTX_INSTALL_LIB:-}" >>"$CTX_TEST_RAN"' \
      'exit "${CTX_TEST_INSTALL_EXIT:-0}"' >"$td/install.sh"
    cp "$td/install.sh" "$td/repo/install.sh"
    printf 'CTX_VERSION="9.9.9"\r\n' >"$td/repo/lib/core.sh"
    printf '9.9.9\r\n' >"$td/repo/VERSION"
    export CTX_UPGRADE_REPO="file://$td/repo" CTX_TEST_RAN="$td/ran"
    [[ "$CTX_UPGRADE_REPO" == file://* ]] || exit 1
    export PATH="$td/fake:$p/bin:$PATH"
    [[ "$(command -v ctx)" == "$p/bin/ctx" ]] || { echo "ctx on PATH: $(command -v ctx)"; exit 1; }

    out="$(ctx --no-gum --dry-run upgrade </dev/null 2>&1)" || { echo "dry-run: $out"; exit 1; }
    [[ "$out" == *"[dry-run] would download file://$td/repo/install.sh with curl"* ]] || { echo "dry-run download: $out"; exit 1; }
    [[ "$out" == *"[dry-run] would run it with bash: CTX_REPO=file://$td/repo CTX_UPGRADE_ONLY=1 CTX_INSTALL_BIN=$p/bin CTX_INSTALL_LIB=$p/lib/ctx"* ]] \
      || { echo "dry-run run: $out"; exit 1; }
    [[ "$out" != *"Continue?"* && ! -e "$td/ran" && ! -e "$td/curl.log" ]] || { echo "dry-run did something: $out"; exit 1; }

    out="$(printf 'y\n' | CTX_TEST_INSTALL_EXIT=3 ctx --no-gum upgrade 2>&1)" && { echo "installer failure should fail: $out"; exit 1; }
    [[ "$out" == *"Upgrade installer failed"* ]] || { echo "installer failure: $out"; exit 1; }
    [[ "$(cat "$td/ran")" == "ran file://$td/repo 1 $p/bin $p/lib/ctx" ]] || { echo "installer env: $(cat "$td/ran")"; exit 1; }
    [[ -z "$(ls -A "$TMPDIR")" ]] || { echo "temp left after installer failure: $(ls -A "$TMPDIR")"; exit 1; }

    rm "$td/repo/install.sh"
    out="$(printf 'y\n' | ctx --no-gum upgrade 2>&1)" && { echo "download failure should fail: $out"; exit 1; }
    [[ "$out" == *"Download failed: file://$td/repo/install.sh"* ]] || { echo "download failure: $out"; exit 1; }
    [[ -z "$(ls -A "$TMPDIR")" ]] || { echo "temp left after download failure: $(ls -A "$TMPDIR")"; exit 1; }

    cp "$td/install.sh" "$td/repo/install.sh"
    rm -f "$td/ran"
    out="$(printf 'y\n' | ctx --no-gum upgrade 2>&1)" || { echo "upgrade: $out"; exit 1; }
    [[ "$out" == *"Upgrade finished."* && -s "$td/ran" && -z "$(ls -A "$TMPDIR")" ]] || { echo "upgrade: $out"; exit 1; }

    out="$(ctx --no-gum upgrade --check </dev/null 2>&1)" || { echo "check: $out"; exit 1; }
    [[ "$out" == *"Remote main: ctx version 9.9.9"* && "$out" == *"Update available"* && -z "$(ls -A "$TMPDIR")" ]] \
      || { echo "check: $out"; exit 1; }
    ! grep -v 'file://' "$td/curl.log" || { echo "curl reached for a non-file URL"; exit 1; }
  ) || fail "upgrade honors --dry-run and removes its temp file"
  pass "upgrade honors --dry-run and removes its temp file"
}

test_installer_runs_install_hook() {
  (
    set -euo pipefail
    local td out p
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" CTX_DIR="$td/home/.ctx" SHELL=/bin/zsh
    mkdir -p "$HOME/dots" "$HOME/.ssh"
    p="$td/prefix"
    _t_fake_install "$p"
    printf 'user=1\n%s\nold() { :; }\n# ──────────────────────────────\nafter=2\n' '# ── ctx auto-switch ───────────────────────────────────────────────────────────' >"$HOME/dots/zshrc"
    chmod 640 "$HOME/dots/zshrc"
    ln -s dots/zshrc "$HOME/.zshrc"
    # install.sh's hook step runs the installed ctx install-hook (R18)
    out="$(CTX_INSTALL_SOURCE_ONLY=1 CTX_INSTALLED_BIN="$p/bin/ctx" bash -c 'source "$1"; install_ctx_hook' _ "$ROOT_DIR/install.sh" 2>&1)" \
      || { echo "hook step: $out"; exit 1; }
    [[ -L "$HOME/.zshrc" && "$(readlink "$HOME/.zshrc")" == dots/zshrc && "$(_t_mode "$HOME/dots/zshrc")" == 640 ]] || { echo "link or mode lost"; exit 1; }
    grep -qx 'user=1' "$HOME/dots/zshrc" && grep -qx 'after=2' "$HOME/dots/zshrc" && ! grep -q 'old()' "$HOME/dots/zshrc" \
      || { echo "rc: $(cat "$HOME/dots/zshrc")"; exit 1; }
    grep -qF "\"$p/lib/ctx\"" "$HOME/dots/zshrc" || { echo "block does not source the installed lib: $(cat "$HOME/dots/zshrc")"; exit 1; }
    # ctx cannot run: the manual command, exit 0, rc untouched
    cp "$HOME/dots/zshrc" "$td/before"
    out="$(CTX_INSTALL_SOURCE_ONLY=1 CTX_INSTALLED_BIN="$td/nope/ctx" bash -c 'source "$1"; install_ctx_hook' _ "$ROOT_DIR/install.sh" 2>&1)" \
      || { echo "missing ctx must not fail the installer: $out"; exit 1; }
    [[ "$out" == *"Run: ctx install-hook $HOME/.zshrc"* ]] || { echo "no manual command: $out"; exit 1; }
    cmp -s "$td/before" "$HOME/dots/zshrc" || { echo "rc changed"; exit 1; }
  ) || fail "install.sh installs the hook with the installed ctx install-hook"
  pass "install.sh installs the hook with the installed ctx install-hook"
}

test_installer_requires_release_checksum() {
  (
    local td asset digest manifest
    td="$(mktemp -d)" || exit 1
    trap 'rm -rf "$td"' EXIT
    CTX_INSTALL_SOURCE_ONLY=1 source "$ROOT_DIR/install.sh"
    OS=Linux ARCH=amd64
    CTX_RELEASE_BASE="file://$td"
    asset=ctx-core_linux_amd64
    mkdir "$td/v1"
    printf 'fixture' >"$td/v1/$asset"
    digest="$(_sha256_of "$td/v1/$asset")"
    wget() { return 1; }
    for manifest in missing unlisted mismatch valid; do
      case "$manifest" in
        missing) ;;
        unlisted) printf '%s  another-file\n' "$digest" >"$td/v1/checksums.txt" ;;
        mismatch) printf '%064d  %s\n' 0 "$asset" >"$td/v1/checksums.txt" ;;
        valid) printf '%s  %s\n' "$digest" "$asset" >"$td/v1/checksums.txt" ;;
      esac
      if _download_ctx_core "$td/core" 1; then
        [[ "$manifest" == valid ]] && cmp "$td/core" "$td/v1/$asset" || exit 1
      else
        [[ "$manifest" != valid && ! -e "$td/core" ]] || exit 1
      fi
    done
  ) || fail "release download requires matching SHA-256"
  pass "release download requires matching SHA-256"
}

# install.sh downloads bin and lib from CTX_REPO when the environment sets it
# (ctx upgrade exports it for CTX_UPGRADE_REPO and forks).
test_installer_honors_ctx_repo() {
  (
    set -euo pipefail
    local td out real f
    td="$(cd "$(mktemp -d)" && pwd -P)"
    trap 'rm -rf "$td"' EXIT
    export HOME="$td/home" SHELL=/bin/zsh TMPDIR="$td/tmp"
    mkdir -p "$HOME" "$TMPDIR" "$td/fork/bin" "$td/fork/lib" "$td/inst" "$td/fake" "$td/p/bin" "$td/p/lib"
    real="$(command -v curl)" || { echo "curl is needed for this test"; exit 1; }
    cp "$ROOT_DIR/bin/ctx" "$td/fork/bin/ctx"
    printf '# from the fork\n' >>"$td/fork/bin/ctx"
    for f in core.sh cmd_import.sh cmd_ops.sh ctx_autoswitch.bash ctx_autoswitch.fish; do cp "$ROOT_DIR/lib/$f" "$td/fork/lib/$f"; done
    # install.sh alone (no bin/ and lib/ beside it), so it downloads
    cp "$ROOT_DIR/install.sh" "$td/inst/install.sh"
    cat >"$td/fake/curl" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$td/curl.log"
case "\$*" in *file://*) exec "$real" "\$@" ;; esac
echo "test curl: refusing a non-file URL" >&2
exit 99
EOF
    printf '#!/bin/sh\necho "test wget: refused" >&2\nexit 99\n' >"$td/fake/wget"
    chmod 755 "$td/fake/curl" "$td/fake/wget"
    out="$(env PATH="$td/fake:/usr/bin:/bin" CTX_REPO="file://$td/fork" CTX_RELEASE_BASE="file://$td/no-release" \
      CTX_UPGRADE_ONLY=1 CTX_INSTALL_BIN="$td/p/bin" CTX_INSTALL_LIB="$td/p/lib/ctx" bash "$td/inst/install.sh" </dev/null 2>&1)" \
      || { echo "install: $out"; exit 1; }
    grep -qx -- "-fsSL file://$td/fork/bin/ctx -o .*" "$td/curl.log" || { echo "bin/ctx not fetched from CTX_REPO: $(cat "$td/curl.log")"; exit 1; }
    grep -q "file://$td/fork/lib/cmd_ops.sh " "$td/curl.log" || { echo "lib not fetched from CTX_REPO: $(cat "$td/curl.log")"; exit 1; }
    ! grep -v 'file://' "$td/curl.log" || { echo "curl reached for a non-file URL"; exit 1; }
    [[ "$(tail -1 "$td/p/bin/ctx")" == '# from the fork' ]] || { echo "installed ctx is not the fork's: $out"; exit 1; }
  ) || fail "install.sh downloads from CTX_REPO when it is set"
  pass "install.sh downloads from CTX_REPO when it is set"
}

test_temp_guard_restores_traps() {
  (
    set -euo pipefail
    local before after f
    trap 'echo outer-exit' EXIT
    trap 'echo outer-term' TERM
    before="$(trap -p EXIT; trap -p TERM)"
    f="$(mktemp)"
    _ctx_temp_guard "$f"
    [[ "$(trap -p EXIT)" == *'_ctx_guarded_tmp'* ]] || { echo "guard trap not set"; exit 1; }
    _ctx_temp_done
    after="$(trap -p EXIT; trap -p TERM)"
    [[ "$after" == "$before" && ! -e "$f" ]] || { echo "traps not restored: $after"; exit 1; }
    trap - EXIT TERM
    # no trap before: none after
    _ctx_temp_guard "$(mktemp)"; _ctx_temp_done
    [[ -z "$(trap -p EXIT; trap -p TERM)" ]] || { echo "left a trap: $(trap -p EXIT)"; exit 1; }
  ) >/dev/null || fail "_ctx_temp_done puts the EXIT and TERM traps back"
  pass "_ctx_temp_done puts the EXIT and TERM traps back"
}

test_client_workflows() (
  local td out
  td="$(mktemp -d)"
  trap 'rm -rf "$td"' EXIT
  export HOME="$td" CTX_DIR="$td/.ctx" CTX_ACTIVE_PROFILE=orbit
  export GIT_AUTHOR_NAME=Demo GIT_COMMITTER_NAME=Demo
  export GIT_AUTHOR_EMAIL=wrong@example.test GIT_COMMITTER_EMAIL=orbit@example.test
  mkdir -p "$CTX_DIR/profiles" "$td/client"
  cd "$td/client" || exit 1
  printf 'active=acme\nactive_source=manual\n' >"$CTX_DIR/config"
  printf 'WORK_DIR="%s"\nSSH_KEY_PATH="%s/key"\n' "$PWD" "$td" >"$CTX_DIR/profiles/acme.conf"
  printf 'GIT_EMAIL=orbit@example.test\nSSH_KEY_PATH="%s/key"\n' "$td" >"$CTX_DIR/profiles/orbit.conf"
  out="$("$ROOT_DIR/bin/ctx" explain)" || fail "explain failed"
  [[ "$out" == *' -> acme'* && "$out" == *'Comparing with profile: orbit'* && "$out" == *'Live Git AUTHOR: wrong@example.test'* && "$out" == *'Check Git environment'* ]] || fail "wrong shell or folder explanation"
  out="$("$ROOT_DIR/bin/ctx" offboard orbit)" || fail "offboard failed"
  [[ "$out" == *'Shared SSH key with acme'* && "$out" == *'administrator'* && -e "$CTX_DIR/profiles/orbit.conf" ]] || fail "incomplete offboarding preview"
  if "$ROOT_DIR/bin/ctx" offboard ../invalid >/dev/null 2>&1; then fail "offboard accepted invalid name"; fi
  mkdir "$td/tools"
  export PATH="$td/tools:$PATH"
  printf '#!/bin/sh\nprintf "111\\n"\n' > "$td/tools/aws"
  printf '#!/bin/sh\nprintf "sub-id\\n"\n' > "$td/tools/az"
  printf '#!/bin/sh\nprintf "demo\\n"\n' > "$td/tools/gcloud"
  printf '#!/bin/sh\nprintf "staging\\n"\n' > "$td/tools/kubectl"
  chmod +x "$td/tools/"*
  printf 'AWS_PROFILE_NAME=acme\nAZURE_SUBSCRIPTION=demo\nGCP_PROJECT=demo\nKUBE_CONTEXT=staging\n' >> "$CTX_DIR/profiles/orbit.conf"
  out="$("$ROOT_DIR/bin/ctx" explain --cloud)" || fail "matching deployment targets"
  [[ "$out" == *'AWS account (acme): matched'* && "$out" == *'Azure subscription (demo): matched'* && "$out" == *'GCP project: matched'* && "$out" == *'Kubernetes context: matched'* ]] || fail "provider coverage"
  printf '#!/bin/sh\necho production\n' > "$td/tools/kubectl"
  printf '#!/bin/sh\nexit 1\n' > "$td/tools/aws"
  if out="$("$ROOT_DIR/bin/ctx" explain --cloud 2>&1)"; then fail "cloud check accepted a mismatch"; fi
  [[ "$out" == *'Kubernetes context: mismatch'* && "$out" == *'AWS account (acme): unverified'* ]] || fail "cloud mismatch diagnosis"
  pass "client identity explanation and read-only offboarding"
)

test_organize_existing_repos() (
  local td name repo out bin="$ROOT_DIR/bin/ctx"
  td=$(mktemp -d)
  trap 'rm -rf "$td"' EXIT
  export HOME="$td" CTX_DIR="$td/.ctx" GIT_CONFIG_GLOBAL="$td/.gitconfig" GIT_CONFIG_NOSYSTEM=1
  unset CTX_ACTIVE_PROFILE GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL GIT_DIR GIT_WORK_TREE
  mkdir -p "$CTX_DIR/profiles" "$HOME/.config/git"
  for name in acme orbit; do
    printf 'GIT_EMAIL=%s@example.test\n' "$name" > "$CTX_DIR/profiles/$name.conf"
    printf '[user]\n name = Demo\n email = %s@example.test\n' "$name" > "$HOME/.config/git/ctx-$name"
  done
  for repo in 'old apps' billing unknown; do git init -q "$td/work/$repo"; done
  git -C "$td/work/old apps" remote add origin https://demo-password@github.com/acme/api.git
  git -C "$td/work/billing" remote add origin git@github-orbit:team/billing.git
  out=$("$bin" organize "$td/work")
  [[ "$out" == *'GitHub owner acme'* && "$out" == *'SSH alias github-orbit'* && "$out" == *'Needs review'* && "$out" != *demo-password* ]] || fail "inventory evidence or redaction"
  "$bin" --dry-run organize adopt acme "$td/work/old apps" >/dev/null
  [[ ! -e "$CTX_DIR/projects" && ! -e "$GIT_CONFIG_GLOBAL" ]] || fail "organize preview wrote files"
  "$bin" organize adopt acme "$td/work/old apps" >/dev/null
  "$bin" organize adopt orbit "$td/work/billing" >/dev/null
  "$bin" organize adopt acme "$td/work/old apps" >/dev/null
  if "$bin" organize adopt orbit "$td/work/old apps" >/dev/null 2>&1; then fail "unexpected reassignment"; fi
  mkdir "$td/work/old apps/sub"
  cd "$td/work/old apps/sub" || exit 1
  out=$("$bin" explain)
  [[ "$out" == *' -> acme'* && "$out" == *'Live Git AUTHOR: acme@example.test'* ]] || fail "adopted identity in subdirectory"
  cd "$td/work/billing" || exit 1
  out=$("$bin" explain)
  [[ "$out" == *' -> orbit'* && "$out" == *'Live Git AUTHOR: orbit@example.test'* ]] || fail "second adopted client"
  printf 'profile=acme\n' > "$td/work/unknown/.ctx"
  cd "$td/work/unknown" || exit 1
  out=$("$bin" explain)
  [[ "$out" == *' -> none'* ]] || fail "unconfirmed repository bound itself"
  "$bin" organize forget orbit "$td/work/billing" >/dev/null
  if git -C "$td/work/billing" config --get user.email; then fail "forgotten identity still active"; fi
  printf 'export API_KEY=hidden-value\nPASSWORD=another-value\n' > "$td/selected.env"
  [[ "$("$bin" organize env-keys "$td/selected.env")" == $'API_KEY\nPASSWORD' ]] || fail "unexpected credential inventory"
  mv "$td/work/old apps" "$td/work/relocated"
  "$bin" organize forget acme "$td/work/old apps" >/dev/null
  git init -q "$td/work/old apps"
  if git -C "$td/work/old apps" config --get user.email; then fail "stale assignment after move"; fi
  mkdir -p "$HOME/.ssh"
  ssh-keygen -q -t ed25519 -N '' -f "$HOME/.ssh/unnamed"
  printf 'SSH_KEY_PATH="%s/.ssh/unnamed"\n' "$HOME" >>"$CTX_DIR/profiles/acme.conf"
  out=$("$bin" organize ssh)
  [[ "$out" == *SHA256:* && "$out" == *'Referenced by profile acme'* && "$out" != *'PRIVATE KEY'* ]] || fail "public key inventory"
  pass "organize discovers, adopts and forgets repositories in place"
)

test_organize_existing_repos

test_client_workflows

test_valid_env_keys
test_timeout_helper
test_clone_extra_args_drop_url
test_github_clone_url_for_profile
test_parse_ctx_version_from_core_sh_file
test_secret_file_path
test_secret_provider_resolution
test_ctx_profile_read_work_dir
test_version_file_matches_core_sh
test_ctx_cli_version
test_ctx_rel_path_depth_under
test_ctx_resolve_path_profile
test_cmd_workdir_prompt
test_generate_mise_toml_matches_fixture
test_autoswitch_notify_default_off
test_config_upsert_literal_values
test_base64_decode_gnu_style
test_autoswitch_hook_resolution
test_trailing_slash_work_dir
test_dashboard_and_diagnostics
test_config_write_contract
test_setup_scope_clone_batch
test_ctx_json_list_and_status
test_guard_git_hooks
test_git_identity_github_rewrite
test_ctx_run_env_agent_rules
test_setup_commit_signing
test_use_keeps_user_agent_keys
test_ctx_core_dispatch
test_core_forward_fallback
test_install_builds_ctx_core
test_doctor_reports_ctx_core
test_use_eval_exports
test_shell_wrapper_applies_use
test_autoswitch_exports_profile_env
test_autoswitch_shim
test_hook_integration
test_autoswitch_keeps_manual_lock
test_deactivate_without_secret_keys
test_quiet_use_cloud_tools_succeed
test_inherited_quiet_use
test_use_deactivate_served_by_go
test_plain_prompts_use_stderr

test_remove_only_own_include
test_remove_gitconfig_symlink_and_nomatch
test_setup_extend_reaches_flow
test_setup_extend_secret_keys_once
test_setup_dry_run_changes_nothing
test_setup_gh_accounts_both_formats
test_setup_secrets_wait_for_confirm
test_setup_key_comment_never_empty
test_setup_generate_creates_ssh_dir
test_setup_pick_existing_key_index
test_setup_mise_toml_escaping
test_setup_no_secrets_bash32
test_setup_cancel_exits_130
test_user_cancelled_while_main_waits
test_setup_keygen_failure_dies
test_mise_hook_comment_no_injection
test_setup_batch_checks_before_side_effects
test_setup_cfg_quoted_bash32
test_edit_editor_with_args
test_clone_no_extra_args_bash32
test_verify_gh_account_and_exit_code
test_clone_dry_run
test_undo_lists_backs_up_and_keeps_mode
test_undo_ambiguous_and_same_second
test_uninstall_removes_install_and_purges
test_uninstall_refuses_unsafe_paths
test_install_hook_keeps_rc
test_rc_writes_checked
test_installer_runs_install_hook
test_installer_requires_release_checksum
test_installer_honors_ctx_repo
test_temp_guard_restores_traps
test_upgrade_dry_run_and_temp_cleanup
test_setup_shortcuts
test_rename_profile
bash "$ROOT_DIR/test/organize-sources.sh"
echo "All tests passed."
