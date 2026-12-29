// Regenerates the offline validator from the checked-out source of truth.
// Run npm ci here and in the pinned fddm checkout before regenerating.
// Public-repository modification: standalone esbuild and FDDM_DIR/output overrides.
import fs from 'node:fs';
import path from 'node:path';
import {execFileSync} from 'node:child_process';
import {createRequire} from 'node:module';
import {fileURLToPath, pathToFileURL} from 'node:url';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const fddm = path.resolve(process.env.FDDM_DIR || path.join(root, '.dependencies/fddm'));
const lib = path.join(fddm, 'scripts/lib');
const require = createRequire(import.meta.url);
const {build} = require('esbuild');
const toolsRequire = createRequire(import.meta.url);
const urlParser = toolsRequire.resolve('whatwg-url');
const urlEncoding = path.join(path.dirname(urlParser), 'lib', 'encoding.js');
const schemas = fs.readdirSync(path.join(fddm, 'schemas'), {recursive: true})
    .filter(name => name.endsWith('.schema.json')).sort();
const output = process.env.NEXTTIME_VALIDATOR_OUT ? pathToFileURL(path.resolve(process.env.NEXTTIME_VALIDATOR_OUT)) : new URL('../Core/Sources/NextTimeReleaseCore/Resources/fddm-validator.js', import.meta.url);
const revision = execFileSync('git', ['-C', fddm, 'rev-parse', 'HEAD'], {encoding:'utf8'}).trim();
if (!fs.existsSync(path.join(lib, 'schema-v4.mjs'))) {
    throw new Error('Missing content v4 support. Apply Tools/fddm-v4.patch to the pinned checkout as described in docs/DEVELOPMENT.md.');
}
const modified = execFileSync('git', ['-C', fddm, 'status', '--porcelain', '--', 'scripts/lib', 'schemas'], {encoding:'utf8'}).trim();
const stub = `function unavailable(){ throw new Error('Node file access is unavailable'); }
export const openSync=unavailable, closeSync=unavailable, readSync=unavailable, writeSync=unavailable,
fstatSync=unavailable, lstatSync=unavailable, mkdirSync=unavailable, mkdtempSync=unavailable,
writeFileSync=unavailable, renameSync=unavailable, linkSync=unavailable, rmSync=unavailable,
fsyncSync=unavailable, readdirSync=unavailable, readFileSync=unavailable, existsSync=unavailable,
resolve=unavailable, join=unavailable, dirname=unavailable, basename=unavailable, relative=unavailable,
imageSize=unavailable, constants={}, randomUUID=unavailable;
export function createHash(algorithm) {
 if (algorithm !== 'sha256') throw new Error('Unsupported hash');
 let input;
 return {update(value){if (typeof value !== 'string' || input !== undefined) throw new Error('Unsupported hash input'); input=value;return this;},
 digest(encoding){if(encoding !== 'hex' || input === undefined) throw new Error('Unsupported hash output');return nativeSHA256(input);}};
}
`;
await build({
    stdin: {resolveDir:lib, contents:`
import {validateManifest} from './nexttime-package.mjs';
import {parseJson} from './json.mjs';
import {jcs,hash} from './catalog.mjs';
import {validatePartitionedContent,expectedEntries,partitionScope,partitionHashes} from './nexttime-partitions.mjs';
import {collectMediaFiles} from './media.mjs';
import {URL as OfflineURL} from 'nexttime-offline-url';
globalThis.URL = OfflineURL;
globalThis.Buffer = {byteLength: nativeUTF8Count};
function result(operation) {
  try { return JSON.stringify({ok:true,value:operation()}); }
  catch (error) { return JSON.stringify({ok:false,message:String(error.message).slice(0,1500)}); }
}
globalThis.verifyCatalog = raw => result(() => {
 const p=parseJson(raw);
 validatePartitionedContent({format:'nexttime.content',schemaVersion:3,public:p,private:null});
 if (collectMediaFiles(p.records).length) throw new Error('Embedded media package required');
 return true;
});
globalThis.inspectManifest = raw => result(() => {
  const manifest = parseJson(raw);
  if (manifest?.containerVersion !== 2 || ![3,4].includes(manifest.contentSchemaVersion)) throw new Error('unsupported-version');
  if (jcs(manifest) !== raw) throw new Error('Manifest must be canonical JCS');
  validateManifest(manifest);
  return manifest.content.public ? collectMediaFiles(manifest.content.public.records) : [];
});
globalThis.createManifest = raw => result(() => {
  const {content, packageId, createdAt} = parseJson(raw);
  const manifest = {format:'nexttime.package',containerVersion:2,contentSchemaVersion:content.schemaVersion,
    packageId,createdAt,generator:{name:'NextTime iOS',version:'1.1'},scope:partitionScope(content),
    partitionsSha256:partitionHashes(content),contentSha256:hash(jcs(content)),content,entries:expectedEntries(content)};
  validateManifest(manifest);
  return jcs(manifest);
});
globalThis.digestJSONs = raw => result(() => parseJson(raw).map(value => hash(jcs(value))));
globalThis.digestJSON = raw => result(() => hash(jcs(parseJson(raw))));
`}, bundle:true, platform:'browser', format:'iife', target:'es2022', outfile:fileURLToPath(output),
    banner:{js:`// Generated from solar-42/fddm ${revision}${modified ? ' + local changes' : ''}. Regenerate with Tools/build-validator.mjs. See licenses.`},
    plugins:[{name:'embed-fddm',setup(build){
        build.onResolve({filter:/^nexttime-offline-url$/}, () => ({path:urlParser}));
        // JavaScriptCore lacks the browser Encoding API. Provide only the UTF-8 operations
        // the URL parser uses, including a decoder that preserves the BOM.
        build.onLoad({filter:/[/\\]encoding\.js$/}, args => {
            if (args.path !== urlEncoding) return;
            return {contents:`module.exports = {
                utf8Encode: string => Uint8Array.from(nativeUTF8Encode(string.toWellFormed())),
                utf8DecodeWithoutBOM: bytes => nativeUTF8Decode(Array.from(bytes))
            };`};
        });
        build.onResolve({filter:/^(node:.*|image-size)$/}, args => ({path:args.path,namespace:'local-bridge'}));
        build.onLoad({filter:/.*/,namespace:'local-bridge'}, () => ({contents:stub}));
        build.onLoad({filter:/\/scripts\/lib\/(catalog|nexttime-package)\.mjs$/}, args => {
            let contents = fs.readFileSync(args.path, 'utf8');
            if (args.path.endsWith('/catalog.mjs')) {
                const line = /^for\(const file of .*ajv\.addSchema.*$/m;
                if (!line.test(contents)) throw new Error('Schema loader changed');
                const imports = schemas.map((name,i) => `import schema${i} from ${JSON.stringify(path.join(fddm,'schemas',name))};`);
                contents = imports.join('\n') + '\n' + contents.replace(line, schemas.map((_,i)=>`ajv.addSchema(schema${i});`).join('\n'));
            } else {
                if (!contents.includes('function validateManifest(m)')) throw new Error('Missing manifest validator');
                contents = contents.replace('function validateManifest(m)','export function validateManifest(m)');
            }
            return {contents,resolveDir:lib};
        });
    }}]
});

const notices = new URL('../Core/Sources/NextTimeReleaseCore/Resources/Notices/', import.meta.url);
for (const [name, license] of Object.entries({
    'whatwg-url': 'LICENSE.txt',
    'tr46': 'LICENSE.md',
    'webidl-conversions': 'LICENSE.md',
    'punycode': 'LICENSE-MIT.txt'
})) {
    fs.copyFileSync(new URL(`./node_modules/${name}/${license}`, import.meta.url), new URL(`${name}.txt`, notices));
}
