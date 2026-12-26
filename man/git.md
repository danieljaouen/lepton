## DESCRIPTION

Lepton's git, written in Elixir. It reads and writes the same repository
format as upstream git: loose and packed objects, index v2, refs,
packed-refs and `.gitignore` (in any directory). It talks to GitHub and other servers over
HTTPS and SSH.

Your `~/.gitconfig` is honoured: its aliases (including `!` shell
aliases), `user.name` and `user.email`, `[include]`, `core.excludesfile`,
`http.sslVerify` and `url.BASE.insteadOf` and `pushInsteadOf`.

Output is coloured only on a terminal (and not with `NO_COLOR` set):
piped, redirected to a file, or run through `lepton`, it is plain text,
`%C(...)` placeholders in `--pretty` formats included.

## GLOBAL OPTIONS

- `-C DIR`: run as if started in DIR.
- `--no-pager`: accepted (git never pages).

## COMMANDS

- `init [-b BRANCH] [-q] [DIR]`: create a repository (branch `main` by
  default).
- `clone [-q] [-b BRANCH] [--depth N] URL [DIR]`: copy a repository.
  URL may be HTTPS, `git@host:owner/repo.git`, `ssh://...` or an
  `~/.ssh/config` alias. `-b` (`--branch`) checks out BRANCH rather than
  the remote's default. Lepton's git has no shallow clones: with
  `--depth`, the clone has the whole history (it says so).
- `status [-s] [-b]`: show what is staged, changed and untracked (`-s`
  short format).
- `add [-A] [PATH...]`: stage changes (all of them with `-A` or no
  PATH).
- `rm [--cached] PATH...`: remove files from the index (and from the
  working tree unless `--cached`).
- `restore [--staged | -S] PATH...`: discard changes to PATHs (put
  back, deleted ones too, as last added or committed), or unstage
  them. A directory is every tracked file under it: `git restore .`
  undoes every change from the current directory down. Untracked files
  are left alone.
- `reset [--soft | --mixed | --hard] [COMMIT]`: move the branch to
  COMMIT (HEAD by default; `HEAD~1` is one commit back, `HEAD~3` three,
  `origin/main` the remote's). `--soft` keeps the index and working
  tree, so the commits undone become staged changes; `--mixed` (the
  default) resets the index, leaving the changes unstaged; `--hard`
  resets the working tree too, discarding them. The old commit is kept
  in ORIG_HEAD: `reset --hard ORIG_HEAD` undoes a reset. `reset PATH`
  unstages PATH.
- `commit [-a] [-q] [-m MESSAGE... | -F FILE] [--amend] [--allow-empty] [-i] [--] [PATH...]`: record
  the staged changes. Without `-m` or `-F`, the editor opens for the
  message. Several `-m`s are paragraphs: a subject, then a body. `-q`:
  quietly. With PATHs (files or folders): only those, as they are in
  the working tree (their tracked files, deleted ones too); what else is
  staged stays staged for later. `-i PATH...`: those and what's staged.
- `log [-n N] [-p] [--stat] [--oneline] [--graph] [--all] [--pretty=FORMAT]
  [--grep=PATTERN] [--author=PATTERN] [-i] [-S STRING] [-G REGEX] [REV...] [--] [PATH...]`:
  show the history, from HEAD or from each REV. `A..B`: what B has that A
  does not (a side left out is HEAD); `A...B`: what only one of them has;
  `^A`: leave out A and what came before it. `--grep`: only commits whose message matches;
  `--author`: whose author (name or email) does; `-i`: either, ignoring
  case; `-S`: commits that add or remove STRING; `-G`: commits with a
  changed line matching REGEX; PATHs (files or folders): commits that
  change one of them. `-n` counts the commits picked.
  `--pretty=format:...` takes `%H` and `%h`
  (the commit), `%s` (subject), `%b` (body), `%B` (the whole message),
  `%an`, `%ae`, `%ar`, `%ad`, `%at` (author, and `%c...` the same), `%T`
  and `%t` (tree), `%P` and `%p` (parents), `%d` and `%D` (refs), `%n`,
  `%%`, and `%C(COLOUR)`...`%Creset`.
- `show [--stat] [REV]`: show a commit and its diff; `show REV:PATH`:
  the file PATH (from the top of the repository) as commit REV has it
  (`cat-file -p` and `rev-parse` take `REV:PATH` too).
- `diff [--cached | --staged] [--stat | --shortstat] [PATH...]`: show unstaged (or staged)
  changes. `--stat`: each file changed, how many lines, and a bar of
  `+` and `-`, then the totals (`--shortstat`: just those); `log` and
  `show` take it too.
- `branch [-a | -r] [-v]`: list branches; `branch NAME [START]` creates
  one; `branch -d NAME` deletes one.
- `checkout BRANCH`, `switch BRANCH`: switch branches; `-b NAME` (or
  `switch -c NAME`) creates it first. `checkout PATH...` (or `checkout
  -- PATH...`) discards changes to PATHs, as `restore` does: `git
  checkout .` returns the current directory to its committed state.
- `merge REV`: fast-forward to REV (only: see BUGS).
- `stash [push] [-m MESSAGE] [[--] PATH...]`: put the changes to tracked
  files (staged or not) aside, returning to HEAD; with PATHs (files or
  folders, from where you are), just theirs, the other changes left as
  they are. Stashes stack up: `stash list`
  shows them, newest first, as `stash@{0}`, `stash@{1}`, ...; `stash
  show [STASH]` lists a stash's files.
- `stash pop [-q] [STASH]`: bring a stash's changes back (staged new files
  staged again) and drop it; `stash apply` keeps it, `stash drop`
  drops it (`-q`: without saying so). Changes made since (a pull, say) are merged with it line by
  line; where both changed the same lines, the file gets `<<<<<<<`
  conflict markers and the stash is kept. A file with local changes the
  stash would touch is refused.
- `tag [NAME [REV]]`: list tags or create a lightweight tag.
- `submodule [status]`: the submodules, each with the commit recorded
  for it (`-`: not checked out; `+`: checked out at another commit).
- `submodule update [--init] [PATH...]`: check each submodule out at
  the commit recorded for it (detached), fetching it if need be; with
  `--init`, clone one not checked out yet, from `.gitmodules`.
- `fetch [-q] [REMOTE]`, `pull [-q] [-r|--rebase] [--autostash] [REMOTE [BRANCH]]`: get new
  commits (pull fast-forwards the current branch; with `--rebase`, your
  own commits go on top of the remote's, as `rebase` does; with
  `--autostash`, uncommitted changes are stashed first and applied
  again after, or kept in the stash if they conflict).
- `rebase UPSTREAM`: make your branch's own commits again on top of
  UPSTREAM (`origin/main`), their messages and authors kept, when they
  don't change files UPSTREAM changed; otherwise nothing changes.
- `push [-u] [-f] [REMOTE [BRANCH]]`: send commits; `-u` sets the
  upstream, `-f` forces. Without `-f`, a push is refused when the
  remote has commits your branch lacks (pull first: `git pull --rebase`).
- `remote -v`, `remote add NAME URL`, `remote set-url NAME URL`: manage
  remotes.
- `config [--global] KEY [VALUE]`, `config -l`: read or set
  configuration.
- `ls-remote [--branches] [--tags] [REMOTE|URL [PATTERN...]]`: the
  branches and tags a remote has (by default your branch's remote).
  `--refs` leaves out `HEAD` and peeled tags, `-q` the "From" line;
  `--exit-code` exits 2 when nothing matches; `--get-url` prints the
  address.
- `ls-files [-o]`, `rev-parse [--short[=N]]
  [--verify] [-q] REV` (`--short`: 7 characters, as `log`'s `%h`; `-q`:
  exit 1, silently, for a revision that doesn't exist), `cat-file
  -t|-s|-p OBJECT`, `hash-object [-w] FILE`: plumbing.
- `version`: print the version.

## AUTHENTICATION

Over HTTPS, git uses the token stored by `gh auth login` (or `GH_TOKEN`).
Over SSH it uses your keys in `~/.ssh` (see `ssh`).

## DOWNLOADS

`clone`, `fetch` and `pull` over HTTPS take as long as a big repository
takes to come, however slow the connection, as long as it keeps coming:
one that sends nothing for 60 seconds is given up ("nothing received
for 60 seconds"). In a terminal, a line shows how much has come once
it's past 1 MiB (`Receiving objects: 12.5 MiB`); `-q` hides it.

## BUGS

`merge` and `pull` only fast-forward: branches that have diverged (each
with commits the other lacks) can't be merged; there's no three-way
merge. `rebase` (and `pull --rebase`) moves commits only when they don't
change files the other side changed: no conflicts to resolve, no `-i`,
`--continue` or `--abort`. `cherry-pick` and `revert` aren't available.
Otherwise merge on GitHub (`gh pr create`, `gh pr merge`), or put your
commits back on top by hand: `reset --soft HEAD~N`, `stash`, `pull`,
`stash pop`, `commit`.

## EXAMPLES

    git clone git@github.com:you/app.git
    git add -A && git commit -m "Fix the thing" && git push
    git log --oneline -n 10
    git log --oneline -- docs

## SEE ALSO

gh(1), ssh(1), ssh-keygen(1), le(1), diff(1)
