---
title: git and GitHub
order: 4
section: dev
summary: Lepton's git, pull requests with gh, and SSH remotes.
---

# git and GitHub

Lepton has a `git` of its own that works with the same repositories,
servers and `~/.gitconfig` as the usual one. It supports `init clone fetch
pull push status add rm restore reset commit log show diff branch checkout
switch merge rebase stash tag submodule remote config rev-parse ls-files
ls-remote cat-file hash-object version`. Your aliases are listed on the
[key bindings page](keybindings.html#git).

`git merge` and `git rebase` are limited: see
[below](#when-the-remote-is-ahead-of-you).

## GitHub: gh

```sh
gh auth login                      # store a token
ssh-keygen && gh ssh-key add       # make an SSH key and upload it
git clone git@github.com:you/your-repo.git
```

The token is used for GitHub over HTTPS too, so `git push` works with
either kind of address. It needs the scopes `repo` and `read:org`, and
`admin:public_key` for `gh ssh-key`.

```sh
gh repo view | list | clone OWNER/REPO | create NAME
gh issue list | view N | create
gh pr list | view N
gh browse
gh api /user
gh config set git_protocol ssh     # gh repo clone uses SSH addresses
```

## Pull requests

```sh
git checkout -b fix-typo     # a branch for the change
git commit -am "Fix a typo"
gh pr create                 # pushes the branch and opens the pull request
gh pr merge --squash -d      # merges it on GitHub, deletes the branch, updates main
```

`gh pr merge` takes `--merge` (the default), `--squash` or `--rebase`.
`gh pr checkout N` gets someone's pull request, to try it.

## Throwing changes away

```sh
git checkout FILE            # one file, back as committed
git checkout .               # every tracked file from here down
git reset --hard HEAD~1      # the last commit too (git reset --hard ORIG_HEAD undoes it)
```

Untracked files are left alone.

## When the remote is ahead of you

`git merge` and `git pull` only fast-forward. When you have commits of
your own and the remote has moved on, put yours on top of it:

```sh
git pull --rebase --autostash   # uncommitted changes are put aside, then back
```

This works as long as your commits don't change files that the remote
changed too. If they do, it stops with nothing changed. Then either merge
on GitHub, with a [pull request](#pull-requests), or do it by hand:

```sh
git reset --soft HEAD~1      # undo your last commit, keeping its changes
git stash                    # put them aside
git pull
git stash pop                # bring them back
git commit -am "..."
```

Where you and the remote changed the same lines, `git stash pop` leaves
`<<<<<<<` and `>>>>>>>` marks to sort out, and keeps the stash until you
`git stash drop` it.

There is no `rebase -i`, `cherry-pick` or `revert`.

## SSH remotes

An SSH address can be `git@github.com:OWNER/REPO.git`,
`ssh://[user@]host[:port]/path`, or an alias from
[`~/.ssh/config`](ssh.html#sshconfig). To change an existing clone:

```sh
git remote set-url origin git@github.com:OWNER/REPO.git
```

To use SSH for every GitHub address, add this to `~/.gitconfig`:

```ini
[url "git@github.com:"]
	insteadOf = https://github.com/
```

GitHub's host key is built in. For another server, run `ssh HOST` once to
accept its key.

In the editor, `SPC g s` does the everyday git work: see
[Git in le](editor-modes.html#git).

<!-- commands: git gh -->
