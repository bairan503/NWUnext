# Third-party notices

This application bundles **prism_ui 0.2.0** (https://github.com/chen08209/prism_ui),
licensed under the GNU General Public License v3.0 (see `licenses/prism_ui-LICENSE`).

The bundled copy in `nwu-flutter/third_party/prism_ui` contains one small
compatibility modification in `lib/liquid_glass.dart` (passing the required
`clipBehavior: ui.Clip.antiAlias` argument to `pushClipRSuperellipse`) so the
library compiles with the Flutter 3.50.3 web compiler.

Flutter and Dart are provided by Google under the BSD-style licenses; their
compiled web runtime assets are included under `web/`.

The bundled Noto Sans SC font is a subset distributed under the SIL Open Font
License 1.1 (see `licenses/NotoSansSC-OFL.txt`).

The bundled Material Icons subset is provided by Google under the Apache
License 2.0 (see `licenses/materialicons-LICENSE.txt`).
