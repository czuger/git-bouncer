#!/bin/sh
# git-bouncer status: show what setup.sh has set up (hooks, config, folder
# identities, global identity) and which identity the current repository
# commits as. Read-only: asks nothing and changes nothing.
#
# Usage: status.sh [-h|--help]

set -u
LC_ALL=C
export LC_ALL

here=$(cd "$(dirname "$0")" && pwd -P) || exit 1
install_dir="${XDG_CONFIG_HOME:-${HOME:-}/.config}/git-bouncer"
hooks_dir="$install_dir/hooks"
config="$install_dir/config"
folders_dir="$install_dir/folders"
tab=$(printf '\t')

case ${1:-} in
    '') ;;
    -h|--help)
        printf 'Usage: status.sh\n\nShows what git-bouncer has set up and which identity the current\nrepository commits as. Changes nothing.\n'
        exit 0
        ;;
    *) printf 'Usage: status.sh [-h|--help]\n' >&2; exit 1 ;;
esac

# --- helpers (same as in setup.sh) -------------------------------------------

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

# Count the [censor] entries of the config.
count_censor() {
    awk '
        { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, "") }
        $0 == "" || /^#/ { next }
        /^\[.*\]$/ { cur = tolower(substr($0, 2, length($0) - 2)); next }
        cur == "censor" { n++ }
        END { print n + 0 }
    ' "$config"
}

# Print the folder of an includeIf key such as includeif.gitdir:/a/b/.path.
rule_folder() {
    folder=${1#*.gitdir:}
    folder=${folder%.path}
    printf '%s' "${folder%/}"
}

# --- hooks -----------------------------------------------------------------

printf 'Hooks\n'
current=$(git config --global core.hooksPath 2>/dev/null)
if [ -z "$current" ]; then
    printf '  not installed (no global core.hooksPath); run setup.sh\n'
elif [ "$current" != "$hooks_dir" ]; then
    printf '  not installed: the global core.hooksPath points elsewhere:\n    %s\n' "$current"
else
    outdated=
    for f in commit-check.sh pre-commit commit-msg; do
        if [ ! -x "$hooks_dir/$f" ]; then
            outdated="$outdated $f (missing)"
        elif [ -f "$here/.githooks/$f" ] && ! cmp -s "$here/.githooks/$f" "$hooks_dir/$f"; then
            outdated="$outdated $f"
        fi
    done
    printf '  installed in %s\n' "$(tilde "$hooks_dir")"
    [ -n "$outdated" ] &&
        printf '  differ from this checkout:%s; run setup.sh again to update\n' "$outdated"
fi

# --- config ----------------------------------------------------------------

printf '\nConfig %s\n' "$(tilde "$config")"
if [ ! -f "$config" ]; then
    printf '  missing; run setup.sh\n'
else
    authors=$(config_authors)
    if [ -n "$authors" ]; then
        printf '  authors:\n'
        printf '%s\n' "$authors" | awk -F "$tab" '{ printf "    %s <%s>\n", $1, $2 }'
    else
        printf '  authors: none (the author check asks for a name and email)\n'
    fi
    n=$(count_censor)
    printf '  censor patterns: %d\n' "$n"
fi

# --- folder identities -----------------------------------------------------

printf '\nFolder identities\n'
rules=$(list_folder_rules)
if [ -z "$rules" ]; then
    printf '  none\n'
else
    printf '%s\n' "$rules" | while IFS=$tab read -r key file; do
        folder=$(tilde "$(rule_folder "$key")")
        if [ -f "$file" ]; then
            printf '  %s -> %s <%s>\n' "$folder" \
                "$(git config --file "$file" user.name 2>/dev/null)" \
                "$(git config --file "$file" user.email 2>/dev/null)"
        else
            printf '  %s -> missing file %s\n' "$folder" "$(tilde "$file")"
        fi
    done
fi

# --- global identity -------------------------------------------------------

printf '\nGlobal identity\n'
gname=$(git config --global user.name 2>/dev/null)
gemail=$(git config --global user.email 2>/dev/null)
if [ -z "$gname$gemail" ]; then
    printf '  not set\n'
else
    printf '  %s <%s>\n' "${gname:-?}" "${gemail:-?}"
fi

# --- current repository ----------------------------------------------------

top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0

# Print "value<TAB>source" for config key $1 in this repository, where source
# is local, "folder <dir>", global or another file. Prints nothing if unset.
identity_source() {
    found=$(git config --show-scope --show-origin --get "$1" 2>/dev/null) || return 0
    scope=${found%%"$tab"*}
    rest=${found#*"$tab"}
    origin=${rest%%"$tab"*}
    origin=${origin#file:}
    value=${rest#*"$tab"}
    case $origin in
        "$folders_dir/"*)
            source=$(printf '%s\n' "$rules" | awk -F "$tab" -v f="$origin" '$2 == f { print $1; exit }')
            source="folder $(tilde "$(rule_folder "$source")")"
            ;;
        *) [ "$scope" = local ] || [ "$scope" = global ] && source=$scope || source=$(tilde "$origin") ;;
    esac
    printf '%s\t%s\n' "$value" "$source"
}

printf '\nThis repository %s\n' "$(tilde "$top")"
n=$(identity_source user.name)
e=$(identity_source user.email)
name=${n%%"$tab"*} nsrc=${n#*"$tab"}
email=${e%%"$tab"*} esrc=${e#*"$tab"}
case "$nsrc $esrc" in
    local\ local|folder\ *\ folder\ *|local\ folder\ *|folder\ *\ local)
        if [ "$nsrc" = "$esrc" ]; then
            printf '  commits as %s <%s> (%s)\n' "$name" "$email" "$nsrc"
        else
            printf '  commits as %s <%s> (name: %s, email: %s)\n' "$name" "$email" "$nsrc" "$esrc"
        fi
        ;;
    *)
        printf '  no local or folder identity: the author check will ask\n'
        [ -n "$name$email" ] &&
            printf '  (without the hooks, git would use %s <%s>)\n' "${name:-?}" "${email:-?}"
        ;;
esac
local_hooks=$(git config --local core.hooksPath 2>/dev/null)
[ -n "$local_hooks" ] &&
    printf '  has its own core.hooksPath (%s): git-bouncer does not run here\n' "$local_hooks"
exit 0
