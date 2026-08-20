# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

```bash
# Build (Debug)
xcodebuild -project MYOW.xcodeproj -scheme MYOW -configuration Debug -destination 'platform=macOS' build

# Build + package a universal .dmg into build/
./scripts/build-dmg.sh
```

There is **no test target** — the Xcode template's test targets were removed. Do
not invent an `xcodebuild test` command; verify changes by running the app.

The project name is `MYOW` (target, scheme, `.xcodeproj`) but the product is
`Myow.app`. Bundle id `popsy.MYOW`. Deployment target macOS 14.0.

### Running and verifying

The built app path comes from the build settings:

```bash
xcodebuild -project MYOW.xcodeproj -scheme MYOW -configuration Debug -showBuildSettings \
  | awk -F' = ' '/ BUILT_PRODUCTS_DIR/{d=$2} / FULL_PRODUCT_NAME/{n=$2} END{print d"/"n}'
```

Launch the binary directly (`Myow.app/Contents/MacOS/Myow`) rather than `open`
when you want stdout/`NSLog` output in your own log file.

**The app replaces older running copies of itself on launch** (`replaceOlderInstances`),
so re-running never stacks two sets of desktop panels.

State that persists between runs, and that you may need to reset or back up while
testing — always restore a user's real layout afterwards:

```
~/Library/Application Support/MYOW/layout.json      # placements
~/Library/Application Support/MYOW/Widgets/*.json   # user-authored widgets
```

Deleting that directory triggers the first-run path (gallery opens, default
layout of clock + claude, example widget written).

### Capturing what the app draws

The desktop panel is a borderless transparent `NSPanel` below every window, so a
plain screenshot usually catches whatever is on top of it instead. Capture the
window itself by id:

```bash
screencapture -x -o -l <windowNumber> out.png
```

Get the id from `CGWindowListCopyWindowInfo` filtered to owner `Myow` (a small
`swift` script works). **A fully occluded panel captures blank** — macOS discards
its backing store, which is the occlusion gating working as intended, not a bug.
Expose part of the desktop before capturing.

## Architecture

Three `@MainActor` singletons hold the app together: `Scheduler.shared` (the only
timer), `Store.shared` (placements + live models), `Catalog` (available widget
kinds). `ARCHITECTURE.md` is the long-form explanation and is kept current —
read it before changing `Core/`.

**One process, one panel per screen.** `DesktopWindow` is an `NSPanel` at
`CGWindowLevelForKey(.desktopIconWindow) + 1` holding every widget on that screen
as native SwiftUI in a single render tree. Not one window per widget.

**One timer for the whole app.** `Core/Scheduler.swift` runs a single
`DispatchSourceTimer` whose interval is the GCD of every registered cadence,
aligned to wall-clock boundaries with 10% leeway. Cadences are quantized to a
ladder (`[1, 5, 15, 30, 60, 300, 900, 1800, 3600]`) so the GCD stays large.

**Kind vs placement.** A `WidgetKind` is a type (Clock, Picture); a `Placement`
is one instance on screen with its own model, size, text scale and options bag.
Placements persist to `layout.json`; `Store.reconcile()` clamps them into the
right display's `visibleFrame` at launch and on every display change.

### Rules that keep it cheap

These are load-bearing. Breaking one shows up as battery drain, not as a failing
build:

1. **Never create a `Timer` in a widget.** Declare a `refresh` cadence and let
   the scheduler own it; a private timer breaks coalescing for the entire app.
2. **Prefer push to poll.** Subscribe in `start()` (distributed notifications,
   IOKit run-loop sources, FSEvents, EventKit), call `run()` — never `tick()` —
   from the callback, and return `.never` from `refresh`. `run()` is where the
   global gate and the metrics live.
3. **Scope invalidation.** `@Observable` rebuilds a view when a property *that
   view's own body read* changes. Anything updating faster than the rest belongs
   in its own small `View` struct — see `Elapsed` in `NowPlayingWidget.swift`,
   which is the reason the 1 Hz music cadence is affordable.
4. **Keep the main thread free.** Filesystem, network, IOKit and AppleScript work
   goes in a detached task. `DiskWidget` is the cautionary example: its free-space
   query looks like a `statfs` but goes through CacheDelete.
5. **Writing an identical value to an `@Observable` property still invalidates.**
   Guard with an `assign()`-style helper when a tick can produce the same value.

### Non-obvious constraints

- **New files in `Widgets/`, `Core/`, `UI/` join the target automatically** —
  the project uses Xcode 16 synchronized folder groups. Never hand-edit
  `project.pbxproj` to add a source file.
- **`collectionBehavior` must stay `.transient`, not `.stationary`.** Stationary
  means "unaffected by Exposé", which leaves widgets floating over Mission
  Control. `.transient` then requires `hidesOnDeactivate = false`.
- **`ClickThroughView.hitTest` returns nil** except over kinds marked
  `interactive`, which is what lets a widget's buttons work without edit mode
  while the wallpaper stays clickable. Hit rects are bottom-left AppKit
  coordinates converted from top-left placement coordinates; the content view is
  deliberately **not** flipped.
- **App Sandbox is off** (`ENABLE_APP_SANDBOX = NO`) — required to read
  `~/.claude`, run shell widgets and draw at desktop level. This rules out the
  Mac App Store; distribution is a notarized DMG.
- **`build-dmg.sh` forces `ARCHS="arm64 x86_64"` and fails if the result is not
  universal.** Xcode otherwise builds only the host architecture, which silently
  produces a DMG that Intel Macs cannot open.
- Signing: only a *Developer ID Application* certificate can be notarized. The
  script deliberately ignores an "Apple Development" certificate and falls back
  to an ad-hoc signature.

### Adding a widget

Built-in: one self-contained file in `Widgets/` (model subclassing `WidgetModel`,
a view, and a `WidgetKind.of(...)` registration), then add the kind to
`Catalog.builtin`. That's the only shared line. For an options sheet, also
conform the model to `Configurable`, add the id to `Catalog.configurable`, and
add a case to the `switch` in `UI/WidgetOptions.swift`.

User-facing: widgets can also be plain JSON in
`~/Library/Application Support/MYOW/Widgets/`, rendered natively by
`CustomWidgetView`. The schema is documented in `ARCHITECTURE.md`; `shell`
sources run arbitrary commands and HTTP headers are stored in plaintext, so treat
third-party widget files as untrusted.

## Measuring performance claims

`README.md` and `ARCHITECTURE.md` publish measured CPU and memory figures. If you
change anything in `Core/` or a widget's cadence, re-measure rather than adjusting
the prose — process CPU time over a 60-second window (`ps -o time=`), RSS via
`ps -o rss=`, hotspots via `sample <pid>`. State the layout and conditions
alongside any number you write down.
