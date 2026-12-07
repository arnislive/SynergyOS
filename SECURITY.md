# Security policy

SynergyOS changes Windows settings and should be treated like any other system tool. Back up important files and use a supported Windows installation.

## Scope

This policy covers the free SynergyOS project:

- **SynergyOS and Synergy Manager**, licensed under GPL-3.0.
- The SynergyOS playbook package and the scripts it runs.
- This website's SynergyOS pages, release proxy and report intake.

SynergyOS does not require an account, does not sell a licence and does not process payments. Synergy Manager has an optional usage-analytics switch; it is on by default and can be turned off in **Settings**. The playbook itself does not send telemetry.

**Synergy Optimizer is a separate product.** It is paid, proprietary and operated at [optimizer.arnislive.com](https://optimizer.arnislive.com/) with accounts at [auth.arnislive.com](https://auth.arnislive.com/). Its own security policy, terms and privacy policy apply. SynergyOS only adds an optional desktop shortcut to its website; it does not download, install or run an Optimizer binary, and it does not receive Optimizer account or payment data.

## Reporting a vulnerability

Please do not open a public issue with exploit details, credentials or personal data. Report security issues privately to the repository owner through the [support page](https://synergyos.arnislive.com/support) or by email to [support@synergy.arnislive.com](mailto:support@synergy.arnislive.com) with the subject **Security report**.

Include:

- The SynergyOS and Synergy Manager version.
- The Windows build and edition.
- The component involved, such as the manager, a package script, the ISO builder, the website or the report service.
- The smallest reproduction you can share, and the impact you expect.
- Whether you are willing to be credited.

Do not send passwords, licence keys, personal files or unredacted logs. If a report needs a diagnostic archive, remove personal data first or ask for a private upload route.

We will acknowledge the report, investigate it, keep you updated on the fix and credit you if you ask. Please give us reasonable time to release a fix before public disclosure.

## Supported versions

Security fixes are applied to the latest release. Older releases may be removed from the releases page; use the latest published build.

| Version | Supported |
| --- | --- |
| 1.0.0 | Yes |
| Earlier releases | No |

SynergyOS 1.0.0 is the current in-place upgrade baseline. Future 1.x releases are applied over it; earlier release lines are no longer supported.

## Safe use

- Download SynergyOS only from [GitHub Releases](https://github.com/arnislive/SynergyOS/releases) or [synergyos.arnislive.com](https://synergyos.arnislive.com/).
- Verify the published SHA-256 values before importing a package or running a manager build.
- Keep User Account Control on and use an administrator account you control.
- Do not use modified, cracked or unofficial Windows media.
- Keep backups and a recovery method available before changing Windows.

## Related pages

- [Changelog](CHANGELOG.md)
- [Release notes for 1.0.0](docs/releases/v1.0.0.md)
- [Privacy policy](https://synergyos.arnislive.com/legal/privacy)
- [Terms of use](https://synergyos.arnislive.com/legal/terms)
