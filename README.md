# Plasma

The clipboard that never forgets and never bloats. A menu-bar clipboard history for the Mac: everything you copy is kept and searchable until you delete it.

> **Vibe-coded for personal use.** Built with AI (Claude Code) for myself and shared as is: no support, no warranty.

Issues and pull requests are welcome, though I may be slow to respond.

Free and open source (MIT). Everything stays on your Mac: Plasma makes no network connections.

## Install

Needs macOS 15 or later (Apple silicon or Intel).

1. [Download Plasma.dmg](../../releases/latest/download/Plasma.dmg) and open it.
2. Drag Plasma to Applications, then open it from there. It lives in the menu bar.
3. Plasma isn't notarized by Apple, so macOS blocks it the first time. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

To paste for you, Plasma needs **Privacy & Security → Accessibility**. Without it, ↵ copies and you press ⌘V yourself.

## Use

Press **⇧⌘V** (changeable in Settings) or click the menu-bar icon, type to search, press ↵ to paste.

| | |
|---|---|
| ↵ / ⇧↵ / ⌥↵ | paste / copy only / paste as plain text |
| ⇧↓ ⇧↑ or ⌘-click | pick several clips; ↵ pastes them one per line |
| ⌘1 – ⌘9 | paste that row |
| ⌘P | pin (pins stay on top and survive Clear) |
| ⌘⌫ / ⌘Z | delete / bring it back |
| ⌘T | paste it changed: tidy JSON, link without tracking, case, URL or Base64 coding |
| ⌘Y / ⌘O | Quick Look / open |
| ⌘, | Settings |

Search forgives typos, and finds images by the text in them. Filters: `is:image` `is:file` `is:link` `is:color` `is:code` `is:email` `is:text` `is:pinned` `is:today` `is:yesterday` `is:week`, and `from:safari` for an app.

Plasma keeps text (up to 1 MB per clip, with its formatting), images (up to 50 MB) and copied files (their paths only).

## Privacy

- History and images are encrypted on disk (AES-256), with a key file only your account can read.
- Passwords and API keys are saved hidden. By default they're removed once pasted, or after 10 minutes, and cleared from the clipboard. Settings can keep them or never save them.
- Copies that password managers mark as private are never saved, and neither are copies from apps you ignore (Keychain Access and Passwords by default).
- Settings can delete clips older than a day, a week, a month, 3 months or a year. Pinned clips are always kept.

## Build

```sh
scripts/build-app.sh         # needs Xcode with Swift 6
scripts/build-app.sh --dmg   # also makes .build/Plasma.dmg for a release
swift test
```

## Uninstall

Quit Plasma, delete Plasma.app, and delete `~/Library/Application Support/Plasma`.
