# HalfScreen

Use the left half of an external display on macOS. HalfScreen blacks out the right half, fits regular windows on the left, and lets the pointer skip the gap.

## Usage

Set your monitor to **Extended Display**. If its name differs from `Q27B3S2`, edit `displayName` in [HalfScreen.command](HalfScreen.command). Grant Terminal **Accessibility** access in System Settings.

```sh
./HalfScreen.command --check  # Preview window changes
./HalfScreen.command          # Start
```

Press **Control-C** to stop. Windows keep their new positions and sizes. Full-screen apps and the menu bar still use the entire display.
