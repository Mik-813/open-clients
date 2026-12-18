# Reusable split-pane Bash selector (Tokyo Night palette).
# Dependencies: bash 4.3+ (namerefs, mapfile), tput, fold, stty.
#
# Usage:
#   COMMANDS=(dev stop destroy help)
#   DESCS=("Start dev..." "Stop..." "Destroy..." "Help...")
#   if tui_select "myapp runner" COMMANDS DESCS; then
#     echo "Selected: $TUI_SELECTED"
#   fi

_TN_BG_BAR=$'\033[48;2;31;35;53m'
_TN_BG_LEFT=$'\033[48;2;22;22;30m'
_TN_BG_RIGHT=$'\033[48;2;26;27;38m'
_TN_BG_SEL=$'\033[48;2;61;89;161m'
_TN_FG_BLUE=$'\033[38;2;122;162;247m'
_TN_FG_TEXT=$'\033[38;2;192;202;245m'
_TN_FG_MUTED=$'\033[38;2;169;177;214m'
_TN_FG_DIM=$'\033[38;2;86;95;137m'
_TN_FG_WHITE=$'\033[38;2;255;255;255m'
_TN_BOLD=$'\033[1m'
_TN_RST=$'\033[0m'

tui_cleanup() {
  printf '\033[?25h%s' "$_TN_RST"
  [ -n "${_TUI_STTY:-}" ] && stty "$_TUI_STTY" 2>/dev/null || true
}

_tui_wrap_text() {
  local width="$1" text="$2" line
  while IFS= read -r line || [ -n "$line" ]; do
    if [ -z "$line" ]; then
      printf '\n'
    else
      printf '%s\n' "$line" | fold -s -w "$width"
    fi
  done <<< "$text"
}

tui_render() {
  local title="$1" selected="$2"
  local -n _labels="$3" _descs="$4"
  local cols lines left_w right_w text_w body_rows count="${#_labels[@]}"
  local -a desc_lines=()
  local i lline rline r_fg d_idx

  cols="$(tput cols 2>/dev/null || printf 80)"
  lines="$(tput lines 2>/dev/null || printf 24)"
  [ "$cols" -lt 48 ] && cols=48
  [ "$lines" -lt $((count + 4)) ] && lines=$((count + 4))

  left_w=$((cols / 2))
  right_w=$((cols - left_w))
  text_w=$((right_w - 4))
  [ "$text_w" -lt 16 ] && text_w=16
  body_rows=$((lines - 2))

  mapfile -t desc_lines < <(_tui_wrap_text "$text_w" "${_descs[$selected]}")

  printf '\033[H'
  printf '%s%s%s %-*s%s\n' "$_TN_BG_BAR" "$_TN_FG_BLUE" "$_TN_BOLD" "$((cols - 1))" "$title" "$_TN_RST"

  for ((i = 0; i < body_rows; i++)); do
    if [ "$i" -lt "$count" ]; then
      if [ "$i" -eq "$selected" ]; then
        lline="$(printf '%s%s%s  %-*s%s' "$_TN_BG_SEL" "$_TN_FG_WHITE" "$_TN_BOLD" "$((left_w - 2))" "${_labels[$i]}" "$_TN_RST")"
      else
        lline="$(printf '%s%s  %-*s%s' "$_TN_BG_LEFT" "$_TN_FG_MUTED" "$((left_w - 2))" "${_labels[$i]}" "$_TN_RST")"
      fi
    else
      lline="$(printf '%s%*s%s' "$_TN_BG_LEFT" "$left_w" "" "$_TN_RST")"
    fi

    if [ "$i" -eq 0 ]; then
      rline="$(printf '%s%s%s  %-*s%s' "$_TN_BG_RIGHT" "$_TN_FG_BLUE" "$_TN_BOLD" "$((right_w - 2))" "${_labels[$selected]}" "$_TN_RST")"
    else
      d_idx=$((i - 2))
      if [ "$d_idx" -ge 0 ] && [ "$d_idx" -lt "${#desc_lines[@]}" ]; then
        [ "$d_idx" -eq 0 ] && r_fg="$_TN_FG_TEXT$_TN_BOLD" || r_fg="$_TN_FG_MUTED"
        rline="$(printf '%s%s  %-*s%s' "$_TN_BG_RIGHT" "$r_fg" "$((right_w - 2))" "${desc_lines[$d_idx]}" "$_TN_RST")"
      else
        rline="$(printf '%s%*s%s' "$_TN_BG_RIGHT" "$right_w" "" "$_TN_RST")"
      fi
    fi

    printf '%s%s' "$lline" "$rline"
    [ "$i" -lt $((body_rows - 1)) ] && printf '\n'
  done

  printf '\n%s%s %-*s%s' "$_TN_BG_BAR" "$_TN_FG_DIM" "$((cols - 1))" \
    "Up/Down or j/k navigate  |  Enter run  |  q / Esc quit" "$_TN_RST"
}

tui_select() {
  local title="$1" labels_ref="$2" descs_ref="$3"
  local -n _sel_labels="$labels_ref"
  local count="${#_sel_labels[@]}" selected=0 key rest

  [ "$count" -gt 0 ] || return 1

  _TUI_STTY="$(stty -g 2>/dev/null || true)"
  trap tui_cleanup EXIT INT TERM
  printf '\033[2J\033[?25l'

  while true; do
    tui_render "$title" "$selected" "$labels_ref" "$descs_ref"
    IFS= read -rsn1 key || break
    case "$key" in
      $'\033')
        IFS= read -rsn2 -t 0.05 rest || rest=""
        case "$rest" in
          '[A') selected=$(( (selected - 1 + count) % count )) ;;
          '[B') selected=$(( (selected + 1) % count )) ;;
          '')
            printf '\033[2J\033[H'
            tui_cleanup
            trap - EXIT INT TERM
            return 1
            ;;
        esac
        ;;
      k) selected=$(( (selected - 1 + count) % count )) ;;
      j) selected=$(( (selected + 1) % count )) ;;
      '')
        TUI_SELECTED="${_sel_labels[$selected]}"
        printf '\033[2J\033[H'
        tui_cleanup
        trap - EXIT INT TERM
        return 0
        ;;
      q|Q)
        printf '\033[2J\033[H'
        tui_cleanup
        trap - EXIT INT TERM
        return 1
        ;;
    esac
  done

  tui_cleanup
  trap - EXIT INT TERM
  return 1
}
