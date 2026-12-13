# frame restore — bring back frames that went down without a teardown, or
# that are still running but lost their window.
#
#   frame restore                  list them; at a terminal, pick which to reboot
#   frame restore TOPIC            reboot that one (a topic, or NAME/TOPIC)
#   frame restore --all            reboot the ones from the last outage (below)
#   frame restore --all --older    reboot every one, however old
#   frame restore --print [...]    print the boot commands instead of opening tabs
#
# Every frame leaves a durable record in $FRAME_STATEDIR (see
# frame_record_save in lib/helpers.sh). Teardown deletes it; anything else that
# ends a frame — a crash, a reboot, Ghostty quitting, `frame stop`, :FrameQuit
# — leaves it. A record with no live frame behind it is what this lists:
# STATE is "stopped" (frame stop) or "died" (everything else). A frame that's
# still running with no window (Ghostty quit, its tab closed) is listed too,
# as "detached": restoring it just gives it a tab again, no reboot.
#
# Each one reboots in its own Ghostty tab (the workers window, as frame spawn
# opens them) with the right form:
#   wt     cd DIR && frame wt --resume ID       (the worktree, branch and all)
#   shell  frame shell -C DIR TOPIC --resume ID
# and its claude resumes the recorded session, told at SessionStart that it
# was interrupted and to wait for your go-ahead rather than carry on (see
# frame_restore_note in commands/swarm.sh). A frame whose claude never started
# a session reboots fresh. A detached frame gets the same command: the boot
# finds it still running and attaches to it (frame_reattach_or_refuse). Off
# macOS (no AppleScript tabs), --print is implied: run each printed command in
# its own terminal. A record you don't want back is just a file — rm it.
#
# --all means the frames you just lost, not every record ever left behind: the
# ones that went down within an hour of the most recent, plus any detached.
# Older ones are named and left down. A frame's down time is its stopped_at, or
# for one that died, its record's mtime — a running frame touches its record
# every minute (layouts/session.lua). The cutoff is kept in
# $FRAME_STATEDIR/.restore-cutoff, so running --all again doesn't move on to the
# next older batch.
# Sourced by bin/frame; helpers + set -euo pipefail already active.

_usage() {
  echo "Usage: frame restore [TOPIC | NAME/TOPIC | --all [--older]] [--print]" >&2
  exit 2
}

ALL=0 OLDER=0 PRINT=0 SPEC=""
while (( $# )); do
  case "$1" in
    -a|--all)  ALL=1 ;;
    --older)   OLDER=1 ;;
    --print)   PRINT=1 ;;
    -h|--help) sed -n '/^# Sourced by/q;p' "$FRAME_ROOT/commands/restore.sh" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*)        echo "$X_MARK unknown flag: $1" >&2; _usage ;;
    *)         [[ -z "$SPEC" ]] || { echo "$X_MARK more than one frame given ($SPEC, $1)" >&2; _usage; }
               SPEC=$1 ;;
  esac
  shift
done
if (( ALL )) && [[ -n "$SPEC" ]]; then
  echo "$X_MARK --all and a TOPIC are mutually exclusive" >&2; _usage
fi
if (( OLDER && ! ALL )); then
  echo "$X_MARK --older goes with --all" >&2; _usage
fi
frame_is_macos || PRINT=1

# ── the restorable frames ─────────────────────────────────────────────────────
# One row per record whose frame isn't live — or is live but detached (no
# window): name<TAB>topic<TAB>file, sorted. DETACHED marks the latter.
typeset -a DEAD
# DOWN is when each of the others went down.
typeset -A REC DETACHED DOWN
zmodload -F zsh/stat b:zstat
for _f in $FRAME_STATEDIR/*.json(N); do
  frame_record_read "$_f" || continue
  if frame_session_alive "${REC[name]}" "${REC[topic]}"; then
    _uis=$(frame_session_uis "${REC[name]}" "${REC[topic]}") || continue
    (( _uis == 0 )) || continue
    DETACHED[$_f]=1
  else
    DOWN[$_f]=${REC[stopped_at]:-$(zstat +mtime -- "$_f" 2>/dev/null || print 0)}
  fi
  DEAD+=("${REC[name]}	${REC[topic]}	$_f")
done
DEAD=("${(@f)$(print -rl -- "${DEAD[@]}" | sort -t$'\t' -k1,1 -k2,2)}")
DEAD=(${DEAD:#})

if (( ! $#DEAD )); then
  if [[ -n "$SPEC" ]]; then
    echo "$X_MARK nothing to restore matches '$SPEC' — no frame went down without a teardown" >&2
    exit 1
  fi
  echo "$OK_MARK nothing to restore — every recorded frame is running, with a window"
  exit 0
fi

_list() {
  # _list ROW … — numbered table of those DEAD rows.
  local _i=0 _r _now=$EPOCHSECONDS _state _dir _wn=4 _wt=5 _x
  for _r in "$@"; do
    _x=${_r%%$'\t'*};  (( ${#_x} > _wn )) && _wn=${#_x}
    _x=${${_r#*$'\t'}%%$'\t'*}; (( ${#_x} > _wt )) && _wt=${#_x}
  done
  printf '   %-3s %-*s  %-*s  %-6s %-14s %s\n' '#' $_wn NAME $_wt TOPIC TYPE STATE DIR
  for _r in "$@"; do
    (( ++_i ))
    frame_record_read "${_r##*$'\t'}"
    if [[ -n "${DETACHED[${_r##*$'\t'}]:-}" ]]; then
      _state="detached"
    elif [[ -n "${REC[stopped_at]:-}" ]]; then
      _state="stopped $(frame_fmt_age $(( _now - REC[stopped_at] ))) ago"
    else
      _state="died $(frame_fmt_age $(( _now - DOWN[${_r##*$'\t'}] ))) ago"
    fi
    _dir=${REC[dir]/#$HOME/~}
    printf '   %-3s %-*s  %-*s  %-6s %-14s %s\n' "$_i" $_wn "${REC[name]}" $_wt "${REC[topic]}" \
      "${REC[type]}" "$_state" "$_dir"
  done
}

# ── pick ──────────────────────────────────────────────────────────────────────
typeset -a PICKED   # entries of DEAD
if (( ALL && OLDER )); then
  PICKED=("${DEAD[@]}")
elif (( ALL )); then
  # A detached frame lost its window just now, whatever else is lying around.
  _newest=0 _cutoff=0
  (( $#DETACHED )) && _newest=$EPOCHSECONDS
  for _d in "${(@v)DOWN}"; do (( _d > _newest )) && _newest=$_d; done
  _cutoff_file="$FRAME_STATEDIR/.restore-cutoff"
  [[ -r "$_cutoff_file" ]] && _cutoff=$(<"$_cutoff_file")
  [[ "$_cutoff" == <-> ]] || _cutoff=0
  if (( _newest - 3600 > _cutoff )); then
    _cutoff=$(( _newest - 3600 ))
    print -r -- "$_cutoff" 2>/dev/null > "$_cutoff_file" || true
  fi
  typeset -a _old=()
  for _r in "${DEAD[@]}"; do
    _f=${_r##*$'\t'}
    if [[ -n "${DETACHED[$_f]:-}" ]] || (( DOWN[$_f] >= _cutoff )); then
      PICKED+=("$_r")
    else
      _old+=("$_r")
    fi
  done
  # stderr: with --print, stdout is the commands to run.
  if (( $#_old )); then
    echo "Left down — older than the last outage (frame restore TOPIC, or --all --older):" >&2
    _list "${_old[@]}" >&2
  fi
  if (( ! $#PICKED )); then
    echo "$OK_MARK nothing recent to restore"
    exit 0
  fi
elif [[ -n "$SPEC" ]]; then
  for _r in "${DEAD[@]}"; do
    _n=${_r%%$'\t'*} _rest=${_r#*$'\t'} _t=${_rest%%$'\t'*}
    if [[ "$SPEC" == */* ]]; then
      [[ "$_n/$_t" == "$SPEC" ]] && PICKED+=("$_r")
    else
      [[ "$_t" == "$SPEC" ]] && PICKED+=("$_r")
    fi
  done
  if (( ! $#PICKED )); then
    echo "$X_MARK nothing to restore matches '$SPEC' — the restorable frames are:" >&2
    _list "${DEAD[@]}" >&2
    exit 1
  fi
  if (( $#PICKED > 1 )); then
    echo "$X_MARK '$SPEC' names ${#PICKED} restorable frames — use NAME/TOPIC:" >&2
    for _r in "${PICKED[@]}"; do echo "    ${_r%%$'\t'*}/${${_r#*$'\t'}%%$'\t'*}" >&2; done
    exit 1
  fi
else
  echo "Frames to bring back (went down without a teardown, or lost their window):"
  _list "${DEAD[@]}"
  if [[ ! -t 0 ]]; then
    echo "  restore with: frame restore TOPIC  (or --all)"
    exit 0
  fi
  print -n "Restore which? (numbers, a = all, Enter = none) "
  _reply=""
  read -r _reply || _reply=""
  case "$_reply" in
    "") echo "nothing restored"; exit 0 ;;
    a|A|all) PICKED=("${DEAD[@]}") ;;
    *)
      for _w in ${=_reply//,/ }; do
        if [[ "$_w" != <1-> ]] || (( _w > $#DEAD )); then
          echo "$X_MARK not a row number: $_w" >&2; exit 2
        fi
        PICKED+=("${DEAD[$_w]}")
      done ;;
  esac
fi

# ── reboot ────────────────────────────────────────────────────────────────────
# Sessions open right now (claude's own registry): a recorded session that's
# already open elsewhere — another frame resumed it — must not get a second
# writer. Best-effort: no jq, no check.
typeset -A _open
if (( $+commands[jq] )); then
  while IFS=$'\t' read -r _sid _pid; do _open[$_sid]=$_pid; done < <(frame_session_running 2>/dev/null)
fi

_rc=0
for _r in "${PICKED[@]}"; do
  frame_record_read "${_r##*$'\t'}" || continue
  _n=${REC[name]} _t=${REC[topic]} _dir=${REC[dir]} _sid=${REC[session]:-} _h="${REC[name]}/${REC[topic]}"
  _detached=${DETACHED[${_r##*$'\t'}]:-}
  if [[ -n "$_sid" && ! "$_sid" =~ '^[A-Za-z0-9-]+$' ]]; then
    echo "$X_MARK $_h: its record holds a malformed session id — skipped" >&2; _rc=1; continue
  fi
  if [[ ! -d "$_dir" ]]; then
    echo "$X_MARK $_h: its dir is gone (${_dir/#$HOME/~}) — nothing to reboot into." >&2
    echo "  Drop it with: rm ${(q)${_r##*$'\t'}}" >&2
    [[ -n "$_sid" ]] && echo "  (its conversation is still there: frame shell --resume $_sid)" >&2
    _rc=1; continue
  fi
  # A detached frame's own claude has its session open — that's not a clash.
  if [[ -z "$_detached" && -n "$_sid" && -n "${_open[$_sid]:-}" ]]; then
    echo "$X_MARK $_h: its session $_sid is already open (claude pid ${_open[$_sid]}) — skipped;" >&2
    echo "  a second claude would write the same conversation" >&2
    _rc=1; continue
  fi
  if ! frame_assert_topic_free "$_n" "$_t" 2>/dev/null; then
    echo "$X_MARK $_h: another live frame now has topic '$_t' — skipped" >&2
    _rc=1; continue
  fi
  # A reboot needs a new enough nvim; a detached frame is only reattached, and
  # --print boots nothing.
  if [[ -z "$_detached" ]] && (( ! PRINT )) && ! frame_nvim_ok; then
    echo "$X_MARK $_h: skipped" >&2; _rc=1; continue
  fi

  if [[ "${REC[type]}" == wt ]]; then
    # Topicless `frame wt` boots the worktree it runs in — its topic comes from
    # the dir (_NAME-TOPIC) or, for the primary checkout, the branch.
    _cmd="cd ${(q)_dir} && ${(q)FRAME_ROOT}/bin/frame wt${_sid:+ --resume $_sid}"
  else
    _cmd="${(q)FRAME_ROOT}/bin/frame shell -C ${(q)_dir} ${(q)_t}${_sid:+ --resume $_sid}"
  fi

  # One-shot stamp: the resumed claude's SessionStart hook tells it it was
  # interrupted (frame swarm --context). Only for a resume — a fresh claude
  # has nothing to have been interrupted in.
  # A detached frame wasn't interrupted at all — it kept running.
  [[ -z "$_detached" && -n "$_sid" ]] && : > "$(frame_rundir)/$_n-$_t.restored"

  if (( PRINT )); then
    print -r -- "$_cmd"
    continue
  fi
  if ! frame_open_frame_tab "$_n" "$_t" "$_cmd"; then
    echo "$X_MARK $_h: couldn't open a ghostty tab — run it yourself: $_cmd" >&2
    _rc=1; continue
  fi
  if [[ -n "$_detached" ]]; then
    echo "$OK_MARK reattached $_h (it was still running) in a new tab"
  else
    echo "$OK_MARK restoring $_h${_sid:+ (resuming session $_sid)}"
  fi
done
exit $_rc
