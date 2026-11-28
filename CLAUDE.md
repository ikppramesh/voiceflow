# voiceflow

VoiceFlow: native macOS voice dictation (hold Option, talk, release). Indian English, Hinglish/Tenglish, learns from fixes.

## Layout
- Swift package: `Sources/`, `Tests/`, `Resources/`, `scripts/`, `Makefile`.

## Commands and deploy
- Build and test: `make` / `swift build`, `swift test`. Sign with a stable identity so macOS keeps permissions (see README).
- Uses Claude with prompt caching: keep the system prompt stable.

## Rules for agents
- Never print, commit or paste secrets (.env files, tokens, keys). Secrets live in the macOS Keychain or the host's env settings.
- Don't force-push `main`. Other agents (Beacon, Sentinel, Mint) commit here too: `git pull --rebase` before pushing.
- Keep changes small and focused; verify (build, run, or open the page) before saying something works.
- Owner: Ramesh Inampudi. Write user-facing text in plain, friendly English.
