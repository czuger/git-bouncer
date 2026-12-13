# How it works

Ever pushed a commit with your personal email to a work project, or the other way
around? Ever committed a password or an API key by accident? Both mistakes are easy to
make and hard to undo, because once something is in a repository's history it tends to
stay there. Bonus: it removes that “Co-Authored-By:” trailer you’ve been desperately trying to avoid, by default.

git-bouncer stands at the door of every commit and checks two things:

- **Who you are.** Repositories inside a folder you assigned (say `~/python/rdsdiag`)
  commit as that folder's identity. Anywhere else, a new repository asks which identity
  to use instead of quietly picking one for you, so work and personal projects stay separate.
- **What you bring in.** Secrets in commit messages are removed automatically. If you
  turn the content check on (`setup.sh -c`), changes that contain something that looks
  like a password, a key or a token also stop the commit, which shows you where it is,
  before the secret ever leaves your machine.

You install it once, it works in all your repositories, and it stays out of the way
until it is needed. No server, no account, nothing to run in the background.

## The checks

POSIX-shell git hooks that check who is committing and keep secrets out of commits.
They read one global config: `~/.config/git-bouncer/config` (or `$XDG_CONFIG_HOME/git-bouncer/config`).

- **Folder identities**: every repo below a folder set up with `folders.sh` gets that
  folder's identity from git itself (no menu, no redo; also with `--no-verify` and in IDEs).
- **Author check** (pre-commit): if the repo has no local `user.name`/`user.email` and no
  folder identity, pick an identity from a menu. It is saved with `git config --local`, then the commit
  is stopped (git already chose its author): run it again. Without a terminal (IDE, GUI),
  the hook prints the `git config --local` commands and blocks.
- **Content check** (pre-commit, off by default, `setup.sh -c` to enable): blocks the commit if a line *added* in the staged
  diff matches a censored pattern. Reports file, line and pattern, never the matched
  text. Files are never modified. Bypass with `git commit --no-verify`.
- **Message censoring** (commit-msg): removes every match from the message.
  Never blocks, needs no terminal.

```
git-bouncer: no commit author is configured for this repository.
Who is committing?
  1) John Doe <john@company.com>
  2) Enter another identity
Choice [1-2]:

git-bouncer: commit blocked, staged changes match censored patterns:
  src/db.js:3: matches *password*
```

## Notes

- A repo's own `core.hooksPath` (husky, per-repo install) wins over the global one.
- A global `core.hooksPath` makes git ignore `.git/hooks/`; git-bouncer still runs
  `.git/hooks/pre-commit` and `commit-msg` after its checks if executable. Other hooks
  (e.g. `pre-push`) don't run.
- The author check runs in every repo without a local or folder identity, even if a global one is set.
