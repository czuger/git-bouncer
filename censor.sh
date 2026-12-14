#!/bin/sh
# git-bouncer censor: turn the content check on or off, or show its status.
# With it on, the pre-commit hook blocks commits whose staged changes match
# [censor]. Commit messages are censored either way.
#
# Usage: see usage() below, or run "censor.sh --help".

here=$(cd "$(dirname "$0")" && pwd -P) || exit 1
. "$here/lib.sh"

usage() {
    cat <<EOF
Usage: censor.sh [on|off|status]

Turns the content check of the git-bouncer config on or off:
  $config
With it on, commits whose staged changes match a [censor] pattern are
blocked. Commit messages are censored either way.

  on       block commits whose staged changes match [censor]
  off      stop scanning staged changes (the default for a new config)
  status   show whether the content check is on (the default)
  -h, --help  show this help

Same as setup.sh -c / -C. See also status.sh.
EOF
}

show_status() {
    if option_on content-check; then
        printf 'content check: on (staged changes matching [censor] block the commit)\n'
    else
        printf 'content check: off (staged changes are not scanned)\n'
    fi
    printf 'censor patterns: %d\n' "$(read_section censor | wc -l | tr -d ' ')"
    [ "$(git config --global core.hooksPath 2>/dev/null)" = "$hooks_dir" ] ||
        printf 'warning: the hooks are not installed globally; run setup.sh\n'
    return 0
}

[ $# -le 1 ] || { usage >&2; exit 1; }
case ${1:-status} in
    on|-c|--on)
        set_option content-check on
        say "content check on: commits whose staged changes match [censor] are blocked."
        [ -n "$(read_section censor)" ] ||
            say "[censor] is empty, so nothing will be blocked; run setup.sh to add the default patterns."
        ;;
    off|-C|--off)
        set_option content-check off
        say "content check off: staged changes are not scanned (commit messages are still censored)."
        ;;
    status|-s|--status) show_status ;;
    -h|--help) usage ;;
    *) usage >&2; exit 1 ;;
esac
