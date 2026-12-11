# Contributing

First of all, thanks for contributing!

This document provides some basic guidelines for contributing to this
repository. To propose improvements, feel free to submit a PR or open an Issue.

**Note:** Datadog requires that all commits within this repository must be signed, including those within external contribution PRs. Please ensure you have followed GitHub's [Signing Commits](https://docs.github.com/en/authentication/managing-commit-signature-verification/signing-commits) guide before proposing a contribution. PRs lacking signed commits will not be processed and may be rejected.

## Found a bug?
For any urgent matters (such as outages) or issues concerning the Datadog
service or UI, contact our support team via https://docs.datadoghq.com/help/ for
direct, faster assistance.

You may submit a bug report concerning the Datadog Plugin for Flutter by opening
a GitHub Issue. Use appropriate template and provide all listed details to help
us resolve the issue.

## Getting started?

Make sure you have installed the [Flutter
SDK](https://docs.flutter.dev/get-started/install), and that `flutter doctor`
passes without issues.

The Datadog packages use [Melos](https://github.com/invertase/melos) to manage
the complexities of the monorepo. To start with the repo, run the following command:

```bash
dart pub global activate melos
```

iOS and macOS builds require Flutter's Swift Package Manager integration. Flutter 3.44
and later enable it by default, but the repository's iOS and macOS scripts require the
setting to be explicit. Set it before running `melos bootstrap`, which otherwise adds
CocoaPods integration to the apps on earlier Flutter versions:

```bash
flutter config --enable-swift-package-manager
```

Next, at the root of the repository, bootstrap melos:

```bash
melos bootstrap
```

Next, we need to generate necessary `dd.env` files for the various apps in order to use them with
Datadog. We use Melos for this as well. Run:

```bash
melos prepare
```

Running `melos prepare` creates `dd.env` files in the various example application,
which should be modified with your Client Id and Application Id from the Datadog
RUM setup. Alternately, it can pull this information from the environment
variables `DD_CLIENT_TOKEN` and `DD_APPLICATION_ID` for most test apps, and
`DD_E2E_CLIENT_TOKEN` and `DD_E2E_APPLICATION_ID` for the e2e test application.

If you need to switch environments frequently, you can use `melos generate_env` to
only generate the environment files, without re-running other prepare steps.

### iOS and macOS

The iOS and macOS melos scripts check that Swift Package Manager is enabled with scripts
in `tools/ci`, so fetch that package's dependencies before running them:

```bash
(cd tools/ci && dart pub get)
```

## Code Style

Code style is enforced with the following libraries in the following languages:

* Flutter - we use the included Flutter analyzer and linter. If you can, set up
  your IDE to format your Dart files on save, which will keep you in conformance
  with the linter
* iOS / Swift - [Swiftlint](https://github.com/realm/SwiftLint) is configured to
  run as part of the build in XCode. If you want Swiftlint to autoformat your
  files for you and fix any potential errors, run `swiftlint --fix`
* Android / Kotlin - We have both [ktlint](https://github.com/pinterest/ktlint)
  and [detekt](https://github.com/detekt/detekt) set up for static analysis and
  linting.

Before submitting a PR, run `melos dartfmt_check`, `melos analyze:dart`, and
`melos unit_test:flutter` from the root of the repo. If you changed native code,
also run `melos analyze:android` or `melos analyze:ios`. These skip `example`,
`integration_test_app`, and `e2e_test_app` packages, so build and check native changes
in those apps directly. Melos has further scripts
for the platform-specific linters (such as `melos lint_fix:ios`), other unit test
platforms (such as `melos unit_test:web`), and integration tests (such as
`melos integration_test:android`).

Dart code should follow [Effective Dart](https://dart.dev/effective-dart) and use
the language features available at the package's minimum SDK. See [AGENTS.md](AGENTS.md) for the
specific conventions we ask contributors and coding agents to follow.

### Version constraints

Each package's `pubspec.yaml` is the source of truth for its minimum Dart and
Flutter versions. Changes to those minimums are made deliberately and called out in
the PR. Dev dependencies use lower-bound-only constraints, because the nightlies run
minimum-version checks.

### Generated files

JSON models use `json_serializable`. After changing one, run
`dart run build_runner build` in the package and commit the generated files.
Running it again must not change any files.

## Package layout

* A package's `README.md` is the front page of its pub.dev documentation. Keep it
  customer-facing: no contributor instructions, validation notes, or implementation
  detail. Put contributor content here and API detail in dartdoc comments.
* A package's `example/` is a standalone app with its own `pubspec.yaml` that shows
  minimal SDK usage. Do not add testing hooks or dogfooding features to it.
* Dogfooding and test-bed apps live in `test_apps`.
* Integration tests for a package live in that package, in its `example/` or its own
  `integration_test_app/`, built on `datadog_common_test`.
  `datadog_flutter_plugin/integration_test_app` only tests `datadog_flutter_plugin`.

## Commit messages

Before requesting review, include at least one non-merge commit that uses the
[Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) format:

```text
<type>[optional scope][!]: <description>
```

For example, use `feat(flags): add initialization timeout` or
`fix(web): avoid duplicate requests`.

For features and bug fixes, use a `feat:` or `fix:` commit that changes the
relevant package. Such a commit makes the change eligible for the changelog. The
release tooling groups changes by pull request and writes the entries. An empty
commit does not appear in the package history used by the release tooling. Use types such as `docs:` or `chore:` for changes that do not
need changelog entries.

Review follow-up commits can use descriptive subjects without this format.
The Conventional Commit does not need to be the last commit. Avoid adding
`feat:` or `fix:` only to label review fixes for the same change. Do not rewrite
pushed history only to repair a commit subject.

For squash merges, ensure that the resulting commit subject also uses this
format. A Conventional Commit pull request title can supply that subject.
A pull request title does not change commit subjects preserved by merge or
rebase.

Do not add changelog entries in a pull request. The release tooling generates
the changelog from the Conventional Commit subjects.

## Tests

There are three types of tests in this repo

* Unit Tests (held in `test`) - These tests mostly check the logic of the
  platform_channel interfaces.
* Integration Tests (`integration_test_app/integration_test`) - These
  tests check that that calls to the SDK are sent to a mock server and match our
  expectations for the data that is getting sent to DataDog.
* E2E tests (held in `e2e_test_app/integration_test`) - These tests are still in
  progress, but they report information back to the Integration environment at
  Datadog, measuring that we send the correct number of events and monitor the
  performance of the SDK.

Any new PR must at least include unit tests, and hopefully include changes to
(or new tests) in the corresponding integration tests.

Test style:

* Generate one test per case rather than one test that loops over all cases, so
  each failure is reported separately.
* Use [mocktail](https://pub.dev/packages/mocktail) for fakes and mocks.
* Packages that support Web / WASM should have tests that run there.
* Do not add unit tests for example apps, and do not depend on VM internals such as
  forcing garbage collection.
* Tests that send events to Datadog intake can affect billing. Get a maintainer's
  sign-off before adding one.

### External test data

Some tests read files stored in other repositories, such as shared conformance
fixtures or golden images. Each set of files, a dataset, is pinned by a lockfile,
`test_data/<name>.lock.json`, that records the repository and the sha256 of every
file. The files themselves are copied to the dataset's git-ignored `dest` folder.

Download them before running these tests, and again whenever a lockfile changes,
for example after switching branches:

```bash
# from the repository root
melos test_data:fetch
```

Files are cached in `.build/test-data`, so fetching again needs no network unless
a lockfile changed. `melos test_data:verify` checks, offline, that every `dest`
matches its lockfile.

Tests that need external data are tagged `@Tags(['external-data'])`, and the
package declares the tag in its `dart_test.yaml`. The `unit_test:*` scripts
exclude them, so a fresh clone can run the unit tests offline. Run them with
`melos external_data_test:flutter`. When the data is missing, such a test should
fail with a message that says to run `melos test_data:fetch`.

The `test_data` tool, `tools/ci/bin/test_data.dart`, takes the names of the
datasets to work on. Without names, `fetch` and `verify` work on every dataset,
and `update` on every consumer. Pass names and options to melos after `--`. Run
`dart tools/ci/bin/test_data.dart help` for every command and option.

#### Updating a dataset

A dataset is one of two kinds:

* **consumer**: another repository owns the files, and the lockfile pins one of
  its commits and the `source` folder to read. To move to the latest upstream
  files:

  ```bash
  melos test_data:update -- <name>
  ```

  `--ref <ref>` moves to another branch, tag, or commit. To try an upstream
  branch that isn't pushed, pass `--source <path to a local checkout>`, but push
  that commit before committing the lockfile, or nobody else can fetch it.

* **producer**: this repository generates the files, such as golden images, and
  stores them in a shared repository, under `<prefix>/<first hash
  character>/<sha256>.<extension>`. To upload new or changed files, render all of
  them into a folder, then run:

  ```bash
  melos test_data:update -- <name> --from <folder>
  ```

  This needs write access to the store repository over SSH, and signs the
  commit it pushes there. It fails if the folder is missing a file of the
  lockfile, so that rendering only some files can't remove the others: pass
  `--remove-missing` to remove them on purpose.

Either way, `update` rewrites the lockfile only if a file changed, and fills
`dest` with the new files. Commit the lockfile with your change.

#### Adding a dataset

1. Add the `dest` folder to a `.gitignore`.
1. Write `test_data/<name>.lock.json` with an empty `files` object. For a
   consumer:

   ```json
   {
     "repo": "DataDog/ffe-system-test-data",
     "kind": "consumer",
     "commit": "<any commit of the repository>",
     "source": "precomputed-assignments",
     "dest": "packages/datadog_flags/test/fixtures/precomputed",
     "files": {}
   }
   ```

   For a producer, replace `commit` and `source` with the store's `branch` and
   the `prefix` folder to store the files in.
1. Fill `files` with `melos test_data:update -- <name>`, adding `--from <folder>`
   for a producer.

## Reviews

You should be able to explain every change in your PR, including code written by
a coding agent.

Respond to or resolve every finding from automated reviewers (such as Codex or
Copilot) before requesting human review. Ask for a re-review if you make changes
in response to a human review.

## `develop` and `main`

Development in this repo occurs on the `develop` branch. The `develop` branch
works off of the latest code from most of the native repos (`dd-sdk-ios`, 
`dd-sdk-android`, and `dd-sdk-cpp`) so that we can catch potential incompatibilities
with those SDKs in real time.

When any package is released, `develop` is merged to `main` and all of the native
SDKs are pinned to the currently supported native releases. For this reason, `main` 
should be "Forward Only", as we do not want to bring these pins back into `develop`.
You should not, nor should you need to, merge changes from `main` back into `develop` 
or any development branch.

### Refreshing the `dd-sdk-ios` pin

On `develop`, the iOS plugin depends on the `develop` branch of `dd-sdk-ios`, but
SwiftPM records the resolved commit in `Package.resolved` (which is gitignored) and
keeps building it. Flutter also keeps a checkout in `build/ios/SourcePackages`. If an
example fails to build with errors about missing `dd-sdk-ios` symbols, it is possible
the pin is stale.

Deleting only `Package.resolved`, the SwiftPM cache, or Xcode's DerivedData does not
reliably fix this: the pins are regenerated from the checkout in `build/ios`. Run:

```
melos run reset:ios_packages
```

This deletes `build/ios/SourcePackages` and both `Package.resolved` files in every iOS
app, so the next `flutter run` or `flutter build ios` resolves `develop` again. To do it
for a single app, delete those three paths by hand.

## Trunk based development and patch releases

This repo mostly follows a "trunk based development" style, with `develop` being the
trunk. Minor releases are all released from `develop` and any patches and changes
should be created and merged on `develop`.

Previously, the repo put all releases on a long-lived `release/` branch, though this
practice is being deprecated. `release/` branches should only be created when a release
line is needed for a patch release,  such as a `release/3.6.x` line.

If a change is needed for a patch release, that change should **first be made on `develop`**,
then cherry-picked into its release line branch. The patch release can then be made from
this release line branch, and the changelog change cherry-picked back into `develop`.
