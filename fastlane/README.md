fastlane documentation
----

# Installation

Make sure you have the latest version of the Xcode command line tools installed:

```sh
xcode-select --install
```

For _fastlane_ installation instructions, see [Installing _fastlane_](https://docs.fastlane.tools/#installing-fastlane)

# Available Actions

## iOS

### ios build

```sh
[bundle exec] fastlane ios build
```

Archive and export an App Store build into build/fastlane

### ios verify

```sh
[bundle exec] fastlane ios verify
```

Checks (translations, syntax, changelog, credentials) and unit tests

### ios beta

```sh
[bundle exec] fastlane ios beta
```

Build and send to TestFlight

### ios release

```sh
[bundle exec] fastlane ios release
```

Build, upload to the App Store with this version's notes, and submit for review

----


## Mac

### mac build

```sh
[bundle exec] fastlane mac build
```

Archive and export the Mac App Store package into build/fastlane

### mac store

```sh
[bundle exec] fastlane mac store
```

Send only the Mac texts and screenshots (fastlane/mac), without a build or a review

### mac release

```sh
[bundle exec] fastlane mac release
```

Build Ember for Mac, upload it with its texts and screenshots, and submit for review

----

This README.md is auto-generated and will be re-generated every time [_fastlane_](https://fastlane.tools) is run.

More information about _fastlane_ can be found on [fastlane.tools](https://fastlane.tools).

The documentation of _fastlane_ can be found on [docs.fastlane.tools](https://docs.fastlane.tools).
