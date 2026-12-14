# git-bouncer shared helpers, sourced by setup.sh, authors.sh, folders.sh,
# censor.sh and status.sh (each sets $here to its own directory before sourcing this file).
#
# Data is only ever added: adding an author, a censor pattern or a folder
# identity never removes another one. Removal happens only through an
# explicit delete (authors.sh -d, folders.sh -d).

set -u
LC_ALL=C
export LC_ALL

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

# --- terminal --------------------------------------------------------------

has_tty() { (: </dev/tty) 2>/dev/null; }

need_tty() { has_tty || die "$1 asks questions and must be run from a terminal."; }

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

# Show a path with $HOME written as ~.
tilde() {
    case $1 in
        "${HOME:-/nonexistent}"/*) printf '~%s' "${1#"$HOME"}" ;;
        *) printf '%s' "$1" ;;
    esac
}

# Set $dir to the absolute, physical path of directory $1 (a leading ~ is
# expanded). Fails if it is not a directory.
abs_dir() {
    dir=$1
    case $dir in
        '~'|'~/'*) dir=${HOME:-}${dir#'~'} ;;
    esac
    dir=$(cd "$dir" 2>/dev/null && pwd -P)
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

# --- config ----------------------------------------------------------------

# Create the config with empty [authors] and [censor] sections if it does not
# exist yet. Never touches an existing config.
ensure_config() {
    [ -f "$config" ] && return 0
    mkdir -p "$install_dir" || die "cannot create $install_dir"
    {
        printf '# git-bouncer configuration, created on %s.\n' "$(date +%Y-%m-%d)"
        printf '# Used by every repository. Manage it with authors.sh, or edit it by hand.\n'
        printf '# One entry per line. Blank lines and lines starting with # are ignored.\n\n'
        printf '[authors]\n'
        printf '# Offered as a menu when no local user.name / user.email is set.\n\n'
        printf '[censor]\n'
        printf '# Globs, or POSIX ERE between slashes. Case-insensitive.\n\n'
        printf '[options]\n'
        printf '# content-check = on blocks commits whose staged changes match [censor]\n'
        printf '# (off by default; commit messages are always censored).\n'
    } >"$config" || die "could not write $config"
    say "config created: $config"
}

# Print the entries of [section $1] from the config, one per line (trimmed).
read_section() {
    [ -f "$config" ] || return 0
    awk -v want="$1" '
        { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
        $0 == "" || /^#/ { next }
        /^\[.*\]$/ { cur = tolower(substr($0, 2, length($0) - 2)); next }
        cur == want { print }
    ' "$config"
}

# Print the value of [options] entry $1 (key = value), lowercased; empty if unset.
get_option() {
    read_section options | awk -v want="$1" '
        i = index($0, "=") {
            k = substr($0, 1, i - 1); v = substr($0, i + 1)
            gsub(/[ \t]/, "", k); gsub(/[ \t]/, "", v)
            if (tolower(k) == want) r = tolower(v)
        }
        END { print r }
    '
}

# True if [options] entry $1 is on (on, yes, true or 1).
option_on() {
    case $(get_option "$1") in on|yes|true|1) return 0 ;; esac
    return 1
}

# Set [options] entry $1 to $2, replacing its current value (the section is
# created if it is missing).
set_option() {
    ensure_config
    tmp="$config.tmp.$$"
    tmpfiles="$tmpfiles $tmp"
    new_tmp found
    awk -v want="$1" -v val="$2" -v foundf="$found" '
        {
            t = $0
            sub(/\r$/, "", t); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
            if (t ~ /^\[.*\]$/) cur = tolower(substr(t, 2, length(t) - 2))
            else if (cur == "options" && t !~ /^#/ && (i = index(t, "="))) {
                k = substr(t, 1, i - 1)
                gsub(/[ \t]/, "", k)
                if (tolower(k) == want) {
                    if (!done) print want " = " val
                    done = 1
                    next
                }
            }
            print
        }
        END { if (done) print "y" > foundf }
    ' "$config" >"$tmp" && mv "$tmp" "$config" || die "could not update $config"
    [ -s "$found" ] && return 0
    new_tmp entry
    printf '%s = %s\n' "$1" "$2" >"$entry"
    add_to_section options "$entry" >/dev/null
}

# Print "name<TAB>email" for each valid [authors] entry of the config.
config_authors() {
    read_section authors | awk '
        match($0, /<[^<>]*@[^<>]*>$/) && RSTART > 1 {
            name = substr($0, 1, RSTART - 1)
            sub(/[ \t]+$/, "", name)
            if (name != "") print name "\t" substr($0, RSTART + 1, RLENGTH - 2)
        }
    '
}

# Shared awk code for add_to_section / remove_from_section: the identity of
# an entry. Authors are the same when their emails match (case ignored),
# other entries when their text matches.
section_key_awk='
    function trim(s) { sub(/\r$/, "", s); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function key(s) {
        s = trim(s)
        if (want == "authors" && match(s, /<[^<>]*>$/)) return tolower(substr(s, RSTART + 1, RLENGTH - 2))
        return s
    }
'

# Add the lines of file $2 to [section $1] of the config, after its last
# entry (creating the section at the end if it is missing). Lines already
# in the section are skipped. Prints the lines that were added.
add_to_section() {
    ensure_config
    new_tmp added
    tmp="$config.tmp.$$"
    tmpfiles="$tmpfiles $tmp"
    awk -v want="$1" -v newf="$2" -v addedf="$added" "$section_key_awk"'
        BEGIN { while ((getline l < newf) > 0) if (trim(l) != "") add[++na] = trim(l) }
        {
            line[NR] = $0
            t = trim($0)
            if (t ~ /^\[.*\]$/) {
                cur = tolower(substr(t, 2, length(t) - 2))
                if (cur == want && !at) { at = NR; insec = 1 } else insec = 0
                next
            }
            if (cur == want && t != "" && t !~ /^#/) have[key(t)]
            if (insec && t != "") at = NR
        }
        END {
            for (i = 1; i <= na; i++)
                if (!(key(add[i]) in have)) { have[key(add[i])]; out = out add[i] "\n" }
            printf "%s", out > addedf
            for (i = 1; i <= NR; i++) {
                print line[i]
                if (i == at) printf "%s", out
            }
            if (!at && out != "") printf "\n[%s]\n%s", want, out
        }
    ' "$config" >"$tmp" && mv "$tmp" "$config" || die "could not update $config"
    cat "$added"
}

# Remove from [section $1] of the config the entries matching the lines of
# file $2 (authors by email). Prints the lines that were removed.
remove_from_section() {
    [ -f "$config" ] || return 0
    new_tmp removed
    tmp="$config.tmp.$$"
    tmpfiles="$tmpfiles $tmp"
    awk -v want="$1" -v delf="$2" -v removedf="$removed" "$section_key_awk"'
        BEGIN { while ((getline l < delf) > 0) if (trim(l) != "") del[key(l)] }
        {
            t = trim($0)
            if (t ~ /^\[.*\]$/) cur = tolower(substr(t, 2, length(t) - 2))
            else if (cur == want && t != "" && t !~ /^#/ && (key(t) in del)) {
                print t > removedf
                next
            }
            print
        }
    ' "$config" >"$tmp" && mv "$tmp" "$config" || die "could not update $config"
    cat "$removed"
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

# Print the folder of an includeIf key such as includeif.gitdir:/a/b/.path.
rule_folder() {
    folder=${1#*.gitdir:}
    folder=${folder%.path}
    printf '%s' "${folder%/}"
}

# Print "folder<TAB>name<TAB>email<TAB>key<TAB>file" for each folder
# identity, sorted by folder.
folder_list() {
    list_folder_rules | while IFS=$tab read -r key file; do
        printf '%s\t%s\t%s\t%s\t%s\n' "$(rule_folder "$key")" \
            "$(git config --file "$file" user.name 2>/dev/null)" \
            "$(git config --file "$file" user.email 2>/dev/null)" "$key" "$file"
    done | sort -t "$tab" -k1,1
}

# Print the folder identities as "  ~/folder -> Name <email>", numbered if $1
# is "numbered".
show_folder_rules() {
    folder_list | awk -F "$tab" -v num="${1:-}" -v home="${HOME:-/nonexistent}" '{
        f = $1
        if (index(f, home "/") == 1) f = "~" substr(f, length(home) + 1)
        printf "  %s%s -> %s <%s>\n", (num ? NR ") " : ""), f, $2, $3
    }'
}

# Unset the global includeIf entry $1 = file $2, and drop its section if it
# is left empty, so that a later --add creates a new one at the end.
unset_folder_rule() {
    git config --global --fixed-value --unset-all "$1" "$2" ||
        { say "could not remove the global $1"; return 1; }
    _section=${1%.path}
    git config --global --name-only --get-regexp '^includeif\.' 2>/dev/null |
        awk -v s="$_section." 'index(tolower($0), tolower(s)) == 1 { found = 1 } END { exit !found }' ||
        git config --global --remove-section "$_section" 2>/dev/null
    return 0
}

# Remove the folder identity of folder $1 (entry and file). Fails if there
# is none.
remove_folder_rule() {
    found=
    new_tmp matches
    folder_list | awk -F "$tab" -v f="$1" '$1 == f' >"$matches"
    while IFS=$tab read -r _f _n _e _k _file; do
        unset_folder_rule "$_k" "$_file" && rm -f "$_file" && found=1
    done <"$matches"
    [ -n "$found" ]
}

# Remove every global includeIf entry pointing into $folders_dir. With
# "delete", also delete their files.
remove_folder_rules() {
    list_folder_rules | while IFS=$tab read -r key file; do
        unset_folder_rule "$key" "$file"
        [ "${1:-}" = delete ] && rm -f "$file"
    done
    return 0
}

# Re-add the folder identities sorted by folder, parents first, so that a
# subfolder's identity, included later by git, overrides its parent's.
sort_folder_rules() {
    new_tmp sorted
    folder_list >"$sorted"
    while IFS=$tab read -r _f _n _e _k _file; do
        unset_folder_rule "$_k" "$_file"
    done <"$sorted"
    while IFS=$tab read -r _f _n _e _k _file; do
        git config --global --add "includeIf.gitdir:$_f/.path" "$_file" ||
            say "could not restore the folder identity for $_f"
    done <"$sorted"
}

# Set the identity of folder $1 to name $2, email $3, replacing only that
# folder's previous identity if it had one.
add_folder_rule() {
    remove_folder_rule "$1"
    mkdir -p "$folders_dir" || die "cannot create $folders_dir"
    _base=$(printf '%s' "${1##*/}" | tr -c 'A-Za-z0-9._-' '_')
    _file="$folders_dir/${_base:-root}.gitconfig"
    _i=1
    while [ -e "$_file" ]; do
        _i=$((_i + 1))
        _file="$folders_dir/${_base:-root}-$_i.gitconfig"
    done
    git config --file "$_file" user.name "$2" &&
        git config --file "$_file" user.email "$3" &&
        git config --global --add "includeIf.gitdir:$1/.path" "$_file" ||
        die "could not write the folder identity for $1"
    sort_folder_rules
}

# Ask for an identity number between 1 and $1, or s to skip (and n for a new
# identity if $3 is "new"). $2 is the default for an empty reply (0 = none).
# Sets $answer to the number, "s" or "n".
ask_identity() {
    extra=
    [ "${3:-}" = new ] && extra=" | n = new"
    if [ "$2" -gt 0 ]; then prompt="Identity [Enter = $2 | 1-$1$extra | s = skip]: "
    elif [ "$1" -gt 0 ]; then prompt="Identity [1-$1$extra | s = skip]: "
    else prompt="Identity [n = new | s = skip]: "; fi
    while :; do
        ask "$prompt" || die "aborted"
        [ -z "$answer" ] && [ "$2" -gt 0 ] && answer=$2
        case $answer in
            s|S) answer=s; return 0 ;;
            n|N) [ -n "$extra" ] && { answer=n; return 0; } ;;
            ''|*[!0-9]*) ;;
            *) [ "$answer" -ge 1 ] && [ "$answer" -le "$1" ] && return 0 ;;
        esac
        printf 'Please enter a number between 1 and %d, or s.\n' "$1" >/dev/tty
    done
}

# Ask for a name and an email; set $name and $email.
ask_new_identity() {
    while :; do
        ask "Name: " || die "aborted"
        name=$answer
        case $name in ''|*[\<\>]*) printf 'Please enter a name without < or >.\n' >/dev/tty; continue ;; esac
        break
    done
    while :; do
        ask "Email: " || die "aborted"
        email=$answer
        case $email in
            *[\<\>[:space:]]*|'') ;;
            ?*@?*) break ;;
        esac
        printf 'Please enter an email such as john@company.com.\n' >/dev/tty
    done
}

# --- scanning --------------------------------------------------------------

# Directories to scan, one per line. Starts with the ones passed down by
# setup.sh.
scan_dirs="${GB_SCAN_DIRS:-}"

# True if a scan made earlier in this setup.sh run can be reused.
have_scan() { [ -n "${GB_COMMITS:-}" ] && [ -s "${GB_SCAN_ROOTS:-}" ]; }

# Without directories to scan, ask for one (empty skips).
ask_scan_dir() {
    [ -z "$scan_dirs" ] || return 0
    have_scan && return 0
    ask "$1" || die "aborted"
    case $answer in
        '~'|'~/'*) answer=${HOME:-}${answer#'~'} ;;
    esac
    [ -n "$answer" ] && scan_dirs="$answer$nl"
    return 0
}

# Walk the git repositories under $scan_dirs once and store one line per
# commit in $commits: "repo<TAB>author name<TAB>author email<TAB>committer
# name<TAB>committer email", where repo is the repository's absolute path.
# Also store the absolute scan directories in $scan_roots, one per line.
# Within one setup.sh run, the first scan is shared through $GB_COMMITS and
# $GB_SCAN_ROOTS.
scan_repos() {
    if have_scan; then
        commits=$GB_COMMITS
        scan_roots=$GB_SCAN_ROOTS
        return 0
    fi
    new_tmp commits
    new_tmp scan_roots
    new_tmp repos
    printf '%s' "$scan_dirs" | while IFS= read -r d; do
        [ -n "$d" ] || continue
        abs_dir "$d" || { say "not a directory, skipped: $d"; continue; }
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

    if [ -n "${GB_COMMITS:-}" ]; then
        cp "$commits" "$GB_COMMITS" && cp "$scan_roots" "$GB_SCAN_ROOTS"
    fi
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
