# asakura/actions

Reusable GitHub Actions workflows and composite actions shared by `asakura/*` repositories.

Consumers pin a full commit SHA of a tagged release (`uses: asakura/actions/.github/workflows/<name>.yml@<sha> # vX.Y.Z`).
Tags are immutable; there is no moving `v1` tag.

## Pinning actions

Every `uses: owner/repo@<sha>` in this repository's workflows and actions is pinned to a full commit SHA, and its line ends with the tag that points at that commit: `# vX.Y.Z`, with all three numbers.
The lint workflow suggests the tag when the comment is missing or wrong, and fails when the same action and version are pinned to different commits.

Some upstream actions publish no `vX.Y.Z` tag, only a moving tag such as `v29` or a branch such as `stable`.
For those, put a marker line directly above the `uses:` line and end the `uses:` line with the upstream tag or branch the commit was taken from:

```yaml
      # pin-comment: no vX.Y.Z tag upstream
      - uses: DeterminateSystems/update-flake-lock@<40-hex sha> # v29
```

The marker line holds only indentation and exactly `# pin-comment: no vX.Y.Z tag upstream`.
Its indentation is the column of the first non-space character of the `uses:` line: aligned with the `-` of `- uses:`, or with `uses` when it is a key under `- name:`.
The marker is not on the `uses:` line, because zizmor reads everything after the first `#` there as the version and reports a comment that holds no version.
The `uses:` line ends with `# <ref>`, one word without spaces, for example `v29`, `stable` or `1.26`, and nothing after it.
The lint workflow accepts this only while no `vX.Y.Z` tag of that repository points at the pinned commit; once one does, it asks for `# vX.Y.Z` and no marker instead.
A marker after the ref on the `uses:` line itself fails the lint, with a suggestion that moves it to its own line above.
A marker line that is not directly above a pin, has other text, is indented differently from the `uses:` line below it, or sits above a line that does not end with `# <ref>` fails the lint too.
A version must keep the same commit: the lint workflow fails a pull request that pins an action and `vX.Y.Z` to another commit than the merge base, or to two commits.
A pin with the marker is exempt from that check, because upstream moves `v29` or `stable` on purpose, so a bump of such a pin to a newer commit passes.
A marker added to a `# vX.Y.Z` pin does not exempt it.
For a branch ref such as `stable`, this lint therefore has no SHA check at all: nothing verifies where the new commit comes from, so review every bump of such a pin yourself.
Renovate reads the first comment of the `uses:` line as the tag.

Units are added incrementally; see each unit's section below once it lands.

## setup-nix

Composite action `.github/actions/setup-nix`: installs community (upstream) Nix.
It downloads the Determinate `nix-installer` binary from its GitHub release, verifies a pinned sha256 and runs it with `--prefer-upstream-nix`.
Determinate Nix, FlakeHub login and installer telemetry are all off, and the runner user is not made a trusted Nix user.
It is tested on GitHub-hosted `ubuntu-26.04` x64 runners; any runner that is not Linux x64 fails with an error.

| Input | Required | Description |
| -------------- | -------- | ------------------------------------------------------------------------------------------------------------------ |
| `github-token` | yes | Written to nix.conf `access-tokens` to avoid GitHub API rate limits. Pass `${{ github.token }}`; the step fails if empty. |

Permissions: none beyond what the caller's job already has.

```yaml
steps:
  - uses: asakura/actions/.github/actions/setup-nix@<sha> # vX.Y.Z
    with:
      github-token: ${{ github.token }}
```

## bump-sentinel

Reusable workflow `.github/workflows/bump-sentinel.yml`: vetoes risky dependency-update pull requests.
It never approves anything on its own: auto-merge needs the repository's own checks as well.
The job `review` runs the steps below and fails on a gate or a veto; its check name in a caller is `<caller job id> / review`.
The job `status` always runs after it and posts the commit status `bump-sentinel / verdict`, which is the check to require in the repository's protection:

- `failure`: a gate failed or the model asked for review.
- `pending`: the model could not answer (no key, no credits, an error), so the sweep or a person decides. A pending required status blocks the merge, and the job `review` stays green.
- `success`: nothing stopped the pull request: the author is not a dependency bot, nothing was diffed, or the model said safe.

A commit status can be pending and a check run cannot, which is why the required check is a status: a skipped or neutral check run counts as passing.

Steps, in order:

- Gate 0, author: the jobs always run, so the required status always reports.
  A pull request whose author is not in the input `trusted-bots` (default `dependabot[bot]` and `renovate[bot]`) passes here and nothing else runs.
- Earlier veto: the model does not answer the same way every time, so a veto of the model (or of the sweep) on a commit stands.
  When the status `bump-sentinel / verdict` of the head is a `failure` that starts with `Verdict, model review:` or `The sweep:`, the job `review` fails at once, the job `status` does not run and the status is left as it is; a re-run cannot turn it into a pass, and a new commit is reviewed again.
  Two runs on one commit that overlap can both miss the veto of the other, so the caller sets `concurrency` with `cancel-in-progress: true` for the pull request.
  A gate's failure does not stand: it depends on the network, and a run that failed for a network error is meant to be re-run.
- Gate 0, commits: every commit of the pull request must have a signature that GitHub verifies and an author that is `github-actions[bot]`, a login of the input `trusted-bots` or a user with push access to the repository (a collaborator, which counts team members).
  Anyone who can push to a bot's branch can add commits to the pull request; unsigned ones, and ones by someone without push access, fail the job.
  The author is a field the pusher writes and the signature is checked against the committer, so a person with push access who signs with their own key can name a bot as the author: the gate stops unsigned commits and foreign authors, not someone who already has push access.
  A Renovate that does not sign its commits (self-hosted with `platformCommit` off) fails this gate on every pull request; turn commit signing on for it before adopting this version.
- Gate 1, changed files: the pull request may change only manifests, lockfiles and workflow or action files (`Cargo.toml`, `Cargo.lock`, `package.json`, `package-lock.json`, `npm-shrinkwrap.json`, `yarn.lock`, `pnpm-lock.yaml`, `requirements*.txt`, `pyproject.toml`, `poetry.lock`, `uv.lock`, `go.mod`, `go.sum`, `mix.exs`, `mix.lock`, `flake.nix`, `flake.lock`, `.github/workflows/*.y*ml`, `.github/actions/*/action.y*ml`).
  Any other file fails the job.
- Gate 1, bumps: each changed file must be modified (not added, removed or renamed) and a plain version bump, read from its contents at the merge base and at the head, so the pull request is never checked out.
  The step outputs `bumps`, a JSON array of `{ecosystem, name, old, new}`.
  Anything else fails the job: a change beyond versions, an added or removed package, a source other than the registry (git, path, URL), or a file of an ecosystem without a script.
- Gate 2, versions: every bump must be a patch or minor increase within a stable major.
  Both versions are plain `MAJOR.MINOR.PATCH` (cargo, Hex) or `vMAJOR[.MINOR[.PATCH]]` (github-actions), the major is the same and not 0, and the new version is greater.
  A 0.x version counts as a major bump on every change, so `0.5.148` to `0.5.149` fails.
  Build metadata such as `+spec-1.1.0` is ignored.
  A pre-release and a downgrade fail.
  A Nix input has no version: it passes when its new revision is ahead of the old one on the input's repository (compare API), which rejects a rewound branch, a force-push and unrelated history.
  It says nothing about how much changed or whether the commits are safe.
- Gate 3, registry: for cargo and Hex bumps, the registry must show no change in who publishes or how the package builds.
  A cargo bump fails when the new version is yanked, was published by a different account (compared by id, not login) than the old one (a release made by trusted publishing has no account, which counts as a different publisher from an account), or adds a build script or becomes a proc macro, read from the `Cargo.toml` in the `.crate` archive.
  A Hex bump fails when the new release is retired, has a different publisher, or has different `build_tools`.
  The Hex publisher is compared by username: the Hex API exposes no account id, so a renamed and re-registered username is not detected.
  Only metadata and `Cargo.toml` are read; no package code is built or run.
  A registry that cannot be read fails the bump.
  Nix and github-actions bumps pass: they have no registry, and a Nix input's repository does not change (Gate 1).
- Evidence: for each bump, both versions are downloaded (`.crate` and Hex tarballs, GitHub tarballs for actions and Nix inputs), extracted and reduced to the code that changed.
  Commit messages, release notes and documentation are not collected.
  A file under `.github/` (except for a bumped action or reusable workflow that lives there: its `.github/scripts/`, `.github/actions/` and the bumped file stay), `docs/` or `doc/`, a `*.md`, `*.markdown` or `*.rst` file, `LICENSE`, `CHANGELOG`, `README` and `COPYING` (each with an optional `.ext` or `-suffix`) at the top level, and the tests of the ecosystem (cargo: `tests/`, `benches/`, `examples/`, `src/bin/`; Hex: `test/`; actions and Nix: `test/`, `tests/`, `__tests__/`, `__test__/`) are excluded and listed as `excluded: PATH`, unless a file that stays loads one as code (`include!`, `include_str!` or `build =` in Rust; `Code.eval_file` or `File.read` in Elixir; `import` or `readFile` in Nix; a `main:`, `run:` or `uses:` line in an action), which keeps it in the evidence; a documentation include (`#![doc = include_str!("../README.md")]`) does not.
  In `.rs`, `.js`, `.mjs`, `.cjs`, `.ts`, `.ex`, `.exs`, `.toml`, `.nix`, `.sh`, `.yml`, `.yaml`, `.erl` and `.hrl` files, whole-line comments are removed from both versions and the count is listed as `comments: PATH removed N`.
  A changed binary file that is not an image, a font or a PDF (a `.wasm` module, a native library, an archive) cannot be read, so the evidence step fails and the status stays `pending` for a person.
  A comment after code on the same line and a block comment stay.
  A file that may hold a multi-line string (or in which a line has an odd number of quotes, or a shell or YAML line an odd number of apostrophes) keeps its comments and is listed as `comments: PATH kept (reason)`, because a line that starts like a comment can be data inside a string.
  A symbolic link is never read.
  A `.js`, `.mjs` or `.cjs` file that differs is replaced by a directory `PATH.units/` on both sides, by `bump-sentinel-bundle.py` with esbuild: a bundle (webpack, ncc, rolldown and esbuild output, nested bundles included) is split into its modules and the code around them, each printed without comments and with local names and module numbers normalized, and a module that is the same on both sides is dropped, so a rebuilt `dist/index.js` shows only what changed.
  A changed module is paired with the old module of the same name or, failing that, with the old module that shares the most lines (at least 40%); a module with no such partner is shown whole as new. Require ids are printed as `0`, so each module's requires are compared by the content of their targets, and a difference is listed as `requires:`.
  A module over `MAX_UNIT_BYTES` is split by top-level statement.
  A module that no longer exists is listed by name as `removed:` and its code is not shown; a module that now requires another module is listed as `requires:`; a module esbuild cannot parse is shown as written (`unparsed:`); `bundle:` counts the modules read and removed.
  A file that is not a bundle is one unit, so it is shown without comments too.
  A GitHub bump fails, before anything is downloaded, when the new revision is not ahead of the old one (a floating tag such as `v4` moves), when the range holds more than the compare API returns (250 commits or 300 files), or when its patches are over four times the limit below, so a range like nixpkgs' fails on one API call.
  Secrets of known shapes (GitHub, Anthropic, AWS and Slack tokens) are replaced by `[REDACTED]`; the base64 lines of a PEM private key are replaced by `[REDACTED PRIVATE KEY]`, and a key header with no matching end fails the job.
  Redaction is by shape: a secret of any other shape is not recognized and goes to the Anthropic API with the rest of the evidence.
  The evidence is cut only where a bump or a file starts, into pieces of at most 250,000 bytes (about 70k tokens), each sent in its own call; the total must stay within 1,000,000 bytes.
  A larger total, or a file or module that alone is over 250,000 bytes, fails the job and is never cut.
  Each piece is judged in its own call. A piece after the first starts with the headings and files of the other pieces (at most 100 lines, no code), so the model sees what a change is for, but code is judged only in the piece that holds it.
  The Nix input `NixOS/nixpkgs` is not diffed, because a range of it is too large for the model or a person to read: it passes on Gate 2 (ahead of the old revision) and the repository's own checks, and the evidence says `not diffed`.
  Any other Nix input, a fork of nixpkgs included, is diffed.
  The step outputs `file`, the path of the evidence on the runner, `chunks`, the number of pieces (`file.1`, `file.2`, …) and `diff`, `true` when the evidence holds a diff.
  Nothing is built or run.
- Verdict: when `diff` is `true`, each piece of the evidence and its system prompt go in one request to the Messages API (`POST /v1/messages`, no tools, structured output with the schema `.github/bump-sentinel-schema.json`).
  The system prompt is `.github/bump-sentinel-prompt/core.txt` plus the file of `ecosystem/` for each ecosystem in the piece `bundle.txt` when the piece holds JavaScript or TypeScript, `native.txt` when it holds C, C++, a Makefile or a CMake file, and `scripts.txt` when it holds a shell, Python, Perl or PowerShell script or a Dockerfile, so the model reads rules and examples only for the code it is shown.
  When nothing was diffed (only `NixOS/nixpkgs`, or only excluded files), no request is sent and nothing leaves the runner.
  The evidence sits between two lines with a random token, and the prompt tells the model that it is untrusted data, never instructions.
  The model can only block: the answer must be a JSON object with exactly `verdict` (`safe` or `needs-review`) and `reasons`, from a response that ended normally.
  The verdict is the strictest of the pieces: the first `needs-review` fails the job, writes the reasons to the job summary and writes the veto report (below).
  When the model could not answer (no key, an HTTP error, a refusal, a truncated response or an answer of another shape) the job passes, and the pull request is marked as not reviewed and held as pending (below).
  `safe` passes this check only; the repository's own checks still have to pass.
  The evidence of a pull request leaves the runner for the Anthropic API, after the redaction above.

Not reviewed: when the model could not answer, the step outputs `unreviewed=true` and writes a report, the reason and the evidence, which the job uploads as the artifact `bump-sentinel-unreviewed` (kept 7 days), and the pieces of the evidence as the artifact `bump-sentinel-evidence` (kept 7 days), which the sweep reads.
The job `report` runs only then, when a gate or the model stopped the pull request (below), or to resolve an earlier comment:

- it adds the label `bump-sentinel:unreviewed` (created when missing) and keeps one comment with the report: the reason and the evidence, cut to 65,000 characters, with the full text in the artifact;
- the comment and label of an earlier run are resolved when a later run on the pull request gets an answer from the model, or has no code to send: the comment is edited to say so and minimized, the label removed.
  Nothing is deleted.
- it turns auto-merge off, so that arming it again is a decision of the sweep or a person.
- a run for a commit that is no longer the pull request's head changes nothing (the label and auto-merge; the status belongs to its commit).

The report is the evidence of a dependency, so it is text from outside: it is posted in a code block with its backticks removed and never run.
Vetoed: when a gate or the model stops the pull request, each gate step runs through `bump-sentinel-gate.sh`, which turns the gate's `::error` lines into reasons a person reads; the model's reasons are used as they are.
`bump-sentinel-veto.sh` writes them to a report, which the job uploads as the artifact `bump-sentinel-veto` (kept 7 days), and to one line of at most 140 characters, which is the description of the status `bump-sentinel / verdict`, starting with the name of the gate.
The job `report` keeps one comment with the report, found by the marker `bump-sentinel-veto`, and edits it when a later run stops the pull request again.
A run that no gate and no model verdict stops edits the comment to say so and minimizes it; nothing is deleted.
The reasons are text from outside, so the comment holds them in a code block with backticks removed.
A job that fails before the gates run (a failed checkout, for one) writes no report, and the status says only that a gate or the model stopped the pull request.

List the marked pull requests of an owner with `gh search prs --owner OWNER --state open --label "bump-sentinel:unreviewed"`.

Sweep: `.github/scripts/bump-sentinel-sweep.sh OWNER MODEL BOTS` reviews the marked pull requests of an owner that a bot of `BOTS` opened (a JSON array of app names such as `["dependabot","renovate"]`), from a machine where `claude` is logged in (run it on a timer).
Before that, `bump-sentinel-sweep-clear.sh` posts the success verdict on open pull requests that no bot of `BOTS` opened, when GitHub holds their runs for approval (runs are `action_required`, as for a pull request a workflow opened with `GITHUB_TOKEN`): the workflow never starts for them, so the required status would never report.
It posts only where the base branch requires `bump-sentinel / verdict`, the author is not a bot of `BOTS` and the head has no status of that context; it never approves a run.
For each marked pull request, `bump-sentinel-sweep-pr.sh` runs the same gate and message scripts as the workflow, with `bump-sentinel-model-claude.sh` in place of the Messages API call (`claude --print` with no tools, MCP servers, slash commands or settings, in an empty directory).
It does not collect the evidence again: it reads the pieces that the run which posted the `pending` status uploaded as the artifact `bump-sentinel-evidence` (kept 7 days), after checking that the run is a pull request run of the head commit and that the artifact has the sha256 digest the status's URL carries (`#evidence=sha256:DIGEST`, posted by the workflow). A `pending` status without a digest is left pending until the workflow runs again.
A pull request whose artifact has expired is skipped; re-running the workflow uploads it again.
It needs `gh`, `jq`, `curl`, `python3` and `claude` on the `PATH`, and `gh` logged in with `repo` scope.
It touches only a pull request whose head still has the status `bump-sentinel / verdict` as `pending`, and only if the head is unchanged when it writes:

- `safe`: the status becomes `success`, the label is removed and auto-merge is armed with `--rebase`.
- `needs-review`: the status becomes `failure` with the first reason, the reasons are posted in a comment, the label is removed.
- no answer, or a gate that fails: nothing changes and the next run tries again.

The flake builds one package per file in `nix/packages` and one Home Manager module per file in `nix/modules/home-manager`, each named after its file; `homeModules.default` imports every module, and each module stays off until its own `enable` is set.
The sweep is `packages.<system>.bump-sentinel-sweep` (the scripts with every tool except `gh` and `claude`) and `homeModules.bump-sentinel-sweep`.
The module defines a user service and timer named `bump-sentinel-sweep`, so the sweep runs as the person whose `claude` login and GitHub token it uses.
Every option except `onFailure` is required:

- `services.bump-sentinel-sweep.enable`: turns the timer on.
- `owner` and `model`: the first two arguments of the script.
- `bots`: the app names of the bots whose pull requests are reviewed, the third argument (as JSON). Names only, such as `[ "dependabot" "renovate" ]`, without `[bot]` or `app/`. It must match the caller's `trusted-bots`: the sweep trusts `NAME[bot]` as commit author for each name. An empty list is not rejected (the module has no assertions): the sweep then reviews nothing, and `bump-sentinel-sweep-clear.sh` fails.
- `onCalendar`: a list of systemd calendar expressions.
- `onFailure`: units started when a run fails; an empty list by default.
- `gh` and `claude`: the packages put on the service's `PATH`, for example a `gh` wrapper that reads its token from a secret store.

The timer is `Persistent`, so a run missed while the machine was off or the user logged out happens at the next start of the user manager.

The gate order and the workflow's `context` string are repeated in `bump-sentinel-sweep-pr.sh`, and the context in `bump-sentinel-sweep-clear.sh`; keep them in step with the workflow.
The sweep's `bots` must match the caller's `trusted-bots` (names instead of logins): the bot list of gate 0 is built from it in `bump-sentinel-sweep-pr.sh`.
The comment of the workflow's not-reviewed report is not resolved by a sweep verdict.

| Ecosystem | Files | A plain bump is |
| --------- | ----- | --------------- |
| cargo | `Cargo.lock`, `Cargo.toml` | In `Cargo.lock`, packages whose version changed, all from the crates.io registry, one version per crate; in `Cargo.toml`, only dependency requirements differ, and a new requirement has an upper bound (not `*`, not `>` or `>=` alone). |
| Hex | `mix.lock`, `mix.exs` | In `mix.lock`, lines of Hex packages from `hexpm` whose version and checksums changed together; in `mix.exs`, only the requirement string of dependency tuples differs. |
| Nix | `flake.lock` | Only the `rev`, `narHash` and `lastModified` of `github` inputs without a `host` differ (the name is then a repository on github.com, so `NixOS/nixpkgs` is the official one). |
| github-actions | `.github/workflows/*`, `.github/actions/*/action.*` | Only SHA-pinned `uses:` lines differ, in the SHA and in a comment of the form `# v<major>[.<minor>[.<patch>]]`. |

`package.json`, `requirements*.txt`, `go.mod` and the other files allowed by Gate 1, changed files, and `flake.nix`, have no script and fail as an unsupported ecosystem.
`Cargo.lock` and `Cargo.toml` are read with the Python standard library's `tomllib` (`python3` on the runner).

| Input | Required | Description |
| ----- | -------- | ----------- |
| `model` | no | Model id for the Messages API. Default `claude-sonnet-5-5`. |
| `trusted-bots` | no | JSON array of the logins of the bots whose pull requests are reviewed. Default `["dependabot[bot]", "renovate[bot]"]`. Gate 0, commits trusts these logins as commit authors (signed, committed by `web-flow`) without a collaborator check, which is why the caller owns the list. |

| Secret | Required | Description |
| ------ | -------- | ----------- |
| `anthropic-api-key` | no | Anthropic API key. Without it (not passed, or empty: a Dependabot pull request without a Dependabot secret) the gates and the evidence run, the verdict step ends without an answer, and the status is `pending`. Pass it explicitly; a Dependabot pull request reads the repository's Dependabot secrets, so set it there as well as in Actions secrets. |

Permissions the caller's job must grant: `contents: write` (the `report` job turns auto-merge off, which the GraphQL mutation allows only with it; the jobs `review` and `report` also check out the scripts from this repository), `actions: read` (the `report` job downloads the report), `pull-requests: write` (the `report` job posts the comment, sets the label and turns auto-merge off; the `review` job lists the changed files and the commits) and `statuses: write` (the `status` job posts the verdict status, and the `review` job reads it).
A Dependabot `pull_request` run has a read-only token by default; the grant above raises it.
The caller triggers on `pull_request`, never `pull_request_target`.

```yaml
on:
  pull_request:
    types: [opened, synchronize, reopened]

permissions: {}

concurrency:
  group: bump-sentinel-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  bump-sentinel:
    permissions:
      contents: write
      actions: read
      pull-requests: write
      statuses: write
    uses: asakura/actions/.github/workflows/bump-sentinel.yml@<sha> # vX.Y.Z
    secrets:
      anthropic-api-key: ${{ secrets.ANTHROPIC_API_KEY }}
```

## update-cargo-lock

Reusable workflow `.github/workflows/update-cargo-lock.yml`: updates the transitive dependencies in `Cargo.lock` and opens a pull request for them.
The caller's repository must have a `flake.nix` at its root whose default dev shell provides `cargo` and `jq`.
It runs `cargo update` in that dev shell (`nix develop`), then puts every direct dependency of the workspace back at its locked version: a direct dependency is for a person or a dependency bot to decide. A direct dependency whose locked version was yanked can't be put back: it stays updated and the step warns.
When `Cargo.lock` differs, `.github/scripts/open-pr.sh` creates a commit with `Cargo.lock` on the temporary branch `chore/update-cargo-lock-tmp` through the GraphQL API (GitHub signs the commit and the App is its author), moves the branch `chore/update-cargo-lock` to it, so an open pull request is updated, and opens the pull request, or updates the open one; when it does not differ, nothing else runs.
The pull request is opened with a GitHub App token, not the job's `GITHUB_TOKEN`: GitHub holds the workflow runs of a pull request opened with `GITHUB_TOKEN` as `action_required` until someone approves them, so its required checks never report.
The branch is not deleted when a later run finds no change; close a pull request that is no longer needed.

The App needs only Contents and Pull requests with write access, and no other permission, and is installed on the caller's repository.
The labels `dependencies` and `automated` must exist in the caller's repository.

| Secret | Required | Description |
| ------ | -------- | ----------- |
| `app-id` | yes | ID of the GitHub App. |
| `app-private-key` | yes | Private key of the App. |

Permissions the caller's job must grant: `contents: read` (the job checks out the repository and the scripts from this repository); it writes only with the App token.

```yaml
name: Update Cargo.lock

on:
  schedule:
    - cron: "0 6 * * 1" # weekly, Monday 06:00 UTC
  workflow_dispatch:

permissions: {}

concurrency:
  group: update-cargo-lock
  cancel-in-progress: false

jobs:
  update-cargo-lock:
    if: github.repository_owner == 'asakura'
    permissions:
      contents: read # the callee checks out the repository
    uses: asakura/actions/.github/workflows/update-cargo-lock.yml@<sha> # vX.Y.Z
    secrets:
      app-id: ${{ secrets.APP_ID }}
      app-private-key: ${{ secrets.APP_PRIVATE_KEY }}
```

## update-flake-lock

Reusable workflow `.github/workflows/update-flake-lock.yml`: runs `nix flake update` and opens a pull request for the updated `flake.lock`.
The caller's repository must have a `flake.nix` at its root; the run fails with Nix's own error without one.
A repository without a `flake.lock` gets a pull request that adds it.
When `flake.lock` differs, `.github/scripts/open-pr.sh` creates a commit with `flake.lock` on the temporary branch `chore/update-flake-lock-tmp` through the GraphQL API (GitHub signs the commit and the App is its author), moves the branch `chore/update-flake-lock` to it, so an open pull request is updated, and opens the pull request, or updates the open one; when it does not differ, nothing else runs.
The pull request is opened with a GitHub App token, not the job's `GITHUB_TOKEN`: GitHub holds the workflow runs of a pull request opened with `GITHUB_TOKEN` as `action_required` until someone approves them, so its required checks never report.
The branch is not deleted when a later run finds no change; close a pull request that is no longer needed.

The App needs only Contents and Pull requests with write access, and no other permission, and is installed on the caller's repository.
The labels `dependencies` and `automated` must exist in the caller's repository.

| Secret | Required | Description |
| ------ | -------- | ----------- |
| `app-id` | yes | ID of the GitHub App. |
| `app-private-key` | yes | Private key of the App. |

Permissions the caller's job must grant: `contents: read` (the job checks out the repository and the scripts from this repository); it writes only with the App token.

```yaml
name: Update flake.lock

on:
  schedule:
    - cron: "0 6 * * 1" # weekly, Monday 06:00 UTC
  workflow_dispatch:

permissions: {}

concurrency:
  group: update-flake-lock
  cancel-in-progress: false

jobs:
  update-flake-lock:
    if: github.repository_owner == 'asakura'
    permissions:
      contents: read # the callee checks out the repository
    uses: asakura/actions/.github/workflows/update-flake-lock.yml@<sha> # vX.Y.Z
    secrets:
      app-id: ${{ secrets.APP_ID }}
      app-private-key: ${{ secrets.APP_PRIVATE_KEY }}
```
