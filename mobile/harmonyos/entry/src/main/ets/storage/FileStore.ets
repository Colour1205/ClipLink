// Step 4 of the build order in ../../../../README.md: local persistence.
// Mirrors windows/ClipLink/Engine/Storage/FileStore.cs — content-addressed blob
// storage keyed by SHA-256 hex hash. Descriptor-only by design: this class
// never embeds file bytes in any message, matching FilePayload.cs's own
// comment to that effect. Chunked streaming (build order step 10) will
// write/read through this same directory.

import fs from '@ohos.file.fs';
import statfs from '@ohos.file.statvfs';
import { common } from '@kit.AbilityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { FilePayload } from './FilePayload';

const SUBDIR = 'cliplink_files';
const TEMP_SUFFIX = '.tmp';
const HASH_CHUNK_SIZE = 256 * 1024;
// What one read of a copy out of the store (see saveCopyTo) moves.
const SAVE_CHUNK_SIZE = 1024 * 1024;
// Copies of a file under its real name live here, in the app's cache (see namedCopy).
const NAMED_SUBDIR = 'named';
// A drag's start callback cannot wait, so a copy made for one is made there and
// then: fine up to this size, not for a file of a gigabyte (see namedCopySync).
const NAMED_COPY_SYNC_MAX_BYTES = 128 * 1024 * 1024;

// SHA-256 of no bytes at all: every empty file's hash.
export const EMPTY_FILE_HASH: string = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

// A descriptor for an empty file. Its bytes are known, so a receiver stores
// them itself (see SyncManager.handleIncomingFileEntry) rather than asking:
// older builds send no chunk at all for one, so a request could wait
// forever. (Senders now send one empty, final chunk - see
// SyncManager.streamFileToPeer - for receivers that do ask.) The hash in
// either case: Windows and iOS send uppercase.
export function isEmptyFile(payload: FilePayload): boolean {
  return payload.FileSize === 0 && typeof payload.FileHash === 'string'
    && payload.FileHash.toLowerCase() === EMPTY_FILE_HASH;
}

// A hash nearly always comes from another device - a file entry, a
// file_request or a file_chunk - and every method below turns it into a path
// under baseDir. Only a real SHA-256 in hex (what every platform sends) is
// one: anything else, "../../preferences/cliplink_passphrase_key" say, let a
// peer read (file_request streams it back), overwrite (file_chunk) or delete
// (history eviction) files outside this store. Same rule as FileStore.cs's
// IsValidHash: getPath/newTempPath throw for it, exists is false and delete
// does nothing. The typeof check is for a descriptor whose FileHash isn't a
// string at all - JSON.parse(...) as FilePayload checks nothing.
const HASH_PATTERN: RegExp = new RegExp('^[0-9A-Fa-f]{64}$');

export function isValidFileHash(hash: string): boolean {
  return typeof hash === 'string' && HASH_PATTERN.test(hash);
}

function checked(hash: string): string {
  if (!isValidFileHash(hash)) {
    throw new Error('Not a file hash (64 hex digits).');
  }
  return hash;
}

export function removeIfThere(path: string): void {
  try {
    fs.unlinkSync(path);
  } catch (e) {
    // never there, or gone already
  }
}

// Lowercase SHA-256 hex of a file, read in chunks - bounded memory whatever
// the file's size. The reads are the async ones, done off the UI thread, and
// so is the digest: a file of gigabytes no longer holds the UI for seconds of
// reads. An empty file's is the known constant, without asking the crypto
// framework to digest nothing.
export async function sha256File(path: string): Promise<string> {
  const file: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
  const md = cryptoFramework.createMd('SHA256');
  let total = 0;
  try {
    const buffer = new ArrayBuffer(HASH_CHUNK_SIZE);
    let bytesRead: number = await fs.read(file.fd, buffer);
    while (bytesRead > 0) {
      total += bytesRead;
      // A view: the update is awaited before the next read refills the buffer.
      await md.update({ data: new Uint8Array(buffer, 0, bytesRead) });
      bytesRead = await fs.read(file.fd, buffer);
    }
  } finally {
    await fs.close(file);
  }
  if (total === 0) return EMPTY_FILE_HASH;
  return hexString((await md.digest()).data);
}

// Copies the file at `path` to `destUri` (a document picker's, say) with the
// async reads and writes, off the UI thread, in SAVE_CHUNK_SIZE pieces:
// bounded memory and no frozen UI whatever its size. Throws if it fails.
export async function copyFileTo(path: string, destUri: string): Promise<void> {
  const src: fs.File = await fs.open(path, fs.OpenMode.READ_ONLY);
  let dest: fs.File | null = null;
  try {
    dest = await fs.open(destUri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    const buffer = new ArrayBuffer(SAVE_CHUNK_SIZE);
    let bytesRead: number = await fs.read(src.fd, buffer);
    while (bytesRead > 0) {
      let written: number = await fs.write(dest.fd, buffer, { length: bytesRead });
      while (written < bytesRead) {
        // A short write (rare): the rest of the piece goes on its own.
        const wrote: number = await fs.write(dest.fd, buffer.slice(written, bytesRead));
        if (wrote <= 0) throw new Error('could not write the copy');
        written += wrote;
      }
      bytesRead = await fs.read(src.fd, buffer);
    }
  } finally {
    await fs.close(src);
    if (dest !== null) await fs.close(dest);
  }
}

// Bytes as lowercase hex, two digits each: how a digest is compared with a
// FileHash.
export function hexString(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

export class FileStore {
  private baseDir: string;
  private cacheDir: string;
  // Lowercase hashes this run has stored, is receiving (see newTempPath) or
  // has found here and may be about to rely on (see exists) - whatever the
  // history said, deleteUnreferenced leaves these alone.
  private inUse: Set<string> = new Set<string>();
  // Names each newTempPath apart.
  private tempSerial: number = 0;

  constructor(context: common.UIAbilityContext) {
    this.baseDir = `${context.filesDir}/${SUBDIR}`;
    this.cacheDir = context.cacheDir;
    if (!fs.accessSync(this.baseDir)) {
      fs.mkdirSync(this.baseDir);
    }
  }

  // The store keeps a file by the hash of its bytes, so the file itself has
  // no name and no extension - which is what a share sheet, a previewer or an
  // app a file is dragged into would name it by. These make a copy under the
  // name the sender gave it, at <cache>/named/<hash>/<name>, and hand back
  // its path. One copy per file and name, reused while it matches the stored
  // file's size; the cache is the system's to clear, and clearNamedCopies
  // clears it at start.
  private namedPath(hash: string, fileName: string): string {
    return `${this.cacheDir}/${NAMED_SUBDIR}/${checked(hash).toLowerCase()}/${fileName}`;
  }

  private hasNamedCopy(path: string, hash: string): boolean {
    return fs.accessSync(path) && fs.statSync(path).size === fs.statSync(this.getPath(hash)).size;
  }

  private ensureNamedDir(path: string): void {
    const dir: string = path.substring(0, path.lastIndexOf('/'));
    if (!fs.accessSync(dir)) fs.mkdirSync(dir, true);
  }

  // The copy, made without blocking: null if the file isn't stored or the
  // copy can't be made.
  async namedCopy(hash: string, fileName: string): Promise<string | null> {
    if (!this.exists(hash)) return null;
    try {
      const path: string = this.namedPath(hash, fileName);
      if (!this.hasNamedCopy(path, hash)) {
        this.ensureNamedDir(path);
        await fs.copyFile(this.getPath(hash), path);
      }
      return path;
    } catch (e) {
      return null;
    }
  }

  // The same for a caller that cannot wait (a drag's start callback): the copy
  // is made on the spot, so only for a file up to NAMED_COPY_SYNC_MAX_BYTES.
  // Null for a bigger one with no copy yet - the caller falls back to the
  // stored file and starts namedCopy so the next time there is one.
  namedCopySync(hash: string, fileName: string): string | null {
    if (!this.exists(hash)) return null;
    try {
      const path: string = this.namedPath(hash, fileName);
      if (this.hasNamedCopy(path, hash)) return path;
      if (fs.statSync(this.getPath(hash)).size > NAMED_COPY_SYNC_MAX_BYTES) return null;
      this.ensureNamedDir(path);
      fs.copyFileSync(this.getPath(hash), path);
      return path;
    } catch (e) {
      return null;
    }
  }

  // Where a file put on the clipboard points: a copy under its real name, so a
  // paste makes "report.pdf" and not a file named by its hash. Only for a file
  // up to NAMED_COPY_SYNC_MAX_BYTES: every received file goes on the clipboard,
  // and a copy of a huge one would cost as much again in storage; that one
  // still goes on under its hash.
  async clipboardPath(hash: string, fileName: string): Promise<string> {
    try {
      if (fs.statSync(this.getPath(hash)).size <= NAMED_COPY_SYNC_MAX_BYTES) {
        const named: string | null = await this.namedCopy(hash, fileName);
        if (named !== null) return named;
      }
    } catch (e) {
      // not stored after all - the caller checked; it gets the plain path
    }
    return this.getPath(hash);
  }

  // `keepHash`: a file whose named copy is what the clipboard points at (see
  // clipboardPath), kept so a paste after this start still finds it.
  clearNamedCopies(keepHash: string | null = null): void {
    try {
      const dir: string = `${this.cacheDir}/${NAMED_SUBDIR}`;
      if (!fs.accessSync(dir)) return;
      if (keepHash === null) {
        fs.rmdirSync(dir);
        return;
      }
      const keep: string = keepHash.toLowerCase();
      for (const name of fs.listFileSync(dir)) {
        if (name !== keep) fs.rmdirSync(`${dir}/${name}`);
      }
    } catch (e) {
      // the cache is the system's to clear anyway
    }
  }

  // The bytes free on the disk the store is on, or -1 when that can't be read
  // (see IncomingRoom.roomFor).
  freeBytes(): number {
    try {
      return statfs.getFreeSizeSync(this.baseDir);
    } catch (e) {
      return -1;
    }
  }

  // Copies a stored file out to `destUri` without blocking (see copyFileTo):
  // Save to Documents.
  async saveCopyTo(hash: string, destUri: string): Promise<void> {
    await copyFileTo(this.getPath(hash), destUri);
  }

  private pathAsSpelt(hash: string): string {
    return `${this.baseDir}/${checked(hash)}`;
  }

  // The blob for this hash. A file is stored under the hash as it arrived,
  // and senders differ in case (iOS sends uppercase, the others lowercase), so
  // a blob kept under another spelling is found too; with none stored, the
  // path to store one under, as spelt.
  getPath(hash: string): string {
    const spelt: string = this.pathAsSpelt(hash);
    if (fs.accessSync(spelt)) return spelt;
    for (const other of [hash.toLowerCase(), hash.toUpperCase()]) {
      if (other === hash) continue;
      const path: string = this.pathAsSpelt(other);
      if (fs.accessSync(path)) return path;
    }
    return spelt;
  }

  // Where one incoming transfer writes before its bytes are verified - and
  // renamed to getPath(hash), so both count as in use from here on. A new
  // path every call (<hash>.<n>.tmp): two peers can stream the same file at
  // once, and a stream can start while an earlier one's file is still being
  // checked, so no two transfers may share one.
  newTempPath(hash: string): string {
    this.inUse.add(checked(hash).toLowerCase());
    return `${this.baseDir}/${hash}.${this.tempSerial++}${TEMP_SUFFIX}`;
  }

  exists(hash: string): boolean {
    if (!isValidFileHash(hash) || !fs.accessSync(this.getPath(hash))) return false;
    this.inUse.add(hash.toLowerCase());
    return true;
  }

  // Every spelling of it (see getPath): the caller has made sure no entry
  // still points at these bytes, whatever its case.
  delete(hash: string): void {
    for (let spellings = 0; spellings < 3 && this.exists(hash); spellings++) {
      fs.unlinkSync(this.getPath(hash));
    }
  }

  // Stores bytes this app holds in memory under their hash - an empty
  // file's (see isEmptyFile); a pasted or shared file comes in through
  // adopt instead. An empty file is only created: there's nothing to write.
  // False if it couldn't be stored, and then nothing is left under the hash
  // - a cut-short blob would pass exists() for the whole file.
  write(hash: string, data: Uint8Array): boolean {
    const path: string = this.getPath(hash);
    this.inUse.add(hash.toLowerCase());
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if (data.byteLength > 0) {
          fs.writeSync(file.fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
        }
      } finally {
        fs.closeSync(file);
      }
      return true;
    } catch (e) {
      try {
        fs.unlinkSync(path);
      } catch (removeErr) {
        // never created
      }
      return false;
    }
  }

  // Deletes every blob, and every half-written .tmp, that an earlier run
  // left here and no entry in `referenced` (lowercase hashes) points at: an
  // item deleted or evicted while its bytes were still arriving, bytes a
  // peer streamed for an entry this device dropped, a transfer cut off when
  // the app was killed. Never a hash in inUse, and never a file that isn't
  // named like one of these. Returns how many went. Only for
  // HistoryAccess.deleteUnreferencedFiles, which reads `referenced` under its
  // own lock.
  deleteUnreferenced(referenced: Set<string>): number {
    let names: string[];
    try {
      names = fs.listFileSync(this.baseDir);
    } catch (e) {
      return 0;
    }
    let deleted = 0;
    for (const name of names) {
      const isTemp: boolean = name.endsWith(TEMP_SUFFIX);
      // <hash>.<n>.tmp (see newTempPath), or an older build's <hash>.tmp.
      const stem: string = isTemp ? name.substring(0, name.length - TEMP_SUFFIX.length) : name;
      const hash: string = isTemp && stem.indexOf('.') >= 0 ? stem.substring(0, stem.indexOf('.')) : stem;
      if (!isValidFileHash(hash)) continue;
      const key: string = hash.toLowerCase();
      if (this.inUse.has(key) || (!isTemp && referenced.has(key))) continue;
      try {
        fs.unlinkSync(`${this.baseDir}/${name}`);
        deleted++;
      } catch (e) {
        // gone already - or the next start tries again
      }
    }
    return deleted;
  }

  // Takes over a file this app already holds its own copy of (something
  // shared to ClipLink - see share/ShareIntake.ets): hashes it in chunks and
  // moves it in under that hash (see adopt), rather than reading it all into
  // memory. Returns the hash; throws if it couldn't be stored.
  async importFile(path: string): Promise<string> {
    const hash = await sha256File(path);
    if (!this.adopt(path, hash)) {
      throw new Error('could not store the file');
    }
    return hash;
  }

  // Moves in a file of this app's own - a share's or a paste's cache copy -
  // as the blob for `hash`, which the caller has just worked out from it
  // (sha256File), or deletes it when these bytes are already stored. False
  // if it couldn't be stored, and then nothing is left under the hash: a
  // cut-short blob would pass exists() for the whole file. The source is
  // gone afterwards either way.
  adopt(path: string, hash: string): boolean {
    if (!isValidFileHash(hash)) {
      removeIfThere(path);
      return false;
    }
    if (this.exists(hash)) {
      removeIfThere(path);
      return true;
    }
    const dest: string = this.getPath(hash);
    this.inUse.add(hash.toLowerCase());
    try {
      fs.moveFileSync(path, dest);
      return true;
    } catch (e) {
      // cacheDir and filesDir share a partition, so the move is a rename;
      // copy + delete only in case some device mounts them apart.
    }
    try {
      fs.copyFileSync(path, dest);
      return true;
    } catch (e) {
      removeIfThere(dest);
      return false;
    } finally {
      removeIfThere(path);
    }
  }
}
