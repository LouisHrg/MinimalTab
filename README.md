# MinimalTab

MinimalTab is a tiny open-source macOS app switcher built with Swift and AppKit.

It aims to feel close to the built-in macOS app switcher, while staying deliberately minimal:

- `Option+Tab` opens the switcher
- hold `Option` and press `Tab` to move forward
- hold `Option+Shift` and press `Tab` to move backward
- apps with multiple windows appear multiple times, once per window
- release `Option`, press `Return`, or press `Space` to activate the selected app
- press `Escape` to cancel

`Command+Tab` is intentionally not used by default because macOS owns that shortcut.

## Requirements

- macOS 13 or later
- Swift toolchain

## Build

```sh
swift build -c release
```

## Build as a macOS app

```sh
make app
open .build/MinimalTab.app
```

For development:

```sh
make run
```

## Notes

This is a clean, small implementation. It does not copy code from AltTab and does not try to match AltTab's full feature set.

Window-level switching uses the macOS Accessibility API. On first launch, macOS may ask you to grant Accessibility permission to MinimalTab.

MinimalTab does not show thumbnails or handle Spaces like AltTab. It stays intentionally small.
