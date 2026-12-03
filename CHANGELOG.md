# Changelog

To release a version: set it in `newsreader.koplugin/_meta.lua`, add its section here and commit; then on
GitHub, Actions → Release → Run workflow (or push a tag `vX.Y.Z`). The workflow builds
`newsreader.koplugin-vX.Y.Z.zip` and publishes the release.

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
