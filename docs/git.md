---
title: git and GitHub
order: 5
section: shell
summary: A format-compatible git, your gitconfig aliases, and a gh CLI.
---

# git and GitHub

## git

Lepton's `git` is format-compatible with upstream git: loose and packed
objects, index v2, refs, packed-refs and `.gitignore` (in any directory). It talks to GitHub
and other servers over HTTPS ("smart HTTP") and [SSH](#ssh-remotes)
(side-band-64k packs, OFS/REF deltas).

Supported subcommands: `init clone fetch pull push status add rm restore
reset commit log show diff branch checkout switch merge rebase stash tag submodule remote
config rev-parse ls-files ls-remote cat-file hash-object version`.

`~/.gitconfig` is honoured: `[include] path = .gitconfig.local`, all your
aliases (`gl`, `gll` with `--pretty=format:` placeholders, `st`, `ci`,
`co`, `br`, `df`, `dc`, `lg`, …), `user.name` / `user.email`,
`core.pager = cat`, `core.excludesfile`, `http.sslVerify` and
`url.<base>.insteadOf` / `pushInsteadOf`. The aliases
are listed on the [key bindings page](keybindings.html#git).

To throw away changes, `git checkout .` (or `git restore .`) puts every
tracked file from the current directory down back as committed,
deleted ones included; `git checkout FILE` does one file. Untracked
files are left alone (`git status` lists them).

### Pull requests

`gh` opens, merges and checks out pull requests, so the round trip
needs no browser:

```sh
git checkout -b fix-typo     # a branch for the change
git commit -am "Fix a typo"
gh pr create                 # pushes the branch, opens the PR (title from the commit)
gh pr merge --squash -d      # merges it on GitHub, deletes the branch, back on main, pulled
```

`gh pr merge` takes `--merge` (the default), `--squash` or `--rebase`;
whichever, your `main` only needs to fast-forward to GitHub's, so
`git pull` brings the merge in. `gh pr checkout N` checks out someone's
pull request to try it; `gh pr view` shows the current branch's.

### When the remote is ahead of you

Merges are fast-forward only, so when you've committed locally and the
remote has moved on too (`git status` says the branches "have
diverged"), put your commits on top of the remote's:

```sh
git pull --rebase            # or -r; git rebase origin/main after a fetch
git pull --rebase --autostash  # uncommitted changes stashed first, applied after
```

Each of your commits is made again on top of the remote's, with its
message and author, as long as it doesn't change a file the remote
changed too (a file both sides changed stops it, with nothing changed;
there's no `--continue`). Then, by hand: roll your commits back, set
their changes aside, catch up, and bring them back:

```sh
git reset --soft HEAD~1      # undo your last commit (HEAD~2: two), keeping its changes
git stash                    # put them aside
git pull                     # fast-forward to the remote
git stash pop                # your changes again, merged with the remote's
git commit -am "..."         # and commit them on top
```

`git stash pop` merges line by line: where you and the remote changed
the same lines, the file gets `<<<<<<<` / `>>>>>>>` conflict markers to
sort out, and the stash is kept until you `git stash drop` it.
`git stash list` shows the stashes, newest first (`stash@{0}`).

To throw your commits away instead, `git reset --hard HEAD~1` (or
`git reset --hard origin/main`: everything the remote doesn't have);
`git reset --hard ORIG_HEAD` undoes it.

### Limited: git merge (of diverged branches) and git rebase

Lepton's git has no three-way merge:

- `git merge` only fast-forwards: it moves your branch up to one that
  already contains it. Branches that have diverged (each with commits
  the other lacks) can't be merged; `git pull` likewise only
  fast-forwards.
- `git rebase` and `git pull --rebase` move your commits only when they
  don't change files the other side changed (no `-i`, no conflict
  resolution). `cherry-pick` and `revert` aren't available.

What to do instead: merge on GitHub (`gh pr create`, then `gh pr
merge`, with `--squash` or `--rebase` if you like; see
[Pull requests](#pull-requests)), or put your commits back on top of the
remote's by hand, as in [When the remote is ahead of
you](#when-the-remote-is-ahead-of-you). Both git commands say so when
they can't.

## SSH remotes

Private repositories are easiest over SSH: create a key once and every
clone, fetch and push uses it, with no token to paste. See
[SSH](ssh.html) for the details.

```sh
ssh-keygen && gh ssh-key add          # once (or add the .pub on github.com)
git clone git@github.com:you/private-repo.git
cd private-repo && git push
```

Remote URLs can be scp-like (`git@github.com:OWNER/REPO.git`),
`ssh://[user@]host[:port]/path`, or an alias from `~/.ssh/config`
(`gh:OWNER/REPO.git`). An existing HTTPS clone switches with `git remote
set-url origin git@github.com:OWNER/REPO.git`. To use SSH for every GitHub
URL, including ones you paste, add this to `~/.gitconfig`:

```ini
[url "git@github.com:"]
	insteadOf = https://github.com/
```

GitHub's host key is built in. For other servers, connect once with `ssh
HOST` to check and accept their key (git can't ask).

## gh

`gh auth login` stores a token in the same `~/.config/gh/hosts.yml`
format GitHub's own `gh` uses (or set `GH_TOKEN`), and git over HTTPS
uses it with GitHub: `git push`, and `git clone`, `fetch` and `pull` of
private repositories (only when GitHub asks for it; it is never sent to
other hosts). Each user's token and SSH key are their own, in their home
directory, from the shell and from `le`'s magit (`P p`, `F p`) alike. Scopes: `repo` and `read:org`, plus `admin:public_key` for
`gh ssh-key`.

```sh
gh auth login
gh repo view | list | clone OWNER/REPO | create NAME
gh ssh-key list | add [~/.ssh/id_ed25519.pub] [-t TITLE]
gh config set git_protocol ssh     # gh repo clone uses git@github.com: URLs
gh issue list | view N | create
gh pr list | view N
gh browse
gh api /user
```

## From the editor

In `le`, `SPC g s` opens a magit-style status buffer: `s` stages, `c c`
opens the commit message (finish with `, c` or `C-c C-c`, cancel with
`, k` or `C-c C-k`), `P p` pushes and `F p` pulls. See [the editor](editor.html#git-from-the-editor).

<!-- commands: git gh -->
