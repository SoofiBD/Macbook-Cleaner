# How Clean Mac works

```
Rules ──► Scanner ──► [Finding] ──► Planner ──► Cleaner ──► Receipt
 data     read-only     value       pure        the only      undo and
                                                writer        erase
```

`CleanCore` holds all of this. The app (`CleanMacApp`) and the command line tool (`cleanmac`) are thin layers over it.

| File | Job |
|---|---|
| `Rules.swift` | The places worth looking at, as data. Supporting a new tool is one entry. |
| `Scanner.swift` | Measures those places, then walks the home folder once for build folders, installers and big files. |
| `Planner.swift` | Picks the least costly set that frees a given amount. |
| `Safety.swift` | Decides whether a path may be touched, whether it is in use, and whether Git tracks it. |
| `Cleaner.swift` | Moves to the Trash, moves back, and erases. Nothing else changes the disk. |
| `Apps.swift` | Finds apps and the files that belong to them. |

## What happens before something moves

The scan result is not trusted. For every item `Cleaner` checks again:

1. **Place.** It is inside the home folder or is an app, it is not a top-level folder or an Apple folder, and its parent path contains no links. Only listed subfolders of `~/Library` are allowed.
2. **Use.** Its owner is not running and no process has a file open inside it. If macOS will not say, it counts as in use.
3. **Identity.** The inode and creation time match the scan, so it is the same item and not a new one with the same name.

Then it moves, and the receipt is written before the next item starts. If the receipt cannot be written, the item goes back.

Erasing checks the same identity on the item in the Trash. If you emptied the Trash and later threw away something with the same name, it is left alone. Undo never overwrites something that has appeared in the old place.

## Known limits

- There is a short moment between the checks and the move in which another process could swap the item. The result would still be a move to the Trash, not a deletion.
- Files opened by other users' processes, including root, are not visible to the open-file check.
- An app can map a file into memory and close it. The running-app check covers the usual case.
- Files that are APFS clones of each other are counted at full size, so erasing them can free less than shown.
- An ad hoc signed app gets a new identity on every build, so macOS asks for Full Disk Access again after you rebuild.
- Apps installed by a package or the App Store may belong to root. If macOS refuses the move, Clean Mac says so and you can drag the app to the Trash in Finder.
- Apps installed with Homebrew are removed, but Homebrew still lists them until you run `brew uninstall --cask`.

## Trying it safely

`CLEANMAC_HOME` points the engine at another folder, Trash included. `scripts/demo-home.sh` fills one with realistic data.
