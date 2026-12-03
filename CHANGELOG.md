# Changelog

To release a version: set it in `newsreader.koplugin/_meta.lua`, add its section here and commit; then on
GitHub, Actions → Release → Run workflow (or push a tag `vX.Y.Z`). The workflow builds
`newsreader.koplugin-vX.Y.Z.zip` and publishes the release.

## 0.1.1

Fixes the crash in 0.1.0: opening **News Reader** in KOReader's menu took KOReader down ("KOReader crashed").
A loop in that menu hid KOReader's translation function, so building the menu failed. That is the first
step of signing in, so with 0.1.0 the plugin could not be used at all.

**Update:** replace the folder `koreader/plugins/newsreader.koplugin/` with the one from the zip (delete the
old folder first), then restart KOReader.

- No error in the plugin can take KOReader down any more. Taps, drawing, menus, dialogs, timers and network
  callbacks are all guarded. An error stops only what the plugin was doing: a short message says what went
  wrong, and a card that cannot be drawn becomes a note while the rest of the page stays.
- Errors are written to `koreader/newsreader/error.log` with their full traceback, and **News Reader → Show
  the last error** shows them on the device.
- Signing in: the address and the session are kept only once the server accepts the password, so a typo
  in a new address no longer signs you out of the old one.
- If something in leaving an article fails, KOReader's own way back still works.
- `tools/check.sh`: luacheck, plus a check for this kind of mistake (luacheck does not catch it).

Tested in KOReader's Linux emulator (v2026.07.2, 1264 × 1680, 300 dpi) from a fresh install: signing in from
the menu (also over HTTPS, and with a wrong password or an unreachable address), every menu entry, all tabs,
an article and back. Errors were also forced in a card, a tap, the drawing of the page and the menu itself;
KOReader kept running each time.

## 0.1.0

First version of the News Reader as a KOReader plugin.

**Install:** unzip into `koreader/plugins/` (on a Boox: `/sdcard/koreader/plugins/`), so that you have
`plugins/newsreader.koplugin/`, restart KOReader, then sign in via the menu → **News Reader**.

- Home, Latest (with Edition and Local), Library and Sources with the web app's cards and lists, in pages
  for e-ink
- Articles fetched by the server, written to the device with their pictures and opened in KOReader's reader;
  back leads to the list where you left it
- Highlights both ways between KOReader and the server (and on to Zotero): new, colour, note, deleted
- Reading position, save, archive, tags, the long-press menus of the web app
- Offline: changes wait in a queue; articles opened before and the last Home stay readable

Tested in KOReader's Linux emulator (v2026.07.2) at the Leaf 2's resolution (1264 × 1680, 300 dpi) against
the News Reader's demo server. **Not yet tested on a real device.**
