# Changes

Each release's list. Umbra shows it when it offers the update, up to eight lines.

## 27.1.1.0

- Device Health shows how each of your devices is doing: its disks, memory, processor and waiting updates, and whether it needs a restart.
- Press Health beside your devices to open it. Umbra asks over SSH and only looks, so it changes nothing there.
- Turn on Keep checking for a device, and Umbra asks it every 30 minutes and tells you once when a disk is nearly full.
- Snippets can have blanks. Save docker logs {name}, and Umbra asks for the name each time and shows the finished command first.
- Snippets you already have work as before. To use blanks in one with braces, edit it and turn on Ask me each time.
- Opening a web app no longer fails now and then by saying its port was taken by something else.

## 27.1.0.1

- Attach Claude connects a Claude Code session you have open to a terminal. Umbra tells it how to use that terminal, and no other AI can read it.
- Relink connects an attached Claude session again and tells it again, if it stops answering or you've resumed it.
- After this update, restart your Claude sessions to attach them. For those in the Claude app, quit and reopen that app. Umbra says which need it.
- Save web pages from your other devices by name. They're with your devices, and one press connects and opens them.
- Questions open over the window you're in, no longer behind it.
- Stop now also interrupts an AI's command that was slow to start.
- On Ubuntu, a tab's menu can be read in the Hop layout with a light theme.

## 27.1.0.0

- This is Umbra 1.0. From now on its versions start with the year, like Eclipse's, so 1.0 is called 27.1.0.0.
- A new Umbra opens with setup screens. Skip any of it, or open them again with Set Up Umbra in Settings, under Backup and Help.
- On a Mac, Umbra offers to move itself to Applications when you open it from somewhere else, such as Downloads.
- Loom is now called Perihelion, and so are its two themes here. If you use one, you keep it. An older Loom still works.
- Shortcuts, a new page in Settings, lists every key and lets you change any of them. Umbra asks first if the keys already do something else.
- Small windows fit better: tab names stay readable, long lists show there's more, and the side's buttons are always in reach.
- Search shows each action's keys. Tabs you haven't opened since Umbra started say Not started in All Terminals.
- On Ubuntu, opening a folder in Files no longer selects its first item, which Copy would then have copied.

## 0.8.0

- All Terminals lists every terminal in one place: what it's doing, its device and folder, and its Git branch.
- When a terminal needs you, has failed or is done, a Next for You button appears. Each press goes to the next one.
- Reopen Closed Tab brings back the last tab you closed: its folder, name and splits, with new shells.
- Command History: search what you've run by device and folder, then copy it or run it again. It's off until you turn it on.
- The history hides secrets it recognizes, stays on this computer, and no AI or other app can read it.
- Drop-down terminal: one key brings a terminal over whatever you're doing. Choose the key in Settings, under Terminals.
- On Ubuntu, you give the drop-down its key in the system's keyboard settings. Umbra shows you the command.
- For history and Git branches on other devices, choose Set Up Command Marks there once more.

## 0.7.0

- See how an update is going in a bar under your terminals: how far it is, how long is left, and buttons to cancel or restart. On a Mac it can pause too.
- Updates show each step, such as Download, Check and Restart, with a mark for the ones that are done, under way or didn't work.
- Settings has pages: Appearance, Layout and Icon, Terminals, Alerts, Your Other Apps, AI, Updates, and Backup and Help.
- Search opens any page of Settings. Type its name.
- Fixed on Ubuntu: a maximized window left the names off its buttons.
- Fixed on Ubuntu: if installing an update didn't work, Umbra kept saying it was updating.

## 0.6.0

- Works with Hop, Eclipse and Loom, where they're on the same computer. Look under Your other apps in Settings.
- Send To, above a terminal: ask Claude in Hop about what you've selected or the last output, or open your folder in Loom.
- Hold ⌘ (Ctrl on Ubuntu) and click a file's name in a terminal to open it in Loom. Send To can also list a failed command's errors there.
- Web apps and links can open in Eclipse, in the Space you choose, instead of your usual browser.
- Other apps can open folders, devices, workspaces and tabs in Umbra with a link. A link can't run a command.
- Eclipse can suggest commands. They wait in the notes of a new terminal until you press Run.
- If you turn it on, Hop can show Umbra's alerts and list your snippets by name.
- Fixed on the Mac: pressing Stop on a snippet that runs on several devices could freeze Umbra.

## 0.5.0

- Save the tabs you have open as a workspace, with their devices, folders and splits. Open them all again with one click.
- Open web apps that run on your other devices in your own browser, through SSH. Umbra lists what's running there.
- Open a text file from Files, on this computer or another, change it and save it back.
- Run one snippet on several devices at once and see each result side by side.
- Updates have their own window, with Pause and Cancel, and What's New opens after one. On the Mac they can go in when you quit.
- If Umbra crashes, it says so next time and offers a report. Send Feedback fills in a GitHub issue that only you can post.
- Back up your settings, hosts, snippets and workspaces to a file. Umbra also keeps a copy before each new version.
- Fixed on Ubuntu: a long SSH connection, such as another device's open files, could leave Umbra waiting on other things.

## 0.4.0

- Terminals on other devices can keep running when the connection drops, your computer sleeps or you quit Umbra.
- Umbra reconnects by itself and shows what was printed meanwhile.
- Turn it on for each device in Settings, under Terminals on other devices. The device needs tmux 3.2 or later.
- Closing the tab ends the terminal on the other device too. Umbra asks first.

## 0.3.0

- An alert when a long command finishes or fails while you're elsewhere, and when Claude or another program needs you. The tab says so too.
- A tick or a cross beside each command, showing whether it worked. Point at it to see how long it took.
- Jump between commands, and copy just the last command's output.
- Over SSH, search for “Set Up Command Marks” once for each computer.
- AIs now see exactly what each command printed and whether it worked.
- Settings has a section for all of this, Commands and alerts.

## 0.2.0

- Umbra now tells you when there's a new version and can update itself.
- Settings has an Updates section, where you can check now or turn the daily check off.
