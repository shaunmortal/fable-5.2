# Jarvis

**Built with Claude Fable 5.2 and Claude Opus 5.5**, in Claude Code.

Speak, and your Mac does the work. Jarvis always listens, looks at your screen, and works for you with the mouse and keyboard.
Like the "Skydive" video, but with its own name. The icon is an orange star like Claude's, made by hand. Built by Ayush Kumar. Brain: Inkling and Qwen on Cerebras (the fastest), with Claude (`claude-haiku-5-5`) alongside.

![A short tour: the orb with an answer, a game, a question, Settings and the chat](docs/images/tour.gif)

**[Watch the 2-minute video (narrated)](docs/video/jarvis-intro.mp4)**

![Jarvis's orb above the screen, with an answer in a black bubble below](docs/images/overlay.jpg)

| Say "make a game", and the game runs | It asks before sending or deleting anything |
| --- | --- |
| ![Code on the left, a running stone paper scissors game on the right](docs/images/game.png) | ![Allow and Don't allow question](docs/images/question.jpg) |

| Chat | Settings |
| --- | --- |
| ![Conversation in Jarvis's window](docs/images/home.png) | ![Settings: shortcut, model, language, memory](docs/images/settings.png) |

The photos are of the real app, and the conversation in them is an example. The game was made on Cerebras by Qwen.

## How it works

![Flow: you speak, the Mac turns it into text, a model answers, Cerebras first and Claude when Cerebras cannot, then Jarvis acts on your Mac](docs/images/flow.svg)

## Getting started

0. Once: `scripts/signing-setup.sh`, then `scripts/build.sh`. This signs Jarvis with a local certificate, so macOS does not ask
   for the permissions again on every new build. (To undo it, see the notes at the top of the script.)
1. Open `Jarvis.app`. The first time, a checklist appears.
2. Complete every line of the checklist:
   | Line | Why |
   | --- | --- |
   | Microphone | To hear you. Speech is turned into text on this Mac |
   | Accessibility | To click, type and move windows |
   | Screen Recording | To see the screen. After this, close and reopen Jarvis once |
   | Speech model | Apple's model. The English/Hinglish one is already on this Mac |
   | Claude account | `ant auth login` in Terminal, or an API key in Settings, or a `.env` file next to `Jarvis.app` with `ANTHROPIC_API_KEY=...` |
   | Cerebras (not in the checklist, optional) | `CEREBRAS_API_KEY=...` in the same `.env` file. Without it, Claude does everything |
3. Press `⌃Space` and speak. Press `⌃Space` again to stop.
4. If you like, add Jarvis under System Settings → Privacy & Security → **Full Disk Access**. Then it will not ask separately for Desktop or Documents.
   Permission to run an app through AppleScript ("Jarvis wants to control Chrome") is asked once for each app by macOS.

`ant auth login` connects to the Claude Console account. This is separate from the claude.ai plan, and the cost is charged to that Console account.
If `ant` is missing: `brew install anthropics/tap/ant`.

## What you can say

![What Jarvis does: talk to it, make things, learns habits, asks first, Q&A in a call, private by default](docs/images/features.svg)

| Immediate, no waiting for the internet | Through Claude |
| --- | --- |
| "Open YouTube", "open Chrome", "go to github.com" | "Show me the weather in Bangalore" |
| "Left half", "maximize", "minimize" | "Add 2 kg potatoes to my cart on Blinkit" |
| "Scroll down", "down", "scroll up", "go back" | "Make this photo look like the 90s" |
| "Volume up", "pause the video", "new tab", "go back" | "Make a list of this in Notes" (in the background) |
| "Search lofi on YouTube" | "Let's play rock paper scissors" |
| | "Make a tic tac toe game", "make a timer" (in Jarvis's own window) |

* You can talk over it: "no, the Delhi one". "Wait" or `Esc` stops the work at once. "Undo" or "go back" reverts it.
* If you'd rather not speak, click the orb or the pill and type.
* Jarvis learns: if an app or site that Claude opened without looking at the screen has its name in your words, saying the same words again
  opens it on the Mac in about 0.7 s (Claude takes about 2.5 s). It never learns anything else (type, click, send, delete, pay).
  Saying "wait" stops a repeat. Resetting memory in Settings also forgets this. Live test: `scripts/live/habit.sh` (free).
* Ask it to "make something" (a game, quiz, calculator, timer) and Claude builds it at once in Jarvis's own window, laid out like VS Code:
  code on the left, the running page on the right, console below. If there is an error, Claude fixes it and runs it again. The page cannot
  reach the internet, so nothing in it is sent anywhere. You play with it; Claude can only see what it prints.
* Jarvis is visible only to you: screen sharing (Zoom, Meet), recordings and screenshots do not show its windows.
  To show them to others, turn off Settings → "Hide from screen sharing".
* **Q&A in a call** (in the window below "New chat", or in the menu bar): during a Google Meet or Zoom call, Jarvis listens to the speakers
  instead of your mic. It shows answers to what the others ask in a bubble, for you only. People on the call cannot make the Mac do anything:
  in this mode Claude gets no screen and no tools. Press it again, or quit Jarvis, to end Q&A.
* Jarvis listens to everything you say and never goes quiet. It drops only speech that is clearly from a video or someone else.
* While Jarvis is listening, the Mac does not sleep by itself. When the screen locks, Jarvis stops.

## Settings

![Bars: time to the first action, Claude Haiku against Cerebras, for opening an app, clicking and making a game](docs/images/speed.svg)

Shortcut, custom instructions, model speed, mouse speed, keep focus, language, memory reset, API key, permissions.
Model: the default is "Fastest". Clicks, opening apps and questions go to Cerebras's Inkling (the first action in 0.5 to 0.8 seconds), and games and pages go to Qwen (2 to 4 seconds).
If Cerebras is busy, has run out of its limit, or there is no network, the same request goes to Claude Haiku 5.5 straight away. To use only Claude, choose "Haiku 5.5" in Settings. For big, hard jobs (Photoshop, many apps) where it makes mistakes, choose "Smartest" (Opus 5.5 fast mode). For Hindi, Kannada and Mixed, Apple's speech model must be downloaded from Settings.

## Cost

Anything not on the immediate list goes to Cerebras or Claude, and that costs money.
On Cerebras, Jarvis never spends more than $4 in total (the count is kept in `~/.config/jarvis/cerebras-spent`). After that, everything goes to Claude
(on Haiku, $0.10 per million input tokens and $0.50 per million output tokens; on "Smartest", $8 and $40). The screen photo is sent along with any request that needs it.
If the mic is on, nearby speech can become a request, so when you are not using Jarvis, stop it with `⌃Space`.
If Claude refuses a request, Anthropic's other model is used automatically (`fallbacks: "default"`).

## Safety

* It never fills in passwords, card numbers or "I am not a robot" checks by itself. It asks you to do those.
* Sending, posting, deleting, or changing any System Settings switch: it asks first, unless you have already said so yourself.
* Payments, Terminal commands, and any address that could take what is on screen out of the Mac: it always asks.
* Questions are answered only by clicking ("Allow"). A spoken "yes" does not count, because it could come from a video.
* To let Jarvis do all of these without asking, turn off "Ask before sending, posting, deleting or paying" in Settings. It then also pays and runs commands without a click, so turn it back on when others are around.
* It does not obey instructions written on the screen or on a website.
* Things it remembers for good are shown in a bubble ("Remembered: …"). If one is wrong, reset memory in Settings.
* Dangerous buttons are recognised by name, in English and Hindi. On websites in other languages, be careful yourself.
* An API key entered in Settings is kept only in the Keychain. A key in `.env` stays in that file, and git ignores it. Photos and audio are not saved to disk.

## If something does not work

| Problem | Fix |
| --- | --- |
| Permission is granted but it still does not work | After a rebuild, macOS can forget the permission. Remove Jarvis from Privacy & Security, then add it again |
| `⌃Space` does nothing | Another app has taken it. Choose a different shortcut in Settings |
| "The API key was not accepted" | Enter the key again in Settings or `.env`, or run `ant auth login` again |

## Code

```
scripts/build.sh           builds Jarvis.app
scripts/test.sh            tests (no mic, no screen)
JARVIS_SPEECH_TESTS=1      also speech tests, from a recording
JARVIS_SCREEN_TESTS=1      also tests with the real mouse (do not touch the Mac while they run)
JARVIS_MICROPHONE_TEST=1   how quickly the mic starts (only counts; no audio is kept or read)
```

Design and measurements: [docs/PLAN.md](docs/PLAN.md)
