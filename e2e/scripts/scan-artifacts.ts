// Fails when a file that the e2e workflow uploads holds the MONEI API key.
//
//   node e2e/scripts/scan-artifacts.ts <folder or file>...
//
// Reads MONEI_TEST_API_KEY and E2E_SCAN_CANARY from the environment. The Playwright HTML report packs its data
// as a base64 zip inside index.html, so a plain text search there finds nothing. This script unpacks it.
// The setup spec writes the canary into the report: if the canary is not found, the scan cannot read the report
// and fails too. It prints file names only, never a value.
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { inflateRawSync } from 'node:zlib';

interface Blob {
  name: string;
  data: Buffer;
}

function requireEnv(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) throw new Error(`${name} is not set.`);
  return value;
}

function listFiles(path: string): string[] {
  if (!existsSync(path)) return [];
  if (!statSync(path).isDirectory()) return [path];
  return readdirSync(path).flatMap((name) => listFiles(join(path, name)));
}

// Entries of a zip archive (stored or deflated), read from the central directory.
function unzip(zip: Buffer, zipName: string): Blob[] {
  const end = zip.lastIndexOf(Buffer.from([0x50, 0x4b, 0x05, 0x06]));
  if (end < 0) throw new Error(`${zipName}: no zip end record.`);
  const count = zip.readUInt16LE(end + 10);
  let offset = zip.readUInt32LE(end + 16);
  const entries: Blob[] = [];
  for (let i = 0; i < count; i++) {
    const method = zip.readUInt16LE(offset + 10);
    const compressedSize = zip.readUInt32LE(offset + 20);
    const nameLength = zip.readUInt16LE(offset + 28);
    const extraLength = zip.readUInt16LE(offset + 30);
    const commentLength = zip.readUInt16LE(offset + 32);
    const localOffset = zip.readUInt32LE(offset + 42);
    const name = zip.toString('utf8', offset + 46, offset + 46 + nameLength);
    const dataStart = localOffset + 30 + zip.readUInt16LE(localOffset + 26) + zip.readUInt16LE(localOffset + 28);
    const raw = zip.subarray(dataStart, dataStart + compressedSize);
    if (method !== 0 && method !== 8) throw new Error(`${zipName}/${name}: zip method ${method} is not supported.`);
    entries.push({ name: `${zipName}/${name}`, data: method === 8 ? inflateRawSync(raw) : raw });
    offset += 46 + nameLength + extraLength + commentLength;
  }
  return entries;
}

// The file itself, plus the zips that Playwright embeds as base64 data URLs (the HTML report).
function expand(file: string): Blob[] {
  const data = readFileSync(file);
  const blobs: Blob[] = [{ name: file, data }];
  if (file.endsWith('.zip')) blobs.push(...unzip(data, file));
  if (file.endsWith('.html')) {
    const text = data.toString('utf8');
    for (const match of text.matchAll(/data:application\/zip;base64,([A-Za-z0-9+/=]+)/g)) {
      blobs.push(...unzip(Buffer.from(match[1], 'base64'), `${file} (embedded zip)`));
    }
  }
  return blobs;
}

const key = requireEnv('MONEI_TEST_API_KEY');
const canary = requireEnv('E2E_SCAN_CANARY');
const roots = process.argv.slice(2);
if (roots.length === 0) throw new Error('Name the folders or files to scan.');

const blobs = roots.flatMap(listFiles).flatMap(expand);
const leaks = blobs.filter((blob) => blob.data.includes(key)).map((blob) => blob.name);
const isCanaryFound = blobs.some((blob) => blob.data.includes(canary));

console.log(`Scanned ${blobs.length} files and archive entries under ${roots.join(', ')}.`);
if (leaks.length > 0) {
  console.error(`The MONEI API key is in: ${leaks.join(', ')}`);
  process.exit(1);
}
if (!isCanaryFound) {
  console.error('The scan canary is not in any scanned file, so the scan cannot read the report. Failing.');
  process.exit(1);
}
console.log('No file holds the API key; the canary was found.');
