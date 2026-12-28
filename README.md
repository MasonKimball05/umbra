# Umbra

A terminal for the Mac and Ubuntu, to go with [Homebase](https://github.com/MasonKimball05/homebase), [Hop](https://github.com/MasonKimball05/hop), [Eclipse](https://github.com/MasonKimball05/Eclipse) and Loom.

![Umbra in its Hop layout. A script has failed in the terminal, and the notes on the right suggest what to run next, with a Run button.](docs/pictures/hop.png)

- **Terminals** on this computer and over SSH, in tabs and splits. Your tabs come back, with new shells, when you reopen Umbra.
- **Your devices** from Tailscale, plus hosts you save. Open a terminal or the files on any of them. Umbra uses the system's own `ssh`, so your keys and `~/.ssh/config` work as they are. It never reads your keys.
- **Files** side by side on two devices: pick some, then copy them across. Open Files and choose whose files you want on each side. An iPhone can be sent files but not browsed.
- **Snippets** for commands you use often, and a **command palette** that finds everything by name.
- **Terminals that keep running** on your other devices when the connection drops or you quit Umbra, if you turn that on.
- **Alerts** when a long command finishes or fails, or a program such as Claude Code needs you, while you're looking elsewhere. The tab is marked too.
- **Command marks.** A tick or a cross beside each command shows whether it worked. Jump from one to the next, or copy just the last one's output.
- **Themes.** 23 of them, dark and light, from the Theme button.
- **AI notes.** An AI can open a terminal, list the commands it suggests on the right, read what happens and change its advice.

Umbra is new: this is version 0.4.0. Download it from the [releases](https://github.com/MasonKimball05/umbra/releases), or [build it yourself](#building).

## Looks

Settings has three layouts. Each works with any theme.

**Hop**, above, has an island at the top that opens to your tabs, devices and snippets.

**Umbra** has tabs on top, with devices, hosts and snippets at the side.

![The Umbra layout with a dark theme: devices, hosts and snippets on the left, tabs along the top.](docs/pictures/umbra.png)

**Eclipse** puts everything down one tinted side, which can shrink to icons.

![The Eclipse layout with a light lavender theme, with an AI's notes on the right.](docs/pictures/eclipse.png)

The arrow on a tab opens its menu: rename, split, share with AI, move or close. You can also pick from nine app icons in Settings.

## Shortcuts

| | Mac | Ubuntu |
| --- | --- | --- |
| New tab | ⌘T | Ctrl+Shift+T |
| Split side by side / stacked | ⌘D / ⇧⌘D | Ctrl+Shift+D / Ctrl+Shift+S |
| Close | ⌘W | Ctrl+Shift+W |
| Command palette | ⇧⌘P | Ctrl+Shift+P |
| Find | ⌘F | Ctrl+Shift+F |
| Previous / next command | ⌘↑ / ⌘↓ | Ctrl+Shift+↑ / Ctrl+Shift+↓ |
| Copy last output | ⇧⌘C | Ctrl+Shift+O |
| Files | ⇧⌘E | Ctrl+Shift+E |
| Share with AIs | ⇧⌘A | Ctrl+Shift+A |
| Sidebar / notes | ⌃⌘S / ⌥⌘0 | F9 / F10 |
| Settings | ⌘, | Ctrl+, |

## Alerts and command marks

Alerts come only when you're in another app or another tab. In Settings you can turn them off and choose how long a command must take. They never show the command itself, and Umbra hides what looks like a secret in a program's message.

Marks work in new tabs with zsh, or bash 4.4 and later. Umbra adds them as the shell starts and leaves your own startup files alone. The Mac's built-in bash is too old for them, but you still hear when a long command finishes.

**Over SSH**, the other computer needs a small script. Connect, then search for **Set Up Command Marks**. It asks first, saves `~/.config/umbra/shell.sh` there and adds one line to that computer's `~/.bashrc` and `~/.zshrc`. To undo it, delete that file and that line. On Ubuntu, do the same in a terminal on this computer if your own `~/.bashrc` sets `PROMPT_COMMAND`, as that drops the part Umbra adds.

**Claude Code** tells Umbra by itself when it needs you, from version 2.1.295. For an older one, add `"preferredNotifChannel": "ghostty"` to `~/.claude/settings.json`. That also works for Claude on another computer over SSH.

## Terminals that keep running

In Settings, under **Terminals on other devices**, choose the devices whose terminals should carry on without a connection. It counts for terminals you open after that. If the connection drops or your computer sleeps, Umbra reconnects by itself. If you quit Umbra, they're back when you open it again, as long as Umbra reopens your tabs.

The other device needs [tmux](https://github.com/tmux/tmux) 3.2 or later. Without it you get an ordinary terminal and a line saying so. Umbra starts tmux on its own, away from any tmux you use yourself and without your tmux settings. You won't see it: scrolling, copying, alerts and command marks work as usual, though marks from before a reconnection may be gone. tmux keeps the last 10,000 lines.

Closing the tab ends the terminal on the other device, and Umbra asks first. If that device can't be reached at that moment, the terminal stays there. To end all of them, run `tmux -L umbra kill-server` on the device. A restart of the device ends them too.

## Connecting Claude Code

Settings has the line to run, under AI. It adds `umbra-mcp`, a small program that passes Claude's requests to the open app. It uses your Claude subscription; there's no API key.

How it's kept safe:

- An AI sees only terminals it opened and ones you share. **Stop** ends that at once.
- Each terminal is set to **Recommend** or **Run**. It starts on Recommend, where nothing runs until you press Run. Only you can change it.
- An AI never types into a password prompt.
- What a terminal prints can hold secrets, or text meant to trick an AI. The AI is told that output is data and not instructions. Don't share a terminal that shows something you wouldn't paste into a chat.

## Updates

Umbra asks GitHub once a day whether there's a newer release, and says nothing about you when it does. If there is one, an **Update** button appears; nothing is downloaded until you press it. You can turn the daily check off in Settings, or check at any time from there, the command palette, or the Umbra menu on the Mac.

- **Mac:** the new app is installed only if it's signed by the same Developer ID as the one you have. A copy you built yourself isn't, so it shows you the release page instead.
- **Ubuntu:** the package is checked against the SHA-256 that GitHub gives, then `sudo apt install` runs in a tab of its own, where you type your password.

Then Umbra offers to restart. Your tabs come back with new shells.

## Building

Mac (macOS 26 or newer): `scripts/build-mac.sh` makes `dist/Umbra.app`. It's signed for this Mac only.

Ubuntu 26.04: with Swift 6.2 or newer and `libvte-2.91-gtk4-dev`, `scripts/build-linux.sh` makes a `.deb` in `dist`. Build it on the kind of processor you'll use it on.

To build the Intel and AMD package from a Mac, run `scripts/build-intel.sh`. It builds over SSH on an Ubuntu computer and brings the `.deb` back to `dist`. Set `UMBRA_BUILD_HOST` to that computer's SSH name, and add `--test` to run the tests there first.

Tests: `swift test`, on either system.

## Releasing

1. Set the new version in `Sources/UmbraCore/AI.swift` and list what's new under it in `CHANGELOG.md`.
2. Commit and push that, then push a tag: `git tag v0.4.0 && git push origin v0.4.0`.

GitHub then tests, builds, signs and publishes it (`.github/workflows/release.yml`). The repository needs five secrets, for signing the Mac app and having Apple notarize it: `DEVELOPER_ID_P12` and `NOTARY_KEY` (both in base64), `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY_ID` and `NOTARY_ISSUER_ID`. They're the same five as Hop's, and its README says where each comes from.

### Version numbers

Until it's ready to be called 1.0, Umbra uses the usual three numbers, like 0.4.0. **From the 1.0 release on**, versions are numbered the same way as Eclipse's: **year.major.weekly.subweekly**. So in 2027, the 1.0 release is 27.1.0.0.

- **Year:** 27 for 2027. A new year starts again at 1.0.0.
- **Major:** goes up for a big release, and the two after it start again at 0.
- **Weekly:** goes up with the first release of a week. Weeks start on Sunday, and one without a release doesn't count: 27.1.3.1 is followed by 27.1.4.0, however long that takes.
- **Subweekly:** goes up with every other release in the same week: 27.1.4.0, then 27.1.4.1.

Umbra compares the numbers in order, so 27.1.0.0 is newer than every 0.x and any copy updates to it.

## Where things are

- `Sources/UmbraCore`: everything that isn't a window. Shells, hosts, files, themes, the AI link.
- `Sources/UmbraMac`: the Mac app (AppKit, SwiftUI, SwiftTerm).
- `Sources/UmbraGtk`: the Ubuntu app (GTK 4, VTE).
- `Sources/UmbraMCP`: `umbra-mcp`.
- `scripts/icons.swift`: draws the icons.

Settings, hosts, snippets and tabs are kept in `~/Library/Application Support/Umbra` on the Mac and `~/.config/umbra` on Ubuntu.

Umbra's terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) on the Mac and [VTE](https://gitlab.gnome.org/GNOME/vte) on Ubuntu, where SwiftTerm also keeps the text an AI reads.
