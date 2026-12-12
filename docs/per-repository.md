# Per-repository install

Instead of the global install, copy `.githooks/` into the repo, then (once per clone):

```sh
git config core.hooksPath .githooks
```

| File | Role |
|---|---|
| `.githooks/commit-check.sh` | All the logic |
| `.githooks/pre-commit` | Calls `commit-check.sh pre-commit` |
| `.githooks/commit-msg` | Calls `commit-check.sh commit-msg <file>` |

Wrappers call the script via `sh` (no symlinks), so they work on Git for Windows.
If the executable bit gets lost:

```sh
chmod +x .githooks/*
git update-index --chmod=+x .githooks/pre-commit .githooks/commit-msg .githooks/commit-check.sh
```
