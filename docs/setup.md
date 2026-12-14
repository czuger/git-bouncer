# Setup in detail

## `setup.sh`

`setup.sh` (interactive) never replaces anything you already have, so you can run it
again at any time:
1. Copies the hooks to `~/.config/git-bouncer/hooks/` and sets
   `git config --global core.hooksPath` to it (asks before replacing an existing one).
2. Creates the config if it is missing, then shows the default `[censor]` patterns it
   lacks and asks before adding them. Sets the content check if `-c` or `-C` is given,
   and says whether it is on (off unless enabled).
3. Asks to scan for authors (`authors.sh -s`): everyone who authored/committed in the git
   repos under each `--scan` dir (repeatable; asked for if omitted, empty skips), plus your
   global identity, grouped by email, most commits first, leaving out the ones already in
   `[authors]` and GitHub's `noreply@github.com`. You pick with `1,3-5`, `a` (all) or empty (none).
4. Asks to add folder identities (`folders.sh -m`): asks for a folder and its identity,
   as `folders.sh -a` does, again and again until you leave the folder empty. Other
   folders are left as they are.
5. Offers to remove the global `user.name`/`user.email` (default: no) and prints the
   restore commands. It is not needed, and where hooks don't run (`--no-verify`, a repo
   with its own `core.hooksPath`) git would silently use it. Don't use
   `user.useConfigOnly` instead: git refuses before pre-commit runs, so no menu.

| `setup.sh` option | Effect |
|---|---|
| `-s DIR`, `--scan DIR` | Scan the repositories under `DIR` for authors |
| `-p FILE`, `--patterns FILE` | Offer the `[censor]` patterns of `FILE` instead of `defaults/censor-patterns` |
| `-c`, `--content-check` | Block commits whose staged changes match `[censor]` (`content-check = on`) |
| `-C`, `--no-content-check` | Stop blocking them (`content-check = off`, the default) |
| `-u`, `--uninstall` | Unset the global `core.hooksPath` (only if it points at git-bouncer) and remove the folder identities from the global git config. Files are kept |
| `-h`, `--help` | Show the help |

## Managing authors and folders

Authors, censor patterns and folder identities are only ever added; to remove one,
delete it explicitly.

| `authors.sh` | Effect |
|---|---|
| `-l`, `--list` | List the `[authors]`, with the folders that commit as each one |
| `-a`, `--add ["Name <email>"]` | Add an author (asked for if omitted); an existing email is not added twice |
| `-d`, `--delete [N\|EMAIL]...` | Delete authors by number (`1,3-5`) or email (asked for if omitted). Folder identities using them are kept, with a hint to delete them |
| `-s`, `--scan [DIR]...` | Offer the committers of the repos under each `DIR` that are not listed yet |
| `-e`, `--edit` | Open the config in `$VISUAL` / `$EDITOR` (default `vi`) |

| `folders.sh` | Effect |
|---|---|
| `-l`, `--list` | List the folder identities, numbered |
| `-a`, `--add [DIR]` | Set one folder's identity, from `[authors]` or a new one (`n`, also added to `[authors]`) |
| `-m`, `--add-multiple [DIR]...` | Run `-a` on each `DIR`, then on folders asked one after another until an empty reply (as in `setup.sh`) |
| `-d`, `--delete [N\|DIR]...` | Delete folder identities by number (`1,3-5`) or folder (asked for if omitted) |

## `censor.sh`

| Command | Effect |
|---|---|
| `./censor.sh` or `./censor.sh status` | Show whether the content check is on and how many `[censor]` patterns there are |
| `./censor.sh on` | Block commits whose staged changes match `[censor]` (same as `setup.sh -c`) |
| `./censor.sh off` | Stop scanning staged changes (same as `setup.sh -C`); commit messages are still censored |

## `status.sh`

`./status.sh` changes nothing. It shows whether the hooks are installed and up to date,
the config's `[authors]`, number of `[censor]` patterns and whether the content check is on, the folder identities, the
global identity and, inside a repo, which identity it commits as and why.
