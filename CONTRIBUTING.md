# Contributing to the MyTraceLight SDK for Elixir

We welcome contributions to `mytracelight-elixir` by the community.

## How to Report a Problem

Open an issue in the [issue tracker][issues].

If you feel that you can fix or implement it yourself, please read a few paragraphs below to learn how to submit your changes.

## Submitting Changes

  * Set up the development environment.
  * Clone `mytracelight-elixir` and prepare necessary changes.
  * Add tests for your changes to `test/`.
  * Run tests and make sure all of them pass.
  * Submit a pull request, referencing any issues it addresses.

We will review your pull request as soon as possible. Thank you for contributing!

## Development Environment

### Clone the Repo

```bash
git clone git@github.com:Endless-Creative-Corp/mytracelight-elixir.git
```

### Install Elixir and Fetch Dependencies

Make sure that you have Elixir 1.15.x installed. Follow the official [Elixir installation guide](https://elixir-lang.org/install.html).

Then, run this in your shell from the root of the cloned repository:

```bash
mix deps.get
```

You're ready to make changes.

## Running Tests

Before submitting code, please run the test suite and format code according to Elixir's code formatter. This can be done with:

```bash
mix test
mix format
```

CI will also run [dialyzer](https://www.erlang.org/doc/apps/dialyzer/dialyzer.html) using the [Dialyxir library](https://github.com/jeremyjh/dialyxir) to check the typespecs, but this can be onerous to install and run. It is okay to submit changes without running it. If you want to run it locally, run:

```bash
mix dialyzer
```

Once all checks are passing locally, you are ready to [open a pull request](https://help.github.com/articles/using-pull-requests/).


## Releasing a New Version

Releases are made from the `main` branch by the "Release" workflow in the [repository][repo]:

  * Update `@version` in `mix.exs` and the `CHANGELOG.md`.
  * Push a tag with the same version and a `v` prefix, for example `v1.0.0`. The workflow checks that the tag matches the package version, runs the tests, and publishes the package.

### Versioning Policy

This project follows the [SemVer specification](https://semver.org/), with three additions:

  * SemVer says that major version `0` can include breaking changes at any time. Still, it is common practice to assume that only `0.x` releases (minor versions) can contain breaking changes while `0.x.y` releases (patch versions) are used for backwards-compatible changes (bug fixes and features). This project also follows that practice.

  * All undocumented APIs are to be considered internal. They are not part of this contract.

  * Certain features (such as integrations) may be explicitly called out as "experimental" or "unstable" in the documentation. They come with their own versioning policy described in the documentation.

A major release `N` implies the previous release `N-1` will no longer receive updates. We generally do not backport bug fixes to older versions unless they are security relevant. However, feel free to ask for backports of specific commits on the issue tracker.

## Commit Message Guidelines

Use the [Conventional Commits](https://www.conventionalcommits.org/) format.

[repo]: https://github.com/Endless-Creative-Corp/mytracelight-elixir
[issues]: https://github.com/Endless-Creative-Corp/mytracelight-elixir/issues
