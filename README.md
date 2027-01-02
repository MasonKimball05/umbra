# Umbra

A terminal for the Mac and Ubuntu, to go with [Homebase](https://github.com/MasonKimball05/homebase), [Hop](https://github.com/MasonKimball05/hop), [Eclipse](https://github.com/MasonKimball05/Eclipse) and [Perihelion](https://github.com/MasonKimball05/Perihelion).

![Umbra in its Hop layout. A script has failed in the terminal, and the notes on the right suggest what to run next, with a Run button.](docs/pictures/hop.png)

- **Terminals** on this computer and over SSH, in tabs and splits. Your tabs come back, with new shells, when you reopen Umbra.
- **Your devices** from Tailscale, plus hosts you save. Open a terminal or the files on any of them. Umbra uses the system's own `ssh`, so your keys and `~/.ssh/config` work as they are. It never reads your keys.
- **Files** side by side on two devices: pick some, then copy them across. Open Files and choose whose files you want on each side. An iPhone can be sent files but not browsed. Double-click a text file to change it, on this computer or another.
- **Snippets** for commands you use often, on one device or several at once, and a **command palette** that finds everything by name.
- **Device health.** See how full each device's disks are, how busy it is, and whether updates or a restart are waiting.
- **Web apps** that run on your other devices, opened in your own browser through SSH.
- **Workspaces.** Save the tabs you have open under a name, then open them together again.
- **Terminals that keep running** on your other devices when the connection drops or you quit Umbra, if you turn that on.
- **Alerts** when a long command finishes or fails, or a program such as Claude Code needs you, while you're looking elsewhere. The tab is marked too.
- **Command marks.** A tick or a cross beside each command shows whether it worked. Jump from one to the next, or copy just the last one's output.
- **All Terminals** lists every open terminal: what it's doing, its folder and Git branch, and which ones need you. **Next for You** jumps from one to the next.
- **Command history** you can search by device and folder, then copy or run again. It's off until you turn it on.
- **Drop-down terminal.** One key brings a terminal over whatever you're doing.
- **Themes.** 23 of them, dark and light, from the Theme button.
- **Your other apps.** Ask Claude in Hop about what a terminal shows, open pages in Eclipse and files in Perihelion, and open things in Umbra from any of them.
- **AI notes.** An AI can open a terminal, list the commands it suggests on the right, read what happens and change its advice.

The newest version is 27.1.1.0 (see [Version numbers](#version-numbers)). Download it from the [releases](https://github.com/MasonKimball05/umbra/releases), or [build it yourself](#building).

## Looks

Settings has three layouts. Each works with any theme.

**Hop**, above, has an island at the top that opens to your tabs, devices and snippets.

**Umbra** has tabs on top, with devices, hosts and snippets at the side.

![The Umbra layout with a dark theme: devices, hosts and snippets on the left, tabs along the top.](docs/pictures/umbra.png)

**Eclipse** puts everything down one tinted side, which can shrink to icons.

![The Eclipse layout with a light lavender theme, with an AI's notes on the right.](docs/pictures/eclipse.png)

The arrow on a tab opens its menu: rename, split, share with AI, move or close. You can also pick from nine app icons in Settings.

## Shortcuts

These are the usual ones. To see them all or change any, open **Settings** > **Shortcuts**. Umbra tells you if the keys are taken, and leaves alone the ones terminals need, such as Ctrl+C.

| | Mac | Ubuntu |
| --- | --- | --- |
| New tab | ⌘T | Ctrl+Shift+T |
| Split side by side / stacked | ⌘D / ⇧⌘D | Ctrl+Shift+D / Ctrl+Shift+S |
| Close | ⌘W | Ctrl+Shift+W |
| Reopen closed tab | ⇧⌘T | Ctrl+Shift+Z |
| Next one that needs me | ⇧⌘J | Ctrl+Shift+J |
| All terminals | ⇧⌘M | Ctrl+Shift+M |
| Command history | ⇧⌘Y | Ctrl+Shift+Y |
| Command palette | ⇧⌘P | Ctrl+Shift+P |
| Find | ⌘F | Ctrl+Shift+F |
| Previous / next command | ⌘↑ / ⌘↓ | Ctrl+Shift+↑ / Ctrl+Shift+↓ |
| Copy last output | ⇧⌘C | Ctrl+Shift+O |
| Files | ⇧⌘E | Ctrl+Shift+E |
| Save the open file | ⌘S | Ctrl+S |
| Web apps | ⇧⌘B | Ctrl+Shift+B |
| Run on several devices | ⇧⌘R | Ctrl+Shift+R |
| Ask Claude in Hop / open in Perihelion | ⇧⌘H / ⇧⌘L | Ctrl+Shift+H / Ctrl+Shift+L |
| Share with AIs | ⇧⌘A | Ctrl+Shift+A |
| Sidebar / notes | ⌃⌘S / ⌥⌘0 | F9 / F10 |
| Settings | ⌘, | Ctrl+, |

## Working across your devices

These use the system's `ssh`, and need a key: passwords only work in a terminal. An AI can't use any of them.

**Workspaces.** Press **Save Tabs** beside Workspaces and give it a name. It keeps where each terminal is and how it's split, not what's in it. Opening one adds its tabs to the ones you have. Files aren't part of it.

**Web apps.** Open **Web Apps** and choose a device. Umbra lists the programs there that wait for connections; press **Open**, or type a port. Only this computer can reach the page, at an address such as `localhost:8090`, and it closes when you press Close or quit Umbra. An app that insists on its own address or a certificate may complain about `localhost`. Windows devices aren't listed.

Press **Save…** beside one to keep it under a name of yours. It's then with your devices, under **Web apps**, where one press connects and opens it in your browser.

**Device health.** Press **Health** beside your devices, or **Device Health** in the Eclipse layout. Umbra asks this computer and each device that's on, over SSH. It only looks: it doesn't install or change anything, or use `sudo`. Turn on **Keep checking** for a device and Umbra asks it every 30 minutes while it's open, and tells you once when a disk is nearly full: under 10% and less than 25 GB free. If a device refuses the sign-in, Umbra stops asking until you press **Check Again**.

- Updates are the ones the device already knows about. Umbra doesn't look for new ones. It can tell on Macs, Ubuntu and Debian.
- On a Mac it shows the main disk, on Linux every real one. Windows devices aren't listed.

**Editing files.** Umbra opens text files up to 2 MB. Saving keeps the file's owner, permissions and line endings. If something else changed the file meanwhile, Umbra asks before replacing it. Where it can, it writes a new copy first and then swaps it in, so a lost connection doesn't leave half a file. It can't save files that need `sudo`.

**Snippets with blanks.** For a part that changes, put a name in braces, such as `docker logs {name}`. Umbra asks for it each time and shows the finished command before you run it. What you type goes in exactly as it is, so add quotes yourself if it needs them, and it isn't saved with the snippet. Braces that already mean something, such as `${HOME}`, `{a,b}` or `{{.Names}}`, are left alone. If a command needs its braces as they are, such as `awk '{print}'`, turn off **Ask me each time** in the snippet.

**One snippet, several devices.** Choose **Run on Several Devices**, tick the devices and press Run. It runs without a terminal, so it can't answer a question such as `sudo` asking for a password. **Stop** ends it on this computer. On another device it closes the connection, and the command may go on there.

## With Hop, Eclipse and Perihelion

Each part shows only if that app is on the same computer and takes links.

**Ask Claude in Hop.** Select some text in a terminal, or nothing to use what the last command printed, then choose **Send To** > **Ask Claude in Hop**. Hop opens with the text attached, up to 20,000 letters. Known kinds of secrets are hidden first, but look it over: nothing goes to Claude until you press Return in Hop.

**Open in Perihelion.** The same menu opens the folder you're in. Select a file name first, with a line if you like (`src/app.py:12`), to open that. In Files, right-click a file on this computer. Perihelion used to be called Loom, and an older Loom works too.

**Files in what's printed.** Hold ⌘ (Ctrl on Ubuntu) and click a file's name in a terminal on this computer, such as `src/app.py:12:5` or `File "views.py", line 12`. It opens in Perihelion at that line, if the file is there.

**Show Errors in Perihelion.** After a command fails, **Send To** offers this. Perihelion lists the files and lines the command named. Umbra sends up to 200, never the command itself, and hides known kinds of secrets first. It needs command marks.

**Pages in Eclipse.** In Settings, under **Your Other Apps**, choose Eclipse for web pages and type the name of a Space, or leave it empty for the one you're in. If Eclipse has no Space by that name, the page doesn't open. Eclipse also sees which web apps you have open through Umbra: their names, devices and ports.

**Alerts and snippets in Hop.** Both are off until you turn them on in Settings, and need a Hop newer than 1.10.0. Hop gets your name for the tab, or else its folder or device, and what happened, never the command. If Hop doesn't show an alert within 2 seconds, Umbra does. For snippets it gets only the names. Hop opens one in Umbra, where you copy or run it.

**Suggested commands.** Eclipse can send commands from a page. They open in the notes of a new terminal, each with its own Run button and where it says it's from. Nothing runs until you press Run. Any app can send these, so read them first. Umbra refuses ones with invisible characters, or lines that only work together.

### Links into Umbra

| Link | Opens |
| --- | --- |
| `umbra://open?folder=/path` | A terminal in that folder on this computer |
| `umbra://open?device=mini` | A terminal on a device or saved host, by its name in Umbra |
| `umbra://files?device=mini` | That device's files |
| `umbra://web?device=mini&port=8090` | A web app there. Without the port, the list of them |
| `umbra://workspace?name=Morning` | A saved workspace. `id=` works too |
| `umbra://tab?id=` | A terminal that's open now, by its id in `tabs-open.json` |
| `umbra://drop-down` | The drop-down terminal, or hides it |
| `umbra://snippet?id=` | A snippet, to copy or run yourself |
| `umbra://suggest?text=&from=&folder=` | Commands to look at and run yourself, one on each line (`%0A`) |

Write other letters in a value as in any web address: a space is `%20`. A link can't run or type a command. If a host or workspace you saved runs one of its own, Umbra asks first. It also asks before it opens a web app's port.

The names and links of your devices and workspaces are in `links.json`, beside Umbra's settings, for apps such as Hop to list. `tabs-open.json` has the terminals open now, while Hop is there, and `alerts.json` the alerts for Hop, if you turned that on. Umbra removes both when it quits. Only your account can read them.

## Alerts and command marks

Alerts come only when you're in another app or another tab. In Settings you can turn them off and choose how long a command must take. They never show the command itself, and Umbra hides what looks like a secret in a program's message.

Marks work in new tabs with zsh, or bash 4.4 and later. Umbra adds them as the shell starts and leaves your own startup files alone. The Mac's built-in bash is too old for them, but you still hear when a long command finishes.

**Over SSH**, the other computer needs a small script. Connect, then search for **Set Up Command Marks**. It asks first, saves `~/.config/umbra/shell.sh` there and adds one line to that computer's `~/.bashrc` and `~/.zshrc`. To undo it, delete that file and that line. On Ubuntu, do the same in a terminal on this computer if your own `~/.bashrc` sets `PROMPT_COMMAND`, as that drops the part Umbra adds.

**Claude Code** tells Umbra by itself when it needs you, from version 2.1.295. For an older one, add `"preferredNotifChannel": "ghostty"` to `~/.claude/settings.json`. That also works for Claude on another computer over SSH.

## Command history

Turn it on in Settings, under **Terminals**, or on the **Command History** page. It works in terminals with command marks. For another device, choose **Set Up Command Marks** in this Umbra, also if you did so before version 0.8.0, then open a new terminal there.

- Umbra keeps the last 2,000 commands you ran, each with its folder, device, time and result. What they printed isn't kept.
- They're in `history.json` beside Umbra's settings, on this computer. Only your account can read the file. It isn't in your backups, and no AI or other app gets the list.
- Umbra hides the secrets it recognizes before it saves a command, but it can't catch them all. It leaves out commands that start with a space, that take more than one line, or that an AI ran.
- Text that a program prints can't add a command to the history. On another device that holds from the first prompt on, so set up only devices you trust.
- **Run** uses the terminal in front. Umbra asks first if that's another device than before, or if the command could do damage. One with a hidden secret can only be copied.

**Clear** deletes the whole list.

## Drop-down terminal

It's a terminal of its own that hides without stopping. **Move to a Tab** puts it in Umbra's window. Umbra has to be open.

- **Mac:** choose its key in Settings, under **Terminals**.
- **Ubuntu:** apps can't take a key for themselves there. In Ubuntu's Settings, open **Keyboard** > **View and Customize Shortcuts** > **Custom Shortcuts** and add one with the command `umbra umbra://drop-down`. Ubuntu also decides where the window goes, so it may not be at the top.

## Terminals that keep running

In Settings, under **Terminals**, choose the devices whose terminals should carry on without a connection. It counts for terminals you open after that. If the connection drops or your computer sleeps, Umbra reconnects by itself. If you quit Umbra, they're back when you open it again, as long as Umbra reopens your tabs.

The other device needs [tmux](https://github.com/tmux/tmux) 3.2 or later. Without it you get an ordinary terminal and a line saying so. Umbra starts tmux on its own, away from any tmux you use yourself and without your tmux settings. You won't see it: scrolling, copying, alerts and command marks work as usual, though marks from before a reconnection may be gone. tmux keeps the last 10,000 lines.

Closing the tab ends the terminal on the other device, and Umbra asks first. If that device can't be reached at that moment, the terminal stays there. To end all of them, run `tmux -L umbra kill-server` on the device. A restart of the device ends them too.

## Connecting Claude Code

Settings has the line to run, under AI. It adds `umbra-mcp`, a small program that passes Claude's requests to the open app. It uses your Claude subscription; there's no API key.

**Attaching a Claude session.** Press **Attach Claude** in the terminal you want help with and choose one of the Claude Code sessions open on this computer. Umbra tells that session it's connected and how to use the terminal, which takes a little of your Claude plan. From then on only that session can read the terminal, until you press **Stop**, attach another or close it. Sessions that were open before you connected Claude Code or updated Umbra have to be started again first. That means the Claude session, not Umbra: leave Claude Code and run `claude --continue`, or quit the Claude app (not Umbra) and open it again. If Claude Code isn't connected yet, the window says so and has the line to run. If Claude stops answering or loses its connection, press **Relink** in the notes, in **Attach Claude** or in the tab's menu. Umbra connects to the same session again and tells it how to use the terminal, which goes back to Recommend. That also works after you've closed the session and resumed it. Relink interrupts a command Claude started in that terminal; its other terminals stay as they are. **Tell It Again**, in **Attach Claude**, only sends the message again, with how the terminal is set now.

To let any AI on this computer read a terminal, choose **Share with All AIs** there instead.

How it's kept safe:

- An AI sees only terminals that AIs opened, ones you share, and the ones you attach it to. **Stop** ends that at once.
- Only you can attach a session, in Umbra. **Relink** gives the terminal back only to the one you attached: the same program, or the same conversation started again. Its message to Claude has Umbra's own words, and nothing from the terminal or its title.
- Each terminal is set to **Recommend** or **Run**. It starts on Recommend, where nothing runs until you press Run. Only you can change it.
- An AI never types into a password prompt.
- What a terminal prints can hold secrets, or text meant to trick an AI. The AI is told that output is data and not instructions. Don't share a terminal that shows something you wouldn't paste into a chat.

## Updates

Umbra asks GitHub once a day whether there's a newer release, and says nothing about you when it does. If there is one, an **Update** button appears. It opens a window with what's new, and nothing is downloaded until you press **Update** there. You can turn the daily check off in Settings, or check at any time from there, the command palette, or the Umbra menu on the Mac.

Once you press Update, a bar along the bottom of the window shows how far it is, with a mark for each step and buttons to pause, cancel or restart. **Hide** puts the bar away and the update carries on. The same is in Settings, under **Updates**.

A download that drops carries on by itself, and is checked against the SHA-256 that GitHub gives.

- **Mac:** the new app is installed only if it's signed by the same Developer ID as the one you have. It goes in when you quit Umbra, or right away with **Restart Now**. If the new version doesn't start after that restart, the old one is put back. A copy you built yourself can't update itself, so it shows you the release page instead. In Settings you can have updates downloaded by themselves and installed when you quit.
- **Ubuntu:** `sudo apt install` runs in a tab of its own, where you type your password. Because of that, updates can't go in by themselves.

Your tabs come back with new shells.

## When something goes wrong

Umbra keeps its errors and crashes in a `logs` folder beside your settings, never anything from your terminals. After a crash it offers to write a report. **Send Feedback** opens a filled-in GitHub issue in your browser. You see all of it first, without your name, computers, addresses or known kinds of secrets, and only you can post it.

**Back Up Settings** saves your settings, hosts, snippets, workspaces and saved web apps to a file. Umbra also keeps a copy in its `backups` folder before each new version and before you restore one.

## Building

### Trying things out

On a Mac, `scripts/build-dev.sh` builds **Umbra Dev**, puts it in Applications and opens it. It runs beside your real Umbra, with its own name, icon, settings and `umbra-dev://` links, and doesn't update itself. With `--fresh` it starts as new, with the setup screens; its old settings go to the Trash. macOS may ask about folders and alerts again after each build.

### The real one

Mac (macOS 26 or newer): `scripts/build-mac.sh` makes `dist/Umbra.app`. It's signed for this Mac only.

Ubuntu 26.04: with Swift 6.2 or newer and `libvte-2.91-gtk4-dev`, `scripts/build-linux.sh` makes a `.deb` in `dist`. Build it on the kind of processor you'll use it on.

To build the Intel and AMD package from a Mac, run `scripts/build-intel.sh`. It builds over SSH on an Ubuntu computer and brings the `.deb` back to `dist`. Set `UMBRA_BUILD_HOST` to that computer's SSH name, and add `--test` to run the tests there first.

Tests: `swift test`, on either system.

## Releasing

1. Set the new version in `Sources/UmbraCore/AI.swift` and list what's new under it in `CHANGELOG.md`.
2. Commit and push that, then push a tag: `git tag v27.1.1.0 && git push origin v27.1.1.0`.

GitHub then tests, builds, signs and publishes it (`.github/workflows/release.yml`). The repository needs five secrets, for signing the Mac app and having Apple notarize it: `DEVELOPER_ID_P12` and `NOTARY_KEY` (both in base64), `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY_ID` and `NOTARY_ISSUER_ID`. They're the same five as Hop's, and its README says where each comes from.

### Version numbers

Umbra's versions are numbered the same way as Eclipse's: **year.major.weekly.subweekly**. The 1.0 release is 27.1.0.0. Before that, Umbra used the usual three numbers, up to 0.8.0.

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

Settings, hosts, snippets, workspaces and tabs are kept in `~/Library/Application Support/Umbra` on the Mac and `~/.config/umbra` on Ubuntu.

Umbra's terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) on the Mac and [VTE](https://gitlab.gnome.org/GNOME/vte) on Ubuntu, where SwiftTerm also keeps the text an AI reads.
