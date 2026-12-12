#!/bin/sh
# git-bouncer setup: install the hooks for every repository (global
# core.hooksPath) and write a global config, prefilled with committers found
# in existing repositories and with the default censor patterns, and set
# folder identities (every repository below a folder commits as one
# identity). Then offer to remove the global user.name / user.email.
#
# Usage: see usage() below, or run "setup.sh --help".

set -u
LC_ALL=C
export LC_ALL

here=$(cd "$(dirname "$0")" && pwd -P) || exit 1
install_dir="${XDG_CONFIG_HOME:-${HOME:-}/.config}/git-bouncer"
hooks_dir="$install_dir/hooks"
config="$install_dir/config"
folders_dir="$install_dir/folders"
tab=$(printf '\t')
nl='
'

say() { printf 'git-bouncer: %s\n' "$*" >&2; }
die() { say "$@"; exit 1; }

tmpfiles=
cleanup() { [ -n "$tmpfiles" ] && rm -f $tmpfiles; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Create a temporary file, removed on exit, and store its path in variable $1.
# (Not called through $(...), which would lose the tmpfiles update.)
new_tmp() {
    f=$(mktemp "${TMPDIR:-/tmp}/git-bouncer.XXXXXX") || die "cannot create a temporary file"
    tmpfiles="$tmpfiles $f"
    eval "$1=\$f"
}

usage() {
    cat <<EOF
Usage: setup.sh [-s|--scan DIR]... [-p|--patterns FILE]
       setup.sh -f|--folders [-s|--scan DIR]...
       setup.sh -u|--uninstall

Installs the git-bouncer hooks for every repository (git config --global
core.hooksPath), writes the global config:
  $config
and sets folder identities: every repository below a folder commits as
one identity, through includeIf entries in the global git config.

  -s, --scan DIR       look for git repositories under DIR and offer their
                       committers for [authors] (can be repeated)
  -p, --patterns FILE  [censor] patterns to start with
                       (default: $here/defaults/censor-patterns)
  -f, --folders        only (re)set the folder identities, using the [authors]
                       of the existing config; scans (-s, or asks for a
                       directory) only when there are no [authors] yet
  -u, --uninstall      unset the global core.hooksPath and remove the folder
                       identities from the global git config (files are kept)
  -h, --help           show this help

To see what is currently set, run status.sh.
EOF
}

scan_dirs=
patterns="$here/defaults/censor-patterns"
uninstall=
folders_only=
while [ $# -gt 0 ]; do
    case $1 in
        -s|--scan)
            [ $# -ge 2 ] || die "$1 needs a directory"
            scan_dirs="$scan_dirs$2$nl"
            shift 2
            ;;
        --scan=*) scan_dirs="$scan_dirs${1#--scan=}$nl"; shift ;;
        -s?*) scan_dirs="$scan_dirs${1#-s}$nl"; shift ;;
        -p|--patterns)
            [ $# -ge 2 ] || die "$1 needs a file"
            patterns=$2
            shift 2
            ;;
        --patterns=*) patterns=${1#--patterns=}; shift ;;
        -p?*) patterns=${1#-p}; shift ;;
        -f|--folders) folders_only=1; shift ;;
        -u|--uninstall) uninstall=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 1 ;;
    esac
done
[ -n "$folders_only" ] && [ -n "$uninstall" ] &&
    die "--folders and --uninstall cannot be used together"

has_tty() { (: </dev/tty) 2>/dev/null; }

# Prompt on the terminal and read one line into $answer (trimmed).
# Fails on end of input.
ask() {
    printf '%s' "$1" >/dev/tty
    IFS= read -r answer </dev/tty || return 1
    answer=$(printf '%s\n' "$answer" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
}

# Ask a yes/no question. $2 (y or n) is the answer used for an empty reply.
confirm() {
    while :; do
        ask "$1" || die "aborted"
        case ${answer:-$2} in
            [yY]|[yY][eE][sS]) return 0 ;;
            [nN]|[nN][oO]) return 1 ;;
        esac
        printf 'Please answer y or n.\n' >/dev/tty
    done
}

# --- hooks -----------------------------------------------------------------

install_hooks() {
    mkdir -p "$hooks_dir" || die "cannot create $hooks_dir"
    for f in commit-check.sh pre-commit commit-msg; do
        cp "$here/.githooks/$f" "$hooks_dir/$f" && chmod +x "$hooks_dir/$f" ||
            die "cannot install $hooks_dir/$f"
    done

    current=$(git config --global core.hooksPath 2>/dev/null)
    if [ -n "$current" ] && [ "$current" != "$hooks_dir" ]; then
        printf 'The global core.hooksPath is already set to:\n  %s\n' "$current" >/dev/tty
        confirm "Replace it with $hooks_dir? [y/N] " n ||
            die "kept the current core.hooksPath; the hooks were copied to $hooks_dir but are not enabled."
    fi
    git config --global core.hooksPath "$hooks_dir" || die "could not set core.hooksPath"
    say "hooks installed in $hooks_dir (global core.hooksPath)"
}

uninstall_hooks() {
    current=$(git config --global core.hooksPath 2>/dev/null)
    if [ "$current" = "$hooks_dir" ]; then
        git config --global --unset core.hooksPath || die "could not unset core.hooksPath"
        say "removed the global core.hooksPath; git-bouncer no longer runs by default."
    else
        say "the global core.hooksPath does not point at git-bouncer; nothing to do."
    fi
    if [ -n "$(list_folder_rules)" ]; then
        remove_folder_rules
        say "removed the folder identities from the global git config."
    fi
    say "the files are still in $install_dir"
}

# --- authors ---------------------------------------------------------------

# Walk the git repositories under $scan_dirs once and store one line per
# commit in $commits: "repo<TAB>author name<TAB>author email<TAB>committer
# name<TAB>committer email", where repo is the repository's absolute path.
# Also store the absolute scan directories in $scan_roots, one per line.
scan_repos() {
    new_tmp commits
    new_tmp scan_roots
    new_tmp repos
    printf '%s' "$scan_dirs" | while IFS= read -r dir; do
        [ -n "$dir" ] || continue
        [ -d "$dir" ] || { say "not a directory, skipped: $dir"; continue; }
        dir=$(cd "$dir" && pwd -P) || continue
        printf '%s\n' "$dir" >>"$scan_roots"
        find "$dir" -name .git -prune -print 2>/dev/null
    done >"$repos"
    [ -s "$scan_roots" ] || return 0
    say "found $(wc -l <"$repos" | tr -d ' ') git repositories"

    while IFS= read -r dotgit; do
        repo=$(dirname "$dotgit")
        git -C "$repo" log --all --format='%an%x09%ae%x09%cn%x09%ce' 2>/dev/null |
            sed "s|^|$(printf '%s' "$repo" | sed 's/[\\|&]/\\&/g')$tab|"
    done <"$repos" >"$commits"
}

# Print "name<TAB>email<TAB>commits" for everyone who authored or committed
# in the scanned repositories, most commits first.
scan_committers() {
    cut -f2- "$commits" | awk -F "$tab" '
        # Group by email (case-insensitive) and keep the most used spelling
        # of the email and of the name.
        function add(name, email,    key) {
            key = tolower(email)
            if (name == "" || name ~ /[<>]/ || key !~ /.@./ || key ~ /[<>[:space:]]/) return
            if (key == "noreply@github.com") return
            commits[key]++
            if (++spelled[key, email] > addr_uses[key]) {
                addr_uses[key] = spelled[key, email]
                addr[key] = email
            }
            if (++uses[key, name] > best_uses[key]) {
                best_uses[key] = uses[key, name]
                best[key] = name
            }
        }
        {
            add($1, $2)
            if (tolower($4) != tolower($2)) add($3, $4)
        }
        END { for (k in commits) print best[k] "\t" addr[k] "\t" commits[k] }
    ' | sort -t "$tab" -k3,3nr -k1,1
}

# Turn a selection such as "1,3-5" into "1 3 4 5", for a menu of $1 entries.
# Fails if the selection is invalid.
parse_selection() {
    printf '%s\n' "$2" | awk -v max="$1" '
        {
            gsub(/[ \t]/, "")
            n = split($0, parts, ",")
            for (i = 1; i <= n; i++) {
                p = parts[i]
                if (p == "") continue
                if (p ~ /^[0-9]+$/) lo = hi = p + 0
                else if (p ~ /^[0-9]+-[0-9]+$/) {
                    split(p, r, "-")
                    lo = r[1] + 0
                    hi = r[2] + 0
                } else exit 1
                if (lo < 1 || hi > max || lo > hi) exit 1
                for (j = lo; j <= hi; j++)
                    if (!(j in seen)) { seen[j]; out = out " " j }
            }
        }
        END { if (out == "") exit 1; print substr(out, 2) }
    '
}

# Offer the scanned committers and the global git identity; set $authors to
# the chosen "Name <email>" lines.
choose_authors() {
    authors=
    new_tmp candidates
    scan_committers >"$candidates"

    gname=$(git config --global user.name 2>/dev/null)
    gemail=$(git config --global user.email 2>/dev/null)
    if [ -n "$gname" ] && [ -n "$gemail" ] &&
        ! cut -f2 "$candidates" | grep -qixF -- "$gemail"; then
        printf '%s\t%s\tglobal git identity\n' "$gname" "$gemail" >>"$candidates"
    fi

    count=$(wc -l <"$candidates" | tr -d ' ')
    if [ "$count" -eq 0 ]; then
        say "no committers to offer; [authors] is left empty."
        return 0
    fi

    printf '\nAuthors offered when a repository has no local user.name / user.email:\n' >/dev/tty
    awk -F "$tab" '{
        note = ($3 ~ /^[0-9]+$/) ? $3 " commit" ($3 == 1 ? "" : "s") : $3
        printf "  %d) %s <%s>  (%s)\n", NR, $1, $2, note
    }' "$candidates" >/dev/tty
    while :; do
        ask "Authors to add [e.g. 1,3-5 | a = all | empty = none]: " || die "aborted"
        case $answer in
            '') return 0 ;;
            a|A|all|ALL) selection=$(seq 1 "$count" | tr '\n' ' ') && break ;;
        esac
        selection=$(parse_selection "$count" "$answer") && break
        printf 'Please enter numbers between 1 and %d, such as 1,3-5.\n' "$count" >/dev/tty
    done

    authors=$(awk -F "$tab" -v sel="$selection" '
        BEGIN { n = split(sel, s, " "); for (i = 1; i <= n; i++) want[s[i]] }
        NR in want { print $1 " <" $2 ">" }
    ' "$candidates")
}

# --- config ----------------------------------------------------------------

write_config() {
    tmp="$config.tmp.$$"
    tmpfiles="$tmpfiles $tmp"
    {
        printf '# git-bouncer configuration, written by setup.sh on %s.\n' "$(date +%Y-%m-%d)"
        printf '# Used by every repository.\n'
        printf '# One entry per line. Blank lines and lines starting with # are ignored.\n\n'
        printf '[authors]\n'
        printf '# Offered as a menu when no local user.name / user.email is set.\n'
        [ -n "$authors" ] && printf '%s\n' "$authors"
        printf '\n[censor]\n'
        cat "$patterns"
    } >"$tmp" && mv "$tmp" "$config" || die "could not write $config"
    say "config written to $config (edit it at any time)"
}

# Add $authors to the [authors] section of the existing config (adding the
# section at the end if it is missing), leaving the rest untouched.
add_config_authors() {
    tmp="$config.tmp.$$"
    tmpfiles="$tmpfiles $tmp"
    GB_AUTHORS="$authors" awk '
        {
            print
            line = $0
            sub(/\r$/, "", line); sub(/^[ \t]+/, "", line); sub(/[ \t]+$/, "", line)
            if (!done && tolower(line) == "[authors]") { print ENVIRON["GB_AUTHORS"]; done = 1 }
        }
        END { if (!done) printf "\n[authors]\n%s\n", ENVIRON["GB_AUTHORS"] }
    ' "$config" >"$tmp" && mv "$tmp" "$config" || die "could not update $config"
    say "authors added to $config"
}

# --- folder identities -----------------------------------------------------

# A folder identity is a small git config file in $folders_dir holding
# user.name / user.email, included by git for every repository below the
# folder through an includeIf "gitdir:<folder>/" entry in the global config.

# Print "key<TAB>file" for each global includeIf entry pointing into $folders_dir.
list_folder_rules() {
    git config --global --name-only --get-regexp '^includeif\..*\.path$' 2>/dev/null |
        while IFS= read -r key; do
            git config --global --get-all "$key" 2>/dev/null | while IFS= read -r file; do
                case $file in
                    "$folders_dir/"*) printf '%s\t%s\n' "$key" "$file" ;;
                esac
            done
        done
}

# Show a path with $HOME written as ~.
tilde() {
    case $1 in
        "${HOME:-/nonexistent}"/*) printf '~%s' "${1#"$HOME"}" ;;
        *) printf '%s' "$1" ;;
    esac
}

# Print the folder rules as "  ~/folder -> Name <email>".
show_folder_rules() {
    list_folder_rules | while IFS=$tab read -r key file; do
        folder=${key#*.gitdir:}
        folder=${folder%.path}
        folder=${folder%/}
        printf '  %s -> %s <%s>\n' "$(tilde "$folder")" \
            "$(git config --file "$file" user.name 2>/dev/null)" \
            "$(git config --file "$file" user.email 2>/dev/null)"
    done
}

# Remove the global includeIf entries pointing into $folders_dir. With
# "delete", also delete their files.
remove_folder_rules() {
    list_folder_rules | while IFS=$tab read -r key file; do
        git config --global --fixed-value --unset-all "$key" "$file" ||
            say "could not remove the global $key"
        [ "${1:-}" = delete ] && rm -f "$file"
    done
}

# Print "name<TAB>email" for each valid [authors] entry of the config.
config_authors() {
    [ -f "$config" ] || return 0
    awk '
        { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
        $0 == "" || /^#/ { next }
        /^\[.*\]$/ { cur = tolower(substr($0, 2, length($0) - 2)); next }
        cur == "authors" && match($0, /<[^<>]*@[^<>]*>$/) && RSTART > 1 {
            name = substr($0, 1, RSTART - 1)
            sub(/[ \t]+$/, "", name)
            if (name != "") print name "\t" substr($0, RSTART + 1, RLENGTH - 2)
        }
    ' "$config"
}

# Print "folder<TAB>suggested author number<TAB>its commits<TAB>all commits"
# for the folders worth an identity: each subfolder of a scan directory that
# holds repositories without being one, or the scan directory itself when it
# has no such subfolder. The suggestion is the listed author (by email) with
# the most authored commits there, 0 if none.
folder_candidates() {
    awk -F "$tab" -v roots="$scan_roots" -v ids="$1" '
        BEGIN {
            while ((getline line < roots) > 0) root[++nr] = line
            while ((getline line < ids) > 0) {
                split(line, f, "\t")
                id[tolower(f[2])] = ++ni
            }
        }
        function count(folder) {
            total[folder]++
            if (email in id) n[folder, id[email]]++
        }
        {
            repo = $1
            email = tolower($3)
            isrepo[repo]
            for (r = 1; r <= nr; r++) {
                if (index(repo "/", root[r] "/") != 1) continue
                count(root[r])
                if (repo == root[r]) continue
                rest = substr(repo, length(root[r]) + 2)
                sub(/\/.*/, "", rest)
                sub_dir = root[r] "/" rest
                if (sub_dir != repo) { count(sub_dir); sub_of[sub_dir] = r }
            }
        }
        END {
            for (s in sub_of) if (!(s in isrepo)) has_sub[sub_of[s]]
            for (r = 1; r <= nr; r++)
                if (!(r in has_sub) && !(root[r] in isrepo) && (root[r] in total)) show[root[r]]
            for (s in sub_of) if (!(s in isrepo)) show[s]
            for (folder in show) {
                best = 0
                for (i = 1; i <= ni; i++)
                    if (n[folder, i] > n[folder, best]) best = i
                print folder "\t" best "\t" (best ? n[folder, best] : 0) "\t" total[folder]
            }
        }
    ' "$commits" | sort
}

# Ask for an identity number between 1 and $1 (or s to skip). $2 is the
# default for an empty reply (0 = none). Sets $answer to the number or "s".
ask_identity() {
    if [ "$2" -gt 0 ]; then prompt="Identity [Enter = $2 | 1-$1 | s = skip]: "
    else prompt="Identity [1-$1 | s = skip]: "; fi
    while :; do
        ask "$prompt" || die "aborted"
        [ -z "$answer" ] && [ "$2" -gt 0 ] && answer=$2
        case $answer in
            s|S) answer=s; return 0 ;;
            ''|*[!0-9]*) ;;
            *) [ "$answer" -ge 1 ] && [ "$answer" -le "$1" ] && return 0 ;;
        esac
        printf 'Please enter a number between 1 and %d, or s.\n' "$1" >/dev/tty
    done
}

# Offer one identity per folder, suggested from the scanned repositories,
# and write the chosen ones as folder identities.
choose_folders() {
    new_tmp ids
    config_authors >"$ids"
    count=$(wc -l <"$ids" | tr -d ' ')
    if [ "$count" -eq 0 ]; then
        say "no [authors] in the config; no folder identities set."
        return 0
    fi

    if [ -n "$(list_folder_rules)" ]; then
        printf '\nFolder identities already set:\n' >/dev/tty
        show_folder_rules >/dev/tty
        confirm "Replace them? [y/N] " n || { say "kept the folder identities."; return 0; }
    fi

    printf '\nFolder identities: every repository below a folder commits as its identity,\n' >/dev/tty
    printf 'without asking. Identities:\n' >/dev/tty
    awk -F "$tab" '{ printf "  %d) %s <%s>\n", NR, $1, $2 }' "$ids" >/dev/tty

    new_tmp rules
    new_tmp candidates
    another="Folder (empty to finish): "
    if [ -s "${commits:-}" ]; then
        folder_candidates "$ids" >"$candidates"
        another="Another folder (empty to finish): "
    fi
    while IFS=$tab read -r folder best mine all <&3; do
        if [ "$best" -gt 0 ]; then
            printf '%s: %s (%d of %d commits)\n' "$(tilde "$folder")" \
                "$(sed -n "${best}p" "$ids" | awk -F "$tab" '{ print $1 " <" $2 ">" }')" \
                "$mine" "$all" >/dev/tty
        else
            printf '%s: no listed identity has commits here\n' "$(tilde "$folder")" >/dev/tty
        fi
        ask_identity "$count" "$best"
        [ "$answer" = s ] || printf '%s\t%s\n' "$folder" "$answer" >>"$rules"
    done 3<"$candidates"

    while :; do
        ask "$another" || die "aborted"
        [ -n "$answer" ] || break
        case $answer in
            '~'|'~/'*) answer=${HOME:-}${answer#'~'} ;;
        esac
        folder=$(cd "$answer" 2>/dev/null && pwd -P) || {
            printf 'Not a directory: %s\n' "$answer" >/dev/tty
            continue
        }
        ask_identity "$count" 0
        [ "$answer" = s ] || printf '%s\t%s\n' "$folder" "$answer" >>"$rules"
    done

    remove_folder_rules delete
    [ -s "$rules" ] || { say "no folder identities set."; return 0; }
    mkdir -p "$folders_dir" || die "cannot create $folders_dir"

    # Last choice per folder wins; parents first, so that a subfolder's
    # identity, included later by git, overrides its parent's.
    awk -F "$tab" '{ id[$1] = $2 } END { for (f in id) print f "\t" id[f] }' "$rules" |
        sort | while IFS=$tab read -r folder n; do
            line=$(sed -n "${n}p" "$ids")
            name=${line%%"$tab"*}
            email=${line#*"$tab"}
            base=$(printf '%s' "${folder##*/}" | tr -c 'A-Za-z0-9._-' '_')
            file="$folders_dir/${base:-root}.gitconfig"
            i=1
            while [ -e "$file" ]; do
                i=$((i + 1))
                file="$folders_dir/${base:-root}-$i.gitconfig"
            done
            git config --file "$file" user.name "$name" &&
                git config --file "$file" user.email "$email" &&
                git config --global --add "includeIf.gitdir:$folder/.path" "$file" ||
                die "could not write the folder identity for $folder"
        done
    say "folder identities set:"
    show_folder_rules >&2
}

# --- global identity -------------------------------------------------------

# The author check asks for an identity in each repository, so a global
# user.name / user.email is not needed. Where the hooks do not run (--no-verify,
# a repository with its own core.hooksPath), git would use it without asking.
# Offer to remove it.
check_global_identity() {
    gname=$(git config --global user.name 2>/dev/null)
    gemail=$(git config --global user.email 2>/dev/null)
    [ -n "$gname$gemail" ] || return 0

    printf '\nA global git identity is set:\n' >/dev/tty
    [ -n "$gname" ] && printf '  user.name  = %s\n' "$gname" >/dev/tty
    [ -n "$gemail" ] && printf '  user.email = %s\n' "$gemail" >/dev/tty
    printf 'git-bouncer asks for an identity in each repository instead. Where the\n' >/dev/tty
    printf 'hooks do not run (--no-verify, own core.hooksPath), git commits with it silently.\n' >/dev/tty
    confirm "Remove the global user.name / user.email? [y/N] " n || {
        say "kept the global git identity."
        return 0
    }

    for key in user.name user.email; do
        [ -n "$(git config --global "$key" 2>/dev/null)" ] || continue
        git config --global --unset-all "$key" || say "could not unset the global $key"
        left=$(git config --global --show-origin "$key" 2>/dev/null) &&
            say "the global $key is still set: $left"
    done
    say "removed the global git identity. To restore it:"
    [ -n "$gname" ] && printf '  git config --global user.name "%s"\n' "$gname" >&2
    [ -n "$gemail" ] && printf '  git config --global user.email "%s"\n' "$gemail" >&2
    return 0
}

# --- main ------------------------------------------------------------------

if [ -n "$uninstall" ]; then
    uninstall_hooks
    exit 0
fi

has_tty || die "setup.sh asks questions and must be run from a terminal."

# Without --scan, ask for one directory to scan (empty skips).
ask_scan_dir() {
    [ -z "$scan_dirs" ] || return 0
    ask "$1" || die "aborted"
    case $answer in
        '~'|'~/'*) answer=${HOME:-}${answer#'~'} ;;
    esac
    [ -n "$answer" ] && scan_dirs="$answer$nl"
}

if [ -n "$folders_only" ]; then
    # Use the existing [authors]; scan only when there are none yet.
    if [ -z "$(config_authors)" ]; then
        say "no [authors] in the config yet; scanning for committers."
        ask_scan_dir "Directory to scan for committers and folders (empty to skip): "
        scan_repos
        choose_authors
        if [ ! -f "$config" ]; then
            [ -f "$patterns" ] || die "patterns file not found: $patterns"
            mkdir -p "$install_dir" || die "cannot create $install_dir"
            write_config
        elif [ -n "$authors" ]; then
            add_config_authors
        fi
    fi
    choose_folders
    exit 0
fi

[ -f "$here/.githooks/commit-check.sh" ] || die "cannot find $here/.githooks"
[ -f "$patterns" ] || die "patterns file not found: $patterns"
! grep -q '^[[:space:]]*\[.*\][[:space:]]*$' "$patterns" ||
    die "$patterns must only contain patterns, not [section] lines"

install_hooks

ask_scan_dir "Directory to scan for committers and folders (empty to skip): "
scan_repos

if [ -f "$config" ] && ! confirm "Overwrite the existing config $config? [y/N] " n; then
    say "kept the existing config."
else
    choose_authors
    write_config
fi

choose_folders

check_global_identity
