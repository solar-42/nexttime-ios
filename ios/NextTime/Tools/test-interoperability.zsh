#!/bin/zsh
set -eu
cd -- "${0:A:h}/../../.."
export FDDM_DIR="${FDDM_DIR:-$PWD/.dependencies/fddm}"
artifacts=$(mktemp -d "${TMPDIR:-/tmp}/nexttime-interop.XXXXXXXX")
export NEXTTIME_INTEROP_DIR="$artifacts"
node --input-type=module <<'JS'
import {mkdir, readFile, writeFile} from 'node:fs/promises';
import {dirname, join} from 'node:path';
import {pathToFileURL} from 'node:url';
const fddm = process.env.FDDM_DIR;
const {packPackage} = await import(pathToFileURL(join(fddm, 'scripts/lib/nexttime-package.mjs')));
const {privateMediaPath} = await import(pathToFileURL(join(fddm, 'scripts/lib/nexttime-partitions.mjs')));
const {privateFixture} = await import(pathToFileURL(join(fddm, 'tests/fixtures/partitions.mjs')));
const {png} = await import(pathToFileURL(join(fddm, 'tests/fixtures/media.mjs')));
const root = process.env.NEXTTIME_INTEROP_DIR;
const [source] = JSON.parse(await readFile(join(fddm, 'tests/fixtures/catalog.json')));
const records = [source, {schemaVersion:2,id:'55555555-5555-4555-8555-555555555555',kind:'tombstone',revision:2,updatedAt:'2026-11-30T00:00:00Z',sources:[],data:{originalKind:'event',reason:'incorrect',replacedBy:null}}];
const {partition, bytes} = privateFixture();
const asset = partition.content.assets[0];
const mediaPath = join(root, privateMediaPath(asset.blobSha256));
await mkdir(dirname(mediaPath), {recursive: true});
await writeFile(mediaPath, bytes);
const example = JSON.parse(await readFile(join(fddm, 'docs/examples/nexttime-public-media.json')));
const singleEvent = {format:'nexttime.private-partition', schemaVersion:1, scope:example.scope, rootEventIds:example.rootEventIds, content:example.content};
const publicImage = join(root, privateMediaPath(example.content.assets[0].blobSha256));
await mkdir(dirname(publicImage), {recursive: true});
await writeFile(publicImage, png());
await packPackage({privatePartition:singleEvent, privateMediaRoot:root, out:join(root, 'js-single-event.nexttime')});
await packPackage({version:4, privatePartition:{...partition, scope:'library_export', exporterId:partition.content.authors[0].id},
                   privateMediaRoot:root, out:join(root, 'js-library.nexttime')});
await packPackage({records, out:join(root, 'js-public.nexttime')});
await packPackage({records, privatePartition:partition, privateMediaRoot:root, out:join(root, 'js-combined.nexttime')});
JS
swift test --package-path ios/NextTime/Core --scratch-path "${NEXTTIME_SWIFT_BUILD_DIR:-$PWD/.build/core}"
for package in "$artifacts"/swift-*.nexttime; do
    node "$FDDM_DIR/scripts/nexttime.mjs" --action verify --file "$package"
done
print -r -- "交叉验证文件位于 $artifacts"
