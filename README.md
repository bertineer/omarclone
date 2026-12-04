<p align="center">
  <img src="assets/logo.svg" width="128" alt="">
</p>

<h1 align="center">omarclone</h1>

<p align="center">Every rclone remote in your Omarchy bar.</p>

<p align="center">
  <img src="assets/screenshots/panel.png" alt="The omarclone panel with iCloud Drive mounted">
</p>

Every [rclone](https://rclone.org) remote in the Omarchy bar. Mount iCloud Drive, Google Drive,
OneDrive, Dropbox, S3 and 60 more as ordinary folders under `~/Cloud`, see at a glance whether
they're healthy, refresh them, and sign in again when a provider asks, without leaving the bar.

omarclone is **native to rclone**: it drives rclone's own remote-control API. Adding a remote,
signing in again, mounting and refreshing work the same way for every backend rclone supports,
so a provider rclone adds tomorrow works here too.

## Install

```bash
omarchy plugin add https://github.com/bertineer/omarclone --enable
```

Click the cloud in the bar:

1. **Install rclone** if it's missing. A terminal opens and runs `omarchy pkg add rclone fuse3`
   (it asks for your password).
2. **Set up** installs a user service, `omarclone.service`, that runs `rclone rcd` in the
   background so your clouds mount at login. No password, nothing system-wide.
3. **Add a remote**, or use the ones you already made with `rclone config`. They appear by
   themselves. Flip a remote's switch to mount it at `~/Cloud/<name>`.

<p align="center">
  <img src="assets/screenshots/setup.png" alt="First run: one-time setup">
  &nbsp;
  <img src="assets/screenshots/add-remote.png" alt="Adding a remote">
</p>

## The cloud in the bar

| Icon | Meaning |
|---|---|
| <img src="assets/bar/not-installed.png" alt="dimmed, crossed out" width="44"> | rclone isn't installed |
| <img src="assets/bar/idle.png" alt="dimmed" width="44"> | nothing mounted yet |
| <img src="assets/bar/ok.png" alt="cloud" width="44"> | everything mounted is fine |
| <img src="assets/bar/uploading.png" alt="cloud with an arrow" width="44"> | files are uploading |
| <img src="assets/bar/alert.png" alt="red cloud" width="44"> | a remote needs you: sign in again, couldn't mount, not responding, uploads failing, can't reach |

A problem has to show up on two checks in a row before the cloud turns red or you get a
notification, so a blip doesn't nag you. A sign-in problem shows at once, and stays until a check
succeeds.

Left click opens the panel; right click refreshes every mounted remote.

## Mounting, caching and refreshing

A mount is a folder that *is* the cloud. Nothing is downloaded up front. A file is downloaded the
first time you open it, then kept in a local cache, so opening it again is instant and works
offline. A cached file you haven't opened for 30 days is removed from your disk. It stays in the
cloud: only deleting it in the folder deletes it there.

Defaults, per mount (`~/.config/omarclone/config.json`, `vfs`):

| Setting | Default | rclone flag |
|---|---|---|
| `CacheMode` | `full` | `--vfs-cache-mode` |
| `CacheMaxAge` | `720h` (30 days) | `--vfs-cache-max-age` |
| `CacheMaxSize` | `50G` | `--vfs-cache-max-size` |
| `CacheMinFreeSpace` | `100G` | `--vfs-cache-min-free-space` |
| `DirCacheTime` | `1h` | `--dir-cache-time` |

Edits upload about 5 seconds after you close the file. If you unmount while files are still
uploading, omarclone asks first. Pending uploads aren't lost: they finish the next time the remote
mounts.

Some providers (Google Drive, OneDrive, Dropbox, Box, pCloud) tell rclone about changes made
elsewhere, and omarclone turns that on. Others (iCloud Drive, S3, SFTP, WebDAV) don't, so omarclone
re-checks each mounted remote every 10 minutes (configurable in the bar's plugin settings) and
whenever you press Refresh. That check also detects an expired sign-in.

## Signing in again

Every provider uses the same path. **Sign in again** runs rclone's reconnect over its API, and the
panel shows whatever rclone asks:
- a 2FA code (iCloud: approve on your iPhone, or type `sms`);
- a browser sign-in (Google, Microsoft, Dropbox), which opens automatically;
- any other question.

<p align="center">
  <img src="assets/screenshots/signin.png" alt="Signing in to iCloud again with a 2FA code">
</p>

When it's done, the remote is remounted with the new session. If something can't be answered in
the panel, **Sign in in a terminal** runs `rclone config reconnect <remote>:` instead.

Which errors count as "sign in again" is listed in [`auth-signatures.json`](auth-signatures.json).
If your provider's message is missing, add it there in a pull request; no code change is needed.

### iCloud notes

- On your iPhone: Settings → Apple Account → iCloud → **Access iCloud Data on the Web** must be on.
- Apple's trust token lasts 30 days, so expect to sign in again about once a month. The cloud turns
  red when it's time.
- With Advanced Data Protection on, Apple asks you to approve access on a trusted device during
  sign-in.
- Use your regular Apple ID password. App-specific passwords don't work.

## What it writes

| Path | What |
|---|---|
| `~/.config/omarclone/config.json` | mount root and which remotes are mounted |
| `~/.config/systemd/user/omarclone.service` | the user service (marked `managed-by: omarclone`; never overwrites a unit it didn't write) |
| `$XDG_RUNTIME_DIR/omarclone/` | rclone's control socket (private, mode 700) and health state |
| `~/Cloud/<name>/` | mount points, created when mounted, removed when unmounted if empty |
| `~/.cache/rclone/vfs/` | rclone's file cache |
| rclone's own config | only when you add, sign in to or delete a remote, through rclone |

The panel never reads rclone's config file. Passwords and 2FA codes go to rclone over a pipe, never
as command-line arguments, and rclone's error replies are stripped of the request before anything
is shown.

## Uninstall

```bash
~/.config/omarchy/plugins/bertineer.omarclone/bin/omarclone teardown   # stops mounts, removes the service
omarchy plugin remove bertineer.omarclone
rm -rf ~/.config/omarclone
```

Your remotes stay in rclone's config and your files stay in the cloud.

## Command line

`bin/omarclone` is what the panel runs, and it prints JSON:

```bash
omarclone status
omarclone mount <remote> [--folder Name]
omarclone unmount <remote> [--force]
omarclone refresh <remote>
omarclone remount <remote>
omarclone forget <remote>          # stop managing it; the remote is kept
omarclone delete-remote <remote>   # also delete it from rclone's config
omarclone setup | teardown
```

## Contributing

Bug reports, sign-in messages for your provider, translations and fixes are all welcome. Start with
[CONTRIBUTING.md](CONTRIBUTING.md); it covers the dev setup (`./dev-install`, `./check`) and the
few rules that keep omarclone safe. Report security problems privately, as described in
[SECURITY.md](SECURITY.md).

## Credits

omarclone stands on ideas from three MIT-licensed Omarchy rclone plugins:
- [davszp/omarchy-rclone](https://github.com/davszp/omarchy-rclone): one `rclone rcd` on a unix
  socket, and keeping credentials out of argv.
- [jonspinks/omarchy-rclone](https://github.com/jonspinks/omarchy-rclone): a sign-in failure that
  stays latched, a mount probe with a hard timeout, and not notifying until a problem holds.
- [JoshuaFurman/omarchy-cloud-plugin](https://github.com/JoshuaFurman/omarchy-cloud-plugin):
  installing rclone through `omarchy pkg add`, and ownership markers on generated units.

No code was copied; the designs were reimplemented.

## License

MIT
