# Third-party material

| Material in this repository | Terms and attribution |
| --- | --- |
| Lucide icon data, including upstream Feather material | [Lucide and Feather license texts](components/licenses/LUCIDE.txt). The registry records the upstream revision. Copies in the shared backend carry [the same notices](backend/app/ui/licenses/LUCIDE.txt). |
| shadcn/ui component design and theme material | [MIT license and copyright notice](components/licenses/SHADCN.txt), also included with [the copied backend components](backend/app/ui/licenses/SHADCN.txt). |
| Gradle Wrapper | Apache-2.0. The scripts credit the original authors and the [wrapper JAR](android/gradle/wrapper/gradle-wrapper.jar) carries the license in `META-INF/LICENSE`. |
| Example photography | Unsplash images remain under the [Unsplash License](https://unsplash.com/license). See the [travel](backend/app/static/images/airbnb/README.md), [games](backend/app/static/images/steam/README.md), and [website](backend/app/static/images/documentation/README.md) source records. |

The native and server SDK archives and Python engine wheel carry a Cargo license
inventory, including the MPL-2.0 license and source locations for UniFFI. The web SDK carries notices for the Rust dependencies in its Wasm
build. The npm React integration declares React as a peer dependency. It resolves
React from the consumer's installation. The component CLI wheel carries the
Lucide and shadcn/ui license texts with the registry.
