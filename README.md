# MickClean

A native macOS uninstaller (Swift and SwiftUI). Pick an app, and MickClean finds the app and every file it left around your Mac, then moves them to the Trash. It needs macOS 14 Sonoma or later and runs natively on both Apple silicon and Intel Macs.

## What it searches

It looks for files named after the app's bundle ID or the app's name in all of these places:

- In both `~/Library` and `/Library`: Application Support, Caches, Preferences (including ByHost), Logs and crash reports, launch agents, and plug-ins (Internet, QuickLook, Spotlight, PreferencePanes, Services, Audio)
- `~/Library` only: Containers, Group Containers, Application Scripts, Saved Application State, HTTPStorages, WebKit, Cookies
- `/Library` only: launch daemons, privileged helper tools, and kernel and system extensions
- Your temporary and cache folders under `/var/folders`

It also checks:

- Launch agents and daemons whose program lives inside the app
- Installer receipts (`pkgutil`), which it removes with `pkgutil --forget`

The **Leftover Files** view finds bundle-ID-named files whose app is no longer installed. Nothing in that view is selected by default.

## Safety

- Everything goes to the **Trash**, so you can get it back until you empty it.
- Apple's own apps and anything in `/System` are locked and can't be removed.
- Group containers shared with other apps from the same developer are listed but left unticked.
- System files are removed in one step that asks for your administrator password.

For a complete search, add MickClean in **System Settings → Privacy & Security → Full Disk Access**.

## Build

Run `./build.sh` on a Mac with Apple's Command Line Tools installed (`xcode-select --install`). It produces `build/MickClean.dmg`.
