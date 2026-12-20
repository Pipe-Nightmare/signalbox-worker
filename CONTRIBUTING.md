# Contributing to Signalbox Worker

Thanks for looking. Signalbox Worker is MIT licensed (see [LICENSE](LICENSE)); anything you
contribute is offered under the same licence.

## The short version

1. Fork the repository and branch from `master`.
2. Make your change, with tests for any behaviour it adds or changes.
3. Run `./test/run.sh` until it passes.
4. Open a pull request against `master`.

GitHub Actions runs the same `./test/run.sh` on every pull request. A first-time
contributor's run waits until the maintainer approves it.

## What you need

A Mac with Xcode 27 or later: the service opens its locks with `O_CLOFORK`, which first appears in the macOS 27 SDK. The app itself still runs on macOS 14. `test/run.sh` builds with ad-hoc signing, so no Apple developer team is needed, and puts build output in `build/dd/`. Xcode fetches [signalbox-core](https://github.com/Pipe-Nightmare/signalbox-core) itself.

## How a change lands

You never need to push to `master` or run the maintainer's tooling. Once a pull
request is green and reviewed, the maintainer runs the full gate on their own machines
and lands it. The pull request then shows as merged, or is closed with a note naming
the commit it landed as.

Green CI means the tests passed on GitHub's macOS runner, and nothing more.
The tests that drive the real XPC route also run on an ad-hoc build: there, and only in
tests, each end checks the test host's identifier in place of the maintainer's team
requirement, so a wrong peer is still refused. A separate test checks the production
requirement against the test host's own signature; on an ad-hoc build it can only show
that the requirement refuses an unsigned host. Green CI cannot prove the signed per-user service, pairing with a real Studio, real
execution or how the menu looks; those are checked on the maintainer's Macs. Two
private scripts are pinned here by exact digest (see `DECISIONS.md`, D-04 and D-05)
and are exercised only through recorded dialogues. Leave those pins and recordings
alone: a change to them has to be made by the maintainer.

## If you work with an AI agent

`AGENTS.md` and `CLAUDE.md` are written for the maintainer's own agents, and parts of
them describe machines you do not have. Ignore the build lease, `~/BuildDrive`,
`~/.claude/scripts/*` (including `verify-app.sh`) and the push-to-`master` landing
steps: `./test/run.sh` already does the right thing without them. The product rules in
those files still apply, as do `SPEC.md`, `SLICES.md`, `DECISIONS.md` and `docs/`.
Point your agent at this file first.
