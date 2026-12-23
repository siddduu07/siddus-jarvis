# Siddu's Jarvis

A voice assistant for the Mac, made by Siddhant Panthi. Say "Jarvis" once (it answers "Yes, my lord"), then just keep talking.

It is free and needs no account or API key. Speech recognition and the AI model run on the Mac itself. Weather, fact lookups and web searches go online.

## What it can do

- **Apps and web:** "Open YouTube and turn the volume up", "Close Spotify"
- **Hands-on control:** "Type hello", "Click New Folder", "Press command S", "Scroll down", "New tab"
- **Files:** "Open downloads", "Find my resume", "Open the file budget", "Delete the file old notes"
- **Planning:** "Remind me to call mum tomorrow at 5 pm", "Set a timer for ten minutes", "What's on my calendar?"
- **Alarms:** "Set an alarm for 7 am", "Wake me up every weekday at 6", "Snooze", "Cancel my alarm"
- **Changing your mind:** "Change it to 8", "Make it half an hour later", "Change the time", for alarms, timers, reminders and events you just added
- **Tasks and notes:** "Add milk to my to-do list", "Mark buy milk as done", "Remind me to drink water every day at 9 am", "Take a note"
- **People:** "Message Sam saying I'm running late", "Write an email to Priya"
- **Web searches:** "Search for the tallest building in the world" opens the results and reads out a short answer. "Latest news about Nepal" reads headlines
- **Questions:** "Who was Marie Curie?", "What time is it in Tokyo?", "What's 15 percent of 240?"
- **Nepal:** "What's today's Nepali date?", "What is 10 Baisakh 2060 in English?", "When is Holi?", "What's the next Nepali festival?", "What time is it in Nepal?", "How much is 100 dollars in Nepali rupees?"
- **Mac settings:** volume, brightness, Wi-Fi, Bluetooth, Night Shift, dark mode, "Open display settings", screenshots, lock, sleep, restart. Follow up with "lower it more", "again" or "a bit higher"
- **Websites:** "Make a website for my cafe called Blue Cup", "Make it green", "Add a section about our coffee", "Push it to my GitHub"
- **Anything else:** make a Shortcut in Apple's Shortcuts app and say "Run my shortcut" and its name

Say "that's all" to end a conversation. It also ends after 20 quiet seconds.

A small floating wave shows at the top of the screen while Jarvis is working.

## Only your voice

Click **Set up "only my voice"** in the window and read five short lines aloud. After that, Jarvis ignores other voices. Change this under **My voice** in the menu bar icon.

- It uses the [CAM++](https://huggingface.co/aufklarer/CamPlusPlus-Speaker-CoreML) speaker model (Apache 2.0), which runs on the Mac. `build.sh` downloads it once (14.7 MB).
- Only a list of numbers describing your voice is saved, on your Mac. Recordings are not kept.
- It is a filter, not a lock. In tests with eight computer-made voices, the owner was accepted on all 48 full sentences, and other voices got through about 1 time in 10, all of them similar-sounding. A recording of you may also work.
- Anyone can say "stop" to a ringing alarm, and typed commands always work.

## Websites

Jarvis makes simple one-page websites and saves them in `~/Sites/Jarvis`. The on-device AI writes the words and the design comes from templates in `Sources/Sites.swift`. Check the words before publishing: the AI can still get things wrong. Made-up contact details, prices and sign-ups are filtered out.

To publish, connect one GitHub repository, used only for these websites:

1. Create a public repository, for example `jarvis-websites`.
2. Run `~/Applications/"Siddu's Jarvis.app"/Contents/MacOS/Jarvis --connect yourname/jarvis-websites`. It makes a key on your Mac and prints the public half.
3. In the repository, open **Settings > Deploy keys**, add that line and tick **Allow write access**. The key works for this one repository only.
4. After the first website is published, open **Settings > Pages** and choose the `main` branch.

Jarvis always asks before publishing or taking a website down.

## Nepali dates

- Dates convert both ways from 2000 to 2090 BS (1943 to 2034). Every year's month lengths are agreed by at least two of three published tables: [nepali-datetime](https://github.com/amitgaru2/nepali-datetime), [bikram-sambat](https://github.com/medic/bikram-sambat) and [nepali-date-converter](https://github.com/subeshb1/Nepali-Date).
- Festivals that follow the moon are listed only for 2083 BS, from [Hamro Patro's public holidays](https://www.hamropatro.com/nepali-public-holidays/2083). To add the next year, edit the list in `Sources/Nepal.swift`.
- Exchange rates come from Nepal Rastra Bank.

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
