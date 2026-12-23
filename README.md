# shirudo-ci

The required checks of [spin-stack/shirudo](https://github.com/spin-stack/shirudo), the fork. They live here so that no branch of the fork, and nothing upstream changes, decides what they run. An organization ruleset requires `.github/workflows/shirudo.yml` on every pull request into `patch/*` and `spinbox`.

## What a check tests

The pull request as spinbox ships it. `bin/stack.sh` rebuilds spinbox the way the fork's `.github/spin/stack.sh` does: `origin/main` with each patch branch merged in the order that script names, but with the pull request's merge commit in place of its base branch. A merge that conflicts takes the resolution spinbox recorded for it, and the pull request's own merge can take one the pull request supplies (below). A pull request into `spinbox` fails.

`spinbox` is generated, and holds no commit of its own. This is the owner's rule, given on 2026-12-09 and again on 2026-12-13 and 2026-12-23. An agent does not change it, nor this check to go around it: 9e2d3dc1 did, and was reverted. Every check, and `seed.yml` every two hours, fails while the published `spinbox` holds a commit that no `patch/*` branch has.

## Resolving a conflict

A pull request into `patch/X` whose change has to edit lines another patch branch also edits conflicts in the stack, and spinbox has no resolution for it until it is rebuilt after the merge. The pull request then supplies one: a branch `resolve/<head branch>` in spin-stack/shirudo whose tip is the stack's merge of the pull request, resolved.

1. Rebase the pull request onto its base and push it.
2. Run the stack step by hand with the head. It stops at the conflict and leaves the merge in `<dir>`:

   ```sh
   sh bin/stack.sh <dir> patch/X <head sha> <head branch>
   ```

3. In `<dir>`, resolve the files it names, `git commit`, and push the commit: `git push https://github.com/spin-stack/shirudo.git HEAD:refs/heads/resolve/<head branch>`.
4. Rerun the pull request's failed checks.

The check takes from that branch only the files still in conflict after spinbox's resolutions, and only when its tip's first parent has the tree of the stack below `patch/X` and its second parent the tree of the pull request's merge. Otherwise it fails and says which input moved: build the resolution again after every push to the pull request or move of a branch below it. The resolved stack is built and tested like any other, so a wrong resolution fails the checks rather than passing unseen. The branch is read only for a pull request whose head is a branch of spin-stack/shirudo.

Once the pull request merges, regenerate spinbox with the resolution, so that rerere records it and the checks of later pull requests take it from spinbox. From a checkout of `patch/fork`:

```sh
sh .github/spin/sync.sh regenerate origin/resolve/<head branch>
```

Then delete `resolve/<head branch>`.

| Check | What it runs |
|---|---|
| ASan+UBSan (gcc) | gcc build under ASan and UBSan, then the host suite one script per CPU |
| MSan | unit tests under MSan, every fuzz target on its corpus, the targets the pull request reaches fuzzed |
| libFuzzer | every fuzz target on its corpus, the targets the pull request reaches fuzzed for 60 s |
| gcc, clang | release build, helpers, unit tests, operator linkage, static target |
| scan-build | clang's static analyzer over the build |
| Build each commit on its own | each commit of the pull request built on its own |
| Checkpatch | checkpatch over the pull request's commits |
| ShellCheck, SPDX, Unused functions, Sparse | upstream's lint checks of the same names |
| Coccinelle | every rule, in four shards that run at once |
| bpf-next BTF | the image's kernel BTF has what the BPF programs need |

The checks keep the names of the upstream jobs they replace, which the fork's repository ruleset requires by name.

A target is reached when the pull request changes a file its `fuzz-<t>.d` lists or its seed corpus, and every target is reached by a change to what all of them build with (`bin/fuzz-changed.sh`).

## Trust

- `shirudo.yml` runs with a read-only token and no secrets, on GitHub-hosted runners. The code under test runs in a privileged container of the image, on a runner that is thrown away.
- The image is built from `image/` alone by `image.yml`, the only job that can write a package, and published as `ghcr.io/spin-stack/shirudo-ci/image`. The checks pull it by the digest in `image.digest`, so a new image takes a commit here.
- `seed.yml` fills a compiler cache per check by building spinbox with a read-only token, every two hours, and a separate job that runs no shirudo code publishes them as assets of the `ccache` release. A check starts from its seed, so it compiles only what the stack changed since.

## Changing it

- A pin (sid snapshot, clang, OpenSSL, libtpms, the MSan libraries, the test kernel's BTF): edit `image/`, push, then put the digest `image.yml` prints into `image.digest`.
- A check: edit `bin/job.sh` and the matrix in `shirudo.yml`. The ruleset takes the workflow from `main`.
