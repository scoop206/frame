# frame services — manage the shared postgres/minio stack directly.
#   frame services        start (same as `up`)
#   frame services up
#   frame services down   stop containers (volumes/data untouched)
#   frame services ps
# A user's ~/.config/frame/services.yml is layered on (frame_services_compose).
# Sourced by bin/frame; helpers + set -euo pipefail already active.

_stack() {
  # With an override, load the machine config first, as `up` does: the override
  # may use variables it exports.
  if [[ -n "$(frame_services_override)" ]]; then
    frame_source_machine_config
    frame_services_check_override || return 1
  fi
  frame_services_compose "$@"
}

case "${1:-up}" in
  up)   frame_services_up ;;
  down) _stack down ;;
  ps)   _stack ps ;;
  *)    echo "Usage: frame services [up|down|ps]" >&2; exit 2 ;;
esac
