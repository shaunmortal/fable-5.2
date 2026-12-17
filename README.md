# Jarvis

**Fully built with Claude Fable 5.2**, Claude Code mein.

Bolo, aur Mac khud kaam kar de. Jarvis hamesha sunta hai, screen dekhta hai, aur mouse-keyboard se tumhare liye kaam karta hai.
Video wale "Skydive" jaisa hi, par apne naam ke saath. Icon Claude ke orange star jaisa hai, khud banaya hua. Banaya: Ayush Kumar. Dimaag: Cerebras par Inkling aur Qwen (sabse tez), aur saath mein Claude (`claude-haiku-5-5`).

![Screen ke upar Jarvis ka orb aur neeche kaale bubble mein jawab](docs/images/overlay.jpg)

| Bolo "game banao", aur game wahi chal jaata hai | Bhejne ya delete karne se pehle poochta hai |
| --- | --- |
| ![Left mein code, right mein chalta hua stone paper scissors game](docs/images/game.png) | ![Allow aur Don't allow wala sawaal](docs/images/question.jpg) |

| Chat | Settings |
| --- | --- |
| ![Jarvis ki window mein baat-cheet](docs/images/home.png) | ![Settings: shortcut, model, bhasha, memory](docs/images/settings.png) |

Photo asli app ki hain, unme likhi baat-cheet example hai. Game Qwen ne Cerebras par banaya tha.

## Chalu karna

0. Ek hi baar: `scripts/signing-setup.sh`, phir `scripts/build.sh`. Isse Jarvis ek local certificate se sign hota hai,
   aur macOS har naye build par permissions dobara nahi maangta. (Hatana ho to script ke upar likha tareeka.)
1. `Jarvis.app` kholo. Pehli baar ek checklist dikhegi.
2. Checklist ki har line poori karo:
   | Line | Kyun |
   | --- | --- |
   | Microphone | Tumhe sunne ke liye. Awaaz se text isi Mac par banta hai |
   | Accessibility | Click, type aur window hilane ke liye |
   | Screen Recording | Screen dekhne ke liye. Iske baad Jarvis ek baar band karke kholo |
   | Speech model | Apple ka model. English/Hinglish wala is Mac par pehle se hai |
   | Claude account | Terminal mein `ant auth login`, ya Settings mein API key, ya `Jarvis.app` ke paas `.env` file mein `ANTHROPIC_API_KEY=...` |
   | Cerebras (checklist mein nahi, chaho to) | Usi `.env` file mein `CEREBRAS_API_KEY=...`. Iske bina sab kuch Claude karta hai |
3. `⌃Space` dabao aur bolo. Dobara `⌃Space` se band.
4. Chaho to System Settings → Privacy & Security → **Full Disk Access** mein Jarvis daal do; tab Desktop/Documents ke liye alag se nahi poochega.
   Kisi app ko AppleScript se chalane ki permission ("Jarvis wants to control Chrome") macOS har app ke liye ek baar poochta hai.

`ant auth login` Claude Console account se judta hai. Ye claude.ai wale plan se alag hai, aur kharcha usi Console account par aata hai.
`ant` nahi hai to: `brew install anthropics/tap/ant`.

## Kya bol sakte ho

| Turant, bina internet ke intezaar ke | Claude ke through |
| --- | --- |
| "Open YouTube", "Chrome kholo", "go to github.com" | "Bangalore ka weather dikhao" |
| "Left half", "maximize", "minimize" | "Blinkit pe 2 kg aloo cart mein daalo" |
| "Scroll down", "neeche", "upar karo", "wapas karo" | "Is photo ko 90s jaisa bana do" |
| "Volume up", "pause the video", "new tab", "go back" | "Peeche Notes mein ye list bana do" (background mein) |
| "YouTube pe lofi search karo" | "Chalo rock paper scissors khelte hain" |
| | "Ek tic tac toe game banao", "ek timer bana do" (Jarvis ki apni window mein) |

* Beech mein bol sakte ho: "nahi, Delhi wala". "Wait" / "ruko" ya `Esc` se kaam turant rukta hai. "Undo" ya "wapas karo" se wapas.
* Bolna nahi hai to orb ya pill par click karo aur type karo.
* Jarvis seekhta hai: jo app ya site Claude ne bina screen dekhe kholi, aur jiska naam aapke shabdon mein tha, wahi shabd dobara
  bologe to Mac khud ~0.7 s mein khol deta hai (Claude se ~2.5 s). Kuch aur (type, click, send, delete, pay) kabhi nahi seekhta.
  "Ruko" bolne se repeat ruk jaata hai. Settings ka memory reset ise bhi bhula deta hai. Live test: `scripts/live/habit.sh` (free).
* "Kuch banao" bolo (game, quiz, calculator, timer) to Claude use turant Jarvis ki apni window mein bana ke chala deta hai: VS Code
  jaisa, baayein code, daayein chalta hua page, neeche console. Error aaye to Claude khud theek karke dobara chalata hai. Wo page internet tak
  nahi pahunch sakta, isliye usme ki koi baat bahar nahi jaati. Usse aap khelte ho; Claude sirf dekh sakta hai.
* Jarvis sirf aapko dikhta hai: screen share (Zoom, Meet), recording ya screenshot mein uski koi window nahi aati.
  Kisi ko dikhana ho to Settings → "Hide from screen sharing" band kar do.
* **Q&A in a call** (window mein "New chat" ke neeche, ya menu bar): Google Meet ya Zoom call mein Jarvis aapka mic nahi, speaker
  ki awaaz sunta hai. Doosre jo poochte hain uska jawab sirf aapko bubble mein dikhata hai. Call wale log Mac par kuch nahi karwa sakte:
  is mode mein Claude ko na screen milti hai na koi tool. Dobara dabao ya Jarvis band karo to Q&A band.
* Jarvis aapki har baat sunta hai aur kabhi chup nahi hota. Sirf saaf taur par video ki aawaz ya kisi aur se kahi baat chhodta hai.
* Jab tak Jarvis sun raha hai, Mac apne aap nahi sota. Screen lock karte hi Jarvis band ho jaata hai.

## Settings

Shortcut, custom instructions, model speed, mouse speed, keep focus, bhasha, memory reset, API key, permissions.
Model: default "Fastest" hai. Click, open aur sawaal Cerebras ke Inkling ko jaate hain (pehla kaam 0.5 se 0.8 second mein), game aur page Qwen ko (2 se 4 second).
Cerebras busy ho, uski limit khatam ho ya net par na mile, to wahi baat turant Claude Haiku 5.5 ko jaati hai. Sirf Claude chahiye to Settings mein "Haiku 5.5" chuno. Bade, mushkil kaam (Photoshop, kai apps) mein galti kare to "Smartest" (Opus 5.5 fast mode) chuno. Hindi, Kannada aur Mixed ke liye Apple ka model Settings se download karna padta hai.

## Kharcha

Har woh baat jo turant wali list mein nahi hai, Cerebras ya Claude ko jaati hai aur uska paisa lagta hai.
Cerebras par Jarvis kul $4 se zyada kharch nahi karta (hisaab `~/.config/jarvis/cerebras-spent` mein). Uske baad sab Claude karta hai
(Haiku par $0.10 per 10 lakh input aur $0.50 per 10 lakh output tokens; "Smartest" par $8 aur $40). Screen ki photo bhi saath jaati hai, jise bhi sawaal jaaye.
Mic khula ho to aas-paas ki baatein bhi request ban sakti hain, isliye kaam na ho to `⌃Space` se band rakho.
Claude kisi request ko mana kare to Anthropic ka doosra model khud use hota hai (`fallbacks: "default"`).

## Suraksha

* Password, card number aur "I am not a robot" kabhi khud nahi bharta. Wo tumse kehta hai.
* Bhejna, post karna, delete karna, ya System Settings ka koi switch badalna: pehle poochta hai, jab tak tumne khud na bola ho.
* Paisa, Terminal ka command, aur aisa address jo screen ki baat bahar le ja sakta hai: hamesha poochta hai.
* Sawaal ka jawab sirf click se ("Allow"). Boli hui "haan" nahi chalti, kyunki wo kisi video se bhi aa sakti hai.
* Screen ya website par likhi baat ko hukm nahi maanta.
* Jo baat hamesha ke liye yaad rakhta hai, wo bubble mein dikhata hai ("Remembered: …"). Galat ho to Settings se memory reset karo.
* Khatre wale button naam se pehchaane jaate hain, English aur Hindi mein. Kisi aur bhasha ki website par khud dhyaan rakho.
* Settings mein daali API key sirf Keychain mein rehti hai. `.env` wali key us file mein rehti hai, aur git use ignore karta hai. Photo aur awaaz disk par save nahi hoti.

## Agar kuch na chale

| Dikkat | Ilaaj |
| --- | --- |
| Permission di hui hai, phir bhi nahi chalta | Dobara build karne par macOS permission bhool jaata hai. Privacy & Security mein Jarvis ko hata kar phir se jodo |
| `⌃Space` kaam nahi karta | Kisi aur app ne le rakha hai. Settings mein doosra shortcut chuno |
| "The API key was not accepted" | Settings ya `.env` mein key dobara daalo, ya `ant auth login` phir se karo |

## Code

```
scripts/build.sh           Jarvis.app banata hai
scripts/test.sh            tests (bina mic, bina screen)
JARVIS_SPEECH_TESTS=1      recording se speech tests bhi
JARVIS_SCREEN_TESTS=1      asli mouse se tests bhi (tab Mac ko haath mat lagana)
JARVIS_MICROPHONE_TEST=1   mic kitni jaldi chalu hota hai (sirf ginti, awaaz na rakhi jaati hai na padhi)
```

Design aur naap: [docs/PLAN.md](docs/PLAN.md)
