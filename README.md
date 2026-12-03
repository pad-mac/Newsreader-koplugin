# News Reader for KOReader

The e-ink version of the [News Reader](https://github.com/pad-mac/Newsreader) web app, as a KOReader plugin.
Home, Library, Latest and Sources look and work like the web app, and articles open in KOReader's own reader.
Highlights you make there go to the server, and on to Zotero.

<p>
<img src="docs/home.png" width="24%" alt="Home">
<img src="docs/latest.png" width="24%" alt="Latest">
<img src="docs/library.png" width="24%" alt="Library">
<img src="docs/reader.png" width="24%" alt="An article in KOReader's reader">
</p>

## Install

1. Download `newsreader.koplugin-vX.Y.Z.zip` from [Releases](../../releases).
2. Unzip it into KOReader's `plugins` folder, so that you have `koreader/plugins/newsreader.koplugin/`
   (on a Boox: `/sdcard/koreader/plugins/`).
3. Restart KOReader. In the file browser, open the menu → **News Reader** → **Sign in…** and enter the
   address of your News Reader and its password. Only the session is kept on the device, never the password.

To update, delete the old `newsreader.koplugin` folder, unzip the new one in its place and restart KOReader.
Your sign-in, settings and articles are kept (they live outside the plugin folder).

To get there faster, turn on **Open News Reader when KOReader starts** (in the same menu or under the gear on
Sources), or set a gesture to **News Reader** (Settings → Taps and gestures; the action is under *General*).

## What it does

- **Home**: the server's ranked feed with the web app's cards (lead, picture, text, bundles of one source,
  stories several sources tell, pieces from your library coming back up).
- **Latest**: everything, newest first, with the folder chips, and **Edition** and **Local** as modes, or as
  tabs of their own when the server is set up that way.
- **Library**: Saved, Highlighted and Archive, tags, search, History, and saving a link.
- **Sources**: the folders and feeds; a feed or a folder opens on its own. Add a source with **+**.
- **Long press** on a card or row opens the same menu as in the web app: save to the Library, show a source
  alone, how often it appears on Home, no paywall, the feed's own text; for Library articles: tags, archive,
  remove.
- **Reading**: the server fetches the full text. The plugin writes it to the device with its pictures, styled
  like the web reader (headline, date line, byline and source icon, captions, quotes). The body uses
  KOReader's own font and settings. **Back**, the file-browser button, or *News Reader → Back to the News
  Reader* in the reader's menu leads back to the list, where you left it. In the reader's menu you can also
  save, archive, edit tags and open the original page.
- **Highlights**, both ways: highlights, colour changes, notes and deletions made in KOReader go to the server,
  in the same text coordinates the web reader uses, so they show in the web app and reach Zotero at the right
  place. Highlights made in the web app or in Zotero appear in KOReader when the article opens, and ones
  removed there disappear. KOReader's default grey becomes yellow (Zotero's default); other colours map to
  the nearest Zotero colour.
- **Reading position**: how far you read goes to the server. An article opened for the first time on the
  device starts where you left it elsewhere.
- **Offline**: changes wait in a queue until the server is reachable again. An article opened before opens
  from the device, and Home shows the last feed it fetched.

## Made for e-ink

- **Pages instead of scrolling.** Swipe or use the page keys. Each page is one refresh, and every few pages a
  full refresh clears the ghosting (you can set how often).
- **No animations.** A tap answers with a short inversion of what you tapped.
- **No half-empty pages.** A card that doesn't fit at the end of a page uses its compact form (a lead card
  becomes a picture card, a picture card drops its preview lines). Bundles and stories continue on the next
  page like lists do.
- **Greys instead of colours.** The web app's colours become grey levels the panel shows well. Hairlines
  replace shadows, and lead pictures are 2:1 instead of 16:9.
- **Pictures load together.** The ones a page needs are fetched together in the background, followed by one
  refresh.

## Not in this version

The server's own settings (Zotero connection, logins, VPN), folder management, OPML import and the saved
page view stay in the web app. Reader themes and fonts are KOReader's.

## Requirements

- KOReader: tested with v2026.07.2; older versions are untested
- A News Reader server, 0.9 or newer, reachable from the e-reader

## If something goes wrong

The plugin catches its own errors: KOReader keeps running, a short message says what went wrong, and the
details go to `koreader/newsreader/error.log`. **News Reader → Show the last error** shows them on the device.
When reporting a problem, that file is what helps.

## Files on the device

- `koreader/settings/newsreader.lua`: server address, session and the plugin's settings
- `koreader/newsreader/`: articles with their pictures, the picture cache, the queue of changes waiting
  for the server, and `error.log`. **Remove articles not opened for 30 days** clears old ones; the server keeps everything.

Icons: [Phosphor](https://phosphoricons.com) (MIT), as in the web app.
