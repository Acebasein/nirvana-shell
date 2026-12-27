<div align="center">

<img src="docs/assets/nirvana-logo.svg" width="160" alt="Nirvana Shell logo">

# Nirvana Shell

### Where art meets freedom.

An artistic, customizable Wayland desktop shell powered by Quickshell.

![Status](https://img.shields.io/badge/status-development_preview-orange)
![Wayland](https://img.shields.io/badge/Wayland-desktop-blue)
![License](https://img.shields.io/badge/license-GPL--3.0--or--later-green)

</div>

## About

Nirvana Shell is an independent open-source fork of
[Dhrruv Sharma's shell](https://github.com/dhrruvsharma/shell).

It builds upon the original project's artistic desktop experience,
with a focus on multi-monitor usability, customization, portability
and distinctive visual themes.

## Features

- Multi-monitor bars and desktop frames.
- Monitor-aware workspace switcher and application launcher.
- Preferred home display with automatic hotplug fallback.
- Adaptive and configurable screen-edge triggers.
- Monitor-aware settings and supported bar popups.
- Shared home-display behavior for Edge Line and Companion.
- Expanded customization Book with a dedicated multi-monitor chapter.
- Notepad and configurable right-edge actions.
- Weather panel and additional palette customization.

## Kerala Monsoon

Nirvana Shell's first original theme, inspired by the tropical
landscapes and monsoon rains of Kerala.

- Nature-inspired color palette.
- Translucent glass bar.
- Refractive water droplets.
- Painterly monsoon landscape inside the launcher dial.
- Coconut-leaf selection pointer.

The lock screen and remaining session visuals are under development.

## Development Status

Nirvana Shell is currently a development preview, not a stable release.
It isn't ready to be anyone's everyday desktop yet.

It is made for **Arch Linux** with **Hyprland**, and also runs on
Omarchy, where packages are left to Omarchy's own updater.
Niri works too, with fewer features and much less testing.
Other distributions aren't supported.

### Limitations

- The screen doesn't lock when idle, nor before every kind of suspend.
- There is no polkit agent, so apps that ask for administrator rights
  that way fail unless you run an agent of your own.
- The AI chat and the anime, manga and novel readers haven't had a
  security review.
- Screenshots don't work on Hyprland yet.
- Clipboard history isn't collected outside the isolated test environment.
- The installer's `--update` is disabled.
- Fractional scaling and mixed-DPI monitors aren't tested.

The full list is under
[Preview limitations](quickshell/README.md#preview-limitations).

### Good to know

- Window styling, desktop effects, Firefox theming and the Workspace Disc
  are optional, and off until you turn them on.
- Edge Line and Companion use a shared home display.
- Wallhaven API keys are configured individually by users.

## Installation

To try the preview, preferably in a virtual machine or on a spare
computer, see [Installation](quickshell/README.md#installation). The
installer shows its whole plan before changing anything, keeps backups of
what it changes, and can undo it.

If you have a Hyprland, Niri or Matugen config already, the installer
leaves it exactly as it is: no keys, effects or rules are added. The
shell's optional keys are in
[quickshell/references](quickshell/references/README.md), to copy from.

## Roadmap

Before the first public alpha:

- Clean Arch Linux installation and integration testing.
- A polkit agent, and reliable manual, idle and suspend locking.
- Clipboard history with privacy controls.
- A security review of the AI backend and the reader integrations.
- Interruption-safe updates.
- Mixed-DPI and fractional scaling validation.

Alongside and after it:

- Complete Kerala Monsoon.
- Broader Niri testing.
- Additional original desktop themes.

NixOS support is a possible future enhancement. It isn't part of the
alpha, and nothing in the shell or its installer supports NixOS today.

## Acknowledgements

Nirvana Shell would not exist without the creativity and effort
of [Dhrruv Sharma](https://github.com/dhrruvsharma), the original
developer of the shell on which this project is based.

The original Git history, copyright notices, license and
upstream contributor acknowledgements are retained.

See [UPSTREAM.md](UPSTREAM.md) for the original project
documentation and complete upstream credits.

### Fonts

The installer downloads the desktop themes' type from
[Google Fonts](https://github.com/google/fonts), each family under its
designers' own licence: the SIL Open Font License 1.1, or for Special
Elite the Apache License 2.0. The icons are Google's
[Material Symbols](https://github.com/google/material-design-icons)
(Apache License 2.0). [quickshell/fonts.txt](quickshell/fonts.txt) lists
every one with its licence and exact source. The fonts are not part of
this repository, and its licence doesn't apply to them.

## License

Licensed under the GNU General Public License v3.0 or later.

Original copyright (C) 2026 dhrruvsharma.

Nirvana Shell includes modifications developed in December 2026
and is maintained independently of the original project.

See [LICENSE](LICENSE) for the complete license terms.
