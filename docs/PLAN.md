# Jarvis: plan

A voice-controlled assistant for macOS that behaves like the product shown in the reference video
(OpenAI "Skydive"), under its own name and with its own drawn artwork. Claude is the model.

## 1. Requirements

Speed is the first requirement: nothing on the path from voice to action may wait for something it does not need.

| Area | Must do |
| --- | --- |
| Opening | `^Space` or the sidebar icon opens it; warns when the shortcut is taken |
| Orb | Six-petal blue flower under the menu bar. Grey when idle, vivid while hearing or working. Its inner cursor flies out when work starts and leaves a ghost behind |
| Pill | `Listening`, also while working (the user may go on talking; the orb shows the work), or a task name written by the model, which shimmers. Round stop button |
| Bubbles | Black, white text, written live by a round pen dot, any size, close button, big emoji without a bubble. Each stays as long as it takes to write and read (about 3 s for a short line, at most 20 s). An answer written without any action is shown; after an action, only what Claude puts there with `say`, which is an answer, what the user asked to see (a countdown, a game), what only they can do, or what is in the way |
| Cursor | None on screen: the user found a cursor on its way slow to watch. Actions happen at once; the user's own cursor stays theirs |
| Habits | A request Claude carried out only by opening apps or sites its words name, without looking at the screen first and without a second try, is kept; the same words later open them on the Mac alone (live: done 0.69 s after the voice stopped, against about 2.5 s through Claude). Nothing else is kept: a repeat skips Claude's judgement of who was speaking. `scripts/live/habit.sh` measures it for free |
| Q&A in a call | "Q&A in a call" in the window and the menu bar: Jarvis listens to what the Mac plays (ScreenCaptureKit audio, Jarvis's own sound left out, works while the Mac is muted) instead of the microphone, and Claude answers the others' questions in bubbles for the user. The agent gets `NoHands` and no tools: no screen, no actions, no quick commands, no habits, and their words never count as the user's permission. Checked on 2026-12-16 with a spoken question played on the muted Mac and a local stand-in for Claude: the request held only "Someone in the call says: …" |
| Making things | "Make a game / quiz / calculator / timer": Claude writes one HTML page with the `page` tool and Jarvis runs it in a window of its own laid out like a code editor: the code on the left, the running page (WKWebView) on the right, its console below. What it prints and its errors in the first second go back to Claude, which fixes them by sending the page again. The page claims the address https://page.jarvis.invalid/ so that its errors are not hidden as "Script error."; that domain never exists and the rule blocks it too. The page is offline: a content rule blocks every address with `://`, navigation away from about:blank is cancelled, WebRTC is removed, data is not kept. Every window of Jarvis (overlay, home, pages) has `sharingType = .none`: checked with ScreenCaptureKit on 2026-12-16, it is left out of screen sharing, recordings and screenshots, Jarvis's own camera included, so Claude does not see its pages either and works from what they print. Settings → "Hide from screen sharing" (on by default) switches every open window at once. Games such as rock paper scissors are played with `say` and the camera, never on a game website |
| Drawing | Hand-drawn blue box, circle, arrow or underline around something on screen |
| Voice | Always listening, no wake word. Ignores side talk. Acts while the user keeps talking. "Wait" stops it at once. English, Hinglish, Hindi, Kannada |
| Control | Apps, URLs, Chrome profiles, window layouts, displays, menus, clicks, typing, scrolling, AppleScript |
| Seeing | Screenshots, zoom, reading text out of windows, the webcam through Photo Booth |
| Background | A second agent works inside one app's window while the user carries on |
| Settings | Shortcut, custom instructions, model speed, mouse speed, keep focus, memory reset, language, API key |
| Safety | Never types into password fields, never solves human checks, asks before paying, sending or deleting unless the user said so |

## 2. Architecture

```
mic -> Ears (Apple's on-device speech) -> Controller -> QuickCommand -> QuickRunner (on this Mac, no network)
                                                    -> Agent (Claude, streamed) -> MacHands (the screen, or one window)
                                                                                -> Overlay (orb, pill, bubbles, cursor)
```

| Target | Holds |
| --- | --- |
| `JarvisCore` | Pure logic, tested without a screen: JSON, streaming, conversation, agent loop, safety rules, speech endpointing, quick commands, geometry, the pen's movement |
| `JarvisMac` | Everything that touches the system: accessibility, mouse and keyboard, windows, apps, camera for screenshots, microphone, speech recognition, sign-in |
| `Jarvis` | The app: session controller, overlay, home window, settings |
| `Fixture` | A test window, and a backdrop that covers the screen during tests |

The agent loop runs on this Mac against the Messages API, not on a hosted agent service: the tools are this Mac's
own mouse and keyboard, and every extra hop would be lag.

## 3. Where the time goes, and what is done about it

Measured on an M1 with 8 GB, release build, with recorded speech. Times count from the last sound of the sentence.
Actions, windows and full screen were timed in the tests, on the test window.

| Step | Decision | Measured |
| --- | --- | --- |
| Opening | The sound engine is built ahead of time and kept switched off, and the speech model stays loaded (29 MB more memory, no processor time) | hears after 0.06 s, against 0.5 s |
| Microphone | A sink node delivers sound every 10 ms; the usual tap only every 100 ms | 10 ms |
| End of speech to text | `DictationTranscriber`, told to decide as soon as the voice stops, instead of waiting for it to notice | 30-133 ms, against 1.9 s |
| Simple commands | "open YouTube", "left half", "scroll down" run on this Mac. Known commands need less silence | 37-186 ms, depending on the voice and the sentence |
| **"Open YouTube", spoken** | `NSWorkspace`. The browser is woken when the voice starts, and so is macOS's check for links that belong to an app: it sleeps after a while and then needs 0.33 s to start | **tab open after 0.25-0.4 s, YouTube shown after 0.5-0.7 s**; the first time after a long rest, or right after heavy work, 0.5-0.6 s and 0.9-1.0 s |
| Request to Claude | Words, screenshot and prompt are ready when the sentence ends | leaves after 0.32 s |
| Screenshot | 1280 px JPEG, taken while the last words are being recognised | 58 ms, first one 390 ms |
| Prompt | Cache warmed when Jarvis opens; history is append-only, so every request reuses it | |
| Upload | Message threads: only new messages are sent, old screenshots never again | |
| Model | `claude-haiku-5-5` at low effort, thinking when it chooses, the default since it answered first. Turning thinking off and a `done` tool that skipped the confirming round trip were tried on 2026-12-16 and taken out: games such as rock paper scissors stopped working. Settings also offers `claude-opus-5-5` with and without fast mode, and `claude-sonnet-5-5` without thinking | "Type hello, then press Play": Play pressed 1.85-1.94 s after the end of speech on Haiku, in two requests ($0.0007); 1.95-2.31 s with Opus fast mode, in four ($0.06). Per request: Opus fast 1.3 s, Opus 1.7 s, Sonnet 2.3 s (median of about 10 each) |
| Actions | Each runs the moment it has streamed in, not when the reply ends | press by name 110 ms, place a window 24-54 ms |
| Other windows | Brought forward through accessibility alone; `activate()` now and then blocks for a whole second | 0.1 s |
| Full screen | A window there says yes to everything and stays. It is taken out first and can be moved at once; only minimizing has to wait for the animation of macOS. "Undo" brings full screen back | move 38-101 ms (was 900), minimize 0.8 s (did nothing before) |
| Hinglish | Apple's recogniser writes "undo" as "Andu" and "awaaz badhao" as "Awaz badhao"; telling it the words beforehand changes nothing. Its spellings are known, unless they mean something else too ("Under", "Newton"); those go to Claude. "Wapas karo" only puts back what Jarvis did, never ⌘Z | 121 of 147 short commands from three Indian voices understood at once, was 97 of 153 |
| Moving screen | Claude's picture waits until macOS has stopped moving, in and out of full screen and between spaces. The length of both was measured on the screen | 0.75 s and 0.45 s at most, 0.02 ms when nothing moves |
| Safety check | What is under the pointer is read right before each click, and again after every question. Whatever a page makes the model write, judging it takes at most 0.1 s | 1 ms |
| Round trips | A screenshot rides along with the last result; `say` and `wait` allow a countdown in one reply | |
| Overlay | Drawn by the window server. Its cost depends on the number of frames, not on what moves: 10 a second while listening, 30 while working | window server 7 % while listening (was 45 %), 23 % while working |
| Jarvis itself | One process, and nothing that piles up: the same memory after six minutes of listening and after opening and closing it 30 times | 5 % of one core and 43 MB while listening, 6 % and 45 MB while working |

## 4. Decisions worth knowing

* Background helpers work through accessibility alone, so the user's mouse and front window stay theirs. Apps without
  accessibility support cannot be helped in the background.
* macOS ties permissions to the exact build because there is no developer certificate. A signing rule based on the
  name alone would keep them, but would also hand them to any program that takes that name.
* Safety rules are code, not prompt, and only a click answers their questions. Whatever they cannot read for certain is refused:
  AppleScript with comments or unusual characters, addresses with a backslash. An address is judged exactly as it will be opened.
* The AppleScript rules work on a copy with a space around every sign. AppleScript needs none, and to Swift's `\b` "URL:x" is one word.
  They list what is fine, not what is bad: which apps, which folders a path may lead into, and how a destination may be written.
  A folder that is looked up (`first folder whose name begins with …`) or kept in a variable could be any, so it needs a click.
  A note may be added to, but not given another text.
* What Jarvis remembers is read again in every conversation. So it only remembers when the user says so, and always shows what it kept.
* Starting and stopping to listen count up a number, and everything on its way checks it. Nothing can switch the microphone on again
  after the user has closed Jarvis.
* Before it listens, Jarvis reserves its language with macOS. It works without that today, but macOS announces that a later version will refuse.
* After every shortcut the modifier keys are let go explicitly. Otherwise macOS believes they are still held, and the user's next
  click becomes a Command-click.
* `fallbacks: "default"`: when the model declines a request, the service answers with another one.

## 5. Testing

`scripts/test.sh` runs everything that needs neither screen nor microphone. `JARVIS_SPEECH_TESTS=1` adds recorded speech,
`JARVIS_SCREEN_TESTS=1` adds the real mouse on the fixture window, and `JARVIS_MICROPHONE_TEST=1` times the real microphone; it only
counts samples. `Tests/E2E/mock_claude.py` stands in for the API. `-hear` and `JARVIS_BASE_URL` exist in debug builds only:

```
python3 Tests/E2E/mock_claude.py script.json 8765
ANTHROPIC_API_KEY=test JARVIS_BASE_URL=http://127.0.0.1:8765 .build/out/Products/Debug/Jarvis -hear recording.wav
```

Rules for tests on a Mac somebody uses: never open the real microphone, click only where the fixture is the top window,
send keys only to the fixture, and take pictures only while the backdrop covers the screen.

Not tested, because this Mac does not have them: Photoshop, DaVinci Resolve, the ChatGPT app, a second display, Bluetooth headphones.
