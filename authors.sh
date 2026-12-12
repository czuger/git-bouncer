#!/bin/sh
# git-bouncer authors: list, add, delete, scan for or edit the [authors] of
# the global config. Authors are only ever added; -d is the only way to
# remove one.
#
# Usage: see usage() below, or run "authors.sh --help".

here=$(cd "$(dirname "$0")" && pwd -P) || exit 1
. "$here/lib.sh"

usage() {
    cat <<EOF
Usage: authors.sh -l|--list
       authors.sh -a|--add ["Name <email>"]
       authors.sh -d|--delete [N|EMAIL]...
       authors.sh -s|--scan [DIR]...
       authors.sh -e|--edit

Manages the [authors] of the git-bouncer config:
  $config
They are offered as a menu in a repository without a local user.name /
user.email, and used to pick folder identities (folders.sh).

  -l, --list     list the authors, and the folders using each one
  -a, --add      add an author (asked for if not given); an author with the
                 same email is not added twice
  -d, --delete   delete authors by number (1,3-5) or email (asked for if
                 not given)
  -s, --scan     look for git repositories under each DIR (asked for if not
                 given) and offer their committers that are not listed yet
  -e, --edit     open the config in \$VISUAL / \$EDITOR (default: vi)
  -h, --help     show this help

See also folders.sh, setup.sh and status.sh.
EOF
}

# Print the authors as "  1) Name <email>  [folders]".
list_authors() {
    new_tmp ids
    new_tmp used
    config_authors >"$ids"
    if [ ! -s "$ids" ]; then
        printf 'No authors in %s.\n' "$(tilde "$config")"
        return 0
    fi
    folder_list | awk -F "$tab" -v home="${HOME:-/nonexistent}" '{
        f = $1
        if (index(f, home "/") == 1) f = "~" substr(f, length(home) + 1)
        print tolower($3) "\t" f
    }' >"$used"
    awk -F "$tab" -v used="$used" '
        BEGIN { while ((getline l < used) > 0) { split(l, u, "\t"); f[u[1]] = f[u[1]] (f[u[1]] ? ", " : "") u[2] } }
        {
            e = tolower($2)
            printf "  %d) %s <%s>%s\n", NR, $1, $2, (e in f) ? "  [" f[e] "]" : ""
        }
    ' "$ids"
}

# Add "Name <email>" lines from file $1; report what was added or skipped.
add_entries() {
    added=$(add_to_section authors "$1")
    if [ -n "$added" ]; then
        say "added to [authors]:"
        printf '%s\n' "$added" | sed 's/^/  /' >&2
    else
        say "nothing added: already in [authors]."
    fi
}

cmd_add() {
    new_tmp entry
    if [ $# -gt 0 ]; then
        entry_line=$*
        printf '%s\n' "$entry_line" | grep -q '^[^<>]*[^<>[:space:]][[:space:]]*<[^<>[:space:]]*@[^<>[:space:]]*>$' ||
            die "not an author: $entry_line (expected \"Name <email>\")"
        printf '%s\n' "$entry_line" >"$entry"
    else
        need_tty authors.sh
        ask_new_identity
        printf '%s <%s>\n' "$name" "$email" >"$entry"
    fi
    add_entries "$entry"
}

cmd_delete() {
    new_tmp ids
    new_tmp del
    config_authors >"$ids"
    count=$(wc -l <"$ids" | tr -d ' ')
    [ "$count" -gt 0 ] || die "no authors to delete."

    if [ $# -eq 0 ]; then
        need_tty authors.sh
        list_authors >/dev/tty
        while :; do
            ask "Authors to delete [e.g. 1,3-5 | empty = none]: " || die "aborted"
            [ -n "$answer" ] || return 0
            selection=$(parse_selection "$count" "$answer") && break
            printf 'Please enter numbers between 1 and %d, such as 1,3-5.\n' "$count" >/dev/tty
        done
        set -- $selection
    fi

    for arg; do
        case $arg in
            *@*) printf 'x <%s>\n' "$arg" >>"$del" ;;
            *)
                selection=$(parse_selection "$count" "$arg") ||
                    die "no author $arg (there are $count; see authors.sh -l)"
                awk -F "$tab" -v sel="$selection" '
                    BEGIN { n = split(sel, s, " "); for (i = 1; i <= n; i++) want[s[i]] }
                    NR in want { print $1 " <" $2 ">" }
                ' "$ids" >>"$del"
                ;;
        esac
    done

    removed=$(remove_from_section authors "$del")
    [ -n "$removed" ] || die "no matching author in [authors]."
    say "deleted from [authors]:"
    printf '%s\n' "$removed" | sed 's/^/  /' >&2

    # Folder identities are separate files: tell, but keep them.
    printf '%s\n' "$removed" | sed 's/.*<\(.*\)>$/\1/' | while IFS= read -r e; do
        folder_list | awk -F "$tab" -v e="$e" 'tolower($3) == tolower(e) { print $1 }' |
            while IFS= read -r f; do
                say "$(tilde "$f") still commits as <$e>; remove it with: folders.sh -d $(tilde "$f")"
            done
    done
}

# Offer the scanned committers and the global git identity that are not in
# [authors] yet, and add the chosen ones.
cmd_scan() {
    need_tty authors.sh
    for d; do scan_dirs="$scan_dirs$d$nl"; done
    ask_scan_dir "Directory to scan for committers (empty to skip): "
    scan_repos

    new_tmp known
    new_tmp candidates
    config_authors | cut -f2 >"$known"
    gname=$(git config --global user.name 2>/dev/null)
    gemail=$(git config --global user.email 2>/dev/null)
    {
        [ -s "$commits" ] && scan_committers
        [ -n "$gname" ] && [ -n "$gemail" ] && printf '%s\t%s\tglobal git identity\n' "$gname" "$gemail"
    } | awk -F "$tab" -v known="$known" '
        BEGIN { while ((getline l < known) > 0) seen[tolower(l)] }
        !(tolower($2) in seen) { seen[tolower($2)]; print }
    ' >"$candidates"

    count=$(wc -l <"$candidates" | tr -d ' ')
    if [ "$count" -eq 0 ]; then
        say "no new committers to offer."
        return 0
    fi

    printf '\nAuthors offered when a repository has no local user.name / user.email\n' >/dev/tty
    printf '(new ones only; already listed: %d):\n' "$(wc -l <"$known" | tr -d ' ')" >/dev/tty
    awk -F "$tab" '{
        note = ($3 ~ /^[0-9]+$/) ? $3 " commit" ($3 == 1 ? "" : "s") : $3
        printf "  %d) %s <%s>  (%s)\n", NR, $1, $2, note
    }' "$candidates" >/dev/tty
    while :; do
        ask "Authors to add [e.g. 1,3-5 | a = all | empty = none]: " || die "aborted"
        case $answer in
            '') say "no authors added."; return 0 ;;
            a|A|all|ALL) selection=$(seq 1 "$count" | tr '\n' ' ') && break ;;
        esac
        selection=$(parse_selection "$count" "$answer") && break
        printf 'Please enter numbers between 1 and %d, such as 1,3-5.\n' "$count" >/dev/tty
    done

    new_tmp chosen
    awk -F "$tab" -v sel="$selection" '
        BEGIN { n = split(sel, s, " "); for (i = 1; i <= n; i++) want[s[i]] }
        NR in want { print $1 " <" $2 ">" }
    ' "$candidates" >"$chosen"
    add_entries "$chosen"
}

cmd_edit() {
    ensure_config
    ${VISUAL:-${EDITOR:-vi}} "$config"
}

[ $# -gt 0 ] || { usage >&2; exit 1; }
cmd=$1
shift
case $cmd in
    -l|--list) [ $# -eq 0 ] || { usage >&2; exit 1; }; list_authors ;;
    -a|--add) cmd_add "$@" ;;
    -d|--delete) cmd_delete "$@" ;;
    -s|--scan) cmd_scan "$@" ;;
    -e|--edit) [ $# -eq 0 ] || { usage >&2; exit 1; }; cmd_edit ;;
    -h|--help) usage ;;
    *) usage >&2; exit 1 ;;
esac
