# How Myow works

Myow puts native widgets on the macOS desktop. This document explains the whole
thing — the shape of the app, why each piece is built the way it is, and what you
need to know to add a widget of your own.

Roughly 6,500 lines of Swift, no dependencies, no webviews, no subprocesses.

---

## 1. The shape of it

Most desktop-widget apps give every widget its own window, its own timer, and
often its own webview. Myow gives them none of those.

```
                      ┌─────────────────────────────────┐
                      │   one process (Myow.app)        │
                      │                                 │
   menu bar item ─────┤   Scheduler   ← one timer       │
   gallery window ────┤   Store       ← one layout file │
                      │   Catalog     ← widget kinds    │
                      └────────────┬────────────────────┘
                                   │
              ┌────────────────────┼────────────────────┐
              │                    │                    │
     ┌────────▼────────┐  ┌────────▼────────┐  ┌────────▼────────┐
     │ DesktopWindow   │  │ DesktopWindow   │  │  (one per       │
     │ screen 0        │  │ screen 1        │  │   display)      │
     │                 │  │                 │  └─────────────────┘
     │  ┌───┐ ┌───┐    │  │  ┌───┐          │
     │  │ W │ │ W │    │  │  │ W │          │   W = WidgetHost,
     │  └───┘ └───┘    │  │  └───┘          │       a SwiftUI view
     └─────────────────┘  └─────────────────┘
```

One transparent panel per screen holds every widget on that screen as native
SwiftUI. That means one window-server surface and one render tree per display, so
ten widgets cost about what one costs. It also gives a single clean occlusion
signal per screen to gate all the work on.

Three globals hold the app together, all `@MainActor` singletons:

| | |
|---|---|
| `Scheduler.shared` | the only timer in the app |
| `Store.shared` | what is placed where, and the live model for each |
| `Catalog` | every widget *kind* available to add |

---

## 2. Source map

```
MYOW/
├── MYOWApp.swift            App entry, menu bar item, AppDelegate, gallery window
├── Core/
│   ├── Scheduler.swift      The single heartbeat. Read this one first.
│   ├── Store.swift          Placements, persistence, multi-display reconciliation
│   ├── Widget.swift         WidgetModel, WidgetKind, Catalog, Metrics
│   ├── DesktopWindow.swift  The desktop panel, click-through, edit mode
│   ├── Theme.swift          Text contrast, card solidity, corner radius
│   └── FolderWatcher.swift  FSEvents wrapper, used by Picture and Claude
├── UI/
│   ├── GalleryWindow.swift  The app window: gallery, my widgets, on desktop, settings
│   ├── WidgetBuilder.swift  Visual editor for JSON widgets, with live preview
│   ├── WidgetOptions.swift  Per-placement options sheet
│   ├── WidgetChrome.swift   The card: material, rim, shadow
│   └── Welcome.swift        The three first-run screens
└── Widgets/                 One file per built-in widget kind
```

`Widgets/` files are self-contained: a model, a view, and a `WidgetKind`
registration. Nothing else in the app knows what a Clock is. Twenty-four of them
ship in the box.

---

## 3. The life of a widget

```mermaid
sequenceDiagram
    participant U as User
    participant S as Store
    participant M as WidgetModel
    participant K as Scheduler
    U->>S: Add from gallery
    S->>S: append Placement, save layout.json
    S->>M: kind.make()
    S->>M: configure(placement)   (if Configurable)
    S->>K: add(model)
    K->>M: start()                subscribe to push sources
    K->>K: recompute timer
    K->>M: run() → tick()         paint immediately
    loop on this widget's cadence, while the desktop is visible
        K->>M: run() → tick()
    end
    U->>S: Remove
    S->>K: remove(model)
    K->>M: stop()                 unsubscribe
```

A **kind** is a type of widget (Clock, Picture…). A **placement** is one instance
of a kind sitting at a position on a screen. You can place the same kind many
times; each placement gets its own model instance and its own options.

### `WidgetModel`

Every widget's data is a subclass of `WidgetModel`, and there are only four
members that matter:

```swift
@Observable @MainActor
final class ClockModel: WidgetModel {
    var now = Date()

    override var refresh: Refresh { .seconds(60) }   // how often to wake me
    override func start() { }                        // subscribe to push sources
    override func tick() async { now = Date() }      // do the work
    override func stop()  { }                        // unsubscribe
}
```

`refresh` is `.never` or `.seconds(n)`. **`.never` is the good one** — it means
the widget subscribes to something in `start()` and costs nothing until the
system tells it something happened. Battery, Now Playing and Calendar are all
`.never` most of the time.

`run()` on the base class wraps `tick()`: it enforces the global gate, and it
records how long the tick took for the Settings → Performance table. Push sources
call `run()` too, not `tick()` directly, so a file-watching widget also stops
working while the desktop is covered.

---

## 4. The scheduler

`Core/Scheduler.swift` is the file that decides whether Myow costs 0.1 % CPU or
3 %. Five rules:

### One timer, never one per widget

A single `DispatchSourceTimer`. Its interval is the GCD of every registered
widget's cadence.

### Ticks land on wall-clock boundaries

The first fire is scheduled at the next clean multiple of the interval, not at
"now + interval". So every 60-second widget updates on the same minute boundary
and shares one wakeup, instead of scattering N wakeups randomly across the
minute.

### Generous leeway

The timer carries 10 % leeway, which lets macOS coalesce our wakeup with other
system work instead of powering the CPU up just for us. This is a large part of
why the app is cheap on battery.

### Cadences snap to a ladder

```swift
private static let ladder = [1, 5, 15, 30, 60, 300, 900, 1800, 3600]
```

Without it, one 3-second widget beside one 5-second widget gives a GCD of 1, and
the timer fires 60 times a minute to serve two widgets. Snapped, both land on 5 s
and it fires 12 times.

### Each widget tracks when it is next owed a refresh

```swift
private struct Entry {
    let model: WidgetModel
    let period: Int
    var due: Double        // wall-clock seconds since the epoch
}
```

This replaced a `now % period == 0` test, which was subtly broken: with 10 %
leeway a 60-second widget can fire up to six seconds past the minute, the modulo
then fails, and the widget is skipped **for that whole minute**. Comparing
against a per-widget deadline with a quarter-period of slack can neither skip a
cycle nor fire twice in one.

It also makes waking up cheap. Uncovering the desktop calls
`fire(catchUp: true)`, which refreshes only what is genuinely stale. Before, every
reveal refreshed *everything* — so moving a window off the desktop sent Weather
and GitHub back to the network, dozens of times an hour.

### Gating

```swift
var gated: Bool { !visible || locked || asleep }
```

- **`visible`** — set by each `DesktopWindow` from its own `occlusionState`.
  Tracked as a *set of visible windows*, not one boolean: with one shared flag, a
  covered laptop screen would switch off the widgets on a second monitor in plain
  sight, depending on which notification arrived last.
- **`locked`** — `com.apple.screenIsLocked` / `Unlocked` distributed notifications.
- **`asleep`** — `NSWorkspace` sleep and screen-sleep notifications.

When gated, the timer is cancelled outright — not slowed, cancelled. The desktop
spends most of a working day behind other windows, so this is the single biggest
power win in the app: the same layout that costs 0.68 % in view measures **0.00 %**
behind a full-screen app.

**Low Power Mode** multiplies every cadence by 4 rather than stopping, so widgets
stay correct but stop costing much.

---

## 5. The desktop panel

`Core/DesktopWindow.swift`. An `NSPanel` per screen, pinned just above the
wallpaper:

```swift
level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone]
hidesOnDeactivate = false
```

Two of those lines are less obvious than they look:

- **`.transient`, not `.stationary`.** "Stationary" means *unaffected by Exposé*,
  which left the widgets floating on top of Mission Control while the desktop and
  Apple's own widgets slid away. Transient windows are hidden by Exposé — which
  is the behaviour to match.
- **`hidesOnDeactivate = false`** is then required, or a transient panel vanishes
  whenever Myow isn't the active app.

### Clicks pass through — except where they shouldn't

`ClickThroughView.hitTest` returns `nil` everywhere, so clicks land on the
desktop behind, *except* over widgets that actually have controls:

```swift
override func hitTest(_ point: NSPoint) -> NSView? {
    if Store.shared.editing { return super.hitTest(point) }
    guard !liveRects.isEmpty else { return nil }
    ...
}
```

`liveRects` holds the frames of placed widgets whose kind is marked
`interactive`. That is what lets Now Playing's play button work without turning
on edit mode, while the wallpaper stays clickable everywhere else. When no
interactive widget is on a screen, the whole panel sets `ignoresMouseEvents` and
is completely transparent to the mouse.

Note the rects are stored in AppKit's bottom-left coordinates, converted from the
top-left placement coordinates by the window. The view is deliberately *not*
flipped — overriding `isFlipped` on a window's content view changes the geometry
the hosting view lays out in.

---

## 6. Layout and persistence

One `Placement` per widget on screen, in `~/Library/Application Support/MYOW/layout.json`:

```swift
struct Placement: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: String              // which WidgetKind
    var x, y: Double              // top-left, in screen coordinates
    var screen: Int               // index into NSScreen.screens
    var display: String?          // stable hardware ID of that screen
    var opacity: Double = 1
    var width, height: Double?    // nil = the kind's designed size
    var scale: Double?            // text scale, nil = 100 %
    var options: [String: String] = [:]
}
```

`options` is the per-instance settings bag — the picture's file path, the
weather's coordinates, the note's text. Widgets read it by conforming to
`Configurable`, which gets called whenever the placement changes, so options
apply live rather than at the next relaunch.

### Several displays

`screen` is an index, and indexes shuffle when you plug or unplug a monitor —
so `display` records the *hardware* ID as well. `Store.reconcile()` runs at launch
and on every `didChangeScreenParameters`, and it:

1. sends each widget to the display it actually belongs to, falling back to its
   old index, then to the main screen;
2. clamps it inside that screen's `visibleFrame`, so nothing ends up under the
   menu bar, behind the Dock, or off the edge of a smaller panel where you could
   never drag it back.

---

## 7. Drawing a widget

`UI/WidgetChrome.swift` puts the card behind a widget: a material, a gradient
rim, and a double shadow. A kind marked `bare` skips all of it and draws edge to
edge — a picture should *be* the widget, not sit inside one.

### Resize vs. text scale

These are two different things, and the distinction is the point:

- **Resizing** changes the frame the widget lays out in, so its contents reflow.
  Nothing is scaled.
- **Text scale** makes the contents themselves bigger while the frame stays put.

```swift
kind.view(model)
    .frame(width: liveSize.width / scale, height: liveSize.height / scale)
    .scaleEffect(scale, anchor: .topLeading)
    .frame(width: liveSize.width, height: liveSize.height, alignment: .topLeading)
```

The widget is laid out in a frame *divided* by the scale, then drawn back up to
full size. At 130 % the contents get a smaller box, reflow into it, and every
glyph lands 30 % bigger — it is a layout operation, not a zoom of a finished
image.

### Text colours

`Theme` exists because SwiftUI's `.secondary` and `.tertiary` are tuned for
opaque app windows. Over a translucent card on a bright wallpaper they wash out
to an unreadable grey. `Theme.secondary` and `Theme.tertiary` are explicit
opacities on the primary label colour instead — still adaptive to light and dark,
but legible, and adjustable in Settings when a wallpaper fights them.

---

## 8. Edit mode

`Store.shared.editing` flips the desktop panels from click-through to
interactive. While it is on:

- a banner explains the mode and offers a way out;
- every widget gets an outline, its name, and a small toolbar — options, reset
  size and scale, remove;
- dragging moves, and the corner handle resizes;
- a live readout shows the position or size you are dragging to;
- positions snap to other widgets' edges, then to an 8 pt grid. Hold **⌘** to
  place freely.

Controls are shown on *every* widget rather than revealed on hover. Hidden-until-
hovered is tidier, but it means the one thing edit mode exists for is invisible
until you happen to point at the right pixel.

---

## 9. Writing a widget

### Path A — JSON, no Swift, no rebuild

Drop a `.json` file into `~/Library/Application Support/MYOW/Widgets/`, or use
**My Widgets → New Widget** for a form with a live preview. The data layer is
open; the render layer stays native, which is what keeps custom widgets as cheap
as the built-in ones.

```json
{
  "id": "github-stars",
  "name": "GitHub Stars",
  "icon": "star",
  "width": 200,
  "height": 100,
  "refresh": 900,
  "align": "center",
  "source": {
    "type": "http",
    "url": "https://api.github.com/repos/owner/repo",
    "path": "stargazers_count"
  },
  "view": [
    { "text": "STARS", "size": 10, "color": "secondary" },
    { "text": "{{value}}", "size": 30, "weight": "bold" },
    { "gauge": 0, "max": 1000, "color": "accent" }
  ]
}
```

**Widget fields**

| Field | Meaning |
|---|---|
| `id` | unique; also the filename |
| `name`, `detail`, `icon` | gallery entry (`icon` is an SF Symbol name) |
| `width`, `height` | designed size in points |
| `refresh` | seconds between updates; `0` means never |
| `align` | `leading` (default), `center`, `trailing` |
| `spacing` | gap between rows, default 4 |
| `bare` | `true` draws with no card behind it |
| `source` | where the data comes from; omit for a static widget |
| `view` | the rows to draw |

**Sources**

| `type` | Fields | Notes |
|---|---|---|
| `http` | `url`, `path`, `headers` | `path` is a dot path into the JSON: `current.temperature_2m`, `items.0.name`. `headers` is where an API token goes |
| `shell` | `command` | Runs via `/bin/zsh -lc`, stdout is the value |

**View nodes** — each entry is one row, and exactly one field decides what it is:

| Node | Extra fields |
|---|---|
| `text` | `{{value}}` is replaced by the fetched value |
| `symbol` | an SF Symbol name |
| `gauge` | a fixed level 0–1, **or** give it `max` and the bar fills from the fetched value |
| `divider` | — |
| `spacer` | — |

Text and symbols also take `size`, `weight: "bold"`, `opacity`, and a named
`color` (`primary`, `secondary`, `accent`, `red`, `orange`, `yellow`, `green`,
`blue`, `purple`, `pink`, `white`).

> **Security.** `shell` widgets run arbitrary commands as you, and `headers`
> stores tokens in plain text. Read any widget JSON before installing it. A
> capability manifest with install-time prompts is the intended next step before
> Myow hosts a public registry.

### Path B — Swift, as a built-in

One file in `Widgets/`, and nothing else in the app has to change. The project
uses Xcode 16 synchronized folder groups, so a new file in `Widgets/` joins the
target automatically — no `.pbxproj` edit.

```swift
import SwiftUI

@Observable @MainActor
final class UptimeModel: WidgetModel {
    var text = "—"
    override var refresh: Refresh { .seconds(60) }
    override func tick() async {
        text = ProcessInfo.processInfo.systemUptime.formatted()
    }
}

enum UptimeWidget {
    static let kind = WidgetKind.of(
        "uptime", "Uptime", icon: "clock.arrow.circlepath",
        detail: "How long this Mac has been up.",
        size: CGSize(width: 190, height: 90),
        model: { UptimeModel() }
    ) { model in
        Text(model.text).font(.system(size: 18, weight: .semibold))
    }
}
```

Then add `UptimeWidget.kind` to `Catalog.builtin` in `Core/Widget.swift`. That is
the only shared line you touch.

`WidgetKind.of` also takes:

- `interactive: true` if it has buttons — the panel then accepts clicks over it;
- `bare: true` to draw with no card.

To give it an options sheet, conform the model to `Configurable` (it then gets
`configure(placement)` on every change), add the id to `Catalog.configurable`,
and add a case to the `switch` in `UI/WidgetOptions.swift` with the controls.
Options are written into `placement.options`, so they persist and apply live.

---

## 10. Rules for contributors

The whole point of the project is that widgets stay cheap. Four rules keep it
that way:

1. **Never create a timer.** Declare a `refresh` cadence and let the scheduler
   own it. A `Timer` inside a widget breaks coalescing for the entire app.
2. **Prefer push to poll.** If the system will tell you when something changed —
   a distributed notification, an IOKit run-loop source, FSEvents, EventKit —
   subscribe in `start()`, call `run()` from the callback, and return `.never`
   from `refresh`.
3. **Scope invalidation to what actually changes.** `@Observable` rebuilds a view
   when a property *that view's own body read* changes. Put the part that updates
   often in its own small `View` struct. Now Playing was one body, so the elapsed
   second rebuilt the artwork, the titles and the transport buttons sixty times a
   minute. Splitting the ticking clock into its own `Elapsed` view took the same
   measurement — 14 widgets, music playing — from **2.38 % to 1.47 %** CPU.
4. **Keep the main thread free.** Anything that touches the filesystem, the
   network, IOKit or AppleScript belongs in a detached task. The Disk widget's
   free-space query looks like a `statfs` but goes through CacheDelete and
   validates the APFS volume — tens of milliseconds — so it runs detached and only
   the two numbers come back.

Two more, less obvious:

- **Writing an identical value to an `@Observable` property still invalidates
  the view.** Guard with an `assign()`-style helper when a tick may produce the
  same value it produced last time.
- **Don't throw away good state to re-fetch it.** Now Playing keyed its artwork
  by track precisely because clearing and re-reading it every 30 seconds was a
  visible flicker.

---

## 11. How the numbers are measured

Everything in the README's table is measured on this machine, not estimated:

- **CPU** — process CPU time before and after a 60-second window (`ps -o time=`),
  divided by wall time. Long enough that startup and one-off fetches don't
  distort it.
- **Memory** — RSS after the layout has settled, for three layouts: empty
  (71 MB), 14 copies of one kind (91 MB), and 14 different kinds (196 MB). The gap
  between the last two is the honest part — an extra copy of a kind you already
  use costs ~1.5 MB, but each new *kind* pulls in the frameworks it needs.
- **Hotspots** — `sample <pid>`, read as a call graph. That is how the Disk
  widget's CacheDelete round trip was found; it is not visible from the source.

Settings → Performance shows live per-widget tick counts and average time. That
column is *elapsed* time, not CPU: a widget that fetches from the network spends
nearly all of it waiting for a reply.

---

## 12. Building and releasing

```bash
./scripts/build-dmg.sh
```

Produces `build/Myow.dmg`, a drag-to-install disk image. The script detects what
signing identity you have and behaves accordingly:

- **Developer ID Application** — signs, then prints the notarization commands.
- **Apple Development only** — ignored on purpose. That certificate signs apps for
  your own machines and cannot be notarized.
- **Neither** — ad-hoc signature, still a working `.dmg`.

macOS only opens a downloaded app without complaint if it is signed with a
Developer ID certificate *and* notarized, which requires the paid Apple Developer
Program. Without that, whoever installs it has to right-click the app once and
choose **Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/Myow.app
```

Say so plainly in the release notes for an unsigned build, or people will assume
it's broken.

### Why there's no App Store build

Myow disables App Sandbox — it has to, to read `~/.claude`, run shell widgets, and
draw at the desktop window level. That rules out the Mac App Store. A notarized
DMG and a Homebrew Cask are the distribution path.
