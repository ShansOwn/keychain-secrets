#!/usr/bin/env zsh
# shellcheck shell=bash   # ShellCheck has no zsh mode; this file sticks to syntax both shells accept where practical
# On-demand secrets for zsh, stored in a dedicated macOS keychain.
# One command: secrets <init|set|ls|rm|attach|detach|run|backup|lock|help>
# Override either one in ~/.zshrc, before sourcing this file.
: "${SECRETS_KEYCHAIN:=$HOME/Library/Keychains/secrets.keychain-db}"
: "${SECRETS_DIR:=$HOME/.config/keychain-secrets}"   # holds variable NAMES only, no values

_secret-help() {
  cat <<'USAGE'
usage: secrets <command> [args]

  init                        create the keychain (once); asks for location and auto-lock time
  set <profile> [VAR...]      add or update values (asks for each value, hidden)
  ls [profile]                list profiles, or the variable names in a profile
  attach <profile>            load a profile into the current shell
  detach <profile>            remove a profile from the current shell
  run <profile> <command...>  run one command with the profile loaded
  rm <profile> <VAR>          delete one variable
  backup [file]               save the keychain and variable names to a .tar.gz
  lock                        lock the keychain now
  help                        show this help
USAGE
}

# Ask the user for one value: _secret-prompt [-s] <variable> <prompt>
# -s hides what is typed. Returns non-zero at end of input.
# This is the only place where zsh and bash differ for reading input.
_secret-prompt() {
  local -a _flags=()
  local _silent="" _rc
  if [[ $1 == -s ]]; then _silent=1; _flags+=(-s); shift; fi
  if [[ -n ${ZSH_VERSION-} ]]; then
    read -r "${_flags[@]}" "$1?$2"
  else
    read -r "${_flags[@]}" -p "$2" "$1"
  fi
  _rc=$?
  if [[ -n $_silent && -t 0 ]]; then echo >&2; fi
  return $_rc
}

_secret-need-keychain() {
  [[ -f $SECRETS_KEYCHAIN ]] && return 0
  echo "keychain not found: $SECRETS_KEYCHAIN" >&2
  echo "create it with: secrets init" >&2
  return 1
}

# create the keychain; asks for its location and the auto-lock time
_secret-init() {
  local target minutes secs msg name olddir re_int='^[0-9]+$'
  _secret-prompt target "Keychain path or name [$SECRETS_KEYCHAIN]: " || return 1
  target=${target:-$SECRETS_KEYCHAIN}
  # shellcheck disable=SC2088  # matching a literal "~/" on purpose
  [[ $target == "~/"* ]] && target="$HOME/${target#\~/}"
  [[ $target == */* ]] || target="$HOME/Library/Keychains/$target"
  [[ $target == /* ]] || { echo "use an absolute path or a plain name" >&2; return 1; }
  [[ $target == *.keychain-db ]] || target="${target%.keychain}.keychain-db"
  if [[ -f $target ]]; then
    echo "keychain already exists: $target (nothing changed)"
    return 0
  fi
  _secret-prompt minutes "Auto-lock after how many minutes? (0 = only on sleep) [15]: " || return 1
  minutes=${minutes:-15}
  [[ $minutes =~ $re_int ]] || { echo "not a number: $minutes" >&2; return 1; }
  secs=$(( minutes * 60 ))

  mkdir -p "${target%/*}" || return
  security create-keychain "$target" || return   # asks for a new password
  if (( secs )); then
    security set-keychain-settings -l -u -t $secs "$target" || return
    msg="locks on sleep and after $minutes minutes"
  else
    security set-keychain-settings -l "$target" || return
    msg="locks on sleep only"
  fi
  echo "created $target ($msg)"

  # a non-default location: use it now, and say how to keep it
  if [[ $target != "$SECRETS_KEYCHAIN" ]]; then
    name=${target##*/}
    name=${name%.keychain-db}
    olddir=$SECRETS_DIR
    SECRETS_KEYCHAIN=$target
    [[ $SECRETS_DIR == "$HOME/.config/keychain-secrets" ]] && SECRETS_DIR="$HOME/.config/keychain-secrets-$name"
    echo "This shell uses it now. For new shells, add these lines to ~/.zshrc, above the source line:"
    echo "  SECRETS_KEYCHAIN=\"$SECRETS_KEYCHAIN\""
    [[ $SECRETS_DIR == "$olddir" ]] || echo "  SECRETS_DIR=\"$SECRETS_DIR\""
  fi
}

# internal: ask for one value and store it
_secret-set-one() {
  local profile=$1 var=$2 value hex
  local re_profile='^[A-Za-z0-9_-]+$' re_var='^[A-Za-z_][A-Za-z0-9_]*$'
  [[ $profile =~ $re_profile ]] || { echo "bad profile name: $profile" >&2; return 1; }
  [[ $var =~ $re_var ]] || { echo "bad variable name: $var" >&2; return 1; }
  _secret-prompt -s value "Value for $var: "
  [[ -n $value ]] || { echo "empty value, nothing saved" >&2; return 1; }
  hex=$(printf '%s' "$value" | xxd -p | tr -d '\n')
  # sent over stdin so the value never shows up in `ps`
  print -r -- "add-generic-password -U -s env/$profile -a $var -X $hex \"$SECRETS_KEYCHAIN\"" | security -i
  [[ $(security find-generic-password -s "env/$profile" -a "$var" -w "$SECRETS_KEYCHAIN") == "$value" ]] ||
    { echo "save failed" >&2; return 1; }
  mkdir -p "$SECRETS_DIR"
  grep -qx -- "$var" "$SECRETS_DIR/$profile" 2>/dev/null || echo "$var" >> "$SECRETS_DIR/$profile"
}

_secret-set() {
  local profile=$1 name
  [[ -n $profile ]] || { echo "usage: secrets set <profile> [VAR...]" >&2; return 1; }
  _secret-need-keychain || return
  shift
  if (( $# )); then
    for name; do _secret-set-one "$profile" "$name" || return; done
  else
    while _secret-prompt name "Variable name (empty to finish): " && [[ -n $name ]]; do
      _secret-set-one "$profile" "$name" || return
    done
  fi
}

_secret-ls() {
  [[ -d $SECRETS_DIR ]] || return 0
  if [[ -n $1 ]]; then
    [[ -f $SECRETS_DIR/$1 ]] || { echo "unknown profile: $1" >&2; return 1; }
    cat "$SECRETS_DIR/$1"
  else
    ls "$SECRETS_DIR"
  fi
}

_secret-rm() {
  local profile=$1 var=$2 rest
  [[ -n $profile && -n $var ]] || { echo "usage: secrets rm <profile> <VAR>" >&2; return 1; }
  _secret-need-keychain || return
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
  _secret-need-keychain || return
  [[ -n $profile && -f $SECRETS_DIR/$profile ]] || { echo "unknown profile: $profile" >&2; return 1; }
  while IFS= read -r var <&3; do
    [[ -n $var ]] || continue
    value=$(security find-generic-password -s "env/$profile" -a "$var" -w "$SECRETS_KEYCHAIN") || return
    export "$var=$value"
    echo "+$var"
  done 3< "$SECRETS_DIR/$profile"
}

_secret-detach() {
  local profile=$1 var
  [[ -n $profile && -f $SECRETS_DIR/$profile ]] || { echo "unknown profile: $profile" >&2; return 1; }
  while IFS= read -r var; do
    [[ -n $var ]] || continue
    unset "$var"
  done < "$SECRETS_DIR/$profile"
}

# runs in a subshell, so the parent shell stays clean
_secret-run() (
  [[ $# -ge 2 ]] || { echo "usage: secrets run <profile> <command...>" >&2; return 1; }
  _secret-attach "$1" >/dev/null && shift && "$@"
)

# Save the keychain file and the variable-name lists into one .tar.gz.
# usage: _secret-backup [file-or-folder]   (default: ~/secrets-backup-DATE.tar.gz)
_secret-backup() {
  local out=$1 stamp dir stage answer profiles vars rc
  _secret-need-keychain || return
  if [[ $SECRETS_KEYCHAIN == */login.keychain* ]]; then
    echo "backing up the login keychain is not supported: it holds all your passwords" >&2
    return 1
  fi

  stamp="secrets-backup-$(date +%F).tar.gz"
  if [[ -z $out ]]; then
    out="$HOME/$stamp"
  else
    # shellcheck disable=SC2088  # matching a literal "~/" on purpose
    [[ $out == "~/"* ]] && out="$HOME/${out#\~/}"
    [[ $out == /* ]] || out="$PWD/$out"
    if [[ -d $out ]]; then
      out="${out%/}/$stamp"
    elif [[ $out == */ ]]; then
      echo "folder does not exist: $out" >&2
      return 1
    fi
    case $out in
      *.tar.gz|*.tgz) ;;
      *) out="$out.tar.gz" ;;
    esac
  fi
  dir=${out%/*}
  [[ -n $dir ]] || dir=/
  [[ -d $dir ]] || { echo "folder does not exist: $dir" >&2; return 1; }

  if [[ -e $out ]]; then
    _secret-prompt answer "$out already exists. Overwrite? [y/N] "
    [[ $answer == [yY]* ]] || { echo "not overwritten" >&2; return 1; }
  fi

  # collect everything in a private temporary folder, then pack it
  stage=$(mktemp -d) || return
  chmod 700 "$stage"
  mkdir "$stage/keychain" "$stage/index"
  rc=0
  cp -p "$SECRETS_KEYCHAIN" "$stage/keychain/" || rc=1
  if [[ -d $SECRETS_DIR ]]; then
    find "$SECRETS_DIR" -maxdepth 1 -type f -exec cp -p {} "$stage/index/" \; || rc=1
  fi
  printf '%s\n' \
    "tool: keychain-secrets" \
    "created: $(date '+%F %T')" \
    "keychain: ${SECRETS_KEYCHAIN##*/}" \
    "original_keychain_path: $SECRETS_KEYCHAIN" \
    "original_index_dir: $SECRETS_DIR" > "$stage/manifest.txt"
  if (( rc == 0 )); then
    ( umask 077; COPYFILE_DISABLE=1 tar -czf "$out" -C "$stage" . ) || rc=1
  fi
  command rm -rf "$stage"
  (( rc == 0 )) || { echo "backup failed" >&2; return 1; }

  chmod 600 "$out"
  tar -tzf "$out" >/dev/null || { echo "backup check failed: $out" >&2; return 1; }
  profiles=$(find "$SECRETS_DIR" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')
  vars=$(find "$SECRETS_DIR" -maxdepth 1 -type f -exec cat {} + 2>/dev/null | grep -c .)
  echo "backup written: $out ($(du -h "$out" | cut -f1); $profiles profile(s), $vars variable name(s))"
  echo "It holds your encrypted keychain. You need the keychain password to use it."
}

_secret-lock() {
  local answer
  _secret-need-keychain || return
  if [[ $SECRETS_KEYCHAIN == */login.keychain* ]]; then
    _secret-prompt answer "That is your login keychain. Lock it anyway? [y/N] "
    [[ $answer == [yY]* ]] || return 1
  fi
  security lock-keychain "$SECRETS_KEYCHAIN"
}

secrets() {
  local cmd=$1
  (( $# )) && shift
  case $cmd in
    init)          _secret-init ;;
    set|add)       _secret-set "$@" ;;
    ls|list)       _secret-ls "$@" ;;
    rm|remove)     _secret-rm "$@" ;;
    backup)        _secret-backup "$@" ;;
    attach)        _secret-attach "$@" ;;
    detach)        _secret-detach "$@" ;;
    run)           _secret-run "$@" ;;
    lock)          _secret-lock ;;
    ""|help|-h|--help) _secret-help ;;
    *) echo "secrets: unknown command: $cmd" >&2; _secret-help >&2; return 1 ;;
  esac
}

# shortcut: `secret` works the same as `secrets`
secret() { secrets "$@"; }