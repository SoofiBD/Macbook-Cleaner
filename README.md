# Clean Mac

A free Mac app that frees disk space by asking one question about everything it finds: **what does it cost you if this goes?**

![CI](https://github.com/SoofiBD/Macbook-Cleaner/actions/workflows/ci.yml/badge.svg) ![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue) [![MIT](https://img.shields.io/badge/License-MIT-yellow)](LICENSE)

![The main window: a disk strip with a handle, above a list sorted by cost](docs/screenshot.png)

Your disk is drawn as one strip. Drag the handle to the amount of free space you want, and Clean Mac ticks the least costly things that get you there. Everything goes to the Trash first, and one click puts it back.

| | What it means | Examples |
|---|---|---|
| **Nothing to lose** | Apps make it again on their own | App and browser caches, logs, Xcode build data |
| **Costs a little time** | Downloaded or built again when you need it | npm, Cargo and Gradle packages, `node_modules`, device debugging files |
| **Only you can decide** | Nothing can recreate it, so it is never picked for you | iPhone backups, app archives, big files, data from removed apps |

It also uninstalls apps together with the files they leave around, and keeps a history of every clean-up.

## Install

You need macOS 14 or later and Xcode 16 or its command line tools.

```bash
git clone https://github.com/SoofiBD/Macbook-Cleaner.git
cd Macbook-Cleaner
scripts/build-app.sh
ditto --norsrc --noextattr "dist/Clean Mac.app" "/Applications/Clean Mac.app"
open "/Applications/Clean Mac.app"
```

An app you build yourself opens without a security warning.

Homebrew still installs version 2, the older Bash and browser version, until 3.0 is released.

Clean Mac works without extra permissions. Allow Full Disk Access in System Settings if you want it to see device backups and data that belongs to other apps.

## Command line

The app contains a command line tool. Link it once:

```bash
ln -s "/Applications/Clean Mac.app/Contents/Helpers/cleanmac" /usr/local/bin/cleanmac
```

```
cleanmac                 Show what is using space and what each thing costs to remove
cleanmac free 20GB       Pick the least costly things that free 20 GB, then ask
cleanmac undo            Put back everything from the last clean-up
cleanmac erase           Erase the last clean-up from the Trash, which frees the space
```

## Why you can trust it

- **It cannot delete your files directly.** All changes happen in [Cleaner.swift](Sources/CleanCore/Cleaner.swift), which can move something to the Trash, move it back, or erase something it moved there itself. It never empties your Trash.
- **It leaves open files alone.** Anything an app is using right now is skipped.
- **It never offers build folders that Git tracks.** A `build` or `vendor` folder is listed only when your repository shows that nothing inside it is committed.
- **It is honest about space.** Moving to the Trash frees nothing until you erase it, and the app says so.
- **It stays on your Mac.** No network code, no account, no dependencies.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains how this works and where the limits are.

## Coming from version 2

- Version 2's history is not carried over. Items it moved stay in your Trash until you empty it.
- If you turned on weekly cleaning, its background item stops working once the old script is gone. Clean Mac then lists it under "Broken background items".
- Clearing the DNS cache, purging memory, rebuilding Spotlight and the disk forecast are gone. They did not free space.
- Resetting whole browser profiles, pruning Docker volumes and erasing simulators are gone, because they destroy data that cannot come back. For Docker and simulators the app shows the safe command instead.
- The duplicate finder is gone. On APFS, copies often share the same space, so deleting one may free nothing.

## License

[MIT](LICENSE)
