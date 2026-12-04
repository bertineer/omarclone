# Contributing to omarclone

Thanks for helping. There are four easy ways in, roughly from smallest to largest:

1. **Report a bug** with the [bug form](https://github.com/bertineer/omarclone/issues/new/choose).
2. **Teach omarclone your provider's sign-in error.** If a provider's session expired and the cloud
   didn't turn red with "Sign in again", the fix is usually one line of data. See
   [Sign-in messages](#sign-in-messages).
3. **Translate** the panel into your language. See [Translations](#translations).
4. **Fix or build something.** For anything bigger than a small fix, please open an issue first so
   we can agree on the approach before you spend time on it.

## The idea to protect

omarclone is **native to rclone**. It drives rclone's own remote-control API, so adding, signing in,
mounting and refreshing work the same way for every backend. Please don't add code that only applies
to one provider. If a provider seems to need a special case, open an issue: usually there's a
generic way, or the fix belongs in rclone.

It's also meant to be **low-touch**: no dependencies beyond rclone, fuse3, Python's standard library
and the Omarchy shell; nothing system-wide; nothing that needs a password after rclone is installed.

## Setting up

You need Omarchy, rclone and fuse3, and Node.js to run the logic tests (`shellcheck` is optional).

```bash
git clone https://github.com/<you>/omarclone ~/Work/omarclone
cd ~/Work/omarclone
./dev-install                              # copies the checkout into ~/.config/omarchy/plugins/bertineer.omarclone
omarchy plugin enable bertineer.omarclone right
```

Omarchy refuses a symlinked plugin folder, so run `./dev-install` after every change. The shell
reloads the plugin by itself.

Useful while working:

```bash
./check                                                  # everything that runs without a desktop
omarchy-shell bertineer.omarclone open                   # open the panel (also: close, toggle, refresh, state)
omarchy agent look plugin ~/.config/omarchy/plugins/bertineer.omarclone --set previewState=alert
grep -a omarclone /run/user/$UID/quickshell/by-id/*/log.log   # QML warnings and errors
journalctl --user -u omarclone -f                        # the rclone daemon
~/.config/omarchy/plugins/bertineer.omarclone/bin/omarclone status | jq
```

`previewState` can be `not-installed`, `idle`, `ok`, `uploading` or `alert`.

**You don't need a real cloud to test.** An `alias` remote is a local folder that rclone treats as a
cloud, so mounting, uploads, refresh and unmount all behave as they would with a real provider:

```bash
mkdir -p ~/omarclone-scratch
rclone config create scratch alias remote=$HOME/omarclone-scratch
# ...test in the panel, then:
rclone config delete scratch
```

## How it fits together

| File | What it does |
|---|---|
| `Panel.qml` | The bar icon and the panel: rows, the add / sign-in wizard, IPC |
| `Service.qml` | Runs the helper: polls status, runs actions, talks to rclone's config API, sends notifications |
| `Model.js` | Pure logic (bar state, alerts, wizard fields). No QML, so it's tested in Node |
| `bin/omarclone` | The helper, in Python with only the standard library. Talks to `rclone rcd` over a unix socket and prints one JSON object per command |
| `auth-signatures.json` | Error text that means "sign in again" |
| `i18n/*.json` | Every string the panel shows |
| `manifest.json` | Omarchy plugin manifest and bar-widget settings |
| `test/` | `model-test.js` (Node) and `helper_test.py` (unittest) |
| `check`, `dev-install` | The test runner and the dev installer. Neither ships to users' bars in any meaningful way |

Status flows one way: `Service.qml` runs `bin/omarclone status` every 30 s (every 2 s while the
panel is open), `Model.js` turns it into the bar state and alerts, and `Panel.qml` renders that.
Actions go through `bin/omarclone <action> -- <remote>`.

## Rules

These keep a plugin that runs inside the desktop shell, and handles cloud credentials, safe. `./check`
enforces the ones it can.

- **Every QML `Text` sets `textFormat: Text.PlainText`.** Remote names, rclone's help text and error
  messages are untrusted. Rich text would let a remote named `<img src=…>` load a URL.
- **Secrets never go in argv.** Passwords and 2FA codes reach rclone over stdin (see `rcCall` in
  `Service.qml`), because any process on the machine can read another's command line. The panel never
  reads rclone's config file and never runs `rclone config dump`.
- **rclone's error replies are stripped before display.** They echo the request, which can contain a
  password. Keep `rc()` in `bin/omarclone` doing that.
- **The panel may call only the rc commands in `RC_ALLOWED`** in `bin/omarclone`. Adding one needs a
  reason in the pull request.
- **Never build shell commands from untrusted text.** Run processes with an argument list. Shell
  strings are only for the terminal launchers, and those quote the remote name with `shellQuote()`.
- **The helper prints exactly one JSON object** per command: `{"ok": true, ...}`, or on failure
  `{"ok": false, "error": "...", "code": "..."}` with exit status 1. The panel matches on `code`, not on
  the English `error`.
- **Every string the user sees lives in `i18n/en.json`.** Write whole sentences with `%1` placeholders;
  don't join fragments. Counted strings are plural objects read with `strings.tn()`.
- **Motion uses `Style.duration(ms)`**, so it respects `omarchy toggle animations`.
- **Idle means idle.** Don't add timers or processes that run while nothing is happening.

## Sign-in messages

`auth-signatures.json` lists lower-case pieces of error text. When refreshing or mounting a remote
fails with an error that contains one, omarclone shows that remote as **Sign in again** and turns the
cloud red. Anything else shows as **Can't reach**, with Retry.

To add your provider:

1. Find the exact message. `journalctl --user -u omarclone` usually has it, as does the row's
   details in the panel.
2. Add the shortest **lower-case** piece that only means "the session is no longer valid". Avoid
   generic words that also appear in network errors (`error`, `failed`, `timeout`).
3. Run `./check`, and paste the full original message (with your account details removed) into the
   pull request.

## Translations

1. Copy `i18n/en.json` to `i18n/<code>.json`, using Omarchy's language code
   (`$OMARCHY_PATH/default/i18n/locales.json` lists all 50, for example `de`, `pt-BR`).
2. Translate the values only. Keep the keys, keep every `%1` / `%2`, and leave rclone, omarclone,
   iCloud and other names as they are.
3. A plural entry (`{"one": ..., "other": ...}`) takes your language's categories: German needs
   `one` and `other`, Polish `one`, `few`, `many` and `other`, Japanese only `other`.
4. Missing keys fall back to English, so a partial translation is fine.
5. Run `./check`: it rejects unknown keys and placeholders that don't match English.

## Pull requests

- Keep each pull request to one change, and say how you tested it: `./check`, plus what you clicked
  through live. Include a screenshot for anything visible.
- Add a line under **Unreleased** in [CHANGELOG.md](CHANGELOG.md).
- New behaviour gets a test: logic goes in `Model.js` with a case in `test/model-test.js`; helper
  behaviour gets a case in `test/helper_test.py`.
- `omarchy plugin update` pulls straight from `main`, not from releases, so everything merged reaches
  users the next time they update. `main` must always work.
- By contributing, you agree that your work is released under the [MIT License](LICENSE).

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
