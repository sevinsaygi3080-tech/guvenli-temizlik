# Güvenli Temizlik — Safe Disk Cleanup (English summary)

A Turkish, safety-first Linux disk-cleanup tool for Bash, with a Go/Wails
desktop UI. This file is a short English summary; the full manual is
[`README.md`](README.md) (Turkish) and the man page
[`man/guvenli-temizlik.1`](man/guvenli-temizlik.1). Run
`guvenli-temizlik.sh --help` for the complete option list.

## Requirements

- GNU/Linux, Bash 4+, GNU coreutils/findutils, `awk`, `sed`, `grep`.
- Python 3 plus the bundled `guvenli-temizlik-safe-delete.py` helper
  (next to the main script) for the `dup`/`big` steps in interactive and
  `--plan`/`--apply` flows. Both are checked up front; if missing, the
  tool errors out and deletes nothing. `--dry-run` does not need them.
- `journalctl`, `systemd-tmpfiles`, `sudo`, `npm`, `docker` are only used
  by their respective system steps.

## Safety model in one paragraph

Nothing is deleted directly from a scan list. A **plan** is prepared
first (`--plan` or the GUI), shown for review, and only then applied
(`--apply`). Every path is **re-verified immediately before deletion**
(identity, size and timestamps must match the plan; the Python helper
opens files descriptor-by-descriptor without following symlinks).
Re-downloadable items (package caches, journals past retention, browser
caches, …) are deleted permanently because their content is recreated.
Your own files (`dup` duplicates, `big` large files) are permanently
deleted by default; with `--cop-kutusu` they are quarantined instead and
can be restored with `--geri-al`. An interrupted apply leaves a snapshot
you can restore from the GUI. A weekly systemd timer can run a fixed,
conservative step set unattended (`--sadece apt,journal,tmpfiles,pip,pycache,cache --evet`).

## Quick start

```sh
guvenli-temizlik.sh                 # interactive cleanup (asks per step)
guvenli-temizlik.sh --kesif         # measure known locations, read-only
guvenli-temizlik.sh --envanter      # track large home files over time
guvenli-temizlik.sh --dry-run       # no deletion; estimated gains
guvenli-temizlik.sh --plan          # build a plan, open the GUI to apply
guvenli-temizlik.sh --dogrula       # health checks (--doctor in the GUI)
guvenli-temizlik.sh --version       # print version
```

Useful filters: `--min 100M` (only steps at or above a size),
`--sadece apt,journal` (only these steps), `--atla dup,big` (skip steps),
`--kategori belgeler,gorseller` (file-category filter for `dup`/`big`).

## GUI

`guvenli-temizlik-ui/` contains the desktop app (`guvenli-temizlik-ui`
binary from releases, or build with Wails 2). It mirrors the CLI flows:
select steps → build plan → review → apply, plus inventory, discovery
scans, package management, settings, decision/trial history, and
one-click diagnostic and cleanup reports. The UI defaults to Turkish;
English and German are available in the top bar.

## Shell completion

Bash and zsh completions ship in `completions/` and are installed by the
`.deb`/`.rpm` packages. For a source install:

```sh
cp completions/guvenli-temizlik.bash ~/.local/share/bash-completion/completions/guvenli-temizlik
cp completions/_guvenli-temizlik ~/.local/share/zsh/site-functions/   # if that dir is on your fpath
```

## Tests

CI runs the shell suite (`guvenli-temizlik-test.sh`), the Python tests,
the Go tests and the frontend unit tests; `scripts/check.sh` runs the
same gates locally.
