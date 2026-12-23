# Siddu's Jarvis

A voice assistant for the Mac, made by Siddhant Panthi. Say "Jarvis" once, then just keep talking.

It is free and needs no account or API key. Speech recognition and the AI model run on the Mac itself. Weather, fact lookups and web searches go online.

## What it can do

- **Apps and web:** "Open YouTube and turn the volume up", "Close Spotify"
- **Hands-on control:** "Type hello", "Click New Folder", "Press command S", "Scroll down", "New tab"
- **Files:** "Open downloads", "Find my resume", "Open the file budget", "Delete the file old notes"
- **Planning:** "Remind me to call mum tomorrow at 5 pm", "Set a timer for ten minutes", "What's on my calendar?"
- **Alarms:** "Set an alarm for 7 am", "Wake me up every weekday at 6", "Snooze", "Cancel my alarm"
- **Tasks and notes:** "Add milk to my to-do list", "Mark buy milk as done", "Remind me to drink water every day at 9 am", "Take a note"
- **People:** "Message Sam saying I'm running late", "Write an email to Priya"
- **Questions:** "Who was Marie Curie?", "What time is it in Tokyo?", "What's 15 percent of 240?"
- **Mac settings:** volume, brightness, Wi-Fi, Bluetooth, Night Shift, dark mode, "Open display settings", screenshots, lock, sleep, restart
- **Anything else:** make a Shortcut in Apple's Shortcuts app and say "Run my shortcut" and its name

Say "that's all" to end a conversation. It also ends after 20 quiet seconds.

## Only your voice

Click **Set up "only my voice"** in the window and read five short lines aloud. After that, Jarvis ignores other voices. Change this under **My voice** in the menu bar icon.

- It uses the [CAM++](https://huggingface.co/aufklarer/CamPlusPlus-Speaker-CoreML) speaker model (Apache 2.0), which runs on the Mac. `build.sh` downloads it once (14.7 MB).
- Only a list of numbers describing your voice is saved, on your Mac. Recordings are not kept.
- It is a filter, not a lock. In tests with eight computer-made voices, the owner was accepted on all 48 full sentences, and other voices got through about 1 time in 10, all of them similar-sounding. A recording of you may also work.
- Anyone can say "stop" to a ringing alarm, and typed commands always work.

## Requirements

- An Apple silicon Mac with macOS 26 or later
- Apple Intelligence turned on
- Apple's command line tools: `xcode-select --install`

## Install

```bash
zsh build.sh
```

This builds the app, puts it in `~/Applications`, and keeps it running: it starts at login and restarts if it crashes. Turn that off with **Always on** in its menu bar icon.

macOS asks for each permission the first time. The **Access** menu shows what is on. After rebuilding, macOS may ask again, because the app isn't signed with an Apple developer certificate.

Alarms need the Mac to be awake. If it was asleep, Jarvis tells you what you missed when it wakes.

## Safety

- The app only picks from a fixed list of actions. It never runs commands written by the AI model.
- Sending messages, moving files to the Trash, sleep, restart, shutdown, and clicking buttons such as Send, Buy or Delete all need a spoken "yes".
- Turning Bluetooth off also asks first. Emails are only drafted. Files are never permanently deleted.
- Until your voice is set up, it treats everything it hears during a conversation as a command, including other people and the TV.
