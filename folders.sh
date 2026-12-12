#!/bin/sh
# git-bouncer folders: list, add or delete folder identities (every
# repository below a folder commits as one identity, through includeIf
# entries in the global git config). Adding a folder never removes another
# one; -d is the only way to remove one.
#
# Usage: see usage() below, or run "folders.sh --help".

here=$(cd "$(dirname "$0")" && pwd -P) || exit 1
. "$here/lib.sh"

usage() {
    cat <<EOF
Usage: folders.sh -l|--list
       folders.sh -a|--add [DIR]
       folders.sh -m|--add-multiple [DIR]...
       folders.sh -d|--delete [N|DIR]...

Manages folder identities: every repository below a folder commits as its
identity, without asking. Each one is a file in
  $folders_dir
included through an includeIf "gitdir:<folder>/" entry in the global git
config. A subfolder's identity wins over its parent's.

  -l, --list          list the folder identities
  -a, --add           set the identity of one folder (asked for if not given),
                      picked from the [authors] or entered as a new one
  -m, --add-multiple  run --add on each DIR, then on folders asked for one
                      after another until an empty reply
  -d, --delete        delete folder identities by number (1,3-5) or folder
                      (asked for if not given)
  -h, --help          show this help

Identities come from the [authors] of the config (see authors.sh).
See also setup.sh and status.sh.
EOF
}

cmd_list() {
    if [ -z "$(list_folder_rules)" ]; then
        printf 'No folder identities.\n'
    else
        show_folder_rules numbered
    fi
}

# Print the [authors] as a numbered menu.
show_ids() {
    awk -F "$tab" '{ printf "  %d) %s <%s>\n", NR, $1, $2 }' "$ids" >/dev/tty
}

# Number of the identity of file $ids with email $1, 0 if none.
id_number() {
    awk -F "$tab" -v e="$1" 'tolower($2) == tolower(e) { print NR; found = 1; exit } END { if (!found) print 0 }' "$ids"
}

# Print "name<TAB>email" of the current identity of folder $1, if any.
current_identity() {
    folder_list | awk -F "$tab" -v f="$1" '$1 == f { print $2 "\t" $3; exit }'
}

# Load the [authors] into $ids and their count into $count.
load_ids() {
    new_tmp ids
    config_authors >"$ids"
    count=$(wc -l <"$ids" | tr -d ' ')
}

folder_prompt="Folder: "

# Set the identity of folder $1, or of one asked for. Returns 1 when the
# asked folder is left empty (nothing to do).
cmd_add() {
    need_tty folders.sh
    [ $# -le 1 ] || { usage >&2; exit 1; }
    if [ $# -eq 1 ]; then
        abs_dir "$1" || die "not a directory: $1"
    else
        while :; do
            ask "$folder_prompt" || die "aborted"
            [ -n "$answer" ] || return 1
            abs_dir "$answer" && break
            printf 'Not a directory: %s\n' "$answer" >/dev/tty
        done
    fi
    folder=$dir

    load_ids
    cur=$(current_identity "$folder")
    default=0
    if [ -n "$cur" ]; then
        printf '%s currently commits as %s <%s>.\n' "$(tilde "$folder")" "${cur%%"$tab"*}" "${cur#*"$tab"}" >/dev/tty
        default=$(id_number "${cur#*"$tab"}")
    fi
    [ "$count" -gt 0 ] && { printf 'Identities:\n' >/dev/tty; show_ids; }
    ask_identity "$count" "$default" new
    case $answer in
        s) say "nothing changed."; return 0 ;;
        n)
            ask_new_identity
            new_tmp entry
            printf '%s <%s>\n' "$name" "$email" >"$entry"
            [ -n "$(add_to_section authors "$entry")" ] && say "added to [authors]: $name <$email>"
            ;;
        *)
            line=$(sed -n "${answer}p" "$ids")
            name=${line%%"$tab"*}
            email=${line#*"$tab"}
            ;;
    esac
    if [ "$cur" = "$name$tab$email" ]; then
        say "nothing changed."
        return 0
    fi
    add_folder_rule "$folder" "$name" "$email"
    say "$(tilde "$folder") -> $name <$email>"
}

# Run cmd_add on each DIR, then on asked folders until an empty reply.
cmd_add_multiple() {
    need_tty folders.sh
    for d; do cmd_add "$d"; done
    folder_prompt="Folder (empty to finish): "
    while cmd_add; do :; done
}

cmd_delete() {
    new_tmp list
    folder_list >"$list"
    count=$(wc -l <"$list" | tr -d ' ')
    [ "$count" -gt 0 ] || die "no folder identities to delete."

    if [ $# -eq 0 ]; then
        need_tty folders.sh
        show_folder_rules numbered >/dev/tty
        while :; do
            ask "Folder identities to delete [e.g. 1,3-5 | empty = none]: " || die "aborted"
            [ -n "$answer" ] || return 0
            selection=$(parse_selection "$count" "$answer") && break
            printf 'Please enter numbers between 1 and %d, such as 1,3-5.\n' "$count" >/dev/tty
        done
        set -- $selection
    fi

    new_tmp targets
    for arg; do
        case $arg in
            *[!0-9,-]*)
                abs_dir "$arg" || dir=$arg
                awk -F "$tab" -v f="$dir" '$1 == f { print $1; found = 1 } END { exit !found }' "$list" >>"$targets" ||
                    die "no folder identity for $arg (see folders.sh -l)"
                ;;
            *)
                selection=$(parse_selection "$count" "$arg") ||
                    die "no folder identity $arg (there are $count; see folders.sh -l)"
                awk -F "$tab" -v sel="$selection" '
                    BEGIN { n = split(sel, s, " "); for (i = 1; i <= n; i++) want[s[i]] }
                    NR in want { print $1 }
                ' "$list" >>"$targets"
                ;;
        esac
    done
    sort -u "$targets" | while IFS= read -r folder; do
        remove_folder_rule "$folder" && say "deleted the folder identity of $(tilde "$folder")"
    done
}

[ $# -gt 0 ] || { usage >&2; exit 1; }
cmd=$1
shift
case $cmd in
    -l|--list) [ $# -eq 0 ] || { usage >&2; exit 1; }; cmd_list ;;
    -a|--add) cmd_add "$@" || : ;;
    -m|--add-multiple) cmd_add_multiple "$@" ;;
    -d|--delete) cmd_delete "$@" ;;
    -h|--help) usage ;;
    *) usage >&2; exit 1 ;;
esac
