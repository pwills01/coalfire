# Git cheat sheet: Coalfire Mule app

- **Repo folder:** `/Users/pwills/Documents/CoalFire/mule/coalfire-certinia-integration`
- **Remote:** `https://github.com/pwills01/coalfire.git` (GitHub CLI `gh` is logged in as `pwills01`)
- **Main branch:** `main`. Changes go in through a pull request (PR), merged with a merge commit, as in PRs #1 to #6.

**Your usual scenario:** you edit the code first, in Studio, while you are on `main`. You create the branch afterwards. This sheet is written for that order.

Run every command from the repo folder. Check where you are first:

```bash
git rev-parse --show-toplevel     # must print .../mule/coalfire-certinia-integration
git branch --show-current         # normally: main
```

## 1. The idea that makes this work

Uncommitted edits do not belong to a branch. They sit in your working folder. When you create a new branch with `git switch -c`, your edits come with you, and the branch starts at the same commit as `main`. So you can edit on `main`, then branch, commit and push, and `main` itself never gets a stray commit.

## 2. Step by step

**1. See what you have**
```bash
git status                        # changed files (red) and new files (untracked)
git diff --stat                   # one line per changed file
```
Read the list. Each file should be one you meant to change. Studio files (`target/`, `.mule/`, `.project`, `.classpath`, `.settings/`) are ignored and should not appear. If something else surprises you, stop and ask.

**2. Check it works** (the rules in `CLAUDE.md`)
```bash
python3 tools/check-api-specs.py     # spec and routes agree
mvn test -Dmule.env=local -Dsecure.key=0123456789abcdef
```
`workday-props-test` is known to fail while dev has `allowUpdate: "true"`. Anything else failing needs a look.

**3. Create the branch now.** Your edits come along. Name it for the work: lowercase, hyphens, like `table-driven-gateway`.
```bash
git switch -c workday-pm-language
git status                        # the same changed files, now on the new branch
```

**4. Stage only the files you mean to commit.** Do not use `git add .`
```bash
git add src/main/resources/modules/WorkdaySkills.dwl
git add src/main/resources/dwl/workday-props.dwl
git add src/test/munit/workday-skills-plan-test.xml
git status                        # staged files show green
```
Check for secrets before you commit:
```bash
git diff --staged | grep -n -i -E "password|secret|token|secure.key"
```

**5. Commit** (one sentence, imperative, what and why)
```bash
git commit -m "Load Workday PM and Language skills; match names across non-breaking spaces"
```

**6. Push the branch** (the first push needs `-u`)
```bash
git push -u origin workday-pm-language
```

**7. Open the pull request**
```bash
gh pr create --base main --title "Workday: PM categories and Language" --body "What changed, how it was tested, what is not done."
```
It prints the PR URL. Review "Files changed" on GitHub before merging.

**8. Merge** (on GitHub: "Merge pull request", or from the terminal)
```bash
gh pr merge --merge --delete-branch
```

**9. Update your local copy**
```bash
git switch main
git pull --ff-only                # clean fast-forward
git branch -d workday-pm-language
git fetch --prune                 # forget branches deleted on GitHub
```

**10. Tell Studio** (see section 5): Refresh, then restart the app.

## 3. Gotchas when you edit before branching

| Situation | What to do |
|---|---|
| **Do not `git pull` on `main` before you branch.** Git refuses when the incoming changes touch files you edited. | Branch first (step 3). To pick up newer `main` later: on your branch, `git fetch` then `git merge origin/main`. |
| **You already committed on `main`** (not pushed). `git status -sb` shows `ahead 1`. | `git switch -c my-branch` (the branch now holds the commit), then `git branch -f main origin/main` to put local `main` back. Nothing is lost. |
| **Part of your edits belong to a different change.** | Stage and commit only this change's files. The rest stay uncommitted and travel with you. To park them: `git stash`, and `git stash pop` later. |
| **Switching to another existing branch** while you have edits. | Git may refuse if the files differ. `git stash`, switch, then `git stash pop`. |
| **Studio rewrote a file you did not touch.** | `git diff <file>` to see. If it is noise, `git restore <file>`. |
| **You branched, then `main` moved on GitHub.** | `git fetch`, then `git merge origin/main` on your branch. Fix any conflicts, `git add`, `git commit`. |

## 4. What must never be committed

- **Real passwords, tokens or the real `secure.key`.** Config files hold encrypted values like `![...]`, which are fine. A plain secret is not.
- **Studio and build files:** `target/`, `.mule/`, `.classpath`, `.project`, `.settings/`, `.DS_Store`. Already in `.gitignore`.
- **Run configuration arguments** (`-M-Dsecure.key=... -M-Dmule.env=dev`). They live in Studio, not in git.
- **Generated files you did not mean to include.** The package zip and PDFs under `docs/` are tracked. Commit them only if they should match the code in this PR.

## 5. Keeping Anypoint Studio in step

Studio edits the files in its workspace project. Git edits the files in the repo folder. They must be the same folder.

**One-time check:** in Studio, right-click the project, then Properties and look at the Resource location. It must be `/Users/pwills/Documents/CoalFire/mule/coalfire-certinia-integration`. Older clones sit under `mule/git-mule/`, and a `coalfire-test` project has been open before. Running one of those gives stale results.

**Because you edit in Studio first,** your edits are already in the right folder. Git then only records them. After you pull, switch branches or merge, tell Studio:

1. Right-click the project, **Refresh** (F5), so Studio picks up files changed outside it.
2. If `pom.xml` changed: right-click, **Maven**, **Update Project** (Alt+F5).
3. If the app looks stale: **Project**, **Clean...**, then rebuild.
4. Stop and start the app again (**Run As**, **Mule Application**) with your saved run configuration. Wait for the console to say it is deployed.

Menu names are from memory and can differ a little between Studio versions.

**Check Studio has the new code:** open `WorkdaySkills.dwl` and look for `isLanguage`, or open `dev.config.yaml` and look for a `language:` block.

## 6. When things go sideways

| Situation | Command |
|---|---|
| Which clone am I in? | `git rev-parse --show-toplevel` |
| Commits on my branch, not in main | `git log --oneline main..HEAD` |
| Files changed since main | `git diff --stat main` |
| Undo edits to one file (not staged) | `git restore path/to/file` |
| Unstage a file | `git restore --staged path/to/file` |
| Fix the last commit message (not pushed) | `git commit --amend -m "new message"` |
| Merge conflict | Edit the marked files, then `git add <file>` and `git commit` |
| See a file's history | `git log --oneline -- path/to/file` |

Avoid `git push --force`, `git reset --hard` and `git clean -fd`. They destroy work and are rarely needed here.

## 7. One-screen version (edit first, branch second)

```bash
# you have edited in Studio, on main
git status && git diff --stat
python3 tools/check-api-specs.py
mvn test -Dmule.env=local -Dsecure.key=0123456789abcdef
git switch -c my-change                      # your edits come with you
git add <the files you changed>
git commit -m "What and why"
git push -u origin my-change
gh pr create --base main --title "..." --body "..."
gh pr merge --merge --delete-branch
git switch main && git pull --ff-only && git fetch --prune
# Studio: right-click project, Refresh (F5), Clean if needed, restart the app
```
