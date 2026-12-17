# HalfScreen

Use the left half of an external display on macOS. HalfScreen covers the right half in black, fits regular windows on the left, and lets the pointer skip the gap.

## Quick start

Requires Swift and **Accessibility** access for Terminal. Set your monitor to **Extended Display**.

```sh
curl -fsSL https://raw.githubusercontent.com/RangaDoll/halfscreen/refs/heads/main/HalfScreen.command | swift -
```

With one external display, HalfScreen starts automatically. With several, choose a number or press Return for the first. Built-in and mirrored displays are excluded.

| Option | Action |
| --- | --- |
| `--list` | List available displays |
| `--display 2` | Select the second display |
| `--check` | Preview window changes |

Append options after `swift -`. Press **Control-C** to stop. Windows keep their new positions and sizes. Full-screen apps and the menu bar still use the entire display.
