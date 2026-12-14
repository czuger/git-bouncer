#!/bin/sh
# git-bouncer setup: install the hooks for every repository (global
# core.hooksPath), create the global config and add the default censor
# patterns it lacks, then offer to scan for authors (authors.sh -s), to add
# folder identities (folders.sh -m) and to remove the global user.name /
# user.email. Nothing already set up is replaced: run it again at any time.
#
# Usage: see usage() below, or run "setup.sh --help".

here=$(cd "$(dirname "$0")" && pwd -P) || exit 1
. "$here/lib.sh"

usage() {
    cat <<EOF
Usage: setup.sh [-s|--scan DIR]... [-p|--patterns FILE] [-c|-C]
       setup.sh -u|--uninstall

Installs the git-bouncer hooks for every repository (git config --global
core.hooksPath), creates the global config if needed:
  $config
adds the default [censor] patterns it lacks (asks first), then offers to
scan for authors (authors.sh -s) and to add folder identities
(folders.sh -m). Authors, censor patterns and folder identities are only
ever added, never replaced.

  -s, --scan DIR       look for git repositories under DIR, for authors
                       (can be repeated; asked for if not given)
  -p, --patterns FILE  [censor] patterns to add
                       (default: $here/defaults/censor-patterns)
  -c, --content-check  block commits whose staged changes match [censor]
  -C, --no-content-check
                       stop blocking them (the default for a new config;
                       commit messages are always censored)
  -u, --uninstall      unset the global core.hooksPath and remove the folder
                       identities from the global git config (files are kept)
  -h, --help           show this help

Manage authors with authors.sh, folders with folders.sh and the content
check with censor.sh; run status.sh to see what is set.
EOF
}

patterns="$here/defaults/censor-patterns"
uninstall=
content_check=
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
        -f|--folders) die "$1 is now: folders.sh -m (see folders.sh --help)" ;;
        -c|--content-check) content_check=on; shift ;;
        -C|--no-content-check) content_check=off; shift ;;
        -u|--uninstall) uninstall=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 1 ;;
    esac
done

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

# --- censor ----------------------------------------------------------------

# Offer the patterns of $patterns that are not in [censor] yet.
merge_censor() {
    new_tmp missing
    new_tmp have
    read_section censor >"$have"
    sed 's/\r$//; s/^[[:space:]]*//; s/[[:space:]]*$//' "$patterns" |
        grep -v -e '^$' -e '^#' | grep -vxF -f "$have" >"$missing"
    n=$(wc -l <"$missing" | tr -d ' ')
    if [ "$n" -eq 0 ]; then
        say "[censor] already has every pattern of $(tilde "$patterns")."
        return 0
    fi
    printf '\n[censor] lacks %d pattern(s) of %s:\n' "$n" "$(tilde "$patterns")" >/dev/tty
    sed 's/^/  /' "$missing" >/dev/tty
    if confirm "Add them? [Y/n] " y; then
        add_to_section censor "$missing" >/dev/null
        say "added $n pattern(s) to [censor]."
    else
        say "[censor] left as is."
    fi
}

# --- content check ---------------------------------------------------------

# Set the content check if -c / -C was given, and say whether it is on.
apply_content_check() {
    [ -n "$content_check" ] && set_option content-check "$content_check"
    if option_on content-check; then
        say "content check on: commits whose staged changes match [censor] are blocked (setup.sh -C to stop)."
    else
        say "content check off: staged changes are not scanned (setup.sh -c to enable)."
    fi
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

need_tty setup.sh
[ -f "$here/.githooks/commit-check.sh" ] || die "cannot find $here/.githooks"
[ -f "$patterns" ] || die "patterns file not found: $patterns"
! grep -q '^[[:space:]]*\[.*\][[:space:]]*$' "$patterns" ||
    die "$patterns must only contain patterns, not [section] lines"

install_hooks
ensure_config
merge_censor
apply_content_check

# Pass the --scan directories down to authors.sh.
new_tmp GB_COMMITS
new_tmp GB_SCAN_ROOTS
GB_SCAN_DIRS=$scan_dirs
export GB_COMMITS GB_SCAN_ROOTS GB_SCAN_DIRS

printf '\n' >/dev/tty
if confirm "Scan repositories for authors (authors.sh -s)? [Y/n] " y; then
    sh "$here/authors.sh" -s || exit 1
fi
printf '\n' >/dev/tty
if confirm "Add folder identities (folders.sh -m)? [Y/n] " y; then
    sh "$here/folders.sh" -m || exit 1
fi

check_global_identity
