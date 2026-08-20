<div align="center">

<img src="docs/icon.png" width="120" alt="Myow icon">

# Myow

**Make Your Own Widget** — native widgets for your macOS desktop, that don't eat your battery.

[Install](#install) · [Getting started](#getting-started) · [Widgets](#the-widgets) · [Make your own](#make-your-own-widget) · [Why it's fast](#why-its-fast)

<img src="docs/screenshot.png" width="820" alt="Myow widgets on the desktop">

</div>

---

## What it is

Myow puts widgets on your desktop — the wallpaper layer, under every window, the
same place Apple's own desktop widgets live. Music, weather, calendar, battery,
your Claude Code usage, a photo, a countdown, a timer you can actually click.
Twenty-four to choose from, and you can build your own without writing any Swift.

It behaves like part of the system: clicks pass through to the desktop, widgets
disappear in Mission Control instead of floating over it, and they remember which
display they belong to.

And it is built to be cheap. Every widget in the app shares **one timer**, and
when your desktop is hidden — which is most of the working day — nothing runs at
all, measurably: **0.00 %** behind a full-screen app. A typical six-widget desktop
in plain view, with music playing, costs **0.68 % of one CPU core**.

**Requires macOS 14 (Sonoma) or later.** Apple Silicon and Intel.

---

## Install

### Download

1. Grab **`Myow.dmg`** from the [latest release](../../releases/latest).
2. Open it and drag **Myow** into your Applications folder.
3. **First launch: right-click Myow and choose _Open_**, then confirm.

That third step matters. Myow isn't notarized by Apple yet — that requires a paid
developer account — so a normal double-click gives you *"Myow cannot be opened
because the developer cannot be verified."* Right-click → Open tells macOS you
trust it, once. After that it opens normally.

If you'd rather do it from the terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Myow.app
```

### Or build it yourself

No dependencies, nothing to install first.

```bash
git clone https://github.com/popsyred/Myow.git
cd Myow
./scripts/build-dmg.sh
```

That produces `build/Myow.dmg`. You can also just open `MYOW.xcodeproj` in Xcode
and hit Run.

---

## Getting started

Open Myow and you get one window with four pages.

### 1. Gallery — pick a widget

Every widget kind, with its size and what it does. Hit **Add** and it appears on
your desktop straight away. Add the same one twice if you want — a clock for two
time zones, three different photos.

### 2. On Desktop — tune what you placed

One row per widget:

- **exact width and height**, if dragging isn't precise enough;
- a **text scale** from 75 % to 175 %. This is separate from the size: resizing a
  widget reflows its contents, the text scale makes the contents themselves
  bigger while the frame stays put;
- a **⚙︎ options** button for widgets that have settings — which photo, which
  city, which date;
- a **display picker**, if you have more than one screen.

The same page has **Hide all widgets** and your **saved layouts** — see Settings
below.

### 3. Arranging widgets on the desktop

Flip on **Edit Widgets** (top right of the window, or the menu bar icon). A
banner appears on the desktop explaining the mode, and every widget picks up:

- an outline and its name;
- a small toolbar — options, reset size, remove;
- a corner handle to resize.

Drag a widget to move it. Widgets snap to each other's edges and to an 8 pt grid
so things line up without fiddling — **hold ⌘ to place freely**. A live readout
shows the exact position or size while you drag. Hit **Done** when you're happy.

### 4. Settings

Launch at login, and three sliders for how widgets look: text contrast for when a
bright wallpaper washes out small grey labels, card solidity to let more
wallpaper through, and corner rounding. Plus a plain-language readout of whether
Myow is doing anything at all right now.

**Saved layouts** live on the On Desktop page: keep the arrangement you have out
now and switch back to it later, which is handy when a docked desk and a laptop
desk want different things. The menu bar also has **Hide Widgets**, for screen
sharing or when you just want the desktop back — hidden widgets stop running
entirely.

### Closing the window doesn't quit

Myow stays in the menu bar and your widgets stay on the desktop. Reopen it from
the menu bar icon or the Dock. The very first launch walks you through what
desktop widgets are in three screens; after that it starts quietly in the menu
bar rather than throwing a window at you every morning.

---

## Permissions macOS will ask for

Myow asks for nothing up front. Permissions are requested by the widget that
needs them, the first time you place it — and everything else keeps working if
you say no.

| Widget | What macOS asks | Why |
|---|---|---|
| Now Playing | **Automation** → Spotify / Music | to read the current track and its artwork |
| Calendar, Next Meeting | **Calendars** | to show what's coming up |
| Reminders | **Reminders** | to list what's still open |
| Picture | **Files and Folders** | only if you pick an image in Desktop, Documents or Downloads |

Nothing else asks for anything. Sun & Moon computes everything locally, Git Repo
reads a folder you pick yourself, and Quick Launch only opens what you told it to.

If you accidentally denied one, they're all in **System Settings → Privacy &
Security**, under Automation, Calendars, Reminders, and Files and Folders.

---

## The widgets

**Time**

| Widget | What it shows | How it updates |
|---|---|---|
| **Clock** | Time and date | every minute |
| **World Clock** | The time in another city | every minute |
| **Calendar** | Your next few events | when your calendar changes |
| **Next Meeting** | The next thing, and how long you have | every minute |
| **Reminders** | Open reminders, overdue ones in red | when your reminders change |
| **Countdown** | Days until a date you choose | pure arithmetic |
| **Timer** | A countdown you start from the desktop | live while running, nothing when stopped |

**Productivity**

| Widget | What it shows | How it updates |
|---|---|---|
| **Quick Launch** | One-click shortcuts to sites, apps or folders | never — it just sits there |
| **Day Progress** | How much of your working day is left | every 5 min |
| **Habit** | Tick off a daily habit, keep the streak | only when you tick it |

**Media**

| Widget | What it shows | How it updates |
|---|---|---|
| **Now Playing** | Track, artwork, play/skip, progress bar | pushed by Spotify or Music; counts seconds while playing |
| **Picture** | One photo, or a slideshow from a folder | never, or on your interval |

**Your Mac**

| Widget | What it shows | How it updates |
|---|---|---|
| **System** | CPU and memory, read straight from the kernel | every 5 s |
| **Battery** | Charge and time remaining | only when the power state changes |
| **Accessories** | Battery of your wireless mouse, keyboard, trackpad | every 15 min |
| **Disk** | Free space on the startup disk | every 15 min |
| **Network** | Live upload and download speed | every 5 s |

**Info**

| Widget | What it shows | How it updates |
|---|---|---|
| **Weather** | Current conditions, no API key needed | every 15 min |
| **Sun & Moon** | Sunrise, sunset, moon phase — computed locally | every 15 min |
| **Headlines** | The latest items from any RSS or Atom feed | every 15 min |
| **GitHub** | A profile's repos, followers and stars | every 15 min |
| **Git Repo** | Branch and uncommitted changes, watched not polled | when the files change |
| **Claude Session** | Tokens, cost and session countdown from Claude Code | watches `~/.claude` for changes |
| **Note** | A sticky note you type into | — |

The Picture widget takes the **shape of your image** rather than cropping it into
a box, and draws with no card behind it — the photo is the widget.

---

## Several displays

Each widget remembers the **display** it belongs to by hardware ID, not by
position in a list — so unplugging a monitor doesn't renumber your layout and
scatter it. If a display goes away, its widgets move to the main screen instead
of vanishing, and anything left off the edge of a smaller screen is pulled back
into view. Nothing ever hides under the menu bar or behind the Dock.

---

## Make your own widget

**My Widgets → New Widget** opens a builder with a live preview. No Swift, no
rebuild, no restart. You give it:

- a name, icon and size;
- where the data comes from — a **web address** (with a dot path into the JSON,
  and headers if the API needs a token) or a **shell command**;
- how often to refresh;
- the rows to draw: text, icons, bars, dividers, spacers — each with its own
  size, weight, colour and opacity. Bars can fill from the fetched value.

There's a **Test now** button so you can see the real value before you save.

Widgets are plain `.json` files in `~/Library/Application Support/MYOW/Widgets/`,
so sharing one means sending someone a file. An example is written there on first
launch.

```json
{
  "id": "github-stars",
  "name": "GitHub Stars",
  "icon": "star",
  "width": 200, "height": 100,
  "refresh": 900,
  "source": {
    "type": "http",
    "url": "https://api.github.com/repos/owner/repo",
    "path": "stargazers_count"
  },
  "view": [
    { "text": "STARS", "size": 10, "color": "secondary" },
    { "text": "{{value}}", "size": 30, "weight": "bold" }
  ]
}
```

Full field reference in [ARCHITECTURE.md](ARCHITECTURE.md#9-writing-a-widget).

> **A word on trust.** Shell widgets run commands as you, and API headers are
> stored in plain text in that JSON file. Read any widget file before you install
> one someone sent you.

---

## Why it's fast

Most desktop-widget apps give each widget its own webview and its own timer. Myow
does neither.

**Measured on an M-series MacBook Air, each figure averaged over a 60-second
window:**

| | |
|---|---|
| CPU, 6 widgets, music playing, desktop in view | **0.68 %** of one core |
| CPU, 14 widgets placed, music playing | 1.47 % |
| CPU, 14 widgets placed, music paused | 0.62 % |
| CPU, desktop behind a full-screen app | **0.00 %** — nothing ticks at all |
| Memory, app alone | 71 MB |
| Memory, 14 widgets of the same kind | 91 MB |
| Memory, 14 widgets of 14 different kinds | 196 MB |

The gap between those last two rows is the honest part: another copy of a kind
you already use costs about 1.5 MB, but each new *kind* pulls in the system
frameworks it needs — EventKit for Calendar, Image I/O for Picture. Kinds you
never place are never loaded.

- **One process, one render tree.** One transparent panel per screen holds every
  widget as native SwiftUI — no webview, no subprocess, no timer per widget.
- **One coalescing timer.** Every cadence is aligned to wall-clock boundaries, so
  all 60-second widgets share a single wakeup. It carries 10 % leeway so macOS can
  batch our wakeup with other system work.
- **Suspended when hidden.** Desktop covered, screen locked or Mac asleep —
  nothing ticks at all. Tracked per display, so a covered laptop screen can't
  switch off the widgets on a monitor in plain sight.
- **Push over poll.** Now Playing, Battery and Calendar subscribe to system
  notifications and idle at zero cost. Pausing your music doesn't slow the timer
  down, it cancels it.
- **Low Power Mode** stretches every cadence by 4× rather than stopping.

Those numbers are measured on the machine, not estimated — the method is written
down in [ARCHITECTURE.md](ARCHITECTURE.md#11-how-the-numbers-are-measured), along
with how the whole thing actually works.

---

## Troubleshooting

**"Myow cannot be opened because the developer cannot be verified."**
Expected on first launch — right-click the app and choose *Open*. See
[Install](#install).

**Now Playing says "Nothing playing" while music is playing.**
Myow needs Automation permission for Spotify or Music. System Settings → Privacy
& Security → Automation → Myow.

**Reminders or Next Meeting says it needs access.**
Grant it in System Settings → Privacy & Security → Reminders (or Calendars) →
Myow. Every other widget carries on working whether you allow it or not.

**The Picture widget can't read my image.**
Images in Desktop, Documents or Downloads are protected by macOS. Pick the file
again with **Choose…** and accept the prompt, or allow Myow in Privacy & Security
→ Files and Folders.

**I closed the window and can't get it back.**
Myow doesn't quit when you close it. Click the menu bar icon → *Open Myow*, or
click its Dock icon.

**My widgets moved after I unplugged a monitor.**
They were pulled back onto a screen that exists. Positions off the edge of a
smaller display would otherwise be unreachable.

---

## Contributing

Widgets stay cheap because of a handful of rules — never create a timer, prefer
push to poll, scope invalidation to what changes, keep the main thread free. They
are spelled out with the reasoning behind each one in
[ARCHITECTURE.md](ARCHITECTURE.md#10-rules-for-contributors), which also has a
worked example of adding a built-in widget in Swift.

Issues and pull requests welcome.

---

## Roadmap

- Capability manifest and install-time permission prompts for third-party widgets
- A git-based widget registry, Homebrew-tap style, no server
- Notarized releases and a Homebrew Cask
- Per-widget budget enforcement, not just measurement

## Why there's no Mac App Store version

Myow disables App Sandbox — it has to, to read `~/.claude`, run shell widgets and
draw at the desktop window level. That rules out the App Store, so a notarized
DMG and a Homebrew Cask are the distribution path.

## Licence

MIT — see [LICENSE](LICENSE).
