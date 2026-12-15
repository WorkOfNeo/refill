<img src="Resources/icon.png" width="96" alt="">

# Refill

Autofill for the Mac that belongs to you, not to your browser. Press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> on a web form:

- **The form is empty:** Refill lists the fields it has values for. Press <kbd>↩</kbd> to fill them.
- **You filled in the form yourself:** press the same keys, and <kbd>↩</kbd> saves what you typed for next time.

<img src="docs/panel.png" width="820" alt="The Refill panel, ready to fill five fields, and then offering to save three new ones">

No browser extension, no account, no AI. One set of saved values works in Chrome and Safari.

## Install

1. Download `Refill.zip` from [Releases](../../releases), unzip it and move Refill to Applications.
2. Open it. Refill isn't notarized by Apple yet, so macOS stops it the first time: go to **System Settings › Privacy & Security** and choose **Open Anyway**.
3. Turn on Refill under **Accessibility** when it asks. That is how it reads and fills the page.

Needs macOS 14 or later. After an update, macOS may ask you to allow Accessibility again.

## What it does

- **Knows what a field means.** "Surname", "Efternavn" and `lname` all use the same slot. Other fields get a slot named after their label. Labels are recognised best in English and Danish, with common German, French, Spanish, Dutch and Nordic ones.
- **Fits the answer to the form.** One date of birth fills a single box, a date picker, or separate day, month and year. "Denmark" finds "Danmark" or "DK" in a menu.
- **Keeps several values per slot,** such as a work and a private email, and remembers which one each site got.
- **Shows where a value goes.** Point at a row and the field lights up on the page.

| Key in the panel | |
| --- | --- |
| <kbd>↩</kbd> | Fill, or save when there is nothing to fill |
| <kbd>⌘</kbd><kbd>S</kbd> | Save |
| <kbd>↑</kbd> <kbd>↓</kbd> <kbd>space</kbd> | Move, and include or leave out a field |
| <kbd>⌘</kbd><kbd>Z</kbd> | Undo the fill |
| <kbd>esc</kbd> | Close |

You can change the shortcut in Settings.

## How it finds fields

Browsers describe every page to macOS for screen readers. Refill reads that description, which covers text boxes, number boxes, menus, radio buttons, dates and custom dropdowns, including fields further down the page. It uses the field's label first, then its placeholder, its id, and the text next to it.

No method catches every field on every site. What Refill finds but can't fill is listed in the panel as "Left for you". These are the known gaps:

- Tick boxes are left to you on purpose, because they are often consent.
- Safari's built-in date picker, file uploads, sliders, and fields drawn on a canvas.
- Custom dropdowns that don't tell screen readers what they are.
- Other browsers may work but have not been tested.

## Privacy

- **It never goes online.** There is no networking code. Check with `grep -rE 'URLSession|NWConnection|CFSocket' Sources`, or watch it with a firewall such as LuLu.
- **It reads a page only when you press the shortcut.**
- **Passwords, card numbers, one-time codes and national ID numbers are refused.** It never reads a password box, and it won't save or fill the others. Use a password manager for those.
- **Saved values are encrypted** (AES-GCM) in `~/Library/Application Support/Refill`, with the key in your login keychain.
- **Hidden fields get nothing.** Every field that will be filled is listed first, and fields inside a frame from another site start unticked.

What it can't protect against: malware running under your own user account, and the site you give your details to. Accessibility is a powerful permission, so only install builds you trust, or build it yourself.

To remove everything, delete the app, the folder above, and the "Refill slots" item in Keychain Access.

## Build it yourself

Needs the Xcode 26 command line tools (`xcode-select --install`).

```bash
scripts/build.sh --install
```

| | |
| --- | --- |
| `scripts/test.sh` | Runs the tests |
| `Sources/RefillCore` | Recognising fields, matching answers, the encrypted vault |
| `Sources/Refill` | Reading the browser, the panel and the windows |
| `Tests/Pages/controls.html` | A form with every kind of control, for trying changes by hand |

To recognise more labels, add them in [`Kind.swift`](Sources/RefillCore/Kind.swift) with a test. Pushing a tag such as `v0.1.0` builds and publishes a release.

[MIT licence](LICENSE)
