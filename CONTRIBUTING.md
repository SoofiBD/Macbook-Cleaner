# Contributing

```bash
swift test                  # everything, in a throwaway home folder
scripts/build-app.sh        # dist/Clean Mac.app
```

To try the app without touching your own files:

```bash
scripts/demo-home.sh /tmp/demo
CLEANMAC_HOME=/tmp/demo "dist/Clean Mac.app/Contents/MacOS/Clean Mac"
```

## Adding a place to clean

Add an entry to `Rules.swift` and its Turkish text to `Resources/tr.lproj`. Choose the cost honestly:

- `nothing`: it comes back on its own and nobody notices.
- `time`: it can be downloaded or built again. Check that no login, setting or locally made file lives in the same folder. If one does, list only the safe subfolders.
- `yours`: anything else, or when in doubt.

## Ground rules

- Only `Cleaner` changes the disk. A new check needs a test that fails without it.
- No dependencies and no network code.
- Explain things in the interface the way you would to a friend, without technical words where a plain one exists.
