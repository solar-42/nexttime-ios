# Synthetic file fixtures

These original fictional examples are Apache-2.0 test fixtures, not real concert
listings, personal memories or app-bundled defaults.

- NextTime-Review-Catalog.nexttime: three fictional events, one artist and one
  source record; city-level reference coordinates do not generate venue pins.
- NextTime-Review-Memory.nexttime: one fictional received memory with three
  original text fragments and no media.
- Neither file includes real personal data, external links or third-party media.

Use a clean test installation. The public fixture uses datasetId=fddm and may
replace an existing public snapshot with that identifier after import confirmation.
Do not import it into a daily-use database containing real public catalogs.

Import from Settings → 导入 .nexttime 文件. Public records appear under 演出;
received memories under Settings → 收到的回忆. Receiving another person's
memory must not automatically claim their attendance as the local user's.
