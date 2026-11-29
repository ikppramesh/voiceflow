<p align="center">
  <img src="Resources/AppIcon.png" width="180" alt="VoiceFlow icon: neon voice bars glowing at the core of a holographic HUD ring on a deep-space panel">
</p>

<h1 align="center">VoiceFlow</h1>

<p align="center"><b>Voice dictation for macOS.</b> Hold ⌥ Option, talk, let go — and clean, punctuated text appears wherever your cursor is, in any app.<br>
Speaks Indian English, understands Hindi and Telugu mixed in, translates, records meetings, and learns how you write.</p>

VoiceFlow is a native menu-bar app you build and run yourself. Push-to-talk and hands-free dictation with a live preview, AI editing that removes filler words and applies your self-corrections (a fast model for everyday dictation, a stronger one for complex jobs, or a local model offline), per-app writing styles, a dictionary that learns from your fixes and your history, translation, a voice Command Mode, meeting notes, and per-app privacy rules.

```
 hold ⌥ / double-tap ⌘ ─► mic ─► on-device speech-to-text ─► dictionary, learned fixes ─► AI edit ─────────► pasted at your cursor
                                  (live preview; Indian        voice profile               Haiku → Sonnet       │  "send it" → Return
                                   multilingual by default;                                 or local model       │  ⌃⌘Z undo · ⌃⌘R raw
                                   per-app languages)                                       (offline/private)    ▼
                                                                     ▲                                       you fix a word?
                                                                     └──────────────── learned ──────────────────┘
```

## Contents

- [What it does](#what-it-does)
- [Requirements](#requirements)
- [Install](#install)
- [Using it](#using-it)
- [Indian English, Hinglish and Tenglish](#indian-english-hinglish-and-tenglish)
- [AI models: fast, strong, or local](#ai-models-fast-strong-or-local)
- [Learning: your fixes, your profile, your style](#learning-your-fixes-your-profile-your-style)
- [Meetings](#meetings)
- [Settings](#settings)
- [Privacy](#privacy)
- [Troubleshooting](#troubleshooting)
- [Development](#development)
- [Not done yet](#not-done-yet)

## What it does

| Feature | How it works |
|---|---|
| Hold a key to talk, release to insert | Hold **⌥ Option** (either side, or pick one) — or the **fn / 🌐** key or a **mouse side button** if you turn that on |
| Hands-free mode | **Double-tap ⌘** and keep talking; **tap ⌘** to finish, **Esc** to cancel. Optionally stops by itself after a few seconds of silence |
| Live preview | The words appear in the pill at the bottom of the screen as you speak |
| Voice commands | End with **"send it"** to press Return after inserting, **"delete that"** to drop the last sentence, say **"stop listening"** or **"cancel dictation"** in hands-free |
| Translate | Hold **⌥ + ⇧** and speak any language (Telugu, Hindi, a mix…) — the translation is typed (English by default) |
| Undo / raw | **⌃⌘Z** removes the last dictation; **⌃⌘R** swaps it for exactly what you said |
| AI auto-edits | Removes "um/uh", applies "at 2, no wait, 3" → "at 3", fixes punctuation, formats lists, writes numbers/emails/URLs properly |
| Smart model choice | Everyday dictation on **Claude Haiku 5.5** (fast, cheap); Command Mode, translation, replies and long or tangled dictation on **Claude Sonnet 5.5**; automatic fallback between them |
| Offline / private AI | A local model through **Ollama** or **llama.cpp** — when offline, for apps you mark "no cloud AI", or always |
| Indian English | British-style spelling, lakh/crore, ₹, day-first dates; Indian expressions kept ("prepone", "today itself") |
| Hinglish / Tenglish | Recognised with Apple's **Indian multilingual** model; Hindi/Telugu words repaired and kept as spoken, never translated, in English letters or their own script |
| Per-app language | e.g. WhatsApp → Telugu, Mail → English (India) — all on-device |
| Reply mode | In mail and chat apps, VoiceFlow reads the conversation on screen so replies match its tone and names |
| Learns from your fixes | Fix a misheard word after dictating ("Aditi" → "Adithi") and it's right from then on |
| Voice profile | About once a day, your history is analysed for the names, terms and Hindi/Telugu words you use |
| Style learning | Learns how you write in each kind of app (email vs WhatsApp) from your history and your rewrites |
| Meetings | Record a meeting or long voice note → summary, decisions and action items saved as Markdown |
| Context awareness | Reads the app you're in and the text before your cursor, so sentences continue naturally |
| Styles per app | Formal / Casual / Very casual / Technical, per category (email, work chat, personal chat, code, AI chats, other) |
| Command Mode | Select text, hold **⌥ + ⌃**, say "make this more concise" / "turn this into bullets"; with nothing selected it writes new text |
| Dictionary & snippets | Vocabulary, forced replacements, and spoken snippets ("my calendar link" → the exact link) |
| Per-app privacy | For any app: no screen context, no history, no cloud AI, no learning. Password managers are private by default |
| Keychain | API keys are stored in your login keychain, not in the settings file |
| History & stats | Search, copy and delete past dictations; words today, total words, average WPM |
| Starts at login | Adds itself to Login Items, so it's there after every restart |

## Requirements

- macOS 26 or later (uses Apple's on-device `SpeechAnalyzer`), Apple silicon recommended
- Swift 6 toolchain — the Xcode Command Line Tools are enough (`xcode-select --install`)
- Recommended: an [Anthropic API key](https://console.anthropic.com) for AI editing, translation, Command Mode, the voice profile and meeting notes
- Optional: [Ollama](https://ollama.com) or llama.cpp's `llama-server` with a 7–14B model (e.g. `ollama pull qwen3:8b`) for offline editing

## Install

```bash
git clone https://github.com/ikppramesh/voiceflow.git
cd voiceflow
make install        # builds VoiceFlow.app, moves it to ~/Applications, launches it
```

`make install` moves the app rather than copying it, so there is only ever one VoiceFlow on your Mac (`~/Applications/VoiceFlow.app`).

On first launch the Settings window opens. Grant:

1. **Microphone** — to hear you while you dictate.
2. **Accessibility** — to notice ⌥ and ⌘ in any app, paste into the focused field, see the words you fix, and read reply context.
   System Settings → Privacy & Security → Accessibility → enable **VoiceFlow**. If it isn't listed, click **+** and pick `~/Applications/VoiceFlow.app`.

Then, in **Settings → AI Editing**, paste your Anthropic API key (it's saved to your keychain). Without a key VoiceFlow still works — with local AI if you set it up, otherwise basic offline cleanup.

### Keep permissions across rebuilds

macOS ties permissions to the app's code signature, and an ad-hoc signature changes on every build. Sign with a stable identity instead — one you already have:

```bash
security find-identity -v -p codesigning                   # list your identities
VOICEFLOW_SIGN_IDENTITY=<identity name or SHA-1> make install
```

or a local self-signed one created once:

```bash
./scripts/create-signing-cert.sh   # creates "VoiceFlow Local Signing" in your login keychain
make install                       # picked up automatically
```

### Uninstall

```bash
make uninstall                                          # quits and removes ~/Applications/VoiceFlow.app
rm -rf ~/Library/Application\ Support/VoiceFlow          # optional: settings, history, learned words
```

## Using it

| Do this | To |
|---|---|
| Hold ⌥, speak, release | Dictate |
| Double-tap ⌘, speak as long as you like, tap ⌘ | Hands-free dictation |
| Say "stop listening" (hands-free) | Finish and insert without touching the keyboard |
| End with "send it" | Insert, then press Return (send the message) |
| End with "delete that" | Drop the sentence you just said |
| Esc, or "cancel dictation" | Cancel, nothing is inserted |
| Hold ⌥ + ⇧, speak any language | Insert the translation |
| Select text, hold ⌥ + ⌃, speak an instruction | Rewrite the selection |
| Hold ⌥ + ⌃ with nothing selected | Have Claude write text at the cursor |
| ⌃⌘V | Paste the last dictation again |
| ⌃⌘Z | Remove the last dictation |
| ⌃⌘R | Replace the last dictation with exactly what you said |
| Menu bar → Record a Meeting… | Record, then get notes |
| Fix a word right after dictating | VoiceFlow learns it ("Learned: … → …") |

Shortcuts keep working:

- **⌥** — press another key, modifier or mouse button while holding ⌥ and the recording is silently discarded, so ⌥-arrow and ⌥-click behave normally.
- **⌘** — only two clean, quick taps of ⌘ on its own start hands-free. ⌘C, ⌘Tab, ⌘-click or holding ⌘ never do, and they don't stop a hands-free session either.
- **fn / mouse button** — if you choose one as an extra push-to-talk key, set *System Settings → Keyboard → Press 🌐 key to → Do Nothing*; a chosen mouse button no longer goes "back" in browsers.

## Indian English, Hinglish and Tenglish

Out of the box VoiceFlow assumes you write Indian English and mix in Hindi and Telugu.

**Recognition.** While Hindi/Telugu mixing is on, speech is recognised with Apple's on-device **Indian multilingual** model (`mul-IN`), which hears code-mixed speech far better than English (India). Measured on the same Hinglish recording:

| Said | English (India) heard | Indian multilingual heard |
|---|---|---|
| yaar | yar | yaar |
| theek hai | theek, hey | thik Hai |
| kal | call | Kal |
| three, no wait, four | tree, no wait, four | 3, no wait 4 |
| acha, chala baagundi | Chacha, Chala Bhagandhi | acha Chala bagandi |

For plain English the two are about equal. You can pick any recognition language in **Settings → Transcription**, or set one per app (Telugu for WhatsApp, Hindi, English (India), English (US)…). The Hindi and Telugu models also write in English letters ("chaalaa bagundi andi", "thik hai yaar").

**Indian English output**

| You say | You get |
|---|---|
| "five lakh rupees" | ₹5 lakh |
| "one lakh fifty thousand" | 1,50,000 |
| "the twenty eighth of november" | 28 November |
| "please prepone the meeting to today itself" | Please prepone the meeting to today itself. |

Spelling is British-style (colour, organise, centre); Indian usage and slang — prepone, do the needful, revert, kindly, out of station, timepass, jugaad, pakka, scene, bindaas, "na?" — are kept as spoken.

**Hinglish and Tenglish repair.** Claude recovers the words actually said from the sound and the sentence around them, and never translates:

| Recogniser heard | You get (English letters) | You get (own script) |
|---|---|---|
| thik Hai yaar, I'll send it call | Theek hai yaar, I'll send it kal. | ठीक है यार, I'll send it कल. |
| imhendi, everything ok? | Emaindi, everything OK? | ఏమైంది, everything OK? |
| Chala bagandi and he, thanks | Chala baagundi andi, thanks. | చాలా బాగుంది అండి, thanks. |

Honorifics stay attached ("Ravi garu", "Sharma ji") and sentence endings stay ("come fast ra", "send it na"). Configure it in **Settings → Transcription → Indian English & mixed languages**.

## AI models: fast, strong, or local

**Automatic (default).** Each dictation goes to the model it needs:

| Job | Model |
|---|---|
| Ordinary dictation | **Claude Haiku 5.5** — fastest, ~20× cheaper than Sonnet, thinking off |
| Command Mode, translation, replies with conversation context, 60+ words, tangled self-corrections, Hindi/Telugu in their own script | **Claude Sonnet 5.5** |
| Haiku declines, is busy, or its reply is cut off | retried on Sonnet |
| No network, or the app is marked "no cloud AI" | the local model, if set up — otherwise basic offline cleanup |

The voice profile and meeting notes use Sonnet. You can change either model in **Settings → AI Editing** (Opus 5.5 is available for complex jobs), or switch to one fixed model. The instructions sent with each request are prompt-cached, so repeat requests are cheaper and faster.

**Local AI.** Point VoiceFlow at Ollama (`http://127.0.0.1:11434/v1`) or `llama-server` (`http://127.0.0.1:8080/v1`), click **Find models**, and choose when to use it: *when offline and for "no cloud AI" apps*, or *always*. On an Apple-silicon Mac a warm 14B model takes about a second per dictation; it handles cleanup and self-corrections well, but repairs Hinglish/Tenglish words less reliably than Claude.

## Learning: your fixes, your profile, your style

**Your fixes.** After inserting, VoiceFlow watches that field for up to a minute. Fix a word and it remembers:

- picked up when you press Return (read just before the app sends), move to another field, start your next dictation, or after a minute;
- a fix is a small 1–3 word change that looks like a mishearing ("Aditi" → "Adithi", "tick hai" → "theek hai", "there" → "their"); rewrites, changes of mind ("Monday" → "Tuesday"), punctuation and added text aren't;
- if the wrong word isn't real English it's replaced **every time**; if it is ("sorry" → "sare") it's a **hint** Claude applies only when the sentence fits;
- change a fix back and it's forgotten. Review everything in **Settings → Dictionary → Learned from your edits**.

**Your voice profile.** About once a day (or **menu bar → Rebuild My Voice Profile**), Sonnet reads your recent dictations and lists the names, terms and Hindi/Telugu words you use, spelled your way. They're given to the recogniser and to Claude. Remove any word in **Settings → Dictionary → Voice profile**.

**Your style.** The same pass writes a short style note per kind of app ("WhatsApp: casual, mostly lowercase, Tenglish, 🙏 at the end"). When you reword a dictation substantially, VoiceFlow keeps the before/after as an example (five per kind of app) and shows Claude the latest three next time. Edit notes or forget examples in **Settings → Dictionary → Writing style**.

## Meetings

**Menu bar → Record a Meeting…** starts an on-device recording of everything your microphone hears, with a live transcript and timer in the pill. **Stop Meeting & Write Notes** turns it into:

- a title and summary,
- action items (with owners when they were said), decisions and key points,
- the full transcript,

saved as Markdown in `~/Documents/VoiceFlow Meetings/` (change the folder in settings) and opened, and added to History. Dictation is paused while a meeting records. It records the microphone only — for a call, the other side is captured only if it plays through your speakers.

## Settings

| Tab | What's there |
|---|---|
| **General** | Permissions, which Option key, extra push-to-talk key (fn / mouse button), live preview, voice commands, hands-free silence auto-stop, translation language, sounds, mute audio, clipboard, history, the bottom dot, open at login |
| **Transcription** | Engine (Apple on-device / Whisper API / whisper.cpp), recognition language, **recognition language per app**, **Indian English & mixed languages** |
| **AI Editing** | API key, **automatic models** (everyday + complex) or one fixed model, cursor context, **conversation context for replies**, **local AI**, style per app category, custom instructions |
| **Dictionary** | **Voice profile**, **writing style**, vocabulary, learned fixes, replacements, snippets |
| **Privacy** | **Per-app rules** (no screen context / history / cloud AI / learning) and where everything is stored |
| **History** | Search, copy and delete past dictations; stats |

## Privacy

- **API keys** live in your login keychain. Settings, learned words and style examples live in `~/Library/Application Support/VoiceFlow/config.json`, history in `history.json` (both readable only by you).
- **Audio** never leaves your Mac with the on-device engine (the default), including meetings.
- **Sent to Claude** for editing: the transcript, app name, your vocabulary and learned fixes, style notes and examples for that kind of app, and — if enabled — the ~600 characters before your cursor and, in mail/chat apps, the visible conversation. The voice profile sends recent dictations (not from "no cloud AI" apps); meeting notes send the meeting transcript.
- **Per-app rules** turn each of these off for any app; password managers and Keychain Access are private by default. With local AI set to *always*, no text leaves your Mac at all.
- **Password fields** are never read, watched or saved. Nothing is recorded unless you're holding the key, in hands-free mode or recording a meeting.

## Troubleshooting

| Problem | Fix |
|---|---|
| Nothing happens when I hold ⌥ | Accessibility isn't granted. Enable VoiceFlow in System Settings → Privacy & Security → Accessibility, then quit and reopen it from the menu bar |
| Accessibility is on but not working after a rebuild | The signature changed. Remove VoiceFlow from the list, add it again, and use a stable signing identity (see [Install](#keep-permissions-across-rebuilds)) |
| Hindi/Telugu words come out as English nonsense | Add an Anthropic key — the repair happens in Claude. Or set the app's recognition language to Telugu/Hindi |
| No live preview / "stop listening" does nothing | Those need the Apple on-device engine (Settings → Transcription) |
| Local AI: "isn't running" | Start Ollama (`ollama serve`) or `llama-server`, then **Find models** in Settings → AI Editing |
| Hands-free starts when I don't want it | Only two quick taps of ⌘ on its own start it; press Esc to cancel |
| ⌃⌘Z says it can't undo | You typed after the dictation in an app that doesn't expose its text — use ⌘Z in the app |
| It learned a wrong fix or word | Delete it in Settings → Dictionary, or change the word back once |
| The menu-bar or Finder icon looks old | macOS caches icons: run `killall Dock Finder` |

`make selftest` prints permission, engine, language, model and key status.

## Development

```bash
make check      # unit checks for the core logic (swift run voiceflow-checks)
make app        # build build/VoiceFlow.app (without installing)
make install    # build, move to ~/Applications, launch
make icon       # redraw the app icon and menu-bar glyph (scripts/make-icon.swift)
make selftest   # print permission / engine / language / model / key status
make run        # build and launch from build/

# Try the pipeline from the command line (after `make app`, or on ~/Applications/VoiceFlow.app):
VoiceFlow.app/Contents/MacOS/VoiceFlow --transcribe sample.aiff --app net.whatsapp.WhatsApp
VoiceFlow.app/Contents/MacOS/VoiceFlow --transcribe sample.aiff --locale te-IN --local   # Telugu model + local AI
VoiceFlow.app/Contents/MacOS/VoiceFlow --cleanup "um so lets meet at 2 no wait 3" [--no-ai]
say -v Aman -o sample.aiff "okay yaar, theek hai, I'll send it kal"                     # make test audio
```

```
Sources/
  VoiceFlowCore/            pure logic, no UI
    HotkeyStateMachine    hold ⌥ / double-tap ⌘ / ⌥⌃ command / ⌥⇧ translate / shortcut detection
    DictationPipeline     replacements + learned fixes → voice commands → snippets → AI (Haiku/Sonnet/local) → spacing
    ModelRouting          which jobs go to the fast model and which to the strong one
    PromptBuilder         system prompts and context (dictation, Command Mode, translation, replies, style)
    LanguageSupport       Indian English rules, Hinglish/Tenglish, recognition languages, per-app languages
    CorrectionLearning    diff inserted vs. edited text, judge fixes, merge into learned words
    VoiceProfile          voice-profile prompt and parsing, style notes and rewrite examples
    VoiceCommands         "send it", "delete that", "stop listening", "cancel dictation"
    MeetingNotes          meeting-notes prompt, parsing and Markdown
    ClaudeRewriter        Messages API over HTTP: structured output, prompt caching, fallbacks
    LocalRewriter         Ollama / llama-server (OpenAI-compatible) client
    Privacy, Secrets      per-app rules; keychain storage for API keys
    TextProcessing, AppClassifier, Config, History, WAVEncoder
  VoiceFlow/                the menu-bar app
    App/                  AppController (the dictation flow), MeetingRecorder, settings, CLI, login item
    System/               CGEventTap hotkeys, paste + clipboard restore, Accessibility (context, conversation,
                          selection), EditWatcher (learning), permissions
    Audio/                AVAudioEngine capture and level metering
    Transcription/        Apple SpeechAnalyzer (live, multi-language), Whisper API, whisper.cpp
    UI/                   flow pill (live preview, modes), settings window, menu-bar item
Tests/VoiceFlowChecks/      unit checks (a plain executable: the Command Line Tools
                          don't ship working XCTest / swift-testing macros)
scripts/                    build-app.sh, create-signing-cert.sh, make-icon.swift
```

The icon is drawn entirely in code by `scripts/make-icon.swift`: a "voice reactor" — neon voice bars in cyan → violet → magenta burning at the core of a holographic HUD ring, with tick marks, an orbiting light and corner brackets on a deep-space panel.

## Not done yet

- Capturing the other side of calls in meeting mode (system audio)
- AirPods squeeze as push-to-talk (macOS has no public API for it)
- Automatic language detection with the on-device engine (pick a language, set one per app, or use a Whisper engine)
- Notarized release builds
