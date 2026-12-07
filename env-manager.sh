#!/usr/bin/env bash

# Ephemeral environment manager. Source this file so exported variables remain
# available in the current shell after the menu closes.

if [[ -z ${BASH_VERSION:-} || ${BASH_VERSINFO[0]} -lt 4 ]]; then
  printf 'env-manager requires Bash 4 or newer.\n' >&2
  return 1 2>/dev/null || exit 1
fi

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  printf 'This script must be sourced:\n  source %q\n' "$0" >&2
  exit 1
fi

# Do not discard active session metadata if this file is sourced again.
if ! declare -p _EM_APP >/dev/null 2>&1; then
  declare -gA _EM_APP=()
  declare -gA _EM_SECRET=()
  declare -gA _EM_ORIGINAL_STATE=()
  declare -gA _EM_ORIGINAL_VALUE=()
  declare -gA _EM_ORIGINAL_EXPORTED=()
  declare -ga _EM_KEY_ORDER=()
  declare -ga _EM_APP_ORDER=()
fi

_EM_UI_ACTIVE=0
_EM_UI_LEFT=0
_EM_UI_INTERRUPTED=0
_EM_UI_TRAPS=0
_EM_TTY_STATE=''
_EM_FRAME_WIDTH=76
_EM_FRAME_PADDING=3

_EM_LOGO=(
  '███████╗███████╗███╗   ███╗'
  '██╔════╝██╔════╝████╗ ████║'
  '█████╗  █████╗  ██╔████╔██║'
  '██╔══╝  ██╔══╝  ██║╚██╔╝██║'
  '███████╗███████╗██║ ╚═╝ ██║'
  '╚══════╝╚══════╝╚═╝     ╚═╝'
  ''
  'ephemeral environment manager'
)

_em_ui_start() {
  _EM_UI_INTERRUPTED=0
  _EM_TTY_STATE=''
  [[ -t 0 && -t 1 ]] || return
  _EM_TTY_STATE=$(_em_stty -g 2>/dev/null) || _EM_TTY_STATE=''
  # Do not replace traps owned by the parent shell. In that uncommon case the
  # plain UI avoids creating terminal state that this script cannot own safely.
  if [[ -n $(trap -p INT) || -n $(trap -p TERM) ]]; then
    return
  fi
  _EM_UI_TRAPS=1
  trap '_em_ui_interrupt' INT TERM
  _EM_UI_ACTIVE=1
  printf '\033[?1049h'
}

_em_stty() {
  if [[ -x /usr/bin/stty ]]; then
    /usr/bin/stty "$@"
  elif [[ -x /bin/stty ]]; then
    /bin/stty "$@"
  else
    return 127
  fi
}

_em_ui_restore_terminal() {
  [[ -n $_EM_TTY_STATE ]] && _em_stty "$_EM_TTY_STATE" 2>/dev/null || :
  (( _EM_UI_ACTIVE )) && printf '\033[?1049l'
  _EM_UI_ACTIVE=0
}

_em_ui_interrupt() {
  _EM_UI_INTERRUPTED=1
  _em_ui_restore_terminal
}

_em_ui_stop() {
  _em_ui_restore_terminal
  if (( _EM_UI_TRAPS )); then
    trap - INT TERM
    _EM_UI_TRAPS=0
  fi
  _EM_UI_INTERRUPTED=0
  _EM_TTY_STATE=''
}

_em_sanitize_display() {
  local _em_input=$1 _em_output='' _em_char _em_code _em_i
  for ((_em_i = 0; _em_i < ${#_em_input}; _em_i++)); do
    _em_char=${_em_input:_em_i:1}
    printf -v _em_code '%d' "'$_em_char"
    if ((_em_code >= 32 && _em_code != 127 && ! (_em_code >= 128 && _em_code <= 159))); then
      _em_output+=$_em_char
    fi
  done
  printf '%s' "$_em_output"
}

_em_screen() {
  local _em_title=$1 _em_block _em_line _em_segment _em_cols _em_rows _em_top
  local _em_frame_width _em_inner_width _em_i _em_content_height
  local _em_logo_height=0 _em_logo_left _em_border _em_padding
  local _em_lamp='' _em_cell
  local -a _em_raw_lines=() _em_lines=()
  shift
  if [[ ${1-} == --lamp ]]; then
    case $2 in 31|32|33) _em_lamp=$2 ;; esac
    shift 2
  fi

  for _em_block in "$@"; do
    while IFS= read -r _em_line; do
      _em_line=$(_em_sanitize_display "$_em_line")
      _em_raw_lines+=("$_em_line")
    done <<< "$_em_block"
  done

  if (( ! _EM_UI_ACTIVE )); then
    printf '\n%s\n' "$_em_title"
    for _em_line in "${_em_raw_lines[@]}"; do printf '%s\n' "$_em_line"; done
    return
  fi

  [[ ${COLUMNS:-} =~ ^[0-9]+$ ]] && _em_cols=$COLUMNS || _em_cols=80
  [[ ${LINES:-} =~ ^[0-9]+$ ]] && _em_rows=$LINES || _em_rows=24
  _em_frame_width=$_EM_FRAME_WIDTH
  ((_em_frame_width > _em_cols - 2)) && _em_frame_width=$((_em_cols - 2))
  ((_em_frame_width < 12)) && _em_frame_width=12
  _em_padding=$_EM_FRAME_PADDING
  ((_em_frame_width < 2 * _em_padding + 4)) && _em_padding=1
  _em_inner_width=$((_em_frame_width - 2 - 2 * _em_padding))

  for _em_line in "$_em_title" '' "${_em_raw_lines[@]}"; do
    if [[ -z $_em_line ]]; then
      _em_lines+=('')
      continue
    fi
    while ((${#_em_line} > _em_inner_width)); do
      _em_segment=${_em_line:0:_em_inner_width}
      _em_lines+=("$_em_segment")
      _em_line=${_em_line:_em_inner_width}
    done
    _em_lines+=("$_em_line")
  done

  _EM_UI_LEFT=$(((_em_cols - _em_frame_width) / 2))
  ((_EM_UI_LEFT < 0)) && _EM_UI_LEFT=0
  [[ $_em_title == 'Environment Manager' ]] && _em_logo_height=$((${#_EM_LOGO[@]} + 1))
  _em_content_height=$((${#_em_lines[@]} + 4 + _em_logo_height))
  _em_top=$(((_em_rows - _em_content_height) / 2))
  ((_em_top < 0)) && _em_top=0
  printf -v _em_border '%*s' "$((_em_frame_width - 2))" ''
  _em_border=${_em_border// /-}

  printf '\033[2J\033[H'
  for ((_em_i = 0; _em_i < _em_top; _em_i++)); do printf '\n'; done
  if ((_em_logo_height)); then
    for _em_line in "${_EM_LOGO[@]}"; do
      _em_logo_left=$(((_em_cols - ${#_em_line}) / 2))
      ((_em_logo_left < 0)) && _em_logo_left=0
      printf '%*s%s\n' "$_em_logo_left" '' "$_em_line"
    done
    printf '\n'
  fi
  printf '%*s+%s+\n' "$_EM_UI_LEFT" '' "$_em_border"
  printf '%*s|%*s|\n' "$_EM_UI_LEFT" '' "$((_em_frame_width - 2))" ''
  for _em_line in "${_em_lines[@]}"; do
    printf -v _em_cell '%-*s' "$_em_inner_width" "$_em_line"
    if [[ -n $_em_lamp && $_em_cell == '*'* ]]; then
      # Colour only the trusted marker, after sanitizing and padding the text.
      printf -v _em_cell '\033[%sm●\033[0m%s' "$_em_lamp" "${_em_cell:1}"
    fi
    printf '%*s|%*s%s%*s|\n' \
      "$_EM_UI_LEFT" '' "$_em_padding" '' "$_em_cell" "$_em_padding" ''
  done
  printf '%*s|%*s|\n' "$_EM_UI_LEFT" '' "$((_em_frame_width - 2))" ''
  printf '%*s+%s+\n' "$_EM_UI_LEFT" '' "$_em_border"
  _EM_UI_LEFT=$((_EM_UI_LEFT + 1 + _em_padding))
}

_em_read() {
  local _em_name=$1 _em_prompt=$2 _em_silent=${3:-0} _em_status
  (( _EM_UI_INTERRUPTED )) && return 130
  if (( _EM_UI_ACTIVE )); then
    printf '%*s' "$_EM_UI_LEFT" ''
  fi
  if (( _em_silent )); then
    read -r -s -p "$_em_prompt" "$_em_name"
    _em_status=$?
    [[ -n $_EM_TTY_STATE ]] && _em_stty "$_EM_TTY_STATE" 2>/dev/null || :
  else
    read -r -p "$_em_prompt" "$_em_name"
    _em_status=$?
  fi
  (( _EM_UI_INTERRUPTED )) && return 130
  return "$_em_status"
}

_em_pause() {
  local _em_ignored
  _em_read _em_ignored 'Press Enter to return to the main menu...'
}

_em_valid_key() {
  [[ $1 =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]
}

_em_safe_key() {
  case $1 in
    PATH|CDPATH|IFS|LD_PRELOAD|LD_LIBRARY_PATH|LD_AUDIT|BASH_ENV|ENV|\
    GCONV_PATH|GLIBC_TUNABLES|LOCPATH|NLSPATH|BASH_LOADABLES_PATH|\
    PROMPT_COMMAND|PS0|PS1|PS2|PS4|HISTFILE|HISTCONTROL|HOME|SHELL|USER|\
    SHELLOPTS|BASHOPTS|BASH_XTRACEFD|BASH_COMPAT|GLOBIGNORE|INPUTRC|TMOUT|\
    OPTIND|RANDOM|SRANDOM|SECONDS|LINENO|BASHPID|BASH_SUBSHELL|EUID|UID|\
    PPID|FUNCNAME|BASH_SOURCE|BASH_LINENO|GROUPS|DIRSTACK|PIPESTATUS|\
    LANG|LC_*|COLUMNS|LINES|\
    _EM_*|_em_*|em_*|env_manager)
      return 1
      ;;
  esac
  return 0
}

_em_safe_attributes() {
  local _em_declaration _em_flags
  if _em_declaration=$(declare -p "$1" 2>/dev/null); then
    _em_flags=${_em_declaration#declare -}
    _em_flags=${_em_flags%% *}
    if [[ $_em_flags == *[aArn]* ]]; then
      printf '%s is an array, read-only variable, or nameref and cannot be managed.\n' "$1" >&2
      return 1
    fi
  fi
  return 0
}

_em_valid_app() {
  [[ -n $1 && $(_em_sanitize_display "$1") == "$1" ]]
}

_em_app_prefix() {
  local _em_prefix=${1^^}
  _em_prefix=${_em_prefix//[^A-Z0-9_]/_}
  while [[ $_em_prefix == *__* ]]; do
    _em_prefix=${_em_prefix//__/_}
  done
  _em_prefix=${_em_prefix#_}
  _em_prefix=${_em_prefix%_}
  [[ -n $_em_prefix ]] || _em_prefix=APP
  printf 'EM_%s_' "$_em_prefix"
}

_em_has_app() {
  local _em_app_name=$1 _em_var_name
  for _em_var_name in "${!_EM_APP[@]}"; do
    [[ ${_EM_APP[$_em_var_name]} == "$_em_app_name" ]] && return 0
  done
  return 1
}

_em_remember_app() {
  local _em_app_name=$1 _em_existing
  for _em_existing in "${_EM_APP_ORDER[@]}"; do
    [[ $_em_existing == "$_em_app_name" ]] && return
  done
  _EM_APP_ORDER+=("$_em_app_name")
}

_em_remember_key() {
  local _em_var_name=$1 _em_existing
  for _em_existing in "${_EM_KEY_ORDER[@]}"; do
    [[ $_em_existing == "$_em_var_name" ]] && return
  done
  _EM_KEY_ORDER+=("$_em_var_name")
}

em_set() {
  local _em_declaration _em_flags

  if ! _em_valid_app "${1-}"; then
    printf 'Application name is required and cannot contain control characters.\n' >&2
    return 1
  fi
  if ! _em_valid_key "${2-}"; then
    printf 'Invalid variable name: %s\n' "${2-}" >&2
    return 1
  fi
  if ! _em_safe_key "$2"; then
    printf 'Refusing to manage reserved or shell-critical variable: %s\n' "$2" >&2
    return 1
  fi
  if [[ ${4:-0} != 0 && ${4:-0} != 1 ]]; then
    printf 'Secret flag must be 0 or 1.\n' >&2
    return 1
  fi
  if [[ -v _EM_APP[$2] && ${_EM_APP[$2]} != "$1" ]]; then
    printf '%s is already managed under %s.\n' "$2" "${_EM_APP[$2]}" >&2
    return 1
  fi
  _em_safe_attributes "$2" || return 1

  if [[ ! -v _EM_APP[$2] ]]; then
    if _em_declaration=$(declare -p "$2" 2>/dev/null); then
      _em_flags=${_em_declaration#declare -}
      _em_flags=${_em_flags%% *}
      _EM_ORIGINAL_STATE[$2]=set
      _EM_ORIGINAL_VALUE[$2]=${!2}
      [[ $_em_flags == *x* ]] && _EM_ORIGINAL_EXPORTED[$2]=1 || _EM_ORIGINAL_EXPORTED[$2]=0
    else
      _EM_ORIGINAL_STATE[$2]=unset
      _EM_ORIGINAL_VALUE[$2]=''
      _EM_ORIGINAL_EXPORTED[$2]=0
    fi
    _em_remember_app "$1"
    _em_remember_key "$2"
  fi

  declare -gx -- "$2=$3" || return 1
  _EM_APP[$2]=$1
  _EM_SECRET[$2]=${4:-0}
}

_em_restore_key() {
  [[ -v _EM_APP[$1] ]] || return 1
  _em_safe_attributes "$1" || return 1

  if [[ ${_EM_ORIGINAL_STATE[$1]} == set ]]; then
    if [[ ${_EM_ORIGINAL_EXPORTED[$1]} == 1 ]]; then
      declare -gx -- "$1=${_EM_ORIGINAL_VALUE[$1]}" || return 1
    else
      declare -g +x -- "$1=${_EM_ORIGINAL_VALUE[$1]}" || return 1
    fi
  else
    unset -v "$1" || return 1
  fi

  unset '_EM_APP[$1]' '_EM_SECRET[$1]' '_EM_ORIGINAL_STATE[$1]'
  unset '_EM_ORIGINAL_VALUE[$1]' '_EM_ORIGINAL_EXPORTED[$1]'
}

em_delete_key() {
  if [[ ! -v _EM_APP[${1-}] ]]; then
    printf '%s is not managed by env-manager.\n' "${1-}" >&2
    return 1
  fi
  _em_restore_key "$1"
}

em_delete_app() {
  local _em_app_name=${1-} _em_var_name _em_failed=0 _em_found=0
  for _em_var_name in "${_EM_KEY_ORDER[@]}"; do
    if [[ -v _EM_APP[$_em_var_name] && ${_EM_APP[$_em_var_name]} == "$_em_app_name" ]]; then
      _em_found=1
      _em_restore_key "$_em_var_name" || _em_failed=1
    fi
  done
  if (( ! _em_found )); then
    printf 'No managed application named %s.\n' "$_em_app_name" >&2
    return 1
  fi
  return "$_em_failed"
}

em_delete_all() {
  local _em_var_name _em_failed=0
  for _em_var_name in "${_EM_KEY_ORDER[@]}"; do
    if [[ -v _EM_APP[$_em_var_name] ]]; then
      _em_restore_key "$_em_var_name" || _em_failed=1
    fi
  done
  return "$_em_failed"
}

_em_list() {
  local _em_app_name _em_var_name _em_found=0 _em_display_value
  for _em_app_name in "${_EM_APP_ORDER[@]}"; do
    _em_has_app "$_em_app_name" || continue
    _em_found=1
    printf '\n[%s]\n' "$(_em_sanitize_display "$_em_app_name")"
    for _em_var_name in "${_EM_KEY_ORDER[@]}"; do
      [[ -v _EM_APP[$_em_var_name] && ${_EM_APP[$_em_var_name]} == "$_em_app_name" ]] || continue
      if [[ ${_EM_SECRET[$_em_var_name]} == 1 ]]; then
        _em_display_value='********'
      else
        _em_display_value=$(_em_sanitize_display "${!_em_var_name}")
      fi
      printf '  %s=%s\n' "$_em_var_name" "$_em_display_value"
    done
  done
  if (( ! _em_found )); then
    printf 'No variables are currently managed.\n'
  fi
}

_em_confirm() {
  local _em_prompt=$1 _em_answer
  _em_read _em_answer "$_em_prompt [y/N] "
  [[ $_em_answer == [yY] || $_em_answer == [yY][eE][sS] ]]
}

_em_add_menu() {
  local _em_app_name _em_var_name _em_input_key _em_value _em_secret
  local _em_answer _em_naming _em_prefix
  _em_screen 'Add or update variables' \
    'Use an existing application name to add or replace its variables.' ''
  _em_read _em_app_name 'Application/system name: ' || return
  if ! _em_valid_app "$_em_app_name"; then
    _em_screen 'Add or update variables' \
      'Application name is required and cannot contain control characters.' ''
    _em_pause
    return
  fi

  _em_prefix=$(_em_app_prefix "$_em_app_name")
  while (( !_EM_UI_INTERRUPTED )); do
    _em_screen 'Variable naming' '1. Original name (recommended)' "2. Prefix with $_em_prefix" ''
    _em_read _em_naming 'Choose an option [1]: ' || return
    case ${_em_naming:-1} in
      1) _em_naming=original; break ;;
      2) _em_naming=prefixed; break ;;
      *) ;;
    esac
  done

  while (( !_EM_UI_INTERRUPTED )); do
    _em_screen 'Add or update variables' "Application: $_em_app_name" "Naming: $_em_naming" ''
    _em_read _em_input_key 'Variable name: ' || return
    if ! _em_valid_key "$_em_input_key"; then
      _em_screen 'Invalid variable name' \
        'Use letters, numbers, and underscores.' \
        'Do not start with a number.' ''
      _em_pause
      continue
    fi
    if [[ $_em_naming == prefixed ]]; then
      _em_var_name=${_em_prefix}${_em_input_key}
    else
      _em_var_name=$_em_input_key
    fi
    if [[ -v _EM_APP[$_em_var_name] ]]; then
      if [[ ${_EM_APP[$_em_var_name]} != "$_em_app_name" ]]; then
        _em_screen 'Variable already managed' \
          "$_em_var_name belongs to ${_EM_APP[$_em_var_name]}." ''
        _em_pause
        continue
      fi
      _em_screen 'Replace variable' "Exported name: $_em_var_name" ''
      _em_confirm "$_em_var_name already exists. Replace it?" || continue
    fi

    while (( !_EM_UI_INTERRUPTED )); do
      _em_screen 'Set variable' "Application: $_em_app_name" "Exported name: $_em_var_name" ''
      _em_read _em_answer 'Is this value secret? [y/n] ' || return
      [[ $_em_answer == [yYnN] ]] && break
      _em_screen 'Invalid selection' 'Enter y or n.' ''
      _em_pause
    done
    if [[ $_em_answer == [yY] ]]; then
      _em_secret=1
      _em_read _em_value 'Value: ' 1 || return
      printf '\n'
    else
      _em_secret=0
      _em_read _em_value 'Value: ' || return
    fi

    if em_set "$_em_app_name" "$_em_var_name" "$_em_value" "$_em_secret"; then
      _em_screen 'Variable exported' "$_em_var_name is active in this shell." ''
    fi
    _em_confirm 'Add another variable to this application?' || break
  done
}

_em_choose_key() {
  local _em_app_name=${1-} _em_var_name _em_choice _em_index=1
  local -a _em_choices=() _em_lines=()
  for _em_var_name in "${_EM_KEY_ORDER[@]}"; do
    [[ -v _EM_APP[$_em_var_name] ]] || continue
    [[ -z $_em_app_name || ${_EM_APP[$_em_var_name]} == "$_em_app_name" ]] || continue
    _em_choices+=("$_em_var_name")
    _em_lines+=("$_em_index. $_em_var_name (${_EM_APP[$_em_var_name]})")
    ((_em_index++))
  done
  ((${#_em_choices[@]})) || return 1
  _em_lines+=('' 'B. Back')
  _em_screen 'Choose a variable' "${_em_lines[@]}" ''
  _em_read _em_choice 'Choose a variable: ' || return 2
  [[ $_em_choice == [bB] ]] && return 2
  [[ $_em_choice =~ ^[0-9]+$ && _em_choice -ge 1 && _em_choice -le ${#_em_choices[@]} ]] || return 1
  REPLY=${_em_choices[_em_choice-1]}
}

_em_choose_app() {
  local _em_app_name _em_choice _em_index=1
  local -a _em_choices=() _em_lines=()
  for _em_app_name in "${_EM_APP_ORDER[@]}"; do
    _em_has_app "$_em_app_name" || continue
    _em_choices+=("$_em_app_name")
    _em_lines+=("$_em_index. $_em_app_name")
    ((_em_index++))
  done
  ((${#_em_choices[@]})) || return 1
  _em_lines+=('' 'B. Back')
  _em_screen 'Choose an application' "${_em_lines[@]}" ''
  _em_read _em_choice 'Choose an application: ' || return 2
  [[ $_em_choice == [bB] ]] && return 2
  [[ $_em_choice =~ ^[0-9]+$ && _em_choice -ge 1 && _em_choice -le ${#_em_choices[@]} ]] || return 1
  REPLY=${_em_choices[_em_choice-1]}
}

_em_delete_menu() {
  local _em_choice _em_target _em_listing _em_status
  while (( !_EM_UI_INTERRUPTED )); do
    _em_listing=$(_em_list)
    _em_screen 'Delete variables' "$_em_listing" '' \
      '1. Variable' '2. Application/system' '3. All' '' 'B. Back' ''
    _em_read _em_choice 'Choose an option: ' || return
    case $_em_choice in
      1)
        _em_choose_key
        _em_status=$?
        ((_em_status == 2)) && continue
        ((_em_status == 0)) || { printf 'No selection made.\n'; continue; }
        _em_target=$REPLY
        _em_confirm "Restore and remove $_em_target?" && em_delete_key "$_em_target"
        ;;
      2)
        _em_choose_app
        _em_status=$?
        ((_em_status == 2)) && continue
        ((_em_status == 0)) || { printf 'No selection made.\n'; continue; }
        _em_target=$REPLY
        _em_confirm "Restore all variables under $_em_target?" && em_delete_app "$_em_target"
        ;;
      3)
        if _em_confirm 'Restore and remove ALL managed variables?'; then
          em_delete_all
          return
        fi
        ;;
      [bB]) return ;;
      *) printf 'Invalid option.\n' ;;
    esac
  done
}

_em_launch() {
  local _em_name=$1 _em_executable _em_status
  _em_executable=$(type -P "$_em_name")
  if [[ -z $_em_executable ]]; then
    _em_screen 'Application unavailable' \
      "Could not find $_em_name in PATH." ''
    _em_pause
    return 127
  fi

  _em_ui_stop
  "$_em_executable"
  _em_status=$?
  _em_ui_start
  return "$_em_status"
}

_em_oc_ipv4() {
  local _em_octet
  local -a _em_octets
  [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  IFS=. read -r -a _em_octets <<< "$1"
  for _em_octet in "${_em_octets[@]}"; do
    [[ $_em_octet == 0 || $_em_octet != 0* ]] && (( 10#$_em_octet <= 255 )) || return 1
  done
}

_em_oc_default_host() {
  local _em_ip _em_line _em_candidate
  if _em_ip=$(command ip -o -4 addr show dev tailscale0 2>/dev/null); then
    while IFS= read -r _em_line; do
      if [[ $_em_line =~ [[:space:]]inet[[:space:]]([^/]+)/ ]]; then
        _em_candidate=${BASH_REMATCH[1]}
        if _em_oc_ipv4 "$_em_candidate"; then
          printf '%s\n' "$_em_candidate"
          return
        fi
      fi
    done <<< "$_em_ip"
  fi
  if _em_ip=$(command tailscale ip -4 2>/dev/null) && _em_oc_ipv4 "$_em_ip"; then
    printf '%s\n' "$_em_ip"
  else
    printf '0.0.0.0\n'
  fi
}

_em_oc_valid_port() {
  [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$1 <= 65535 ))
}

_em_oc_config() {
  local _em_host _em_port _em_password _em_default _em_key IFS=
  _em_default=$(_em_oc_default_host)
  _em_screen 'Configure OpenCode server' \
    '0.0.0.0 listens on all IPv4 interfaces. Check your firewall before use.' ''
  _em_read _em_host "Listener IPv4 address [$_em_default]: " || return 1
  _em_host=${_em_host:-$_em_default}
  _em_oc_ipv4 "$_em_host" || { printf 'Enter a valid IPv4 address.\n' >&2; return 1; }
  _em_read _em_port 'Listener port: ' || return 1
  _em_oc_valid_port "$_em_port" || { printf 'Enter a port from 1 to 65535.\n' >&2; return 1; }
  for _em_key in OC_HOST OC_PORT OPENCODE_PASSWORD; do
    if [[ -v _EM_APP[$_em_key] && ${_EM_APP[$_em_key]} != OpenCode ]]; then
      printf '%s is managed by another application.\n' "$_em_key" >&2
      return 1
    fi
    _em_safe_attributes "$_em_key" || return 1
  done
  _em_read _em_password 'OpenCode password: ' 1 || return 1
  printf '\n'
  [[ -n $_em_password ]] || { printf 'A password is required.\n' >&2; return 1; }
  em_set OpenCode OC_HOST "$_em_host" 0 &&
    em_set OpenCode OC_PORT "$_em_port" 0 &&
    em_set OpenCode OPENCODE_PASSWORD "$_em_password" 1
}

_em_oc_directory() {
  local _em_dir=$1
  case $_em_dir in
    '~') _em_dir=${HOME:?} ;;
    '~/'*) _em_dir=${HOME:?}/${_em_dir:2} ;;
    /*) ;;
    *) _em_dir=$PWD/$_em_dir ;;
  esac
  # Resolve in a subshell without changing the pane's working directory.
  (builtin cd -- "$_em_dir" 2>/dev/null && printf '%s\n' "$PWD")
}

_em_oc_context() {
  local _em_environment _em_path _em_key IFS=
  for _em_key in REX_ENVIRONMENT OPENCODE_PATH; do
    if [[ -v _EM_APP[$_em_key] && ${_EM_APP[$_em_key]} != OpenCode ]]; then
      printf '%s is managed by another application.\n' "$_em_key" >&2
      return 1
    fi
    _em_safe_attributes "$_em_key" || return 1
  done
  _em_screen 'Configure server context' \
    'REX_ENVIRONMENT is a non-secret label. PATH is the working directory.' \
    'Leave either field blank to clear it. A blank PATH uses the current directory.' ''
  _em_read _em_environment 'REX_ENVIRONMENT: ' || return 1
  _em_read _em_path 'PATH (working directory): ' || return 1
  if [[ -n $_em_path ]] && ! _em_oc_directory "$_em_path" >/dev/null; then
    printf 'OpenCode working directory does not exist or cannot be entered.\n' >&2
    return 1
  fi
  em_set OpenCode REX_ENVIRONMENT "$_em_environment" 0 &&
    em_set OpenCode OPENCODE_PATH "$_em_path" 0
}

_em_oc_active() {
  local _em_jobs
  [[ ${_EM_OC_OWNER-} == "$BASHPID" && ${_EM_OC_PID-} =~ ^[1-9][0-9]*$ ]] || return 1
  _em_jobs=$(jobs -p)
  [[ $'\n'$_em_jobs$'\n' == *$'\n'"$_EM_OC_PID"$'\n'* ]] &&
    kill -0 "$_EM_OC_PID" 2>/dev/null
}

_em_oc_port_available() {
  local _em_port=$1 _em_allow_pid=${2-} _em_listeners _em_line _em_status
  if builtin type -P ss >/dev/null; then
    _em_listeners=$(command ss -H -ltnp "sport = :$_em_port" 2>/dev/null) || return 2
    [[ -z $_em_listeners ]] && return 0
    [[ -n $_em_allow_pid ]] || return 1
    while IFS= read -r _em_line; do
      [[ $_em_line == *"pid=$_em_allow_pid,"* ]] || return 1
      _em_line=${_em_line//"pid=$_em_allow_pid,"/}
      [[ $_em_line != *pid=* ]] || return 1
    done <<< "$_em_listeners"
  elif builtin type -P lsof >/dev/null; then
    if _em_listeners=$(command lsof -nP -a "-iTCP:$_em_port" -sTCP:LISTEN -Fp 2>&1); then
      [[ -n $_em_allow_pid && $_em_listeners == "p$_em_allow_pid" ]]
    else
      _em_status=$?
      [[ $_em_status == 1 && -z $_em_listeners ]] || return 2
    fi
  else
    return 2
  fi
}

_em_oc_check_port() {
  local _em_status
  if _em_oc_port_available "$@"; then
    return 0
  else
    _em_status=$?
    if (( _em_status == 1 )); then
      printf 'TCP port %s already has a listener.\n' "$1" >&2
    else
      printf 'Cannot inspect TCP listeners; check ss or lsof.\n' >&2
    fi
    return 1
  fi
}

_em_oc_new_log() {
  (umask 077; mktemp "${TMPDIR:-/tmp}/eem-opencode.XXXXXXXX")
}

_em_oc_stop() {
  local _em_pid _em_log _em_attempt _em_phase
  _em_oc_active || { printf 'This shell has no running OpenCode child.\n'; return 1; }
  _em_pid=$_EM_OC_PID
  _em_log=${_EM_OC_LOG-}
  if [[ -z $_em_log || ! -O $_em_log || ! -f $_em_log || -L $_em_log ||
        $(command stat -c '%a:%h' "$_em_log" 2>/dev/null ||
          command stat -f '%Lp:%l' "$_em_log" 2>/dev/null) != 600:1 ]]; then
    _em_log=$(_em_oc_new_log) || { printf 'Cannot create private launcher log.\n' >&2; return 1; }
  fi
  printf 'Stop requested for child PID %s\n' "$_em_pid" >> "$_em_log" || return 1
  for _em_phase in TERM KILL; do
    _em_oc_active || break
    if [[ $_em_phase == KILL ]]; then
      printf 'Child PID %s did not exit after SIGTERM; sending SIGKILL.\n' "$_em_pid"
      printf 'Sending SIGKILL to child PID %s\n' "$_em_pid" >> "$_em_log" || return 1
    fi
    if ! kill -s "$_em_phase" "$_em_pid" 2>/dev/null && _em_oc_active; then
      printf 'Cannot send SIG%s to the tracked child.\n' "$_em_phase" >&2
      return 1
    fi
    for ((_em_attempt=0; _em_attempt<50; _em_attempt++)); do
      _em_oc_active || break
      sleep 0.1
    done
  done
  if _em_oc_active; then
    printf 'The tracked child is still alive after SIGKILL.\n' >&2
    return 1
  fi
  wait "$_em_pid" 2>/dev/null || :
  unset _EM_OC_PID _EM_OC_OWNER _EM_OC_HOST _EM_OC_PORT _EM_OC_LOG
  printf 'Stopped child PID %s\n' "$_em_pid" >> "$_em_log" || return 1
  printf 'Stopped OpenCode child PID %s. Launcher log: %s\n' "$_em_pid" "$_em_log"
}

_em_oc_configured() {
  _em_oc_ipv4 "${OC_HOST-}" && _em_oc_valid_port "${OC_PORT-}" &&
    [[ -n ${OPENCODE_PASSWORD-} ]]
}

_em_oc_run() {
  local _em_mode=$1 _em_exe _em_log _em_old_pid= _em_dir=
  if _em_oc_active; then
    if [[ $_em_mode == start ]]; then
      printf 'This shell already has a running OpenCode child. Use Restart.\n' >&2
      return 1
    fi
    _em_old_pid=$_EM_OC_PID
  fi
  if ! _em_oc_configured; then
    printf 'Configure the OpenCode address, port, and password first.\n' >&2
    return 1
  fi
  # Resolve an executable, regardless of shell aliases or functions named type.
  _em_exe=$(builtin type -P opencode) ||
    { printf "No OpenCode executable found on this shell's PATH.\n" >&2; return 1; }
  if [[ -n ${OPENCODE_PATH-} ]]; then
    _em_dir=$(_em_oc_directory "$OPENCODE_PATH") || {
      printf 'OpenCode working directory does not exist or cannot be entered.\n' >&2
      return 1
    }
    # Keep a binary found through a relative shell PATH entry valid after cd.
    [[ $_em_exe == /* ]] || _em_exe=$PWD/$_em_exe
  fi
  if [[ -n $_em_old_pid && $OC_PORT == "${_EM_OC_PORT-}" ]]; then
    _em_oc_check_port "$OC_PORT" "$_em_old_pid" || return 1
  else
    _em_oc_check_port "$OC_PORT" || return 1
  fi
  _em_log=$(_em_oc_new_log) ||
    { printf 'Cannot create private launcher log.\n' >&2; return 1; }
  printf '%s requested (port %s)\n' "$_em_mode" "$OC_PORT" > "$_em_log" || return 1

  if [[ -n $_em_old_pid ]] && _em_oc_active; then
    _em_oc_stop || return 1
    _em_oc_check_port "$OC_PORT" || return 1
  fi
  # OpenCode can print the password at startup. Never capture its output.
  (
    [[ -z $_em_dir ]] || builtin cd -- "$_em_dir" || exit 1
    export OPENCODE_PASSWORD
    [[ ! -v REX_ENVIRONMENT ]] || export REX_ENVIRONMENT
    exec "$_em_exe" serve --hostname "$OC_HOST" --port "$OC_PORT"
  ) </dev/null >/dev/null 2>&1 &
  _EM_OC_PID=$!
  _EM_OC_OWNER=$BASHPID
  _EM_OC_HOST=$OC_HOST
  _EM_OC_PORT=$OC_PORT
  _EM_OC_LOG=$_em_log
  printf 'Started child PID %s (readiness not checked)\n' "$_EM_OC_PID" >> "$_em_log"
  printf 'OpenCode child PID: %s. Launcher log: %s\n' "$_EM_OC_PID" "$_em_log"
}

_em_oc_use_colour() {
  (( _EM_UI_ACTIVE )) && [[ -t 1 && ! -v NO_COLOR && ${TERM-} != dumb ]]
}

_em_oc_screen() {
  local _em_label _em_colour _em_endpoint=''
  local _em_environment=${REX_ENVIRONMENT:-'(unset)'} _em_path=${OPENCODE_PATH:-'(current directory)'}
  local -a _em_lamp=()
  if _em_oc_active; then
    _em_label=Running _em_colour=32
    if _em_oc_ipv4 "${_EM_OC_HOST-}" && _em_oc_valid_port "${_EM_OC_PORT-}"; then
      _em_endpoint=" $_EM_OC_HOST:$_EM_OC_PORT"
    fi
  elif _em_oc_configured; then
    _em_label=Stopped _em_colour=31
    _em_endpoint=" $OC_HOST:$OC_PORT"
  else
    _em_label='Not configured' _em_colour=33
  fi
  if _em_oc_use_colour; then
    _em_lamp=(--lamp "$_em_colour")
    _em_label="* $_em_label"
  else
    _em_label="[$_em_label]"
  fi
  [[ ${_EM_SECRET[REX_ENVIRONMENT]-} == 1 ]] && _em_environment='********'
  [[ ${_EM_SECRET[OPENCODE_PATH]-} == 1 ]] && _em_path='********'
  _em_screen 'Manage OpenCode server' "${_em_lamp[@]}" "$_em_label$_em_endpoint" \
    "REX_ENVIRONMENT: $_em_environment" "PATH (working directory): $_em_path" '' \
    '1. Configure server' '2. Start server' '3. Restart server' '4. Stop server' \
    '5. Configure server context' '' 'B. Back' ''
}

_em_oc_menu() {
  local _em_choice _em_trace=0
  # Keep secret assignments and expansions out of xtrace in this submenu.
  [[ $- == *x* ]] && _em_trace=1
  set +x
  while (( !_EM_UI_INTERRUPTED )); do
    _em_oc_screen
    _em_read _em_choice 'Choose an option: ' || break
    case $_em_choice in
      1) _em_oc_config || : ;;
      2) _em_oc_run start || : ;;
      3) _em_oc_run restart || : ;;
      4) _em_oc_stop || : ;;
      5) _em_oc_context || : ;;
      [bB]) break ;;
      *) continue ;;
    esac
    _em_read _em_choice 'Press Enter to return to the server menu...' || break
  done
  (( _em_trace )) && set -x
  return 0
}

env_manager() {
  local _em_choice _em_listing
  _em_ui_start
  while (( !_EM_UI_INTERRUPTED )); do
    _em_screen 'Environment Manager' \
      '1. List variables' \
      '2. Add or update variables' \
      '3. Delete variables' \
      '' \
      '4. Launch OpenCode' \
      '5. Launch Grok' \
      '6. Manage OpenCode server' \
      '' 'E. Exit menu' ''
    _em_read _em_choice 'Choose an option: ' || break
    case $_em_choice in
      1)
        _em_listing=$(_em_list)
        _em_screen 'Managed variables' "$_em_listing" ''
        _em_pause
        ;;
      2) _em_add_menu ;;
      3) _em_delete_menu ;;
      4) _em_launch opencode ;;
      5) _em_launch grok ;;
      6) _em_oc_menu ;;
      [eE]) break ;;
      *) ;;
    esac
  done
  _em_ui_stop
}

env_manager
