# Third-party materials

The root Apache-2.0 license covers original code, tools, tests, documentation and
the reproducible geometric placeholders. It does not relicense dependencies.

| Material | License / notice |
| --- | --- |
| fddm scripts and schemas bundled in the offline validator | Apache-2.0; upstream scope in Resources/Notices/fddm-Apache-2.0.txt, attribution in fddm-NOTICE.txt |
| ajv, ajv-formats, fast-deep-equal, fast-uri, json-schema-traverse, require-from-string | MIT; complete notices retained individually |
| canonicalize | Apache-2.0; complete text retained |
| whatwg-url, tr46, punycode | MIT; complete notices retained individually |
| webidl-conversions | BSD-2-Clause; complete notice retained |
| Noto Serif SC title subset | SIL OFL-1.1, including font-specific copyright; full license in App/Fonts/NotoSerifSC-LICENSE.txt |
| esbuild (development tool only) | MIT, distributed by npm; pinned in Tools/package-lock.json |

Resource-notice paths above are relative to
ios/NextTime/Core/Sources/NextTimeReleaseCore/.

The validator originates from public fddm revision
cf1cc397d716365845d173e34d2df0ff978e4bc5. It is adapted to bundle schemas,
disable Node filesystem operations and use native local hash/UTF-8 bridges
inside JavaScriptCore. URL parsing validates syntax without fetching a URL.
The original generated bundle is preserved; the rebuild tool was adapted to
use a standalone esbuild installation and configurable fddm/output paths.

The title font is a subset supplied by Google Fonts for eight Chinese title
characters; it is bundled locally, not downloaded at runtime. The font remains
under OFL-1.1. See the font README for upstream and subset provenance.

Real event catalogs, photos, videos, lyrics and other imported content are not
part of this source grant. Synthetic fixtures under docs/test-fixtures/ contain
original fictional records only and are provided under Apache-2.0.
