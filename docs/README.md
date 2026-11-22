# Documentation

Start with the [repository map](../README.md) and [runnable examples](../examples/README.md).
Paths in commands are relative to the repository root unless a guide says otherwise.

| Topic | Guide |
| --- | --- |
| Public Docusaurus website and editable demos | [Website development](../website/README.md) |
| Document contract and native integration design | [Technical design](design/native-ui-technical-design.md) |
| Shared engine ownership and migration decisions | [Rust sharing](design/rust-sharing-plan.md) |
| Browser SDK, React integration and playground | [Web guide](../web/README.md) |
| Component architecture and approved scope | [Component design](design/relo-ui-components-design.md) |
| Animation and transition contract | [Motion design](design/relo-ui-motion-design.md) |
| Android setup | [Android development](development/android.md) |
| iOS setup and hosting | [iOS README](../ios/README.md) |
| Backend and shared authoring | [Backend README](../backend/README.md), [authoring guide](examples/authoring.md) |
| Optional interactive assistant | [AI chat](examples/ai-chat.md) |
| Airbnb and Steam examples | [Reference applications](examples/components-reference-apps.md) |
| Commands and coverage limits | [Testing](testing/README.md), [UIKit parity](testing/ios-parity-matrix.md) |
| Performance methodology and recorded measurements | [Performance](testing/performance.md), [motion verification](testing/motion.md) |
| Open source readiness and package registry checks | [Release audit](development/open-source-release.md) |
| Generated output and persistent local state | [Artifacts and cleanup](development/artifacts.md) |

The [original website plan](design/documentation-website-plan.md),
[learning overhaul](design/documentation-learning-overhaul-plan.md), and
[web implementation plan](design/web-platform-plan.md) record design history.
Design documents retain API sketches and historical implementation decisions.
For executable setup and current package APIs, use the package READMEs and source.
Recorded measurements describe the environment and revision that produced them;
they are not a substitute for running the current checks.

- [Web SDK release checks and upgrade policy](testing/web-release.md)
