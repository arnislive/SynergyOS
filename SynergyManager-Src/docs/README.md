# Synergy documentation

This index lists the documentation kept in this repository, grouped by who it's for.
User guides live on the [Synergy documentation site](https://synergyos.arnislive.com/docs), and Synergy Manager has its own documentation in [the Synergy Manager README](../app/README.md).

## Using Synergy

- [Updating Synergy](upgrading.md): how Synergy Manager updates an installed Synergy and what the update keeps.
- [Moving Windows to a newer release](windows-transition.md): how Synergy Manager moves Windows to a newer release before it installs or updates Synergy.
- [Reporting problems](diagnostics.md): how to send a report or export diagnostics, and what the export contains.
- [Windows release policy](windows-release-policy.md): which Windows releases Synergy installs on, and how it checks them.

## How Synergy works

- [Architecture](architecture.md): how the Synergy package, its scripts and Synergy Manager fit together.
- [Synergy package format](package-format.md): the `.synergypkg` file Synergy Manager installs, its manifest and the rules for choices.
- [The front door](front-door.md): how Synergy Manager starts an install through `Install-Synergy.ps1`, and the install modes.
- [Install state](install-state.md): what Synergy records about an install and how an interrupted install resumes.
- [Preparation](preparation.md): how Synergy Manager brings Windows and Microsoft Store apps up to date before Synergy changes anything.
- [Compatibility code and files](compatibility.md): the files and code Synergy keeps only for older installs, earlier releases and other programs, and when each can go.
- [Power-saving policy](power-saving-policy.md): what the **Turn off power saving** choice changes and what it leaves alone.
- [Service and driver startup policy](services-startup-policy.md): why Synergy leaves service startup values at Windows defaults, and the exceptions.
- [Console presentation](console-presentation.md): how Synergy launchers and helpers word and format what they print.

## Contributing

- [Writing style](style.md): the house style for documentation, comments and commit messages.
- [Building](building.md): how to build and verify the Synergy package and cross-build Synergy Manager.
- [Testing](testing.md): the automated checks, the lab VM run and the checks to repeat for a release.
- [SynergyDesktop toggles](catalog/toggles.md): the generated reference of every toggle and its launchers.
- [Install tweaks](catalog/tweaks.md): the generated reference of every tweak the install runs.

## Releasing

- [Releasing Synergy](releasing.md): the steps from a version bump to a published release.
- [Publication contents](publication.md): what belongs in Git, what stays local, and what to review before a release.
- [Release verification matrix](release-verification-matrix.md): the evidence every release needs before it's published.
