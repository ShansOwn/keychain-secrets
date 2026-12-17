# On-demand secrets for zsh, stored in a dedicated macOS keychain.
# One command: secrets <set|ls|rm|attach|detach|run|lock|help>
SECRETS_KEYCHAIN="$HOME/Library/Keychains/secrets.keychain-db"
SECRETS_DIR="$HOME/.config/keychain-secrets"   # holds variable NAMES only, no values

_secret-help() {
  cat <<'USAGE'
usage: secrets <command> [args]

  set <profile> [VAR...]      add or update values (asks for each value, hidden)
  ls [profile]                list profiles, or the variable names in a profile
  attach <profile>            load a profile into the current shell
  detach <profile>            remove a profile from the current shell
  run <profile> <command...>  run one command with the profile loaded
  rm <profile> <VAR>          delete one variable
  lock                        lock the keychain now
  help                        show this help
USAGE
}

# internal: ask for one value and store it
_secret-set-one() {
  local profile=$1 var=$2 value hex
  [[ $profile =~ '^[A-Za-z0-9_-]+$' ]] || { echo "bad profile name: $profile" >&2; return 1 }
  [[ $var =~ '^[A-Za-z_][A-Za-z0-9_]*$' ]] || { echo "bad variable name: $var" >&2; return 1 }
  read -rs "value?Value for $var: "; echo
  [[ -n $value ]] || { echo "empty value, nothing saved" >&2; return 1 }
  hex=$(printf '%s' "$value" | xxd -p | tr -d '\n')
  # sent over stdin so the value never shows up in `ps`
  print -r -- "add-generic-password -U -s env/$profile -a $var -X $hex \"$SECRETS_KEYCHAIN\"" | security -i
  [[ $(security find-generic-password -s "env/$profile" -a "$var" -w "$SECRETS_KEYCHAIN") == "$value" ]] ||
    { echo "save failed" >&2; return 1 }
  mkdir -p "$SECRETS_DIR"
  grep -qx -- "$var" "$SECRETS_DIR/$profile" 2>/dev/null || echo "$var" >> "$SECRETS_DIR/$profile"
}

_secret-set() {
  local profile=$1 name
  [[ -n $profile ]] || { echo "usage: secrets set <profile> [VAR...]" >&2; return 1 }
  shift
  if (( $# )); then
    for name; do _secret-set-one "$profile" "$name" || return; done
  else
    while read -r "name?Variable name (empty to finish): " && [[ -n $name ]]; do
      _secret-set-one "$profile" "$name" || return
    done
  fi
}

_secret-ls() {
  [[ -d $SECRETS_DIR ]] || return 0
  if [[ -n $1 ]]; then
    [[ -f $SECRETS_DIR/$1 ]] || { echo "unknown profile: $1" >&2; return 1 }
    cat "$SECRETS_DIR/$1"
  else
    ls "$SECRETS_DIR"
  fi
}

_secret-rm() {
  local profile=$1 var=$2 rest
  [[ -n $profile && -n $var ]] || { echo "usage: secrets rm <profile> <VAR>" >&2; return 1 }
  security delete-generic-password -s "env/$profile" -a "$var" "$SECRETS_KEYCHAIN" >/dev/null || return
  rest=$(grep -vx -- "$var" "$SECRETS_DIR/$profile")
  if [[ -n $rest ]]; then
    print -r -- "$rest" >| "$SECRETS_DIR/$profile"
  else
    command rm -f "$SECRETS_DIR/$profile"   # last variable removed
  fi
}

_secret-attach() {
  local profile=$1 var value
  [[ -n $profile && -f $SECRETS_DIR/$profile ]] || { echo "unknown profile: $profile" >&2; return 1 }
  for var in ${(f)"$(<$SECRETS_DIR/$profile)"}; do
    value=$(security find-generic-password -s "env/$profile" -a "$var" -w "$SECRETS_KEYCHAIN") || return
    export "$var=$value"
    echo "+$var"
  done
}

_secret-detach() {
  local profile=$1 var
  [[ -n $profile && -f $SECRETS_DIR/$profile ]] || { echo "unknown profile: $profile" >&2; return 1 }
  for var in ${(f)"$(<$SECRETS_DIR/$profile)"}; do unset "$var"; done
}

# runs in a subshell, so the parent shell stays clean
_secret-run() (
  [[ $# -ge 2 ]] || { echo "usage: secrets run <profile> <command...>" >&2; return 1 }
  _secret-attach "$1" >/dev/null && shift && "$@"
)

_secret-lock() { security lock-keychain "$SECRETS_KEYCHAIN" }

secrets() {
  local cmd=$1
  (( $# )) && shift
  case $cmd in
    set|add)       _secret-set "$@" ;;
    ls|list)       _secret-ls "$@" ;;
    rm|remove)     _secret-rm "$@" ;;
    attach)        _secret-attach "$@" ;;
    detach)        _secret-detach "$@" ;;
    run)           _secret-run "$@" ;;
    lock)          _secret-lock ;;
    ""|help|-h|--help) _secret-help ;;
    *) echo "secrets: unknown command: $cmd" >&2; _secret-help >&2; return 1 ;;
  esac
}

# shortcut: `secret` works the same as `secrets`
secret() { secrets "$@" }
