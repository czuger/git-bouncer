# git-bouncer

Git hooks that check every commit at the door: the right author on it, and no secrets inside.

## 1. Install

```sh
git clone https://github.com/czuger/git-bouncer.git && cd git-bouncer
./setup.sh                      # install the hooks globally, create the config, add authors and folders (safe to rerun)
./setup.sh -s ~/code            # same, scanning the repos under ~/code for authors (repeatable)
./setup.sh -p FILE              # offer the censor patterns of FILE instead of the defaults
./setup.sh -c                   # also block commits whose staged changes contain a secret (-C: stop)
./setup.sh -u                   # uninstall (config files are kept)
```

## 2. Use

Just commit: a repo without an identity asks who you are, secrets and Claude co-author trailers
are removed from commit messages, and, with `setup.sh -c`, a commit with a secret is blocked.

```sh
git commit --no-verify          # bypass the checks once
```

### Status

```sh
./status.sh                     # show what is installed and who the current repo commits as
```

### Censor

```sh
./censor.sh                     # show whether staged changes are checked for secrets
./censor.sh on                  # block commits whose staged changes contain a secret
./censor.sh off                 # stop checking staged changes (commit messages are still censored)
```

### Authors

```sh
./authors.sh -l                 # list authors
./authors.sh -a "Name <email>"  # add an author
./authors.sh -d 1,3-5           # delete authors by number or email
./authors.sh -s DIR             # add committers found in the repos under DIR
./authors.sh -e                 # edit the config in $EDITOR
```

### Folders

```sh
./folders.sh -l                 # list folder identities
./folders.sh -a DIR             # make every repo under DIR commit as one author
./folders.sh -m DIR...          # same, for several folders
./folders.sh -d 1,3-5           # delete folder identities by number or folder
```

## More

- [How it works](docs/how-it-works.md)
- [Setup in detail](docs/setup.md)
- [Configuration](docs/configuration.md)
- [Per-repository install](docs/per-repository.md)
