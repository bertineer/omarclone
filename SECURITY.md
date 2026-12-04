# Security

omarclone runs inside the Omarchy desktop shell with your user's permissions and handles cloud
sign-ins, so security reports are taken seriously.

## Reporting a problem

Please **don't open a public issue.** Report it privately through GitHub instead: on the repository's
**Security** tab, choose **Report a vulnerability**. Include what you found, how to reproduce it, and
what an attacker could do with it.

You'll get a reply within a week. Fixes for confirmed problems are released as soon as they're ready,
and you'll be credited in the changelog unless you'd rather not be.

## In scope

- A password, 2FA code or token showing up where it shouldn't: in process arguments, logs,
  notifications, the panel, or files omarclone writes.
- Another user or process reaching the rclone control socket.
- Text from a remote, a file name, rclone or a server being run as a command or rendered as rich text.
- Mounting, unmounting or deleting outside `~/Cloud`, or touching a remote or a systemd unit the user
  didn't ask it to.

## Not in scope

Bugs in rclone or in a cloud provider's sign-in itself belong upstream:
[rclone security policy](https://github.com/rclone/rclone/security/policy).

## Supported versions

Only the latest release gets fixes.
