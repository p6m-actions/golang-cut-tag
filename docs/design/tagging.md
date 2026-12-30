# Tagging

This document specifies the tag `golang-cut-tag` creates, where it goes, and what the action
outputs. The logic is `scripts/cut-tag.sh`; how the version is computed is
[Versioning](versioning.md).

Each normative statement carries a `<!-- claim: id -->` anchor, proven by the proofs in
`proofs/cut_tag.prova.lua`.

## The step

<!-- claim: steps-wired -->
`action.yml` runs the script once, in `working-directory`, handing it `version-file`,
`version-level`, `prefix`, `pre-release` and `skip-push` through `INPUT_*` environment variables.
Its outputs `version`, `tag`, `base-version` and `is-pre-release` are the script's. Without
inputs, `version-level` is `patch`, `version-file` is `.version-line`, and `skip-push` is `false`.

## The tag

<!-- claim: annotated-tag -->
The action creates an annotated tag named `PREFIX VERSION` on the checked-out commit, with the
message `Release TAG`.

<!-- claim: tagger -->
When git has no `user.email`, the action sets the repository's identity to `github-actions[bot]`
with the email `github-actions[bot]@users.noreply.github.com` before tagging. An identity that is
already configured is kept.

<!-- claim: push -->
The action pushes the tag to `origin`, unless `skip-push` is `true`, when the tag stays local.

<!-- claim: never-overwrites -->
The action never moves an existing tag. Cutting again reads the tag the last cut made and moves
on to the next version. When the computed tag already exists, for instance a pre-release cut in
the same second as another, the step fails with `::error title=Tag already exists::`, sets no
output, and tags and pushes nothing.

## Outputs

<!-- claim: outputs -->
The action outputs `version` (the version without the prefix, with any pre-release suffix),
`base-version` (without the suffix), `tag` (the prefix and the version), and `is-pre-release`.
