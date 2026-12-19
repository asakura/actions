---
description: Review Renovate pull requests and report whether they only bump versions and CI is clean.

on:
  pull_request:
    types: [opened, synchronize, reopened]
  bots: ["renovate[bot]"]

if: github.event.pull_request.user.login == 'renovate[bot]' || github.event.pull_request.user.login == 'asakura'

permissions:
  contents: read # read the diff and the manifests
  pull-requests: read # read the pull request
  actions: read # read workflow runs and job logs of the head commit
  checks: read # read check runs and their annotations

engine:
  id: copilot

timeout-minutes: 10

network: defaults

tools:
  github:
    toolsets: [context, repos, pull_requests, actions]

safe-outputs:
  submit-pull-request-review:
    max: 1
    target: triggering
    allowed-events: [COMMENT]
    supersede-older-reviews: true
---

# Dependency bump review

You review pull request #${{ github.event.pull_request.number }} in
`${{ github.repository }}`, opened by Renovate. Report one verdict, `SAFE` or
`NOT SAFE`, in a single review with the event `COMMENT`.

1. Read the diff. The change is a version bump only when every changed line
   changes a version, a digest pinned next to a version, or a lockfile entry
   that follows from one. Code, configuration, or behavior changes make it
   `NOT SAFE`. A bump that also needs a hand-made change (for example a
   checksum Renovate cannot compute) is `NOT SAFE` until that change is in the
   diff.
2. List every check run and workflow run for the head commit. Read the
   annotations and the logs of each. Any failure, any warning (including
   `cargo deny` advisories, bans, licenses and sources, and `cargo audit`), any
   check still pending, or any check you could not read makes it `NOT SAFE`.
3. Read the release notes of the bumped dependency when the diff links them. A
   major version, a yanked or deprecated release, or a security advisory makes
   it `NOT SAFE`.

State the verdict first, then one line per check you read with its result. Name
every warning with the check it came from. If you could not read something, say
what and why.
