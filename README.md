# shirudo-ci

The required checks of [spin-stack/shirudo](https://github.com/spin-stack/shirudo), the fork. They live here so that no branch of the fork, and nothing upstream changes, decides what they run. An organization ruleset requires `.github/workflows/shirudo.yml` on every pull request into `patch/*` and `spinbox`.

## What a check tests

The pull request as spinbox ships it. `bin/stack.sh` rebuilds spinbox the way the fork's `.github/spin/stack.sh` does: `origin/main` with each patch branch merged in the order that script names, but with the pull request's merge commit in place of its base branch. A merge that conflicts takes the resolution spinbox recorded for it. A pull request into `spinbox` tests its own head.

| Check | What it runs |
|---|---|
| ASan+UBSan (gcc) | gcc build under ASan and UBSan, then the host suite one script per CPU |
| MSan | unit tests under MSan, every fuzz target on its corpus, the targets the pull request reaches fuzzed |
| libFuzzer | every fuzz target on its corpus, the targets the pull request reaches fuzzed for 60 s |
| gcc, clang | release build, helpers, unit tests, operator linkage, static target |
| arm64 | the same on an arm64 runner, in upstream's Debian testing container |
| scan-build | clang's static analyzer over the build |
| Build each commit on its own | each commit of the pull request built on its own |
| Checkpatch | checkpatch over the pull request's commits |
| ShellCheck, SPDX, Unused functions, Sparse | upstream's lint checks of the same names |
| Coccinelle | every rule, in three shards that run at once |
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
