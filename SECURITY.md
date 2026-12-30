# Security

Clean Mac moves files, so a way to make it move or erase the wrong one is a security bug.

These promises are covered by tests in `Tests/CleanCoreTests`:

- Nothing is deleted directly. Items move to the Trash, and only items Clean Mac moved there can be erased.
- Nothing outside the home folder is touched, except apps you uninstall.
- Links are never followed out of an allowed place.
- An item that changed since the scan, or that is in use, is skipped.
- A tampered receipt cannot be used to erase a file outside the Trash.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) lists the known limits.

## Reporting

Please contact the repository owner privately first. Leave out personal paths and receipts, and use a throwaway home folder (`CLEANMAC_HOME`) to reproduce the problem.
