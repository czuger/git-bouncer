# Configuration

The config lives in `~/.config/git-bouncer/config` (or `$XDG_CONFIG_HOME/git-bouncer/config`).

```ini
# Comments and blank lines are ignored.
[authors]
John Doe <john@company.com>

[censor]
*password*
api_key=*
/token[[:space:]]*[:=][[:space:]]*[^[:space:]]+/

[options]
content-check = on
```

- `[authors]`: one `Name <email>` per line; malformed lines are ignored with a warning.
  Missing → the author check asks you to type a name and email.
- `[censor]`: one pattern per line, case-insensitive, matching anywhere in a line.
  Missing → nothing is checked or censored.
  - **Glob** (default): `*` any run, `?` one char, all else literal. `*` is greedy, so
    `api_key=*` matches to end of line.
  - **Regex**: `/.../`, POSIX ERE (as in `grep -E`).
  - Patterns matching empty text (e.g. `*`) are ignored with a warning; an invalid
    regex blocks the commit.
- `[options]`: `key = value` lines.
  - `content-check = on` (or `yes`, `true`, `1`): the pre-commit hook blocks commits whose
    staged changes match `[censor]`. Off when missing, as in new configs. Set it with
    `censor.sh on` / `off` (or `setup.sh -c` / `-C`). Commit messages are censored either way.

[`defaults/censor-patterns`](../defaults/censor-patterns) seeds new configs: private keys,
AWS/GitHub/Slack/OpenAI/Anthropic/Google keys, quoted
`password = "..."` assignments and Claude co-author trailers. Same syntax as `[censor]`,
no `[section]` lines.

## Folder identities

Each one is a small file, `~/.config/git-bouncer/folders/<folder>.gitconfig`, holding
`user.name`/`user.email`, plus an `includeIf "gitdir:<folder>/"` entry in your global git
config that points at it. Change it with `folders.sh -a <folder>`, or edit the file.
A repo's local `user.name`/`user.email` still wins; a subfolder's identity wins over its parent's.
