# Synergy Manager licence notices

This folder holds the third-party notices that Synergy Manager carries, and the inventory they're generated from.
It's for contributors who change Cargo dependencies or prepare a release.

## What the app carries

`SynergyManager.exe` embeds the project's GNU General Public License, the project credits and AtlasOS attribution, the Apache License 2.0 for the adapted GPUI input example (`GPUI-input-APACHE-2.0.txt`), and `THIRD-PARTY-NOTICES.txt`.

- Open them from **Settings** > **About** > **Licence**.
- Run `SynergyManager.exe --licenses` to open a text copy.
- Run `SynergyManager.exe --licenses <new-file>` to save a copy; the app won't overwrite an existing file.

ISO staging copies the notices into the ISO as well.

## Updating the notices

Run `../tools/Export-DependencyNotices.ps1` after changing Cargo dependencies, and commit what it writes.
With `-Check`, it compares freshly generated text and inventory with the committed files and fails on any notice it can't resolve.
The production build runs that check before it compiles.
