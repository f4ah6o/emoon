#!/usr/bin/env node
// Verify child-runtime packaging identity inside an emoon-pack v1 single-file
// distribution without executing it.
//
// Config B (Desktop Host = node.mbt helper):
// - requires resources/runtime/node-mbt and resources/emoon-child-runtime.json
// - pins the embedded helper SHA-256/bytes and executable bit to the staged helper
// - decompresses and parses the embedded policy, requiring matching helperSha256,
//   failClosed=true, the expected prepend arg, and a Desktop Host entry suffix
// - rejects any additional helper/config entries (helper mixing)
//
// Config A (static libnode control):
// - rejects any child-runtime config or resources/runtime/* entry so a helper
//   cannot be silently packed into the control distribution.
//
// This complements stage_child_runtime.mjs (pre-pack pinning), the runtime
// SHA-256 check in emoon (pre-exec), and post-extract checks via --extracted-helper.
import { createHash } from 'node:crypto';
import { lstatSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { zstdDecompressSync } from 'node:zlib';

const SHA256_RE = /^[0-9a-f]{64}$/;
const V1_FOOTER_SIZE = 160;
const V1_FOOTER_MAGIC = Buffer.from('EMOONPCK', 'ascii');
const V1_MANIFEST_MAGIC = Buffer.from('EMOONMF1', 'ascii');
const ZSTD_FRAME_MAGIC = Buffer.from([0x28, 0xb5, 0x2f, 0xfd]);
const DEFAULT_PREPEND_ARG = '--node-mbt-compat=dsh';
const HOST_ENTRY_SUFFIXES = [
  '/dsh-desktop-host/lib/index.js',
  '/desktop-host/lib/index.js',
];
const CHILD_RUNTIME_CONFIG_PATH = 'resources/emoon-child-runtime.json';
const CHILD_RUNTIME_HELPER_PATH = 'resources/runtime/node-mbt';

function sha256Hex(buf) {
  return createHash('sha256').update(buf).digest('hex');
}

function sha256Buf(buf) {
  return createHash('sha256').update(buf).digest();
}

function isPlainObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function isPositiveSafeInt(value) {
  return typeof value === 'number' && Number.isSafeInteger(value) && value > 0;
}

function isValidSha256(value) {
  return typeof value === 'string' && SHA256_RE.test(value.toLowerCase());
}

/**
 * Parse and authenticate an emoon-pack v1 container (footer, payload, manifest).
 * Returns { ok, errors, formatVersion, payload, manifest, entries }.
 */
export function parseEmoonPackV1(data) {
  const errors = [];
  if (!Buffer.isBuffer(data)) {
    return { ok: false, errors: ['packed binary must be a Buffer'], entries: [] };
  }
  if (data.length < V1_FOOTER_SIZE) {
    return { ok: false, errors: [`binary too short for v1 footer (${data.length} < ${V1_FOOTER_SIZE})`], entries: [] };
  }
  const footer = data.subarray(data.length - V1_FOOTER_SIZE);
  if (!footer.subarray(0, 8).equals(V1_FOOTER_MAGIC)) {
    return { ok: false, errors: ['missing emoon-pack v1 footer magic (EMOONPCK)'], entries: [] };
  }
  const formatVersion = footer.readUInt32LE(8);
  const footerLen = footer.readUInt32LE(12);
  const payloadOffset = footer.readBigUInt64LE(16);
  const payloadSize = footer.readBigUInt64LE(24);
  const manifestOffset = footer.readBigUInt64LE(32);
  const manifestSize = footer.readBigUInt64LE(40);
  const payloadSha = footer.subarray(48, 80);
  const manifestSha = footer.subarray(80, 112);
  const entryCount = footer.readBigUInt64LE(112);
  const flags = footer.readBigUInt64LE(120);
  const footerSha = footer.subarray(128, 160);

  if (formatVersion !== 1) errors.push(`invalid v1 format_version: ${formatVersion}`);
  if (footerLen !== V1_FOOTER_SIZE) errors.push(`invalid v1 footer_len: ${footerLen}`);
  if (flags !== 0n) errors.push(`nonzero v1 footer flags: ${flags}`);
  if (payloadOffset === 0n) errors.push('v1 payload_offset must be nonzero');
  if (manifestOffset !== payloadOffset + payloadSize) {
    errors.push('v1 manifest_offset inconsistent with payload_offset + payload_length');
  }
  if (manifestSize === 0n || manifestSize > 134217728n) {
    errors.push(`invalid v1 manifest_length: ${manifestSize}`);
  }
  if (manifestOffset + manifestSize + BigInt(V1_FOOTER_SIZE) !== BigInt(data.length)) {
    errors.push('v1 footer geometry does not match file size');
  }
  if (!sha256Buf(footer.subarray(0, 128)).equals(footerSha)) {
    errors.push('v1 footer SHA-256 mismatch');
  }
  if (errors.length > 0) return { ok: false, errors, formatVersion, entries: [] };

  const payload = data.subarray(Number(payloadOffset), Number(payloadOffset + payloadSize));
  const manifest = data.subarray(Number(manifestOffset), Number(manifestOffset + manifestSize));
  if (!sha256Buf(payload).equals(payloadSha)) errors.push('v1 payload SHA-256 mismatch');
  if (!sha256Buf(manifest).equals(manifestSha)) errors.push('v1 manifest SHA-256 mismatch');
  if (errors.length > 0) return { ok: false, errors, formatVersion, entries: [] };

  if (manifest.length < 24 || !manifest.subarray(0, 8).equals(V1_MANIFEST_MAGIC)) {
    return { ok: false, errors: ['invalid v1 manifest magic (expected EMOONMF1)'], formatVersion, entries: [] };
  }
  const mver = manifest.readUInt32LE(8);
  const mflags = manifest.readUInt32LE(12);
  const ecount = manifest.readBigUInt64LE(16);
  if (mver !== 1 || mflags !== 0) {
    errors.push(`invalid v1 manifest header: ver=${mver} flags=${mflags}`);
  }
  if (ecount !== entryCount) errors.push('v1 manifest/footer entry counts differ');

  let pos = 24;
  let expectedOffset = 0;
  const entries = [];
  let prevPathBuf = null;
  for (let i = 0n; i < ecount; i++) {
    if (pos + 64 > manifest.length) {
      errors.push(`truncated v1 manifest entry header at index ${i}`);
      break;
    }
    const pathLen = manifest.readUInt32LE(pos);
    const executable = manifest.readUInt32LE(pos + 4);
    const plainSize = manifest.readBigUInt64LE(pos + 8);
    const compOffset = Number(manifest.readBigUInt64LE(pos + 16));
    const compLength = Number(manifest.readBigUInt64LE(pos + 24));
    const plainSha = manifest.subarray(pos + 32, pos + 64).toString('hex');
    pos += 64;
    if (pathLen < 1 || pathLen > 4096 || pos + pathLen > manifest.length) {
      errors.push(`invalid v1 path_length at index ${i}`);
      break;
    }
    const pathBuf = manifest.subarray(pos, pos + pathLen);
    pos += pathLen;
    if (prevPathBuf !== null && Buffer.compare(prevPathBuf, pathBuf) >= 0) {
      errors.push('v1 manifest entry paths are not strictly sorted bytewise');
    }
    prevPathBuf = pathBuf;
    if (executable !== 0 && executable !== 1) {
      errors.push(`invalid v1 executable flag at index ${i}`);
    }
    if (compOffset !== expectedOffset || compLength < 4 ||
        compOffset + compLength > payload.length) {
      errors.push(`v1 compressed extent mismatch at index ${i}`);
    }
    if (!payload.subarray(compOffset, compOffset + 4).equals(ZSTD_FRAME_MAGIC)) {
      errors.push(`v1 compressed extent missing zstd magic at index ${i}`);
    }
    expectedOffset += compLength;
    entries.push({
      path: pathBuf.toString('utf8'),
      executable: executable === 1,
      size: Number(plainSize),
      sha256: plainSha,
      compressedOffset: compOffset,
      compressedLength: compLength,
    });
  }
  if (pos !== manifest.length) {
    errors.push(`v1 manifest has ${manifest.length - pos} trailing bytes`);
  }
  if (expectedOffset !== payload.length) {
    errors.push('v1 compressed extents do not sum to payload_length');
  }
  return {
    ok: errors.length === 0,
    errors,
    formatVersion,
    payload,
    manifest,
    entries,
  };
}

/**
 * Decompress a single manifest entry and confirm plaintext size and SHA-256.
 */
export function decompressV1Entry(container, entry) {
  const compressed = container.payload.subarray(
    entry.compressedOffset,
    entry.compressedOffset + entry.compressedLength,
  );
  const plain = zstdDecompressSync(compressed);
  if (plain.length !== entry.size) {
    throw new Error(`decompressed size mismatch for ${entry.path}: ${plain.length} != ${entry.size}`);
  }
  const actual = sha256Hex(plain);
  if (actual !== entry.sha256) {
    throw new Error(`decompressed SHA-256 mismatch for ${entry.path}: ${actual} != ${entry.sha256}`);
  }
  return plain;
}

function verifyExtractedHelper(extractedHelperPath, expectedSha256, expectedBytes, errors) {
  const path = resolve(extractedHelperPath);
  let st;
  try {
    st = lstatSync(path);
  } catch (e) {
    errors.push(`extracted helper is missing: ${path} (${e.code || e.message})`);
    return null;
  }
  if (st.isSymbolicLink() || !st.isFile()) {
    errors.push(`extracted helper must be a regular non-symlink file: ${path}`);
    return null;
  }
  const buf = readFileSync(path);
  const actual = sha256Hex(buf);
  if (expectedSha256 && actual !== expectedSha256) {
    errors.push(`extracted helper SHA-256 mismatch: ${actual} != ${expectedSha256}`);
  }
  if (expectedBytes !== null && buf.length !== expectedBytes) {
    errors.push(`extracted helper bytes mismatch: ${buf.length} != ${expectedBytes}`);
  }
  return { path, sha256: actual, bytes: buf.length };
}

/**
 * Verify child-runtime identity in a packed binary.
 * Accepts { data: Buffer } in-process or { binaryPath } on disk.
 */
export function verifyPackedChildRuntime({
  data = null,
  binaryPath = null,
  mode,
  expectedSha256 = null,
  expectedBytes = null,
  expectPrependArg = DEFAULT_PREPEND_ARG,
  extractedHelperPath = null,
}) {
  const errors = [];
  let buf = data;
  if (buf === null) {
    if (!binaryPath) return { ok: false, errors: ['missing binaryPath or data'], summary: null };
    try {
      buf = readFileSync(resolve(binaryPath));
    } catch (e) {
      return { ok: false, errors: [`cannot read packed binary: ${binaryPath} (${e.code || e.message})`], summary: null };
    }
  }
  if (mode !== 'config-b' && mode !== 'config-a') {
    return { ok: false, errors: [`unsupported mode: ${JSON.stringify(mode)} (expected config-a or config-b)`], summary: null };
  }

  const container = parseEmoonPackV1(buf);
  if (!container.ok) {
    return {
      ok: false,
      errors: container.errors,
      summary: { mode, binaryBytes: buf.length, entryCount: container.entries.length },
    };
  }
  const entries = container.entries;
  const summary = {
    mode,
    binaryBytes: buf.length,
    entryCount: entries.length,
    payloadSha256: sha256Hex(container.payload),
    manifestSha256: sha256Hex(container.manifest),
  };

  let expectedSha = null;
  let expectedSize = null;
  if (mode === 'config-b') {
    if (!isValidSha256(expectedSha256)) {
      errors.push(`config-b requires --expected-sha256 (64 hex), got ${JSON.stringify(expectedSha256)}`);
    } else {
      expectedSha = expectedSha256.toLowerCase();
    }
    if (typeof expectedBytes !== 'number' || !Number.isSafeInteger(expectedBytes) || expectedBytes <= 0) {
      errors.push(`config-b requires positive --expected-bytes, got ${JSON.stringify(expectedBytes)}`);
    } else {
      expectedSize = expectedBytes;
    }

    const configEntries = entries.filter(e => e.path === CHILD_RUNTIME_CONFIG_PATH);
    const helperEntries = entries.filter(e => e.path === CHILD_RUNTIME_HELPER_PATH);
    const extraHelperEntries = entries.filter(e =>
      (e.path.startsWith('resources/runtime/') && e.path !== CHILD_RUNTIME_HELPER_PATH) ||
      (e.path.endsWith('/emoon-child-runtime.json') && e.path !== CHILD_RUNTIME_CONFIG_PATH) ||
      e.path === 'emoon-child-runtime.json',
    );
    if (extraHelperEntries.length > 0) {
      errors.push(
        `config-b contains unexpected helper/config entries: ${extraHelperEntries.map(e => e.path).join(', ')}`,
      );
    }
    if (configEntries.length === 0) errors.push(`config-b missing embedded policy entry: ${CHILD_RUNTIME_CONFIG_PATH}`);
    if (helperEntries.length === 0) errors.push(`config-b missing embedded helper entry: ${CHILD_RUNTIME_HELPER_PATH}`);

    if (helperEntries.length > 0) {
      const helper = helperEntries[0];
      summary.helper = {
        path: helper.path,
        sha256: helper.sha256,
        bytes: helper.size,
        executable: helper.executable,
      };
      if (!helper.executable) errors.push('config-b embedded helper entry is not marked executable');
      if (expectedSha && helper.sha256 !== expectedSha) {
        errors.push(`config-b embedded helper SHA-256 mismatch: ${helper.sha256} != ${expectedSha}`);
      }
      if (expectedSize !== null && helper.size !== expectedSize) {
        errors.push(`config-b embedded helper bytes mismatch: ${helper.size} != ${expectedSize}`);
      }
    }

    if (configEntries.length > 0) {
      const cfgEntry = configEntries[0];
      try {
        const cfgBuf = decompressV1Entry(container, cfgEntry);
        summary.config = {
          path: cfgEntry.path,
          sha256: sha256Hex(cfgBuf),
          bytes: cfgBuf.length,
        };
        let cfg;
        try {
          cfg = JSON.parse(cfgBuf.toString('utf8'));
        } catch (e) {
          errors.push(`config-b embedded policy is not valid JSON: ${e.message}`);
          cfg = null;
        }
        if (cfg !== null) {
          if (!isPlainObject(cfg)) {
            errors.push('config-b embedded policy root must be a JSON object');
          } else {
            if (cfg.schema !== 1) errors.push(`config-b embedded policy schema must be 1, got ${JSON.stringify(cfg.schema)}`);
            if (cfg.helper !== 'runtime/node-mbt') {
              errors.push(`config-b embedded policy helper must be 'runtime/node-mbt', got ${JSON.stringify(cfg.helper)}`);
            }
            if (expectedSha && String(cfg.helperSha256 || '').toLowerCase() !== expectedSha) {
              errors.push(`config-b embedded policy helperSha256 mismatch: ${JSON.stringify(cfg.helperSha256)} != ${expectedSha}`);
            }
            if (cfg.failClosed !== true) {
              errors.push(`config-b embedded policy failClosed must be true, got ${JSON.stringify(cfg.failClosed)}`);
            }
            if (!Array.isArray(cfg.prependArgs) || !cfg.prependArgs.every(a => typeof a === 'string')) {
              errors.push('config-b embedded policy prependArgs must be an array of strings');
            } else {
              summary.config.prependArgs = cfg.prependArgs;
              if (expectPrependArg && !cfg.prependArgs.includes(expectPrependArg)) {
                errors.push(`config-b embedded policy prependArgs missing ${JSON.stringify(expectPrependArg)}`);
              }
            }
            if (!Array.isArray(cfg.matchEntrySuffixes) || cfg.matchEntrySuffixes.length === 0 ||
                !cfg.matchEntrySuffixes.every(s => typeof s === 'string' && s.length > 0)) {
              errors.push('config-b embedded policy matchEntrySuffixes must be a non-empty array of non-empty strings');
            } else {
              summary.config.matchEntrySuffixes = cfg.matchEntrySuffixes;
              for (const suffix of HOST_ENTRY_SUFFIXES) {
                if (!cfg.matchEntrySuffixes.includes(suffix)) {
                  errors.push(`config-b embedded policy matchEntrySuffixes missing ${JSON.stringify(suffix)}`);
                }
              }
            }
          }
        }
      } catch (e) {
        errors.push(`config-b embedded policy verification failed: ${e.message}`);
      }
    }
  } else {
    // Config A / control: no helper or child-runtime policy may be packed.
    const forbidden = entries.filter(e =>
      e.path === CHILD_RUNTIME_CONFIG_PATH ||
      e.path === CHILD_RUNTIME_HELPER_PATH ||
      e.path.startsWith('resources/runtime/') ||
      e.path.endsWith('/emoon-child-runtime.json') ||
      e.path === 'emoon-child-runtime.json' ||
      e.path.split('/').pop() === 'node-mbt',
    );
    if (forbidden.length > 0) {
      errors.push(
        `config-a control pack must not contain child runtime helper/config entries: ${forbidden.map(e => e.path).join(', ')}`,
      );
    }
    summary.forbiddenEntries = forbidden.map(e => e.path);
  }

  if (extractedHelperPath) {
    const extracted = verifyExtractedHelper(extractedHelperPath, expectedSha, expectedSize, errors);
    if (extracted) summary.extractedHelper = extracted;
  }

  return { ok: errors.length === 0, errors, summary };
}

async function main(argv) {
  const { values } = parseArgs({
    args: argv,
    options: {
      binary: { type: 'string' },
      mode: { type: 'string' },
      'expected-sha256': { type: 'string' },
      'expected-bytes': { type: 'string' },
      'expect-prepend-arg': { type: 'string', default: DEFAULT_PREPEND_ARG },
      'extracted-helper': { type: 'string' },
      'report-out': { type: 'string' },
    },
  });
  if (!values.binary) {
    console.error('Usage: verify_packed_child_runtime.mjs --binary <packed-dsh> --mode <config-a|config-b> [--expected-sha256 <64-hex>] [--expected-bytes <int>] [--expect-prepend-arg <arg>] [--extracted-helper <path>] [--report-out <path>]');
    return 2;
  }
  let expectedBytes = null;
  if (values['expected-bytes'] !== undefined) {
    if (!/^[1-9][0-9]*$/.test(values['expected-bytes'])) {
      console.error(`Invalid --expected-bytes: ${values['expected-bytes']}`);
      return 2;
    }
    expectedBytes = Number(values['expected-bytes']);
  }
  const result = verifyPackedChildRuntime({
    binaryPath: values.binary,
    mode: values.mode,
    expectedSha256: values['expected-sha256'] ?? null,
    expectedBytes,
    expectPrependArg: values['expect-prepend-arg'],
    extractedHelperPath: values['extracted-helper'] ?? null,
  });
  const output = JSON.stringify(result, null, 2) + '\n';
  if (values['report-out']) writeFileSync(resolve(values['report-out']), output);
  process.stdout.write(output);
  return result.ok ? 0 : 1;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main(process.argv.slice(2)).then(code => process.exit(code));
}
