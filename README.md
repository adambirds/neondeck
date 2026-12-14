# NeonDeck

A native macOS stream deck for OBS, in the CAGWA cyberpunk style. It talks to
OBS over obs-websocket v5 and sits on a spare monitor.

- **Scenes**: one tile per deck scene (names starting `CAGWA | `), with the
  live scene lit.
- **Coding view**: show one app's front window (VS Code, iTerm2, Edge or
  any app you add) or the full desktop in the Coding scene. Only that window
  goes on stream, so notifications and other windows stay private.
  **Auto-follow** switches the capture to whichever deck app you bring to
  the front. With several screens, apps' windows come from your **stream
  screen**, so windows on other screens stay off stream; right-click an app
  tile to **pin** any of its windows, on any screen.
- **Camera + avatar**: show the webcam, the PNGtuber **avatar** or neither
  in every scene at once (⌃⌥⌘C cycles). The avatar's mouth follows your
  voice, it shouts when you're loud, shows a muted badge, falls asleep on
  BRB, and pulls moods from the deck or hotkeys (happy, shocked, angry,
  smug), or happy by itself when someone follows. See [Avatar](#avatar).
- **Audio**: mute the mic and game audio (with live meters). Turn the webcam's background removal
  ([obs-backgroundremoval](https://github.com/royshil/obs-backgroundremoval)
  filter, named `Background Removal`) on or off; the tile only appears when
  the webcam has that filter.
- **Broadcast**: Go live, End stream and Record are press-and-hold. Go live
  checks everything first, then starts on Starting Soon. Panic cuts to BRB
  and mutes the mic. See [Going live](#going-live).
- **Warnings** for a struggling network, a mic left muted and a game
  capture that lost its picture (restarted for you). See
  [Warnings and the capture watchdog](#warnings-and-the-capture-watchdog).
- **Overlay text**: edit the topic, now building, now playing, next stream
  and ticker, then **Push live** (⌘↩). The overlays update without a refresh.
  **Reload overlays** refreshes every browser source in OBS.
- **Twitch**: edit the stream title, category and tags (and content
  labels), save **presets** to switch in one click or hotkey (optionally
  offered when OBS changes scene), see viewers, followers and goal progress,
  and drop markers, make clips, run ads, raid, shout out and post chat
  announcements. See [Twitch](#twitch).
- **Chat and alerts**: Twitch chat beside the deck with a sound for new
  messages, who's in chat, a Chat tab to read and reply, and follows, subs,
  bits and raids sent to the overlays' alerts page. See
  [Chat and alerts](#chat-and-alerts).
- **Global hotkeys** that work from any app. Change them in Settings (⌘,).

| Default hotkey | Action |
| --- | --- |
| ⌃⌥⌘1 – ⌃⌥⌘6 | Scenes, in deck order |
| ⌃⌥1 – ⌃⌥3 | VS Code, iTerm2, Edge (one per deck app) |
| ⌃⌥0 | Full desktop |
| ⌃⌥⌘M | Mute / unmute mic |
| ⌃⌥⌘P | Panic |
| ⌃⌥⌘F | Toggle auto-follow |
| ⌃⌥⌘B | Toggle background removal |
| ⌃⌥⌘K | Twitch stream marker |
| ⌃⌥⌘R | Instant replay |
| ⌃⌥⌘C | Camera → avatar → off |
| ⌃⌥⌘H / O / A / S | Avatar mood: happy / shocked / angry / smug |
| (unset) | Apply a Twitch preset (set one per preset in Settings) |

## Install

Download `NeonDeck-<version>.dmg` from the latest
[release](https://github.com/adambirds/neondeck/releases/latest), open it
and drag NeonDeck to Applications. Releases are signed and notarised by
Apple. NeonDeck then updates itself from GitHub releases: it checks every
few hours, and Settings → Updates has the controls and a **Check for
Updates…** button (also in the NeonDeck menu).

## Build and run

The app targets macOS 14 or later. To build from source, use Xcode 26 or
later (Swift 6.2 or later).

```bash
./scripts/build-app.sh            # builds dist/NeonDeck Dev.app
./scripts/build-app.sh --install  # installs it in /Applications instead
./scripts/build-app.sh --release  # builds dist/NeonDeck.app, as released
swift test                        # unit tests
swift run NeonDeck                # quick dev run (no app icon or Orbitron font)
```

Local builds are **NeonDeck Dev**: a separate app with a DEV icon, so it
sits alongside the released NeonDeck in Applications. It uses the same
settings, never updates itself, and opening either one quits the other, so
they don't fight over OBS, hotkeys and the overlay link. It keeps its own
Twitch sign-in, so sign in to Twitch once in each.

`build-app.sh` signs with your Developer ID or Apple Development
certificate when the Keychain has one, so macOS treats each rebuild as the
same app and remembers Keychain "Always Allow" and Screen Recording access.
Without one it signs ad-hoc, and macOS asks again after every rebuild. Set
`CODESIGN_IDENTITY` to pick a certificate, or `-` for ad-hoc.

## Releasing

Push a version tag:

```bash
git tag v1.2.0 && git push origin v1.2.0
```

`.github/workflows/release.yml` hands the tag to the shared
[macOS app release workflow](https://github.com/adb-software-solutions/github-actions-workflows).
It builds with `build-app.sh --release`, signs with Developer ID,
notarises, and publishes the release with a DMG (to install), a zip and
`appcast.xml` (for updates). Installed copies pick it up from
`releases/latest/download/appcast.xml`. The update-signing key's public
half is in `build-app.sh`; the private half, the Developer ID certificate
and the notary key stay in Infisical.

On the Mac it reads OBS's own WebSocket settings
(`~/Library/Application Support/obs-studio/plugin_config/obs-websocket/config.json`),
so there's nothing to configure. Turn that off in Settings > Connection to
enter a host, port and password instead; the password goes in the Keychain.

## How the Coding view works

Each deck app gets its own OBS `screen_capture` input in window mode, named
`Cap <app name>`. NeonDeck creates it the first time you pick the app,
places it inside the Coding overlay's screen frame (scaled to fit, just above
the full-desktop capture so the webcam stays on top), and shows one capture
at a time, showing the new one before hiding the old so the frame is never
empty.

Twice a second NeonDeck lists the deck apps' windows (via
`CGWindowListCopyWindowInfo`) and works out which one the shown app's
capture should point at, re-pointing it when that changes:

1. A **pinned** window, wherever it is. Right-click an app tile to pin one
   of its windows; the pin lasts until you unpin it or close the window.
2. Otherwise the app's front window on the **stream screen** (Settings →
   Apps). By default that is the screen OBS's full-desktop capture shows;
   pick another screen or "Any screen" there. Clicking between windows of
   the same app on that screen moves the stream with you.
3. Pressing an app's tile or hotkey when it has no window on the stream
   screen shows its front window elsewhere, with a notice. Auto-follow
   ignores apps with no window on the stream screen.

Window IDs, positions and sizes need no permission. Window titles in the
pin menu need Screen Recording permission (Settings → Apps → Allow…);
without it the menu lists each window's size and screen.

## Live overlay text

NeonDeck runs a WebSocket server on `127.0.0.1:4466` (loopback only, send
only). The CAGWA overlays' `common.js` connects to it and applies
`{"type":"overlay","data":{...}}` messages to their `data-cfg` text and the
ticker. Without NeonDeck running, the overlays fall back to `config.js`.

The same link carries chat (see [Chat and alerts](#chat-and-alerts)) and
the BRB scene's start time (`{"type":"away","data":{"since":...}}`), so
reloading the BRB overlay doesn't reset its "Away for" timer. **Reload
overlays** on the Overlay text tab refreshes every browser source in OBS.

## Avatar

The avatar is `avatar.html` in the overlays, an OBS browser source named
`Avatar` placed over the webcam in each scene. NeonDeck shows and hides it
(with the webcam and the neon camera background) and sends its state over
the overlay link as `{"type":"avatar","data":{...}}` whenever it changes.

Talking is worked out from the mic's **average** (RMS) loudness as OBS
meters it, after the mic's filters, so give the mic OBS's Noise
Suppression filter. Sound has to last about 90 ms before it counts, so key
clicks and knocks don't move the mouth, and the mouth stays open for
250 ms between syllables. Set the talk and shout levels in Settings →
Avatar, which has a live meter.


NeonDeck talks to the Twitch API as a **public client**, so it has no
secret and signs in with Twitch's device code flow:

1. Register an app at [dev.twitch.tv/console](https://dev.twitch.tv/console)
   with Client Type **Public** and OAuth redirect URL `http://localhost`.
2. Paste its Client ID in Settings → Twitch. It isn't a secret, but it's
   yours, so it's kept in the app's settings, not in this repo.
3. In the Twitch tab, **Sign in with Twitch**, open twitch.tv/activate and
   approve the code NeonDeck shows.

Tokens live in the Keychain (`NeonDeck.Twitch`). Twitch ends a public
client's sign-in after 30 days unused; NeonDeck refreshes it while running
and checks it hourly, as Twitch asks.

Scopes requested: `channel:manage:broadcast` (title, category, tags,
labels, markers), `clips:edit`, `channel:edit:commercial`,
`channel:manage:raids`, `moderator:manage:shoutouts`,
`moderator:manage:announcements`, `moderator:read:followers` and
`channel:read:goals`.

Goals are read-only in the Twitch API, so they're set up in the Twitch
dashboard and NeonDeck shows their progress. Viewers, followers and goals
refresh every 30 seconds. When the category changes, NeonDeck can copy it
into the overlays' "Now playing" (Settings → Twitch).

`TwitchKit` holds the API client and is shared, like `OBSKit`, so an iPad
build gets Twitch too.

## Twitch

Register an app at [dev.twitch.tv/console](https://dev.twitch.tv/console)
with Client Type **Public** and OAuth redirect URL `http://localhost`, paste
its Client ID into Settings → Twitch, then **Sign in with Twitch** and
approve the code on twitch.tv/activate. The Client ID stays in this Mac's
settings and the sign-in in its Keychain.

## Chat and alerts

Once signed in, NeonDeck connects to Twitch EventSub and gets:

- **Chat**, in a column beside the deck (hide it with the sidebar button in
  the header) and on the **Chat** tab, with emotes, name colours, badges and
  a box to reply. New messages play a sound (Settings → Twitch picks it, or
  turns it off). Your own messages stay quiet. If OBS captures your Mac's
  desktop audio, viewers hear the sound too.
- **Chat on stream**: the overlays' chat panels take chat from NeonDeck
  over the live link instead of their own anonymous connection to Twitch.
  NeonDeck keeps the last 40 messages and sends them to each page as it
  loads, so a scene that just came on (or a reloaded overlay) shows the
  conversation straight away. Deleted messages, timeouts and bans disappear
  from the overlays too. If NeonDeck isn't running or signed in, the
  overlays read chat from Twitch themselves.
- **Who's in chat**, refreshed every 30 seconds.
- **Alerts** for follows, subs, resubs, gifted subs, cheers and raids. They
  show in the chat feed and go to the overlays' `alerts.html` over the live
  link. The Chat tab has test buttons for each one. With the avatar showing,
  it also looks happy.

### Mod tools and highlights

Right-click a chat message to **highlight it on stream** (a card in the
lower left for 20 seconds, or until you hide it), shout the chatter out,
copy it, delete it, time them out (1 minute to 1 day) or ban them (asks
first).

### Hype train and goals

Hype trains and creator goals arrive live through EventSub. The deck shows
the hype train above chat, and the overlays get a hype banner
(`{"type":"hype"}`) and goal bars in the chat panels (`{"type":"goals"}`).

## Stream health and instant replay

The **Stream health** row on the deck shows upload bitrate with a
two-minute graph, dropped frames (network), congestion, render lag (OBS
couldn't draw frames in time), encoder lag, CPU and FPS. When something
looks wrong a **STREAM HEALTH** chip lights up in the header, yellow or red.

**Instant replay** (⌃⌥⌘R) saves OBS's replay buffer, plays it in the
`Instant Replay` scene (a `Replay` media source under `replay.html`'s
frame), then switches back when it finishes. Press it again to end early.
Only replays NeonDeck saved play: OBS's own Save Replay just saves the
file, and Panic or a scene switch cancels a replay that's still saving.
NeonDeck starts the replay buffer when the stream starts (or when it opens
mid-stream) and stops it after.
Turn the buffer on once in OBS: Settings → Output → Replay Buffer.

## Going live

Holding **Go live** first checks:

- the mic isn't muted,
- the game capture (`PS5 Capture`) has a picture, but only when the Twitch
  category is a game (not Just Chatting, Software and Game Development and
  other non-game categories),
- OBS's replay buffer is turned on (with **Run the replay buffer while
  live** set),
- you're signed in to Twitch with a title and category.

If everything passes, NeonDeck switches to Starting Soon and starts the
stream. Otherwise it lists what needs a look, with buttons to unmute or
restart the capture, and **Go live anyway**.

## Warnings and the capture watchdog

Problems that last show in a red strip at the top of the deck until they
clear, and as silent macOS notifications (Settings → OBS names → Warnings
turns each one off). Neither takes focus from the game or the app in front.
A full-desktop capture does show notifications on stream.

- **Network struggling**: 2% or more of frames dropped, or congestion
  averaging 40% or more, over the last 30 seconds. It suggests a bitrate
  about a quarter lower.
- **Mic muted**: muted for 30 seconds while live, except on Starting Soon,
  BRB, Ending and the replay scene.
- **Game capture has no picture**: when the game capture is in the live
  scene and OBS reports it as 0×0 (the capture card stopped sending frames)
  for about 6 seconds, NeonDeck restarts it by selecting its device again.
  After two restarts that don't help, it warns until the picture is back.
  A frozen or black picture isn't detected, only a missing one.

## Streams, credits and history

NeonDeck keeps a record of each stream: new followers, subs, gifted subs,
bits, raids, who chatted and how much, peak and average viewers, clips and
markers. It starts when OBS goes live (or Twitch reports the channel live)
and ends after Twitch has reported it offline twice in a row. It is saved
to `~/Library/Application Support/NeonDeck/Streams` as it goes, so
restarting NeonDeck mid-stream carries on with the same stream.

- The Ending scene's **rolling credits** come from it (`{"type":"credits"}`).
- When a stream ends, NeonDeck shows a **recap**, with a button to copy it
  for Discord.
- The **History** tab lists past streams with their recaps.

With the avatar showing, alerts set its mood (raids and big gifts or cheers
shock it, the rest make it happy), and the avatar page shouts and bursts.

Chat and alerts need more Twitch permissions than earlier versions asked
for. If you signed in before, NeonDeck asks you to sign in again.

## Layout

| Target | Platforms | What |
| --- | --- | --- |
| `OBSKit` | macOS, iOS | obs-websocket v5 client (auth, requests, events) |
| `TwitchKit` | macOS, iOS | Twitch device-code sign-in and Helix API calls |
| `DeckCore` | macOS, iOS | `DeckStore` and `TwitchStore` state and actions, settings, hotkey model |
| `DeckUI` | macOS, iOS | SwiftUI deck, overlay editor, Twitch tab and neon components |
| `MacSupport` | macOS | Window lookup, focus watching, Carbon hotkeys, overlay server, OBS config |
| `NeonDeck` | macOS | App, menus and Settings window |

### iPad later

Everything an iPad can do lives in the shared targets. An iPad has no access
to the Mac's windows, so `DeckStore.selectView` relays the switch through
OBS's `BroadcastCustomEvent` as `{"app":"neondeck/1", ...}` and the Mac app,
running alongside, carries it out. Overlay text edits are relayed the same
way. An iPad build needs a new app target that shows `DeckView` with a
manual connection (host, port and password) and a touch-sized layout.

## Fonts

Orbitron is bundled under the SIL Open Font License (`Resources/Fonts/OFL.txt`).

## Licence

NeonDeck is released under the [MIT License](LICENSE). The bundled Orbitron
font keeps its own SIL Open Font License.
