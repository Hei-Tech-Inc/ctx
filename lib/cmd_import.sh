#!/usr/bin/env bash
# ctx/lib/cmd_import.sh — v3: gum TUI + mise.toml generation + isolated SSH config

# setup-specific fatal errors that may be environment-related
_dsetup_die() {
  error "$*"
  ctx_setup_hint_doctor
  exit 1
}

_ctx_setup_scope_clone() {
  [[ "${CTX_SETUP_SCOPE:-full}" == "clone" ]]
}

_ctx_setup_secret_keys_to_array() {
  local _sk="${SECRET_KEYS:-}"
  SECRET_KEYS=()
  [[ -n "$_sk" ]] && read -ra SECRET_KEYS <<< "$_sk"
}

_ctx_setup_dry_run() {
  [[ "${CTX_DRY_RUN:-0}" == "1" ]]
}

# --dry-run: one line for each action that is skipped.
_ctx_setup_dry() {
  dim "  [dry-run] would $*"
}

# The profile's public key exists, or would exist (generated under --dry-run).
_ctx_setup_pub_key_ready() {
  [[ -f "${SSH_KEY_PATH}.pub" ]] && return 0
  _ctx_setup_dry_run && [[ "${SSH_KEY_GENERATED:-0}" == "1" ]]
}

# Secrets entered in the wizard wait in _setup_secret_keys/_setup_secret_vals
# (locals of cmd_import) until the review is confirmed.
_ctx_setup_queue_secret() {
  _setup_secret_keys+=("$1")
  _setup_secret_vals+=("$2")
}

# SECRET_KEYS lists KEY already (R26: a key is listed once).
_ctx_setup_has_secret_key() {
  local k
  for k in ${SECRET_KEYS[@]+"${SECRET_KEYS[@]}"}; do
    [[ "$k" == "$1" ]] && return 0
  done
  return 1
}

# Store the queued secrets. SECRET_KEYS gets only the keys that were stored,
# each once (R26). --dry-run lists them instead. Values are never printed.
_ctx_setup_store_secrets() {
  local n="${#_setup_secret_keys[@]}" i key where
  [[ "$n" -gt 0 ]] || return 0
  where="$(ctx_secret_store_label)"
  for ((i = 0; i < n; i++)); do
    key="${_setup_secret_keys[i]}"
    if _ctx_setup_dry_run; then
      _ctx_setup_dry "store secret $key"
    elif keychain_set "$PROFILE_NAME" "$key" "${_setup_secret_vals[i]}"; then
      success "$key → $where"
      _ctx_setup_has_secret_key "$key" || SECRET_KEYS+=("$key")
    else
      warn "Could not store $key ($where)"
    fi
  done
  _setup_secret_vals=()
}

# ssh-keygen -C comment when git email is not configured yet
_ctx_setup_ssh_key_comment() {
  local profile="$1"
  if [[ -n "${GIT_EMAIL:-}" ]] && is_sensible_git_email "$GIT_EMAIL"; then
    printf '%s' "$GIT_EMAIL"
  else
    printf 'ctx-%s@local' "$profile"
  fi
}

# Sets SIGNING_FORMAT / SIGNING_KEY. SSH signing with an empty key uses the profile's SSH key.
_ctx_setup_ask_signing() {
  local keep="" choice
  [[ -n "${SIGNING_FORMAT:-}" ]] && keep="Keep current (${SIGNING_FORMAT})"
  choice=$(pick_one \
    "Sign commits for this profile?" \
    ${keep:+"$keep"} \
    "No signing" \
    "SSH signing (uses this profile's SSH key)" \
    "GPG key")
  case "$choice" in
    "Keep current"*) ;;
    "SSH signing"*) SIGNING_FORMAT=ssh SIGNING_KEY="" ;;
    "GPG key")
      SIGNING_FORMAT=openpgp
      SIGNING_KEY=$(ask "GPG key ID (from: gpg --list-secret-keys --keyid-format=long)")
      [[ -n "$SIGNING_KEY" ]] || SIGNING_FORMAT=""
      ;;
    *) SIGNING_FORMAT="" SIGNING_KEY="" ;;
  esac
}

# Clone-only wizard: profile + SSH host alias (required) + optional folder/GitHub user
_ctx_setup_interactive_clone() {
  local SETUP_STEPS=3 work_root key_mode loc

  ctx_setup_step 1 "$SETUP_STEPS" "Profile name" "Used for ctx clone -p and the github-<name> SSH host."
  PROFILE_NAME=$(ask "Profile name (short slug)" "" "e.g. acme, side-project")
  [[ -z "$PROFILE_NAME" ]] && die "Profile name required."
  PROFILE_NAME=$(echo "$PROFILE_NAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')
  if profile_exists "$PROFILE_NAME"; then
    ask_yn "Profile '$PROFILE_NAME' already exists. Overwrite?" "n" || die "Aborted."
  fi
  GIT_NAME=""
  GIT_EMAIL=""
  echo ""

  ctx_setup_step 2 "$SETUP_STEPS" "SSH key" "Required so git@github-<profile>:… uses the right key."
  key_mode=$(pick_one \
    "SSH key for github-${PROFILE_NAME}?" \
    "Use an existing private key" \
    "Generate a new key for this profile")
  SSH_KEY_GENERATED=0
  case "$key_mode" in
    "Use an existing private key")
      SSH_KEY_PATH=$(ask "Path to private SSH key" "$HOME/.ssh/id_ed25519" "$HOME/.ssh/id_ed25519")
      SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
      [[ -n "$SSH_KEY_PATH" && ! -f "$SSH_KEY_PATH" ]] && _dsetup_die "SSH key not found: $SSH_KEY_PATH"
      [[ -n "$SSH_KEY_PATH" ]] && success "Using key: $(basename "$SSH_KEY_PATH")"
      ;;
    *)
      SSH_KEY_PATH="$HOME/.ssh/ctx_${PROFILE_NAME}"
      _gen_ssh_key "$SSH_KEY_PATH" "$(_ctx_setup_ssh_key_comment "$PROFILE_NAME")"
      SSH_KEY_GENERATED=1
      ;;
  esac
  echo ""

  ctx_setup_step 3 "$SETUP_STEPS" "Optional extras" "Skip folder linking if you only need ctx clone."
  GITHUB_USER=$(ask "GitHub username (blank to skip)")
  loc=$(pick_one \
    "Link a client folder for autoswitch later?" \
    "Skip for now — clone helper only" \
    "Use current directory: $PWD" \
    "Create folder under $(ctx_work_root)")
  WORK_DIR=""
  case "$loc" in
    "Use current directory: $PWD")
      WORK_DIR="$PWD"
      success "Work directory: $WORK_DIR"
      ;;
    "Create folder under "*)
      work_root="$(ctx_work_root)"
      local slug
      slug=$(ask "Folder name under $work_root" "$PROFILE_NAME" "$PROFILE_NAME")
      slug="${slug//\//-}"
      WORK_DIR="${work_root}/${slug}"
      success "Work directory: $WORK_DIR"
      ;;
    *)
      dim "  No WORK_DIR — use: ctx clone -p $PROFILE_NAME <url>"
      ;;
  esac

  if [[ -n "$GITHUB_USER" && "$SSH_KEY_GENERATED" == "1" ]] && _ctx_setup_pub_key_ready \
    && has gh && ask_yn "Upload this SSH key to GitHub ($GITHUB_USER) now?" "n"; then
    if _ctx_setup_dry_run; then
      _ctx_setup_dry "upload SSH key to GitHub ($GITHUB_USER)"
    else
      gh auth switch -u "$GITHUB_USER" 2>/dev/null || true
      local key_title
      key_title="ctx-${PROFILE_NAME}-$(hostname)-$(date +%Y%m%d)"
      if gh ssh-key add "${SSH_KEY_PATH}.pub" --title "$key_title" 2>/dev/null; then
        success "SSH key uploaded to GitHub ($GITHUB_USER)"
      else
        warn "Could not upload key automatically. Add it at https://github.com/settings/keys"
      fi
    fi
  fi

  AWS_PROFILE_NAME="" AZURE_SUBSCRIPTION="" AZURE_TENANT=""
  GCP_PROJECT="" GCP_ACCOUNT="" KUBE_CONTEXT=""
  SECRET_KEYS=() EXTRA_ENVS=""
  import_existing=false
  echo ""
}

# Add git / folder / cloud / secrets to an existing profile
_ctx_setup_interactive_extend() {
  local profile="$1" work_root selected_loc existing_path secret_mode

  profile_exists "$profile" || die "setup --extend: profile '$profile' not found"
  load_profile "$profile"
  PROFILE_NAME="$profile"
  # A hand-written or older .conf may leave keys out; treat them as empty (set -u).
  GIT_NAME="${GIT_NAME:-}" GIT_EMAIL="${GIT_EMAIL:-}" WORK_DIR="${WORK_DIR:-}"
  GITHUB_USER="${GITHUB_USER:-}" SSH_KEY_PATH="${SSH_KEY_PATH:-}"
  AWS_PROFILE_NAME="${AWS_PROFILE_NAME:-}" AZURE_SUBSCRIPTION="${AZURE_SUBSCRIPTION:-}"
  AZURE_TENANT="${AZURE_TENANT:-}" GCP_PROJECT="${GCP_PROJECT:-}" GCP_ACCOUNT="${GCP_ACCOUNT:-}"
  KUBE_CONTEXT="${KUBE_CONTEXT:-}" SIGNING_FORMAT="${SIGNING_FORMAT:-}" SIGNING_KEY="${SIGNING_KEY:-}"
  _ctx_setup_secret_keys_to_array
  EXTRA_ENVS="${EXTRA_ENVS:-}"
  SSH_KEY_GENERATED=0
  import_existing=false

  bold "Extend profile: ${PROFILE_NAME}"
  dim "  SSH: ${SSH_KEY_PATH:-—}   WORK_DIR: ${WORK_DIR:-—}   Git: ${GIT_NAME:-—} <${GIT_EMAIL:-—}>"
  echo ""

  if [[ -z "${GIT_NAME:-}" && -z "${GIT_EMAIL:-}" ]] \
    || ask_yn "Set or update git commit identity for this profile?" "y"; then
    local current_name current_email
    current_name=$(git config --global user.name  2>/dev/null || echo "")
    current_email=$(git config --global user.email 2>/dev/null || echo "")
    GIT_NAME=$(ask "Git commit author name" "${GIT_NAME:-$current_name}" "Jane Doe")
    while :; do
      GIT_EMAIL=$(ask "Git commit email" "${GIT_EMAIL:-$current_email}" "you@company.com")
      GIT_EMAIL="$(printf '%s' "$GIT_EMAIL" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      [[ -z "$GIT_EMAIL" ]] && break
      is_sensible_git_email "$GIT_EMAIL" && break
      warn "Expected user@domain.tld — try again or leave blank."
    done
    _ctx_setup_ask_signing
  fi

  if [[ -z "${WORK_DIR:-}" ]] && ask_yn "Set a work directory (autoswitch + git includeIf + mise)?" "y"; then
    work_root="$(ctx_work_root)"
    selected_loc=$(pick_one \
      "Where is this client/project?" \
      "Use current directory: $PWD" \
      "Use an existing path" \
      "New folder under $work_root")
    case "$selected_loc" in
      "Use current directory: $PWD") WORK_DIR="$PWD" ;;
      "Use an existing path")
        existing_path=$(ask "Existing project path" "$PWD")
        existing_path="${existing_path/#\~/$HOME}"
        if [[ ! -d "$existing_path" ]]; then
          if _ctx_setup_dry_run; then
            _ctx_setup_dry "create directory $existing_path"
          else
            mkdir -p "$existing_path" || _dsetup_die "Could not create: $existing_path"
          fi
        fi
        WORK_DIR="$existing_path"
        ;;
      *)
        local slug
        slug=$(ask "Folder name under $work_root" "$PROFILE_NAME")
        WORK_DIR="${work_root}/${slug}"
        ;;
    esac
    success "Work directory: $WORK_DIR"
  fi

  if [[ -z "${SSH_KEY_PATH:-}" || ! -f "${SSH_KEY_PATH:-/dev/null}" ]] \
    && ask_yn "Configure SSH key and github-${PROFILE_NAME} host alias?" "y"; then
    local key_mode
    key_mode=$(pick_one \
      "SSH key setup" \
      "Use an existing private key" \
      "Generate a new key")
    case "$key_mode" in
      "Use an existing private key")
        SSH_KEY_PATH=$(ask "Path to private key" "$HOME/.ssh/id_ed25519")
        SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
        [[ -f "$SSH_KEY_PATH" ]] || _dsetup_die "SSH key not found: $SSH_KEY_PATH"
        ;;
      *)
        SSH_KEY_PATH="$HOME/.ssh/ctx_${PROFILE_NAME}"
        _gen_ssh_key "$SSH_KEY_PATH" "$(_ctx_setup_ssh_key_comment "$PROFILE_NAME")"
        SSH_KEY_GENERATED=1
        ;;
    esac
  fi

  if [[ -z "${GITHUB_USER:-}" ]] && has gh; then
    GITHUB_USER=$(ask "GitHub username (blank to skip)" "")
  fi

  if [[ -z "${AWS_PROFILE_NAME:-}${AZURE_SUBSCRIPTION:-}${GCP_PROJECT:-}${KUBE_CONTEXT:-}" ]] \
    && ask_yn "Add cloud / kubectl defaults (AWS, Azure, GCP, kube)?" "n"; then
    AWS_PROFILE_NAME=$(ask "AWS profile name (blank to skip)" "${AWS_PROFILE_NAME:-}")
    AZURE_SUBSCRIPTION=$(ask "Azure subscription ID (blank to skip)" "${AZURE_SUBSCRIPTION:-}")
    [[ -n "$AZURE_SUBSCRIPTION" ]] && AZURE_TENANT=$(ask "Azure tenant ID (blank to skip)" "${AZURE_TENANT:-}")
    GCP_PROJECT=$(ask "GCP project ID (blank to skip)" "${GCP_PROJECT:-}")
    [[ -n "$GCP_PROJECT" ]] && GCP_ACCOUNT=$(ask "GCP account email (blank to skip)" "${GCP_ACCOUNT:-}")
    KUBE_CONTEXT=$(ask "kubectl context (blank to skip)" "${KUBE_CONTEXT:-}")
  fi

  if ask_yn "Add or update secrets for this profile?" "n"; then
    secret_mode="Add selected secrets now (manual, one by one)"
  else
    secret_mode="Skip for now"
  fi
  if [[ "$secret_mode" == "Add selected secrets now (manual, one by one)" ]]; then
    _maybe_secret_extend() {
      local key="$1" prompt="$2"
      is_valid_env_key "$key" || return 1
      if ask_yn "$prompt?" "n"; then
        local val
        val=$(ask_secret "Value for $key")
        if [[ -n "$val" ]]; then
          _ctx_setup_queue_secret "$key" "$val"
        fi
      fi
    }
    _maybe_secret_extend "GH_TOKEN" "Store a GitHub personal access token"
    while ask_yn "Add another secret key?" "n"; do
      local ckey cval
      ckey=$(ask "Key name (e.g. NPM_TOKEN)")
      [[ -z "$ckey" ]] && break
      is_valid_env_key "$ckey" || { warn "Invalid key '$ckey'"; continue; }
      cval=$(ask_secret "Value for $ckey")
      if [[ -n "$cval" ]]; then
        _ctx_setup_queue_secret "$ckey" "$cval"
      fi
    done
  fi

  if [[ -n "${WORK_DIR:-}" ]] && ask_yn "Add non-secret env vars to mise.toml?" "n"; then
    while :; do
      local env_key env_val
      env_key=$(ask "Env key (blank to stop)")
      [[ -z "$env_key" ]] && break
      is_valid_env_key "$env_key" || { warn "Invalid key '$env_key'"; continue; }
      env_val=$(ask "Value for $env_key")
      EXTRA_ENVS+="${env_key}=${env_val}"$'\n'
    done
  fi
  echo ""
}

# Return 3 when ordinary setup should continue into the full wizard.
_ctx_setup_workspace() (
  local here root owner conf name choice
  local -a clients=()
  here=$(pwd -P) || return 1
  root=$(git rev-parse --show-toplevel 2>/dev/null) || root=""
  if [[ -n "$root" ]]; then
    root=$(cd -- "$root" && pwd -P) || return 1
    [[ "$here" == "$root" || "$here" == "$root/"* ]] || die "Git checkout is outside the open folder; review Git environment overrides"
  fi
  owner=$(ctx_workspace_owner "$here") || return 1
  [[ -n "$owner$root" ]] || return 3
  printf 'Open folder: %s\n' "$here"
  if [[ -n "$root" ]]; then printf 'Checkout: %s\n' "$root"; fi
  if [[ -n "$owner" ]]; then
    _ctx_setup_identity "$owner"
    choice=$(pick_one "What would you like to do?" "Done" "Connect Claude Code here" "Connect Codex here" "Edit client settings") || return $?
    case "$choice" in
      "Connect Claude Code here") _ctx_core_exec mcp connect claude ;;
      "Connect Codex here") _ctx_core_exec mcp connect codex ;;
      "Edit client settings") cmd_import --extend "$owner"; return $? ;;
    esac
    return 0
  fi
  if [[ ! -d "$root/.git" || -L "$root/.git" ]]; then
    echo "Linked worktrees and submodules cannot be adopted. Use ctx setup --scope full to configure a workspace explicitly."
    return 0
  fi
  for conf in "$CTX_PROFILES_DIR"/*.conf; do
    [[ -f "$conf" ]] || continue
    name=${conf##*/}; clients+=("${name%.conf}")
  done
  choice=$(pick_one "Which client owns this checkout?" ${clients[@]+"${clients[@]}"} "Create a client for this checkout" "Open the full setup wizard") || return $?
  case "$choice" in
    "") return 0 ;;
    "Open the full setup wizard") cmd_import --scope full; return $? ;;
    "Create a client for this checkout")
      [[ "$root" != *[[:cntrl:]]* && "$root" != *'*'* && "$root" != *'?'* && "$root" != *'['* && "$root" != *'\'* && "$root" != *'"'* ]] || die "Checkout path cannot be used as a literal Git workspace."
      local author email file
      name=$(ask "New client name" "$(basename "$root" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')") || return $?
      name=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')
      [[ -n "$name" ]] && ! profile_exists "$name" || die "Choose a new client name; existing profiles can be selected for adoption."
      author=$(ask "Git author name" "$(git config --get user.name || true)") || return $?
      email=$(ask "Git author email" "$(git config --get user.email || true)") || return $?
      [[ -n "$author" ]] && is_sensible_git_email "$email" || die "A Git author name and valid email are required."
      printf 'Create client %s for %s with %s <%s>. Write the profile, Git identity and conditional include; create mise.toml if absent.\n' "$name" "$root" "$author" "$email"
      ask_yn "Create this client?" n || return 0
      mkdir -p "$CTX_DIR/projects" || return 1
      local lock="$CTX_DIR/projects/.organize-lock"
      mkdir "$lock" || die "Another checkout assignment is in progress."
      trap 'rmdir "$lock"' EXIT
      profile_exists "$name" && die "Profile already exists."
      owner=$(ctx_workspace_owner "$root") || return 1
      [[ -z "$owner" && -d "$root/.git" && ! -L "$root/.git" ]] || die "Checkout ownership changed; run ctx setup again."
      ctx_init_dirs || return 1
      for file in "$HOME/.gitconfig" "$HOME/.config/git/ctx-$name" "$CTX_SSH_CONFIG"; do backup_file "$file" || return 1; done
      _write_all "$name" "$author" "$email" "$root" "" "" "" "" "" "" "" "" "" "" || return 1
      ;;
    *)
      name=$choice
      printf 'Assign checkout %s to %s. Git will include %s for this checkout.\n' "$root" "$name" "$HOME/.config/git/ctx-$name"
      ask_yn "Apply this assignment?" n || return 0
      _ctx_organize_change adopt "$name" "$root" require-unowned || return 1
      ;;
  esac
  _ctx_setup_identity "$name"
)

_ctx_setup_identity() (
  local role ident email state origin
  load_profile "$1"
  printf 'Client: %s\nWorkspace: %s\nExpected Git email: %s\n' "$1" "${WORK_DIR:-—}" "${GIT_EMAIL:-—}"
  for role in AUTHOR COMMITTER; do
    ident=$(git var "GIT_${role}_IDENT" 2>/dev/null) || ident=""
    email=${ident#*<}; email=${email%%>*}
    state=unverified
    if [[ -n "$email" && -n "${GIT_EMAIL:-}" ]]; then
      if [[ "$(printf %s "$email" | tr '[:upper:]' '[:lower:]')" == "$(printf %s "$GIT_EMAIL" | tr '[:upper:]' '[:lower:]')" ]]; then state=matched; else state=mismatch; fi
    fi
    printf 'Git %s: %s (%s)\n' "$role" "${email:-—}" "$state"
    if [[ "$state" == mismatch ]]; then printf 'Review GIT_%s_EMAIL and git config --show-origin --get user.email.\n' "$role"; fi
  done
  if origin=$(git config --show-origin --get user.email); then printf 'Git email setting: %s\n' "$origin"; fi
)

cmd_import() {
  if [[ $# == 0 && -t 0 && "${CTX_DRY_RUN:-0}" != 1 ]]; then
    local workspace_rc=0
    _ctx_setup_workspace || workspace_rc=$?
    [[ $workspace_rc == 3 ]] || return "$workspace_rc"
  fi
  local CTX_SETUP_CONFIG_PATH="" CTX_SETUP_BATCH=false CTX_SETUP_AUTO_YES=0
  local explicit_full=false CTX_SETUP_SCOPE="full" CTX_SETUP_EXTEND="" CTX_SETUP_SKIP_FULL=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h|--help)
        cmd_setup_help
        exit 0
        ;;
      --config)
        [[ -n "${2-}" ]] || die "setup: --config requires a file path"
        CTX_SETUP_CONFIG_PATH="$2"
        CTX_SETUP_BATCH=true
        shift 2
        ;;
      --scope)
        [[ -n "${2-}" ]] || die "setup: --scope requires clone or full"
        case "$2" in
          clone|full) CTX_SETUP_SCOPE="$2"; [[ "$2" == full ]] && explicit_full=true ;;
          *) die "setup: --scope must be clone or full" ;;
        esac
        shift 2
        ;;
      --extend)
        [[ -n "${2-}" ]] || die "setup: --extend requires a profile name"
        CTX_SETUP_EXTEND="$2"
        shift 2
        ;;
      -y|--yes)
        CTX_SETUP_AUTO_YES=1
        shift
        ;;
      *)
        die "setup: unknown option '$1' — usage: ctx setup [--scope clone|full] [--extend NAME] [--config FILE] [-y|--yes]"
        ;;
    esac
  done

  if [[ -n "$CTX_SETUP_EXTEND" ]] && $CTX_SETUP_BATCH; then
    die "setup: --extend cannot be used with --config (use ctx edit or a full --config run)"
  fi

  _ctx_setup_scope_clone && [[ -n "$CTX_SETUP_EXTEND" ]] \
    && die "setup: --extend cannot be combined with --scope clone"

  ctx_header "Add a client profile"

  if $CTX_SETUP_BATCH; then
    [[ -f "$CTX_SETUP_CONFIG_PATH" ]] || die "setup --config: not a file: $CTX_SETUP_CONFIG_PATH"
    local _batch_scope
    _batch_scope="$(ctx_setup_cfg_get "$CTX_SETUP_CONFIG_PATH" SETUP_SCOPE "full")"
    [[ "$_batch_scope" == "clone" || "$_batch_scope" == "full" ]] \
      || die "setup --config: SETUP_SCOPE must be clone or full"
    CTX_SETUP_SCOPE="$_batch_scope"
    info "Non-interactive setup from: $CTX_SETUP_CONFIG_PATH (scope: $CTX_SETUP_SCOPE)"
    local ac_file
    ac_file="$(ctx_setup_cfg_truthy "$(ctx_setup_cfg_get "$CTX_SETUP_CONFIG_PATH" AUTO_CONFIRM false)")"
    if [[ "$CTX_SETUP_AUTO_YES" != "1" ]] \
      && [[ "$ac_file" != "1" ]] \
      && [[ ! -t 0 ]]; then
      die "setup --config on non-interactive stdin needs --yes or AUTO_CONFIRM=true"
    fi
  else
    hr
    bold "  Welcome"
    dim "  Full setup: identity → folder → SSH/GitHub → cloud → secrets → review."
    dim "  Clone-only: ${BOLD}ctx setup --scope clone${RESET}${DIM} — profile + SSH host for ${BOLD}ctx clone${RESET}${DIM}; add git/cloud later with ${BOLD}ctx setup --extend <name>${RESET}${DIM}."
    dim "  Stuck mid-flow? Run ${BOLD}ctx doctor${RESET}${DIM} (tools + shell hooks + SSH).${RESET}"
    dim "  Scanning runs once so we can suggest keys and accounts."
    echo ""
  fi
  local ssh_keys=() gh_accounts=() aws_profiles=() kube_contexts=()
  local azure_subs=() gcp_projects=()

  info "Scanning local accounts/keys/profiles (this can take a few seconds)..."
  if $HAS_GUM; then
    spin "Scanning your machine for existing credentials..." \
      bash -c '
        command -v gh &>/dev/null && gh auth status &>/dev/null || true
        ls ~/.ssh/*.pub &>/dev/null || true
        ls ~/.aws/credentials &>/dev/null || true
      ' &>/dev/null || true
  else
    dim "  Looking for SSH keys, gh auth, and cloud profile references..."
  fi

  dim "  Detecting SSH keys / GitHub accounts / cloud profiles..."
  while IFS= read -r k; do [[ -n "$k" ]] && ssh_keys+=("$k");       done < <(detect_ssh_keys)
  while IFS= read -r a; do [[ -n "$a" ]] && gh_accounts+=("$a");     done < <(detect_gh_accounts)
  while IFS= read -r p; do [[ -n "$p" ]] && aws_profiles+=("$p");    done < <(detect_aws_profiles)
  while IFS= read -r c; do [[ -n "$c" ]] && kube_contexts+=("$c");   done < <(detect_kube_contexts)
  while IFS= read -r s; do [[ -n "$s" ]] && azure_subs+=("$s");      done < <(detect_azure_subs)
  while IFS= read -r p; do [[ -n "$p" ]] && gcp_projects+=("$p");    done < <(detect_gcp_projects)

  # Summary
  echo ""
  [[ ${#ssh_keys[@]}     -gt 0 ]] && success "Found ${#ssh_keys[@]} SSH key(s)"     || dim "  No SSH keys in ~/.ssh/"
  [[ ${#gh_accounts[@]}  -gt 0 ]] && success "Found ${#gh_accounts[@]} gh account(s)" || dim "  No gh accounts (run: gh auth login)"
  [[ ${#aws_profiles[@]} -gt 0 ]] && success "Found ${#aws_profiles[@]} AWS profile(s)"
  [[ ${#kube_contexts[@]} -gt 0 ]] && success "Found ${#kube_contexts[@]} kubectl context(s)"
  [[ ${#azure_subs[@]}   -gt 0 ]] && success "Found ${#azure_subs[@]} Azure subscription(s)"
  [[ ${#gcp_projects[@]} -gt 0 ]] && success "Found ${#gcp_projects[@]} GCP project(s)"
  echo ""

  local SETUP_STEPS=8
  local PROFILE_NAME="" GIT_NAME="" GIT_EMAIL=""
  local WORK_DIR="" work_root="" work_slug="" selected_loc="" existing_path=""
  local import_existing=true import_choice=""
  local SSH_KEY_PATH="" SSH_KEY_GENERATED=0
  local GITHUB_USER="" AWS_PROFILE_NAME="" AZURE_SUBSCRIPTION="" AZURE_TENANT=""
  local GCP_PROJECT="" GCP_ACCOUNT="" KUBE_CONTEXT=""
  local SECRET_KEYS=() EXTRA_ENVS="" secret_mode=""
  local _setup_secret_keys=() _setup_secret_vals=()
  local SIGNING_FORMAT="" SIGNING_KEY=""

  if $CTX_SETUP_BATCH; then
    local f wm ep slug sm _batch_keygen=0
    f="$CTX_SETUP_CONFIG_PATH"
    work_root="$(ctx_work_root)"
    PROFILE_NAME=$(ctx_setup_cfg_get "$f" PROFILE_NAME "")
    [[ -n "$PROFILE_NAME" ]] || die "setup --config: PROFILE_NAME is required"
    PROFILE_NAME=$(echo "$PROFILE_NAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')
    if profile_exists "$PROFILE_NAME"; then
      [[ "$(ctx_setup_cfg_truthy "$(ctx_setup_cfg_get "$f" OVERWRITE false)")" == "1" ]] \
        || die "setup --config: profile '$PROFILE_NAME' exists — set OVERWRITE=true to replace"
    fi
    GIT_NAME=$(ctx_setup_cfg_get "$f" GIT_NAME "")
    GIT_EMAIL=$(ctx_setup_cfg_get "$f" GIT_EMAIL "")
    GIT_EMAIL="$(printf '%s' "$GIT_EMAIL" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if _ctx_setup_scope_clone; then
      :
    else
      [[ -n "$GIT_NAME" ]] || die "setup --config: GIT_NAME is required (or SETUP_SCOPE=clone)"
      [[ -z "$GIT_EMAIL" ]] || is_sensible_git_email "$GIT_EMAIL" \
        || die "setup --config: GIT_EMAIL must look like user@domain.tld"
    fi

    WORK_DIR=$(ctx_setup_cfg_get "$f" WORK_DIR "")
    WORK_DIR="${WORK_DIR/#\~/$HOME}"
    if [[ -z "$WORK_DIR" ]]; then
      wm=$(ctx_setup_cfg_get "$f" WORK_MODE "")
      if _ctx_setup_scope_clone && [[ -z "$wm" ]]; then
        WORK_DIR=""
      else
      wm="${wm:-new}"
      case "$wm" in
        current|pwd) WORK_DIR=$PWD ;;
        path|existing)
          ep=$(ctx_setup_cfg_get "$f" EXISTING_PATH "")
          ep="${ep/#\~/$HOME}"
          [[ -n "$ep" ]] || die "setup --config: EXISTING_PATH required when WORK_MODE=path"
          WORK_DIR="$ep"
          ;;
        new|client)
          slug=$(ctx_setup_cfg_get "$f" WORK_SLUG "$PROFILE_NAME")
          slug="${slug//\//-}"
          slug="$(echo "$slug" | sed 's/[^a-zA-Z0-9._-]/-/g')"
          [[ -n "$slug" ]] || die "setup --config: WORK_SLUG invalid for WORK_MODE=new"
          WORK_DIR="${work_root}/${slug}"
          ;;
        *) die "setup --config: set WORK_DIR=... or WORK_MODE=current|path|new" ;;
      esac
      fi
    fi
    if [[ -z "$WORK_DIR" ]] && ! _ctx_setup_scope_clone; then
      die "setup --config: could not resolve WORK_DIR (or use SETUP_SCOPE=clone without WORK_DIR)"
    fi

    case "$(ctx_setup_cfg_get "$f" IMPORT_MODE "auto")" in
      manual) import_existing=false ;;
      *) import_existing=true ;;
    esac

    SSH_KEY_GENERATED=0
    case "$(ctx_setup_cfg_get "$f" SSH_MODE "generate")" in
      generate)
        SSH_KEY_PATH="$HOME/.ssh/ctx_${PROFILE_NAME}"
        _batch_keygen=0
        if [[ "${CTX_DRY_RUN:-0}" == "1" ]]; then
          SSH_KEY_GENERATED=1
        elif [[ ! -f "$SSH_KEY_PATH" ]]; then
          _batch_keygen=1
          SSH_KEY_GENERATED=1
        fi
        ;;
      existing)
        SSH_KEY_PATH=$(ctx_setup_cfg_get "$f" SSH_KEY_PATH "")
        SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
        if [[ "${CTX_DRY_RUN:-0}" != "1" ]]; then
          [[ -f "$SSH_KEY_PATH" ]] || _dsetup_die "setup --config: SSH_KEY_PATH not found: $SSH_KEY_PATH"
        fi
        ;;
      skip|none|"")
        if _ctx_setup_scope_clone; then
          die "setup --config: SETUP_SCOPE=clone requires SSH_MODE=generate or existing (not skip)"
        fi
        SSH_KEY_PATH=""
        ;;
      *) die "setup --config: SSH_MODE must be generate|existing|skip" ;;
    esac

    GITHUB_USER=$(ctx_setup_cfg_get "$f" GITHUB_USER "")
    AWS_PROFILE_NAME=$(ctx_setup_cfg_get "$f" AWS_PROFILE_NAME "")
    AZURE_SUBSCRIPTION=$(ctx_setup_cfg_get "$f" AZURE_SUBSCRIPTION "")
    AZURE_TENANT=$(ctx_setup_cfg_get "$f" AZURE_TENANT "")
    GCP_PROJECT=$(ctx_setup_cfg_get "$f" GCP_PROJECT "")
    GCP_ACCOUNT=$(ctx_setup_cfg_get "$f" GCP_ACCOUNT "")
    KUBE_CONTEXT=$(ctx_setup_cfg_get "$f" KUBE_CONTEXT "")
    SIGNING_FORMAT=$(ctx_signing_format_normalize "$(ctx_setup_cfg_get "$f" SIGNING_FORMAT "")") \
      || die "setup --config: SIGNING_FORMAT must be ssh|gpg|none"
    SIGNING_KEY=$(ctx_setup_cfg_get "$f" SIGNING_KEY "")
    SIGNING_KEY="${SIGNING_KEY/#\~/$HOME}"
    [[ "$SIGNING_FORMAT" != openpgp || -n "$SIGNING_KEY" ]] \
      || die "setup --config: SIGNING_FORMAT=gpg needs SIGNING_KEY (GPG key ID)"

    sm=$(ctx_setup_cfg_get "$f" SECRETS_MODE "skip")
    case "$sm" in
      skip|none|"") ;;
      *) die "setup --config: only SECRETS_MODE=skip — add secrets later with: ctx secret set $PROFILE_NAME <KEY>" ;;
    esac

    # Side effects only after every check above passed: a rejected config
    # leaves no folder and no key behind.
    if [[ -n "$WORK_DIR" && "${CTX_DRY_RUN:-0}" != "1" ]]; then
      mkdir -p "$WORK_DIR" || _dsetup_die "Could not create WORK_DIR: $WORK_DIR"
    fi
    if [[ "$_batch_keygen" == 1 ]]; then
      mkdir -p "$HOME/.ssh"
      chmod 700 "$HOME/.ssh" 2>/dev/null || true
      ssh-keygen -t ed25519 -C "$(_ctx_setup_ssh_key_comment "$PROFILE_NAME")" -f "$SSH_KEY_PATH" -N "" -q \
        || _dsetup_die "ssh-keygen failed for $SSH_KEY_PATH"
      chmod 600 "$SSH_KEY_PATH" 2>/dev/null || true
    fi
    SECRET_KEYS=()
    EXTRA_ENVS=""
  else

  if [[ -n "$CTX_SETUP_EXTEND" ]]; then
    _ctx_setup_interactive_extend "$CTX_SETUP_EXTEND"
    CTX_SETUP_SKIP_FULL=1
  elif ! _ctx_setup_scope_clone && { ! $explicit_full || [[ ! -t 0 ]]; }; then
    local _scope_pick=""
    _scope_pick=$(pick_one \
      "What do you need for this profile?" \
      "Clone helper only (GitHub SSH + ctx clone)" \
      "Full client profile (git, folder, cloud, secrets, …)")
    [[ "$_scope_pick" == *Clone* ]] && CTX_SETUP_SCOPE=clone
    if _ctx_setup_scope_clone; then
      _ctx_setup_interactive_clone
      CTX_SETUP_SKIP_FULL=1
    fi
  elif _ctx_setup_scope_clone; then
    _ctx_setup_interactive_clone
    CTX_SETUP_SKIP_FULL=1
  fi

  if [[ -z "$CTX_SETUP_SKIP_FULL" ]]; then

  # ── Profile name ────────────────────────────────────────────────────────
  ctx_setup_step 1 "$SETUP_STEPS" "Profile & Git identity" "This name is the ctx handle, SSH host alias, and default folder slug."
  PROFILE_NAME=$(ask "Profile name (short slug for this client)" "" "e.g. acme, globex, northwind")
  [[ -z "$PROFILE_NAME" ]] && die "Profile name required."
  PROFILE_NAME=$(echo "$PROFILE_NAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_-]/-/g')

  if profile_exists "$PROFILE_NAME"; then
    ask_yn "Profile '$PROFILE_NAME' already exists. Overwrite?" "n" || die "Aborted."
  fi

  # ── Git identity ────────────────────────────────────────────────────────
  local current_name current_email
  current_name=$(git config --global user.name  2>/dev/null || echo "")
  current_email=$(git config --global user.email 2>/dev/null || echo "")

  GIT_NAME=$(ask "Git commit author name for this client" "$current_name" "e.g. Jane Doe")
  dim "  Email must look like you@company.com (real mailbox, not your GitHub handle)."
  while :; do
    GIT_EMAIL=$(ask "Git commit email for this client" "$current_email" "you@company.com")
    GIT_EMAIL="$(printf '%s' "$GIT_EMAIL" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [[ -z "$GIT_EMAIL" ]] && break
    if is_sensible_git_email "$GIT_EMAIL"; then
      success "Using git email: $GIT_EMAIL"
      break
    fi
    warn "That doesn't look like an email (expected user@domain.tld). You entered: '$GIT_EMAIL'"
    dim "  Edit and try again, or clear the field to skip for now."
  done
  _ctx_setup_ask_signing
  echo ""

  # ── Working directory / onboarding mode ────────────────────────────────
  work_root="$(ctx_work_root)"
  ctx_setup_step 2 "$SETUP_STEPS" "Project location" "Git includeIf and mise hooks use this directory."
  dim "  Choose (↑/↓ + Enter, or numbers without gum): current dir, existing path, or new folder under $work_root."
  echo ""
  selected_loc=$(pick_one \
    "How do you want to onboard this client/project?" \
    "Use current working directory (default): $PWD" \
    "Use an existing path (you provide it)" \
    "Create/select a client folder under $work_root")
  [[ -z "$selected_loc" ]] && selected_loc="Use current working directory (default): $PWD"

  case "$selected_loc" in
    "Use current working directory (default): $PWD")
      WORK_DIR="$PWD"
      success "Using current directory: $WORK_DIR"
      ;;
    "Use an existing path (you provide it)")
      echo ""
      dim "  Next: type or paste the full path (shown as you type). Examples: $HOME/clients/acme"
      existing_path=$(ask "Existing project path" "$PWD" "$(dirname "$PWD")/my-project")
      existing_path="${existing_path/#\~/$HOME}"
      [[ -z "$existing_path" ]] && die "Path required."
      if [[ ! -d "$existing_path" ]]; then
        ask_yn "Path does not exist. Create it now?" "y" || die "Aborted."
        if _ctx_setup_dry_run; then
          _ctx_setup_dry "create directory $existing_path"
        else
          mkdir -p "$existing_path" || _dsetup_die "Could not create: $existing_path"
        fi
      fi
      WORK_DIR="$existing_path"
      success "Using path: $WORK_DIR"
      ;;
    *)
      echo ""
      info "Profiles default under: $work_root"
      dim "  Folder name only (no slashes). Example: acme → $work_root/acme"
      work_slug=$(ask "Client folder name (not full path)" "$PROFILE_NAME" "e.g. $PROFILE_NAME")
      work_slug="${work_slug//\//-}"
      work_slug="$(echo "$work_slug" | sed 's/[^a-zA-Z0-9._-]/-/g')"
      [[ -z "$work_slug" ]] && die "Client folder name required."
      WORK_DIR="${work_root}/${work_slug}"
      success "Using client folder: $WORK_DIR"
      ;;
  esac
  echo ""

  # ── Import strategy ─────────────────────────────────────────────────────
  ctx_setup_step 3 "$SETUP_STEPS" "Config import mode" "Auto picks from what we scanned; manual means you type each reference."
  import_choice=$(pick_one \
    "Config import mode for this profile?" \
    "Import detected existing config references (recommended)" \
    "Manual entry only (skip auto-detected references)")
  [[ -z "$import_choice" ]] && import_choice="Import detected existing config references (recommended)"
  [[ "$import_choice" == "Manual entry only (skip auto-detected references)" ]] && import_existing=false
  if $import_existing; then
    dim "  Importing references only (SSH key paths, account/profile names)."
    dim "  Secret values are never auto-imported."
  else
    dim "  Manual mode selected. You will type all values explicitly."
  fi
  echo ""

  # ── SSH key ─────────────────────────────────────────────────────────────
  ctx_setup_step 4 "$SETUP_STEPS" "SSH & GitHub" "Per-profile key and github.com SSH host alias."
  echo ""

  if $import_existing && [[ ${#ssh_keys[@]} -gt 0 ]]; then
    local key_choices=() picked choice_label
    local idx=1
    for key_path in "${ssh_keys[@]}"; do
      local fp=""
      if command -v ssh-keygen &>/dev/null; then
        fp=$(ssh-keygen -lf "${key_path}.pub" 2>/dev/null | awk '{print $2}')
      fi
      if [[ -n "$fp" ]]; then
        key_choices+=("[$idx] $(basename "$key_path")  ($fp)")
      else
        key_choices+=("[$idx] $(basename "$key_path")")
      fi
      idx=$((idx + 1))
    done

    choice_label=$(pick_one "Choose SSH key (recommended: Generate new key)" "Generate new key" "${key_choices[@]}")
    picked=""
    if [[ "$choice_label" != "Generate new key" && -n "$choice_label" ]]; then
      local picked_idx
      picked_idx=$(echo "$choice_label" | sed -n 's/^\[\([0-9][0-9]*\)\].*/\1/p')
      if [[ "$picked_idx" =~ ^[0-9]+$ ]] && (( picked_idx >= 1 && picked_idx <= ${#ssh_keys[@]} )); then
        picked="${ssh_keys[$((picked_idx - 1))]}"
      fi
    fi

    if [[ "$picked" == "Generate new key" || -z "$picked" ]]; then
      SSH_KEY_PATH="$HOME/.ssh/ctx_${PROFILE_NAME}"
      _gen_ssh_key "$SSH_KEY_PATH" "$(_ctx_setup_ssh_key_comment "$PROFILE_NAME")"
      SSH_KEY_GENERATED=1
    else
      SSH_KEY_PATH="$picked"
      success "Using existing key: $(basename "$SSH_KEY_PATH")"
    fi
  else
    if ! $import_existing; then
      local key_mode
      key_mode=$(pick_one \
        "SSH key setup?" \
        "Use an existing key path" \
        "Generate a new key for this profile" \
        "Skip SSH key for now")
      case "$key_mode" in
        "Use an existing key path")
          SSH_KEY_PATH=$(ask "Path to private SSH key (e.g. ~/.ssh/id_ed25519)")
          SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
          [[ -n "$SSH_KEY_PATH" && ! -f "$SSH_KEY_PATH" ]] && _dsetup_die "SSH key not found: $SSH_KEY_PATH"
          [[ -n "$SSH_KEY_PATH" ]] && success "Using existing key: $(basename "$SSH_KEY_PATH")"
          ;;
        "Generate a new key for this profile")
          SSH_KEY_PATH="$HOME/.ssh/ctx_${PROFILE_NAME}"
          _gen_ssh_key "$SSH_KEY_PATH" "$(_ctx_setup_ssh_key_comment "$PROFILE_NAME")"
          SSH_KEY_GENERATED=1
          ;;
        *)
          SSH_KEY_PATH=""
          ;;
      esac
    elif ask_yn "No SSH keys found. Generate one for this profile?" "y"; then
      SSH_KEY_PATH="$HOME/.ssh/ctx_${PROFILE_NAME}"
      _gen_ssh_key "$SSH_KEY_PATH" "$(_ctx_setup_ssh_key_comment "$PROFILE_NAME")"
      SSH_KEY_GENERATED=1
    fi
  fi

  # ── GitHub account ──────────────────────────────────────────────────────
  GITHUB_USER=""
  if has gh && ask_yn "Need to login/switch GitHub account now?" "n"; then
    if _ctx_setup_dry_run; then
      _ctx_setup_dry "run gh auth login"
    else
      info "Tip: choose 'Skip' for SSH key upload here; ctx manages per-profile keys."
      gh auth login || warn "gh auth login did not complete; continuing setup."
      gh auth switch 2>/dev/null || true
      gh_accounts=()
      while IFS= read -r a; do [[ -n "$a" ]] && gh_accounts+=("$a"); done < <(detect_gh_accounts)
    fi
  fi

  if $import_existing && [[ ${#gh_accounts[@]} -gt 0 ]]; then
    GITHUB_USER=$(pick_one "Which GitHub account for '$PROFILE_NAME'?" "None / skip" "${gh_accounts[@]}")
    [[ "$GITHUB_USER" == "None / skip" ]] && GITHUB_USER=""
    [[ -n "$GITHUB_USER" ]] && success "GitHub account: $GITHUB_USER"
  fi

  if [[ -z "$GITHUB_USER" ]]; then
    GITHUB_USER=$(ask "GitHub username for this client (leave blank to skip)")
  fi
  if [[ -n "$GITHUB_USER" && "$SSH_KEY_GENERATED" == "1" ]] && _ctx_setup_pub_key_ready; then
    if has gh && ask_yn "Upload this new SSH key to GitHub account '$GITHUB_USER' now?" "y"; then
      if _ctx_setup_dry_run; then
        _ctx_setup_dry "upload SSH key to GitHub ($GITHUB_USER)"
      else
        gh auth switch -u "$GITHUB_USER" 2>/dev/null || true
        local key_title
        key_title="ctx-${PROFILE_NAME}-$(hostname)-$(date +%Y%m%d)"
        if gh ssh-key add "${SSH_KEY_PATH}.pub" --title "$key_title" 2>/dev/null; then
          success "SSH key uploaded to GitHub ($GITHUB_USER)"
        else
          warn "Could not upload key automatically. Add it manually at https://github.com/settings/keys"
        fi
      fi
    fi
  fi
  echo ""

  # ── AWS ─────────────────────────────────────────────────────────────────
  ctx_setup_step 5 "$SETUP_STEPS" "Cloud credentials" "Optional — stored in profile + mise env when you use this client."
  echo ""

  if $import_existing && [[ ${#aws_profiles[@]} -gt 0 ]]; then
    AWS_PROFILE_NAME=$(pick_one "AWS profile for '$PROFILE_NAME'?" "None / skip" "${aws_profiles[@]}")
    [[ "$AWS_PROFILE_NAME" == "None / skip" ]] && AWS_PROFILE_NAME=""
    [[ -n "$AWS_PROFILE_NAME" ]] && success "AWS profile: $AWS_PROFILE_NAME"
  fi
  [[ -z "$AWS_PROFILE_NAME" ]] && AWS_PROFILE_NAME=$(ask "AWS profile name (leave blank to skip)")

  # ── Azure ───────────────────────────────────────────────────────────────
  if $import_existing && [[ ${#azure_subs[@]} -gt 0 ]]; then
    AZURE_SUBSCRIPTION=$(pick_one "Azure subscription for '$PROFILE_NAME'?" "None / skip" "${azure_subs[@]}")
    [[ "$AZURE_SUBSCRIPTION" == "None / skip" ]] && AZURE_SUBSCRIPTION=""
    [[ -n "$AZURE_SUBSCRIPTION" ]] && AZURE_TENANT=$(ask "Azure tenant ID (leave blank to skip)")
  else
    AZURE_SUBSCRIPTION=$(ask "Azure subscription ID (leave blank to skip)")
    [[ -n "$AZURE_SUBSCRIPTION" ]] && AZURE_TENANT=$(ask "Azure tenant ID (leave blank to skip)")
  fi

  # ── GCP ─────────────────────────────────────────────────────────────────
  if $import_existing && [[ ${#gcp_projects[@]} -gt 0 ]]; then
    GCP_PROJECT=$(pick_one "GCP project for '$PROFILE_NAME'?" "None / skip" "${gcp_projects[@]}")
    [[ "$GCP_PROJECT" == "None / skip" ]] && GCP_PROJECT=""
    [[ -n "$GCP_PROJECT" ]] && GCP_ACCOUNT=$(ask "GCP account email (leave blank to skip)")
  else
    GCP_PROJECT=$(ask "GCP project ID (leave blank to skip)")
    [[ -n "$GCP_PROJECT" ]] && GCP_ACCOUNT=$(ask "GCP account email (leave blank to skip)")
  fi

  # ── kubectl ─────────────────────────────────────────────────────────────
  if $import_existing && [[ ${#kube_contexts[@]} -gt 0 ]]; then
    KUBE_CONTEXT=$(pick_one "kubectl context for '$PROFILE_NAME'?" "None / skip" "${kube_contexts[@]}")
    [[ "$KUBE_CONTEXT" == "None / skip" ]] && KUBE_CONTEXT=""
    [[ -n "$KUBE_CONTEXT" ]] && success "kubectl context: $KUBE_CONTEXT"
  else
    KUBE_CONTEXT=$(ask "kubectl context (leave blank to skip)")
  fi
  echo ""

  # ── Secrets ─────────────────────────────────────────────────────────────
  ctx_setup_step 6 "$SETUP_STEPS" "Secrets" "Stored in Keychain, pass, or ~/.ctx/secrets — never in the .conf file."
  local _sec_label
  _sec_label="$(ctx_secret_store_label)"
  bold "  Storage: $_sec_label"
  echo ""
  dim "  Security note: if your machine is compromised while unlocked, local secrets can still be exfiltrated."
  dim "  Best practice: add only what this client/project needs, rotate regularly, and avoid broad long-lived tokens."
  echo ""
  case "$(ctx_effective_secret_provider)" in
    keychain) dim "  Values you enter here go into Keychain." ;;
    pass) dim "  Values you enter here go into pass (ctx/<profile>/<KEY>)." ;;
    *) dim "  Values you enter here go into ~/.ctx/secrets/<profile>/<KEY> (0600)." ;;
  esac
  dim "  They are exported by ctx use and by mise hooks.enter (when mise runs)."
  if [[ "$(ctx_effective_secret_provider)" == "pass" ]] && ! command -v pass &>/dev/null; then
    warn "  'pass' CLI not found. Install pass or set: ctx config secret-provider auto"
  fi
  echo ""

  secret_mode=$(pick_one \
    "How should secrets be handled for this setup?" \
    "Skip for now (recommended on shared/untrusted machines)" \
    "Add selected secrets now (manual, one by one)")
  [[ -z "$secret_mode" ]] && secret_mode="Skip for now (recommended on shared/untrusted machines)"

  if [[ "$secret_mode" == "Add selected secrets now (manual, one by one)" ]]; then
    _maybe_secret() {
      local key="$1" prompt="$2"
      is_valid_env_key "$key" || { warn "Skipping invalid key '$key'"; return 1; }
      if ask_yn "$prompt?" "n"; then
        local val
        val=$(ask_secret "Value for $key")
        if [[ -n "$val" ]]; then
          _ctx_setup_queue_secret "$key" "$val"
        fi
      fi
    }

    _maybe_secret "GH_TOKEN"      "Store a GitHub personal access token"
    _maybe_secret "NPM_TOKEN"     "Store an npm registry token"
    _maybe_secret "DOCKER_TOKEN"  "Store a Docker Hub token"

    while ask_yn "Add another secret key?" "n"; do
      local ckey
      ckey=$(ask "Key name (e.g. STRIPE_SECRET_KEY)")
      [[ -z "$ckey" ]] && break
      if ! is_valid_env_key "$ckey"; then
        warn "Invalid key '$ckey'. Use [A-Za-z_][A-Za-z0-9_]*."
        continue
      fi
      local cval
      cval=$(ask_secret "Value for $ckey")
      if [[ -n "$cval" ]]; then
        _ctx_setup_queue_secret "$ckey" "$cval"
      fi
    done
  else
    dim "  Skipping secret storage for now."
    dim "  You can add later with: ctx secret set ${PROFILE_NAME} <KEY>"
  fi
  echo ""

  # ── Non-secret env vars ─────────────────────────────────────────────────
  ctx_setup_step 7 "$SETUP_STEPS" "Non-secret env vars" "Written into mise.toml (visible in the repo if committed — no API keys)."
  if ask_yn "Add non-secret env vars (e.g. NODE_ENV=development)?" "n"; then
    while :; do
      local env_key env_val
      env_key=$(ask "Env key (leave blank to stop)")
      [[ -z "$env_key" ]] && break
      if ! is_valid_env_key "$env_key"; then
        warn "Invalid key '$env_key'. Use [A-Za-z_][A-Za-z0-9_]*."
        continue
      fi
      env_val=$(ask "Value for $env_key")
      EXTRA_ENVS+="${env_key}=${env_val}"$'\n'
    done
  fi
  echo ""

  fi  # end full interactive wizard (not clone/extend)

  fi  # end interactive path (not --config)

  local _review_auto="$CTX_SETUP_AUTO_YES"
  if $CTX_SETUP_BATCH; then
    [[ "$(ctx_setup_cfg_truthy "$(ctx_setup_cfg_get "$CTX_SETUP_CONFIG_PATH" AUTO_CONFIRM false)")" == "1" ]] \
      && _review_auto=1
  fi

  if ! _ctx_setup_dry_run; then
    local _imp=0
    $import_existing && _imp=1
    ctx_setup_review_confirm "$_review_auto" "$PROFILE_NAME" "$GIT_NAME" "$GIT_EMAIL" "$WORK_DIR" \
      "$_imp" "${SSH_KEY_PATH:-}" "${GITHUB_USER:-}" "${AWS_PROFILE_NAME:-}" \
      "${AZURE_SUBSCRIPTION:-}" "${AZURE_TENANT:-}" "${GCP_PROJECT:-}" "${GCP_ACCOUNT:-}" "${KUBE_CONTEXT:-}" \
      || die "Aborted before write."
  fi

  # ~/.ctx is created only now, after the review, so a cancelled run leaves no trace.
  if ! _ctx_setup_dry_run; then
    ctx_init_dirs
  elif [[ ! -d "$CTX_DIR" || ! -d "$CTX_PROFILES_DIR" || ! -d "${CTX_DIR}/backups" || ! -f "$CTX_CONFIG" ]]; then
    _ctx_setup_dry "create $CTX_DIR"
  fi

  # Secrets are stored only now, after the review (dry-run: listed only).
  _ctx_setup_store_secrets

  # ── Dry-run preview ─────────────────────────────────────────────────────
  if _ctx_setup_dry_run; then
    bold "  [DRY RUN] — nothing written\n"
    echo "  Would create:"
    dim "    $CTX_PROFILES_DIR/${PROFILE_NAME}.conf"
    dim "    $HOME/.config/git/ctx-${PROFILE_NAME}"
    if [[ -n "$WORK_DIR" && ! -f "$WORK_DIR/mise.toml" ]]; then
      dim "    $WORK_DIR/mise.toml"
    fi
    if [[ -n "${SSH_KEY_PATH:-}" ]] && [[ -f "$SSH_KEY_PATH" || "$SSH_KEY_GENERATED" == "1" ]]; then
      dim "    $CTX_SSH_CONFIG  (host block: github-${PROFILE_NAME})"
    fi
    if [[ -n "$WORK_DIR" ]]; then
      dim "    ~/.gitconfig  (includeIf block)"
    fi
    echo ""
    return 0
  fi

  # ── Write everything ────────────────────────────────────────────────────
  local _bf
  for _bf in "$HOME/.gitconfig" "$HOME/.config/git/ctx-${PROFILE_NAME}" "$CTX_SSH_CONFIG"; do
    backup_file "$_bf" || die "Could not back up $_bf"
  done

  _write_all \
    "$PROFILE_NAME" "$GIT_NAME" "$GIT_EMAIL" "$WORK_DIR" \
    "$GITHUB_USER"  "$SSH_KEY_PATH" \
    "$AWS_PROFILE_NAME" "$AZURE_SUBSCRIPTION" "$AZURE_TENANT" \
    "$GCP_PROJECT" "$GCP_ACCOUNT" "$KUBE_CONTEXT" \
    "${SECRET_KEYS[*]+"${SECRET_KEYS[*]}"}" "$EXTRA_ENVS" \
    "${SIGNING_FORMAT:-}" "${SIGNING_KEY:-}" || return 1

  # ── Final summary ────────────────────────────────────────────────────────
  echo ""
  if _ctx_setup_scope_clone && [[ -z "$CTX_SETUP_EXTEND" ]]; then
    if $HAS_GUM; then
      gum style \
        --border rounded --border-foreground 78 \
        --padding "0 2" --margin "1 0" \
        "Clone profile '${PROFILE_NAME}' ready" \
        "$(dim "Clone:    ctx clone -p ${PROFILE_NAME} git@github.com:ORG/REPO.git")" \
        "$(dim "Or:       git clone git@github-${PROFILE_NAME}:ORG/REPO.git")" \
        "$(dim "Extend:   ctx setup --extend ${PROFILE_NAME}  (git, folder, cloud, secrets)")" \
        "$(dim "Verify:   ctx verify ${PROFILE_NAME}")"
    else
      success "Clone profile '${PROFILE_NAME}' ready."
      info "Clone:  ctx clone -p $PROFILE_NAME git@github.com:ORG/REPO.git"
      info "Or:     git clone git@github-${PROFILE_NAME}:ORG/REPO.git"
      info "Later:  ctx setup --extend $PROFILE_NAME"
      info "Verify: ctx verify $PROFILE_NAME"
    fi
  elif [[ -n "$CTX_SETUP_EXTEND" ]]; then
    success "Profile '${PROFILE_NAME}' updated."
    info "Check:  ctx status"
    info "Verify: ctx verify $PROFILE_NAME"
  else
    local clone_note="Outside ${WORK_DIR:-its folder}, git@github.com won't use this profile's key."
    if git config --file "$HOME/.config/git/ctx-${PROFILE_NAME}" \
        --get-all "url.git@github-${PROFILE_NAME}:.insteadOf" &>/dev/null; then
      clone_note="Inside ${WORK_DIR}, plain git@github.com URLs use this profile's key too."
    fi
    if $HAS_GUM; then
      gum style \
        --border rounded --border-foreground 78 \
        --padding "0 2" --margin "1 0" \
        "Profile '${PROFILE_NAME}' created" \
        "$(dim "Activate: ctx use ${PROFILE_NAME}")" \
        "$(dim "Check:    ctx status")" \
        "$(dim "Clone:    git clone git@github-${PROFILE_NAME}:OWNER/REPO.git")" \
        "$(dim "          ${clone_note}")" \
        "$(dim "Verify:   ctx verify ${PROFILE_NAME}")" \
        "$(dim "Issues:   ctx doctor")"
    else
      success "Profile '${BOLD}${PROFILE_NAME}${RESET}${GREEN}' created."
      info "Activate: ctx use $PROFILE_NAME"
      info "Check:    ctx status"
      info "Clone:    git clone git@github-${PROFILE_NAME}:OWNER/REPO.git"
      dim "  ${clone_note}"
      info "Verify:   ctx verify $PROFILE_NAME"
      info "Issues:   ctx doctor"
    fi
  fi
  echo ""
}

# Reference: ctx setup --help | ctx help setup | ctx import --help
cmd_setup_help() {
  local ex_url="https://raw.githubusercontent.com/Hei-Tech-Inc/ctx/main/examples/setup.noninteractive.conf.example"
  if $HAS_GUM; then
    gum style --border rounded --border-foreground 99 --padding "1 2" --margin "1 0" \
      "$(gum style --bold "ctx setup — reference")" \
      "" \
      "$(gum style --faint "Commands")" \
      "  ctx setup  ·  ctx import  ·  ctx add   (same wizard)" \
      "  ctx setup --help    ctx help setup   (this screen)" \
      "" \
      "$(gum style --faint "Interactive")" \
      "  • In a client workspace, check Git identity or manage the client. In an unowned checkout, choose or create a client." \
      "  • Ctrl+C cancels where supported." \
      "" \
      "$(gum style --faint "Flags")" \
      "  --scope clone|full   clone = SSH host + ctx clone only; add rest with --extend" \
      "  --extend NAME        Add git / folder / cloud / secrets to an existing profile" \
      "  --config FILE     KEY=value file (non-interactive)" \
      "  -y  --yes         Skip final confirmation (typical with --config in CI)" \
      "  ctx --dry-run setup …   Preview only (no profile files or SSH keys)" \
      "" \
      "$(gum style --faint "Config keys (FILE)")" \
      "  SETUP_SCOPE=clone|full   (clone: GIT_* optional; WORK_DIR optional; SSH required)" \
      "  PROFILE_NAME  GIT_NAME  GIT_EMAIL" \
      "  WORK_DIR=/abs/path   OR   WORK_MODE=current | path | new" \
      "     path → EXISTING_PATH=…     new → WORK_SLUG=… (under ctx work-root)" \
      "  IMPORT_MODE=auto | manual      SSH_MODE=generate | existing | skip" \
      "  Optional: GITHUB_USER  AWS_PROFILE_NAME  AZURE_*  GCP_*  KUBE_CONTEXT" \
      "  SIGNING_FORMAT=ssh | gpg | none   SIGNING_KEY=…  (ssh defaults to the profile's SSH key)" \
      "  SECRETS_MODE=skip  (only batch value — then: ctx secret set <profile> KEY)" \
      "  AUTO_CONFIRM=true   OVERWRITE=true  (when replacing an existing profile)" \
      "" \
      "$(gum style --faint "Example")" \
      "  Repo: examples/setup.noninteractive.conf.example" \
      "  Raw:  $ex_url" \
      "" \
      "$(gum style --faint "After setup")" \
      "  ctx use <name>    ctx verify <name>    ctx doctor"
  else
    bold "ctx setup — reference"
    echo ""
    echo "Commands:  ctx setup  |  ctx import  |  ctx add"
    echo "           ctx setup --help    ctx help setup"
    echo ""
    bold "Interactive"
    echo "  • In a client workspace, check Git identity or manage the client. In an unowned checkout, choose or create a client."
    echo ""
    bold "Flags"
    echo "  --scope clone|full   clone = SSH + ctx clone; extend later with --extend NAME"
    echo "  --extend NAME        Add features to an existing profile (interactive)"
    echo "  --config FILE     Non-interactive KEY=value file"
    echo "  -y  --yes         Skip final confirmation"
    echo "  ctx --dry-run setup …   Preview only"
    echo ""
    bold "Config file keys"
    echo "  SETUP_SCOPE=clone|full, PROFILE_NAME, GIT_NAME, GIT_EMAIL"
    echo "  WORK_DIR=… or WORK_MODE=current|path|new (+ EXISTING_PATH or WORK_SLUG)"
    echo "  IMPORT_MODE, SSH_MODE, optional cloud + GITHUB_USER"
    echo "  SIGNING_FORMAT=ssh|gpg|none, SIGNING_KEY (ssh defaults to the profile's SSH key)"
    echo "  SECRETS_MODE=skip, AUTO_CONFIRM, OVERWRITE"
    echo ""
    bold "Example"
    echo "  examples/setup.noninteractive.conf.example"
    echo "  $ex_url"
    echo ""
    bold "After setup"
    echo "  ctx use <name>    ctx verify <name>    ctx doctor"
  fi
  echo ""
}

cmd_add() { cmd_import "$@"; }

# ─── Generate SSH key, pause for GitHub ────────────────────────────────────
_gen_ssh_key() {
  local key_path="$1" comment="$2"

  if [[ -f "$key_path" ]]; then
    warn "Key exists at $key_path — skipping generation."
    return 0
  fi
  if _ctx_setup_dry_run; then
    _ctx_setup_dry "generate SSH key $key_path"
    return 0
  fi

  local passphrase=""
  if ask_yn "Protect this SSH key with a passphrase?" "y"; then
    passphrase=$(ask_secret "Passphrase (leave blank to use none)")
  fi
  # ssh-keygen does not create ~/.ssh (as the batch path).
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh" 2>/dev/null || true
  ssh-keygen -t ed25519 -C "$comment" -f "$key_path" -N "$passphrase" -q \
    || _dsetup_die "ssh-keygen failed for $key_path"
  chmod 600 "$key_path"
  success "SSH key generated: $key_path"
  echo ""
  bold "  Add this public key to GitHub:"
  echo ""
  cat "${key_path}.pub"
  echo ""
  info "Open: https://github.com/settings/ssh/new"
  ask "Press Enter after adding the key to GitHub..."
}

# ─── Write everything to disk ─────────────────────────────────────────────
_write_all() {
  local profile="$1"   git_name="$2"  git_email="$3"  work_dir="$4"
  local github_user="$5" ssh_key="$6"
  local aws="$7"  azure_sub="$8"  azure_tenant="$9"
  local gcp="${10}" gcp_acct="${11}" kube="${12}"
  local secret_keys="${13}" extra_envs="${14}"
  local signing_format="${15:-}" signing_key="${16:-}"
  [[ "$signing_format" == ssh && -z "$signing_key" ]] && signing_key="$ssh_key"
  if [[ -n "$signing_format" && -z "$signing_key" ]]; then
    warn "Commit signing skipped: no key (SSH signing needs an SSH key for this profile)"
    signing_format=""
  fi

  # A step that cannot write prints an error instead of its success line;
  # the other steps still run, and setup then exits 1.
  local _wfail=0 _rc

  # 1. Profile .conf — metadata only, no secrets
  mkdir -p "$CTX_PROFILES_DIR"
  {
    printf '# ctx profile: %s\n' "$profile"
    printf '# Generated: %s\n' "$(date)"
    printf '# Secrets: configured provider (auto/keychain/file/pass). Env vars are in mise.toml.\n\n'
    printf 'PROFILE_NAME=%q\n' "$profile"
    printf 'GIT_NAME=%q\n' "$git_name"
    printf 'GIT_EMAIL=%q\n' "$git_email"
    printf 'WORK_DIR=%q\n' "$work_dir"
    printf 'GITHUB_USER=%q\n' "$github_user"
    printf 'SSH_KEY_PATH=%q\n' "$ssh_key"
    printf 'AWS_PROFILE_NAME=%q\n' "$aws"
    printf 'AZURE_SUBSCRIPTION=%q\n' "$azure_sub"
    printf 'AZURE_TENANT=%q\n' "$azure_tenant"
    printf 'GCP_PROJECT=%q\n' "$gcp"
    printf 'GCP_ACCOUNT=%q\n' "$gcp_acct"
    printf 'KUBE_CONTEXT=%q\n' "$kube"
    printf 'SECRET_KEYS=%q\n' "$secret_keys"
    printf 'EXTRA_ENVS=%q\n' "$extra_envs"
    printf 'SIGNING_FORMAT=%q\n' "$signing_format"
    printf 'SIGNING_KEY=%q\n' "$signing_key"
  } 2>/dev/null >"$CTX_PROFILES_DIR/${profile}.conf" \
    || { error "Could not write $CTX_PROFILES_DIR/${profile}.conf"; exit 1; }
  chmod 600 "$CTX_PROFILES_DIR/${profile}.conf"
  success "Profile config written"

  # 2. Git identity file (used by includeIf)
  mkdir -p "$HOME/.config/git"
  local git_identity_file="$HOME/.config/git/ctx-${profile}"
  if ! { : > "$git_identity_file" && git config --file "$git_identity_file" user.name "$git_name"; }; then
    error "Could not write $git_identity_file"
    return 1
  fi
  if is_sensible_git_email "$git_email"; then
    git config --file "$git_identity_file" user.email "$git_email" || { error "Could not write $git_identity_file"; return 1; }
    success "Git identity file: ~/.config/git/ctx-${profile}"
  else
    warn "Skipped git email in identity file (invalid): $git_email"
    success "Git identity file: ~/.config/git/ctx-${profile} (name only — fix email and re-run setup)"
  fi
  ctx_git_identity_set_signing "$git_identity_file" "$signing_format" "$signing_key"
  if [[ "$signing_format" == ssh ]]; then
    success "Commits signed with SSH key: $signing_key"
    info "  Add ${signing_key%.pub}.pub on GitHub as a *signing* key: gh ssh-key add ${signing_key%.pub}.pub --type signing"
  elif [[ "$signing_format" == openpgp ]]; then
    success "Commits signed with GPG key: $signing_key"
  fi

  # 3. ~/.gitconfig includeIf — only one line added, deduped
  if [[ -n "$work_dir" ]]; then
    _rc=0
    gitconfig_add_include "$work_dir" "$HOME/.config/git/ctx-${profile}" || _rc=$?
    case "$_rc" in
      0) success "gitconfig includeIf added for $work_dir" ;;
      1) dim  "  gitconfig includeIf already present" ;;
      *) error "Could not write $HOME/.gitconfig"; _wfail=1 ;;
    esac
  fi

  # 4. SSH host block → ~/.ssh/ctx_config (not ~/.ssh/config directly)
  if [[ -n "$ssh_key" && -f "$ssh_key" ]]; then
    local ssh_host="github-${profile}"
    _rc=0
    ctx_ssh_add_host "$ssh_host" "$ssh_key" || _rc=$?
    case "$_rc" in
      0) success "SSH host '$ssh_host' → ~/.ssh/ctx_config" ;;
      1) dim "  SSH host '$ssh_host' already in ctx_config" ;;
      *) error "Could not write $CTX_SSH_CONFIG"; _wfail=1 ;;
    esac
    if [[ -n "$work_dir" ]]; then
      ctx_git_identity_set_rewrite "$profile"
      info "  Inside $work_dir, git@github.com: URLs use $ssh_host automatically"
    else
      info "  Clone repos: git clone git@github-${profile}:org/repo.git"
    fi
  fi

  # 5. mise.toml in work dir
  if [[ -n "$work_dir" ]]; then
    mkdir -p "$work_dir"
    if [[ -f "$work_dir/mise.toml" ]]; then
      dim "  mise.toml kept (already exists): $work_dir/mise.toml"
    elif generate_mise_toml \
        "$profile" "$work_dir" "$git_name" "$git_email" \
        "$aws" "$azure_sub" "$gcp" "$kube" \
        "$secret_keys" "$extra_envs"
    then
      success "mise.toml generated: $work_dir/mise.toml"
    else
      error "Could not write $work_dir/mise.toml"
      _wfail=1
    fi
    if [[ -f "$work_dir/mise.toml" ]]; then
      if command -v mise &>/dev/null; then
        info "  mise will auto-activate when you cd into $work_dir"
      else
        warn "  mise not installed — run 'ctx doctor' for install help"
      fi
    fi
  fi
  [[ "$_wfail" == 0 ]] || exit 1
  ctx_shortcuts_after_setup "$profile"
}
