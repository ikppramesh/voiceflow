<p align="center">
  <img src="Resources/AppIcon.png" width="160" alt="VoiceFlow icon: a microphone whose sound waves turn into lines of typed text">
</p>

<h1 align="center">VoiceFlow</h1>

<p align="center"><b>Voice dictation for macOS.</b> Hold the Option key, talk, let go — and clean, punctuated text appears wherever your cursor is, in any app.</p>

VoiceFlow is a small native menu-bar app you build and run yourself: push-to-talk dictation, AI editing that removes filler words and applies your self-corrections, per-app writing styles, a personal dictionary, snippets, and a voice Command Mode for rewriting selected text.

```
 hold ⌥ ──► microphone ──► speech-to-text ──► Claude edits ──► pasted at your cursor
             (waveform pill)   (on-device)       (fillers, corrections,   (clipboard restored)
                                                  punctuation, lists)
```

## What it does

| Feature | How it works |
|---|---|
| Hold a key to talk, release to insert | Hold **⌥ Option** (either side, or pick left/right) |
| Hands-free mode | **Double-tap ⌘ Command** to keep listening; tap ⌘ once more to finish and insert, **Esc** to cancel. ⌘ shortcuts (⌘C, ⌘Tab) while listening don't stop it |
| Live indicator | A small breathing dot at the bottom of the screen shows VoiceFlow is ready; while you talk it grows into bars that move with your voice |
| AI auto-edits | Claude removes "um/uh", applies "at 2, no wait, 3" → "at 3", fixes punctuation, formats lists, writes numbers/emails/URLs properly |
| Context awareness | Reads the app you're in and the text before your cursor, so sentences continue naturally and names are spelled right |
| Indian English + Hinglish/Tenglish | On by default: recognises English (India), writes British-style spelling, lakh/crore, ₹ and day-first dates, keeps Indian expressions ("prepone", "today itself"). Hindi and Telugu words mixed into your English are recovered and kept, never translated, in English letters or their own script (**Settings → Transcription**) |
| Styles per app | Formal / Casual / Very casual / Technical, per category (email, work chat, personal chat, code, AI chats, other) |
| Command Mode | Select text, hold **⌥ + ⌃**, say "make this more concise" / "translate to Hindi" / "turn this into bullets". With nothing selected it writes new text ("draft a polite reply saying I'm out until Monday") |
| Dictionary | Vocabulary words + forced replacements ("p m s engine" → `pms_engine`) |
| Learns from your fixes | After inserting, VoiceFlow watches the field for a minute. Fix a misheard word ("Aditi" → "Adithi") and it remembers it for next time. Review or delete learned words in **Settings → Dictionary** |
| Snippets | Say "my calendar link" → inserts the exact saved text |
| Paste last transcript | **⌃⌘V** |
| History | Everything you say is kept: **menu bar → Recent Dictations** (click to copy, then ⌘V anywhere) or **History…** (⌘Y) to search all of it, copy the edited or original text, or delete entries. Kept even when inserting fails |
| Stats | Words today, total words, average WPM |
| Mute music while dictating | Optional: mutes system output while you talk |
| Works in every app | Clipboard paste with ⌘V, then your clipboard is put back |

## Requirements

- macOS 26 or later (uses Apple's on-device `SpeechAnalyzer`), Apple silicon recommended
- Swift 6 toolchain — the Xcode Command Line Tools are enough (`xcode-select --install`)
- Optional: an [Anthropic API key](https://console.anthropic.com) for AI editing and Command Mode

## Install

```bash
git clone https://github.com/ikppramesh/voiceflow.git
cd voiceflow
make install        # builds build/VoiceFlow.app, copies it to ~/Applications, launches it
```

On first launch the Settings window opens. Grant:

1. **Microphone** — to hear you while you hold the key.
2. **Accessibility** — to notice the Option key in any app and paste into the focused field.
   System Settings → Privacy & Security → Accessibility → enable **VoiceFlow**.

VoiceFlow adds itself to **System Settings → General → Login Items** the first time the installed copy runs, so it starts every time you log in, including after a restart. Turn this off in **Settings → General → Open VoiceFlow at login**.

Then, in **Settings → AI Editing**, paste your Anthropic API key. Without a key VoiceFlow still works, using basic offline cleanup (filler removal, "new line", capitalization).

**Keep permissions across rebuilds (recommended for development).** macOS ties permissions to the app's code signature, and an ad-hoc signature changes on every build. Run once:

```bash
./scripts/create-signing-cert.sh   # creates a local "VoiceFlow Local Signing" certificate
make install
```

## Using it

| Do this | To |
|---|---|
| Hold ⌥, speak, release | Dictate |
| Double-tap ⌘ … tap ⌘ | Hands-free dictation (Esc cancels) |
| Select text, hold ⌥ + ⌃, speak an instruction | Rewrite the selection |
| Hold ⌥ + ⌃ with nothing selected | Have Claude write text at the cursor |
| ⌃⌘V | Paste the last dictation again |

⌥ shortcuts keep working: if you press another key, modifier or mouse button while holding ⌥, VoiceFlow silently discards the recording.

## Speech-to-text engines

| Engine | Setup | Notes |
|---|---|---|
| **Apple on-device** (default) | None | Private and free. Streams while you talk, so text is ready ~0.3 s after you let go |
| **Whisper API** (OpenAI or Groq) | API key in Settings | Auto-detects language; audio is uploaded on release |
| **Local whisper.cpp** | `brew install whisper-cpp` + a ggml model | Fully offline Whisper |

AI editing uses Claude (`claude-opus-5-5` by default; Sonnet 5.5 and Haiku 5.5 are selectable — Haiku is the fastest and cheapest). Requests use structured outputs so only the edited text can ever reach your text field.

## Privacy

- Settings and history live in `~/Library/Application Support/VoiceFlow/` (files are readable only by you; API keys are stored in `config.json`).
- With the on-device engine, audio never leaves your Mac. The transcript, app name and (if enabled) the ~600 characters before your cursor are sent to Claude for editing. Turn off **Use the text around my cursor** to send only the transcript.
- Nothing is recorded unless you're holding the key (or in hands-free mode). Password fields are never read and never saved to history.

## Development

```bash
make check      # unit checks for the core logic (swift run voiceflow-checks)
make app        # build build/VoiceFlow.app
make icon       # redraw Resources/AppIcon.icns + menu-bar glyph (scripts/make-icon.swift)
make selftest   # print permission / engine / key status
build/VoiceFlow.app/Contents/MacOS/VoiceFlow --transcribe sample.aiff --app com.tinyspeck.slackmacgap
build/VoiceFlow.app/Contents/MacOS/VoiceFlow --cleanup "um so lets meet at 2 no wait 3"
```

```
Sources/
  VoiceFlowCore/            pure logic, no UI
    HotkeyStateMachine    hold / tap / double-tap / shortcut detection
    DictationPipeline     dictionary → snippets → Claude (or offline cleanup) → spacing
    PromptBuilder         system prompts and context for dictation and Command Mode
    ClaudeRewriter        Messages API over HTTP with structured output
    TextProcessing        offline cleanup, replacements, snippet placeholders
    AppClassifier         app / browser tab → writing category
    Config, History, WAVEncoder
  VoiceFlow/                the menu-bar app
    System/               CGEventTap hotkeys, paste + clipboard restore, Accessibility context, permissions
    Audio/                AVAudioEngine capture and level metering
    Transcription/        Apple SpeechAnalyzer, Whisper API, whisper.cpp
    UI/                   flow pill, settings window, menu-bar item
Tests/VoiceFlowChecks/      unit checks (a plain executable: the Command Line Tools
                          don't ship working XCTest / swift-testing macros)
```

## Not done yet

- Automatic language detection with the on-device engine (pick a language in Settings, or use a Whisper engine)
- Notarized release builds
