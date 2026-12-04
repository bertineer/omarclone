# Changelog

Notable changes to omarclone. Versions follow [Semantic Versioning](https://semver.org); the version
lives in `manifest.json`.

## Unreleased

## 0.1.1 - 2026-12-04

- Fixed: cancelling **Add a remote**, or a sign-in that fails while adding one, left a half-made
  remote in rclone's config. It's now removed, so trying again with the same name works.
- The panel runs the helper directly instead of through `sh -c` for browser sign-in status.

## 0.1.0 - 2026-12-04

First release.

- A cloud in the bar for every rclone remote: dimmed when nothing is set up, red when a remote needs
  you, with an arrow while files upload.
- Mount any remote at `~/Cloud/<name>` with on-demand caching: files download when opened and leave the
  disk after 30 days unused.
- One-click rclone install, and a user service that remounts everything at login.
- Add a remote, or sign in to one again, from the panel, for every backend rclone supports, including
  2FA questions and browser sign-ins.
- Detects expired sign-ins (iCloud's 30-day token, OAuth `invalid_grant` and more) from
  `auth-signatures.json`, and notifies once.
- Periodic refresh for providers that don't report changes, such as iCloud Drive.
