# Versioning

This document specifies how `golang-cut-tag` computes the next version. The logic is
`scripts/cut-tag.sh`, the action's only step.

Each normative statement carries a `<!-- claim: id -->` anchor, proven by the proofs in
`proofs/cut_tag.prova.lua`. The proofs run the script in a clone of a local bare repository, so
nothing reaches GitHub.

A Go module has no version field to bump. `go.mod` states the module path and the language
version, never the module's own version, and `go get` resolves releases by reading tags. So the
git tag is the version: the action reads the latest tag, computes the next one, and tags. It works
unchanged on a repository being retrofitted, which has no version file to add.

## The tag is the version

<!-- claim: tag-is-the-version -->
The next version is the latest release tag bumped by `version-level`: `patch` adds one to the
patch, `minor` adds one to the minor and resets the patch, and `major` adds one to the major and
resets the minor and patch. The latest release tag is the highest version, in version order, among
the tags that are the prefix followed by `MAJOR.MINOR.PATCH`, after fetching the tags from origin.

<!-- claim: start-at-zero -->
With no release tag and no version file, the line starts from `0.0.0`, so a `patch` bump tags
`v0.0.1`.

<!-- claim: invalid-level -->
A `version-level` other than `patch`, `minor` or `major` fails the step with
`::error title=Invalid version-level::` before anything is tagged or output.

<!-- claim: pre-releases-ignored -->
A tag with anything after its `MAJOR.MINOR.PATCH`, such as a pre-release suffix, is never the
latest release tag, so a string of pre-releases never advances the release line.

## The version file is a floor

<!-- claim: floor -->
When `version-file` (default `.version-line`) exists, it holds `PREFIX MAJOR.MINOR`, such as
`v1.2`, and acts as a floor: when its line is above the tag-derived bump, the next version is
`MAJOR.MINOR.0`; otherwise the tag-derived bump stands, so a file behind the latest tag never
drags the version backwards. Whitespace in the file is ignored, and a third number is accepted
and ignored.

<!-- claim: version-file-invalid -->
A version file that is empty fails the step with `::error title=Empty version file::`, and one that
isn't `PREFIX MAJOR.MINOR` or `PREFIX MAJOR.MINOR.PATCH` fails it with
`::error title=Malformed version file::`. Neither is treated as a floor of zero, and nothing is
tagged.

<!-- claim: read-only -->
The action never writes the version file and never makes a commit. It only creates a tag.

## Prefixes

<!-- claim: prefix -->
The tag prefix is the `prefix` input when it's set. Otherwise it's the version file's leading
non-digit characters, which may be none, and `v` when there is no version file, the prefix
`go get` expects. Only tags with exactly that prefix are read when finding the latest.

## Pre-releases

<!-- claim: pre-release -->
When `pre-release` is `true`, the version is the computed version followed by `-` and the run's
Unix epoch in seconds, such as `1.2.5-1782043845`. `base-version` is the version without the
suffix, and `is-pre-release` is `true`. Otherwise `is-pre-release` is `false`.
