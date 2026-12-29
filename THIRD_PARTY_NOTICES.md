# Third-party materials

The root Apache-2.0 license covers original code, tools, tests, documentation and
the reproducible geometric placeholders. It does not relicense dependencies.

| Material | License / notice |
| --- | --- |
| fddm scripts, content v4 compatibility patch and schemas for the offline validator | Apache-2.0; upstream scope in Resources/Notices/fddm-Apache-2.0.txt, attribution in fddm-NOTICE.txt |
| ajv, ajv-formats, fast-deep-equal, fast-uri, json-schema-traverse, require-from-string | MIT; complete notices retained individually |
| canonicalize | Apache-2.0; complete text retained |
| whatwg-url, tr46, punycode | MIT; complete notices retained individually |
| webidl-conversions | BSD-2-Clause; complete notice retained |
| Noto Serif SC title subset | SIL OFL-1.1, including font-specific copyright; full license in App/Fonts/NotoSerifSC-LICENSE.txt |
| esbuild (development tool only) | MIT, distributed by npm; pinned in Tools/package-lock.json |

Resource-notice paths above are relative to
ios/NextTime/Core/Sources/NextTimeReleaseCore/.

The validator originates from fddm development revision
64bca2094152058e19891ccc31a236d8eb3e86c9. It is adapted to bundle schemas,
disable Node filesystem operations and use native local hash/UTF-8 bridges
inside JavaScriptCore. URL parsing validates syntax without fetching a URL.
The original generated bundle is preserved; the rebuild tool was adapted to
use a standalone esbuild installation and configurable fddm/output paths.
[Rebuild instructions](docs/DEVELOPMENT.md) use public fddm commit
`c2f5fc85a6de6c47f2f330c797b8e3d68256d137` plus the Apache-2.0
[compatibility patch](ios/NextTime/Tools/fddm-v4.patch) for content v4.

The title font is a subset supplied by Google Fonts for eight Chinese title
characters; it is bundled locally, not downloaded at runtime. The font remains
under OFL-1.1. See the font README for upstream and subset provenance.

Real event catalogs, photos, videos, lyrics and other imported content are not
part of this source grant. Synthetic fixtures under docs/test-fixtures/ contain
original fictional records only and are provided under Apache-2.0.

An optional offline seed and network updates reproduce the public release files
from [solar-42/fddm](https://github.com/solar-42/fddm) without modification.
The upstream project's original data compilation, to the extent it can be
licensed by its authors, is covered by [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/),
not this repository's Apache-2.0 grant. Third-party material retains its own
terms. NextTime indexes the records locally for display.

The [r8 release](https://github.com/solar-42/fddm/releases/tag/catalog-r8)
credits the contributors to [《房东的猫演出现场记录等资料全集》](https://docs.qq.com/sheet/DQ3JmbHROUWVvSUVo),
including its principal maintainers 蛋黄猫 and Ray, the project maintainer and
other fans who compiled, checked and shared the records. See the upstream
[credits](https://github.com/solar-42/fddm/tree/catalog-r8#特别致谢) and
[data policy](https://github.com/solar-42/fddm/blob/catalog-r8/DATA_POLICY.md).
The source spreadsheet and linked videos are not relicensed by attribution.
