#!/usr/bin/env node
/**
 * Reusable Node.js 24 VM Service memory probe; no package dependencies.
 *
 * Import:
 *   import { discoverVmServiceUri, connectVmService } from './memory_vm_probe.mjs';
 *   const uri = await discoverVmServiceUri({ logPath: 'app.log' });
 *   const probe = await connectVmService(uri, { outputDir: 'memory-results' });
 *   try { const inv = await probe.inventory(); const sample = await probe.sample({pid: 1234}); }
 *   finally { await probe.close(); }
 *
 * CLI: node memory_vm_probe.mjs (--uri URI | --log FILE) COMMAND [options]
 * Commands: inventory, eval, sample, snapshot, retaining, trace. See --help.
 *
 * HeapSnapshot binary frames follow vm_service's _processMessageByteData:
 * uint32 little-endian absolute data offset, JSON metadata, then binary bytes.
 * Chunks may split the graph at arbitrary offsets. There is no end marker, so
 * snapshot completion is a configurable quiet-period heuristic, reported in
 * the manifest. Compressed snapshots can be decompressed for HeapSnapshotGraph.
 */
import { appendFile, mkdir, readFile, stat, writeFile } from 'node:fs/promises';
import { createReadStream, createWriteStream } from 'node:fs';
import { PassThrough, Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { createGzip } from 'node:zlib';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const DEFAULT_RPC_TIMEOUT_MS = 30_000;
const DEFAULT_OUTPUT_DIR = path.resolve(process.cwd(), 'memory-vm-probe-output');
const HEAP_SNAPSHOT_STREAM = 'HeapSnapshot';
const stamp = () => new Date().toISOString().replaceAll(':', '-').replaceAll('.', '-');
const safeName = (s) => String(s ?? 'unknown').replace(/[^a-zA-Z0-9_.-]+/g, '_').slice(0, 100) || 'unknown';
const errorText = (e) => e?.stack ?? String(e);

function compact(value, depth = 0) {
  if (depth > 6) return '[depth omitted]';
  if (typeof value === 'string') return value.length > 2000 ? value.slice(0, 2000) + '…[truncated]' : value;
  if (Array.isArray(value)) return value.length <= 24 ? value.map((v) => compact(v, depth + 1)) : [...value.slice(0, 20).map((v) => compact(v, depth + 1)), '[omitted ' + (value.length - 20) + ' items]'];
  if (value && typeof value === 'object') {
    const entries = Object.entries(value), out = {};
    for (const [key, item] of entries.slice(0, 80)) out[key] = compact(item, depth + 1);
    if (entries.length > 80) out.__omittedKeys = entries.length - 80;
    return out;
  }
  return value;
}
function errorRecord(error) {
  if (error instanceof VmServiceRpcError) return { name: error.name, message: error.message, rpc: error.rpc, code: error.code, data: error.data };
  return { name: error?.name ?? 'Error', message: error?.message ?? String(error), stack: error?.stack };
}
function parseJsonObject(bytes) {
  try {
    const v = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
    return v && typeof v === 'object' && !Array.isArray(v) ? v : null;
  } catch { return null; }
}

/** Decode canonical VM Service binary framing; validated length-header variants are fallback-only. */
export function parseVmServiceBinaryMessage(input) {
  const bytes = input instanceof Uint8Array ? input : new Uint8Array(input);
  if (bytes.byteLength < 5) throw new Error('VM Service binary message is too short');
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength), candidates = [];
  const le = view.getUint32(0, true);
  candidates.push({ headerBytes: 4, offset: le, framing: 'uint32le-data-offset' });
  candidates.push({ headerBytes: 4, offset: 4 + le, framing: 'uint32le-metadata-length' });
  candidates.push({ headerBytes: 4, offset: view.getUint32(0, false), framing: 'uint32be-data-offset' });
  if (bytes.byteLength >= 8) {
    const n = view.getBigUint64(0, true);
    if (n <= BigInt(Number.MAX_SAFE_INTEGER)) {
      candidates.push({ headerBytes: 8, offset: 8 + Number(n), framing: 'uint64le-metadata-length' });
      candidates.push({ headerBytes: 8, offset: Number(n), framing: 'uint64le-data-offset' });
    }
  }
  const seen = new Set();
  for (const c of candidates) {
    const key = c.headerBytes + ':' + c.offset;
    if (seen.has(key)) continue;
    seen.add(key);
    if (c.offset <= c.headerBytes || c.offset > bytes.byteLength) continue;
    const metadata = parseJsonObject(bytes.subarray(c.headerBytes, c.offset));
    if (metadata && typeof metadata.method === 'string') return { metadata, payload: bytes.subarray(c.offset), framing: c.framing, metadataBytes: c.offset - c.headerBytes };
  }
  throw new Error('Cannot decode VM Service binary metadata: expected uint32 LE data offset then JSON');
}

export function vmServiceWebSocketUrl(serviceUri) {
  const url = new URL(serviceUri);
  if (url.protocol === 'https:' || url.protocol === 'wss:') url.protocol = 'wss:';
  else if (url.protocol === 'http:' || url.protocol === 'ws:') url.protocol = 'ws:';
  else throw new Error('VM Service URI must use http, https, ws, or wss: ' + serviceUri);
  if (!url.pathname.endsWith('/ws')) url.pathname = url.pathname.endsWith('/') ? url.pathname + 'ws' : url.pathname + '/ws';
  return url.toString();
}

export async function discoverVmServiceUri({ uri, logPath, logText } = {}) {
  if (uri) return String(uri).trim();
  let text = logText;
  if (text == null && logPath) text = await readFile(logPath, 'utf8');
  if (text == null) throw new Error('Provide uri or logPath/logText to discover a VM Service URI');
  const matches = String(text).match(/(?:https?|wss?):\/\/[^\s"'<>]+/gi) ?? [];
  const candidates = matches.map((s) => s.replace(/[),.;\]}]+$/g, ''));
  if (!candidates.length) throw new Error('No HTTP/WebSocket VM Service URI found in supplied log');
  return candidates.at(-1);
}

export class VmServiceRpcError extends Error {
  constructor(method, rpcError, id) {
    super('VM Service RPC ' + method + ' failed' + (rpcError?.code != null ? ' (' + rpcError.code + ')' : '') + ': ' + (rpcError?.message ?? JSON.stringify(rpcError)));
    this.name = 'VmServiceRpcError'; this.rpc = { method, id }; this.code = rpcError?.code; this.data = rpcError?.data;
  }
}

class AsyncChunkQueue {
  constructor(maxBytes) { this.maxBytes = maxBytes; this.pendingBytes = 0; this.items = []; this.waiters = []; this.ended = false; this.failure = null; }
  push(chunk) {
    if (this.ended || this.failure) return;
    const b = Buffer.from(chunk.buffer, chunk.byteOffset, chunk.byteLength);
    if (this.waiters.length) { this.waiters.shift().resolve({ value: b, done: false }); return; }
    this.pendingBytes += b.byteLength;
    if (this.pendingBytes > this.maxBytes) { this.fail(new Error('Snapshot output backlog exceeded ' + this.maxBytes + ' bytes')); return; }
    this.items.push(b);
  }
  next() {
    if (this.items.length) { const value = this.items.shift(); this.pendingBytes -= value.byteLength; return Promise.resolve({ value, done: false }); }
    if (this.failure) return Promise.reject(this.failure);
    if (this.ended) return Promise.resolve({ value: undefined, done: true });
    return new Promise((resolve, reject) => this.waiters.push({ resolve, reject }));
  }
  close() { if (this.ended || this.failure) return; this.ended = true; for (const w of this.waiters.splice(0)) w.resolve({ value: undefined, done: true }); }
  fail(e) { if (this.failure || this.ended) return; this.failure = e; for (const w of this.waiters.splice(0)) w.reject(e); }
  return() { this.close(); return Promise.resolve({ value: undefined, done: true }); }
  [Symbol.asyncIterator]() { return this; }
}
function messageData(data) {
  if (typeof data === 'string') return Promise.resolve(data);
  if (data instanceof ArrayBuffer) return Promise.resolve(new Uint8Array(data));
  if (ArrayBuffer.isView(data)) return Promise.resolve(new Uint8Array(data.buffer, data.byteOffset, data.byteLength));
  if (typeof Blob !== 'undefined' && data instanceof Blob) return data.arrayBuffer().then((b) => new Uint8Array(b));
  if (data && typeof data.arrayBuffer === 'function') return data.arrayBuffer().then((b) => new Uint8Array(b));
  return Promise.reject(new Error('Unsupported WebSocket message type: ' + (data?.constructor?.name ?? typeof data)));
}
const objId = (ref) => typeof ref === 'string' ? ref : ref?.id ?? null;
function vmIsolates(vm) {
  const user = Array.isArray(vm?.isolates) ? vm.isolates.map((x) => ({ ...x, isSystemIsolate: false })) : [];
  const system = Array.isArray(vm?.systemIsolates) ? vm.systemIsolates.map((x) => ({ ...x, isSystemIsolate: true })) : [];
  return [...user, ...system].filter((x) => objId(x));
}

export class VmServiceProbe {
  constructor(uri, socket, options = {}) {
    this.uri = uri; this.webSocketUrl = vmServiceWebSocketUrl(uri); this.socket = socket;
    this.outputDir = path.resolve(options.outputDir ?? DEFAULT_OUTPUT_DIR);
    this.rpcTimeoutMs = options.rpcTimeoutMs ?? DEFAULT_RPC_TIMEOUT_MS;
    this.nextId = 1; this.pending = new Map(); this.streamListeners = new Map(); this.closed = false; this.transportError = null; this.writeChain = Promise.resolve(); this.messageChain = Promise.resolve();
    this.onMessage = (event) => { this.messageChain = this.messageChain.then(() => this._processMessage(event.data)).catch((e) => { this.transportError = e; for (const listeners of this.streamListeners.values()) for (const fn of listeners) { try { fn({ error: e }); } catch {} } }); };
    this.onError = (event) => { this.transportError = event?.error ?? new Error('VM Service WebSocket transport error'); };
    this.onClose = (event) => {
      this.closed = true; const e = this.transportError ?? new Error('VM Service WebSocket closed, code ' + (event?.code ?? 'unknown'));
      for (const [id, p] of this.pending) { clearTimeout(p.timer); p.reject(e); this.pending.delete(id); }
    };
    socket.addEventListener('message', this.onMessage); socket.addEventListener('error', this.onError); socket.addEventListener('close', this.onClose);
  }
  static async connect(uri, options = {}) {
    if (typeof globalThis.WebSocket !== 'function') throw new Error('Built-in WebSocket is required (Node 22+, tested on Node 24)');
    const wsUrl = vmServiceWebSocketUrl(uri), ws = new globalThis.WebSocket(wsUrl); ws.binaryType = 'arraybuffer';
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => finish(new Error('WebSocket connect timed out: ' + wsUrl)), options.connectTimeoutMs ?? 15_000);
      const cleanup = () => { clearTimeout(timer); ws.removeEventListener('open', onOpen); ws.removeEventListener('error', onError); ws.removeEventListener('close', onClose); };
      const finish = (e) => { cleanup(); if (e) { try { ws.close(); } catch {} reject(e); } else resolve(); };
      const onOpen = () => finish();
      const onError = (e) => finish(e?.error ?? new Error('WebSocket connection failed: ' + wsUrl));
      const onClose = (e) => finish(new Error('WebSocket closed before open, code ' + (e?.code ?? 'unknown')));
      ws.addEventListener('open', onOpen, { once: true }); ws.addEventListener('error', onError, { once: true }); ws.addEventListener('close', onClose, { once: true });
    });
    return new VmServiceProbe(uri, ws, options);
  }
  async _append(file, value) {
    await mkdir(this.outputDir, { recursive: true });
    const target = path.join(this.outputDir, file), line = JSON.stringify(value) + '\n';
    this.writeChain = this.writeChain.then(() => appendFile(target, line, 'utf8'));
    return this.writeChain;
  }
  async _save(file, value) {
    await mkdir(this.outputDir, { recursive: true });
    const target = path.resolve(this.outputDir, file);
    if (target !== this.outputDir && !target.startsWith(this.outputDir + path.sep)) throw new Error('Refusing to save outside outputDir: ' + file);
    await writeFile(target, JSON.stringify(value, null, 2) + '\n', 'utf8');
    return target;
  }
  async _recordRpc(record) {
    await this._append('rpc-log.jsonl', compact(record));
    if (record.error) await this._append('rpc-errors.jsonl', record);
  }
  async rpc(method, params = {}, { timeoutMs = this.rpcTimeoutMs } = {}) {
    if (this.closed || this.socket.readyState !== globalThis.WebSocket.OPEN) throw this.transportError ?? new Error('VM Service WebSocket is not open');
    const id = String(this.nextId++), at = new Date().toISOString(); let result, caught;
    try {
      result = await new Promise((resolve, reject) => {
        const timer = setTimeout(() => { this.pending.delete(id); reject(new Error('VM Service RPC timed out after ' + timeoutMs + ' ms: ' + method)); }, timeoutMs);
        this.pending.set(id, { resolve, reject, timer, method });
        try { this.socket.send(JSON.stringify({ jsonrpc: '2.0', id, method, params })); }
        catch (e) { clearTimeout(timer); this.pending.delete(id); reject(e); }
      });
      return result;
    } catch (e) { caught = e; throw e; }
    finally {
      const rec = { at, id, method, params, ...(caught ? { error: errorRecord(caught) } : { result: compact(result) }) };
      try { await this._recordRpc(rec); }
      catch (saveError) { if (caught) throw new AggregateError([caught, saveError], 'RPC failed and error could not be saved'); throw new Error('RPC ' + method + ' succeeded but could not save its record: ' + errorText(saveError)); }
    }
  }
  async _processMessage(raw) {
    const data = await messageData(raw); let message, payload = new Uint8Array(), framing;
    if (typeof data === 'string') { try { message = JSON.parse(data); } catch (e) { throw new Error('Invalid VM Service JSON: ' + e.message); } }
    else { const frame = parseVmServiceBinaryMessage(data); message = frame.metadata; payload = frame.payload; framing = frame.framing; }
    if (message?.method === 'streamNotify') {
      const params = message.params ?? {}, info = { streamId: params.streamId, event: params.event ?? {}, payload, framing, message };
      for (const fn of [...(this.streamListeners.get(info.streamId) ?? [])]) fn(info);
      return;
    }
    if (message?.id == null) return;
    const id = String(message.id), pending = this.pending.get(id); if (!pending) return;
    this.pending.delete(id); clearTimeout(pending.timer);
    if (message.error) { pending.reject(new VmServiceRpcError(pending.method, message.error, id)); return; }
    let result = message.result;
    if (result && typeof result === 'object' && result.error && !result.type) { pending.reject(new VmServiceRpcError(pending.method, result.error, id)); return; }
    if (result && typeof result === 'object' && Object.hasOwn(result, 'result') && Object.keys(result).length <= 3 && !result.type) result = result.result;
    pending.resolve(result);
  }
  onStream(streamId, fn) {
    let set = this.streamListeners.get(streamId); if (!set) this.streamListeners.set(streamId, set = new Set()); set.add(fn);
    return () => { set.delete(fn); if (!set.size) this.streamListeners.delete(streamId); };
  }
  async inventory() {
    const vm = await this.rpc('getVM'), refs = vmIsolates(vm), errors = [];
    const isolates = await Promise.all(refs.map(async (ref) => {
      const isolateId = objId(ref);
      try { return { ref, isolate: await this.rpc('getIsolate', { isolateId }), ok: true }; }
      catch (e) { const error = errorRecord(e); errors.push({ isolateId, error }); return { ref, ok: false, error }; }
    }));
    let processMemory;
    try { processMemory = await this.rpc('getProcessMemoryUsage'); }
    catch (e) { processMemory = { error: errorRecord(e) }; errors.push({ method: 'getProcessMemoryUsage', error: processMemory.error }); }
    const result = { ok: errors.length === 0, capturedAt: new Date().toISOString(), vm, isolates, processMemory, errors, outputDir: this.outputDir };
    result.file = await this._save('inventory-' + stamp() + '.json', result); return result;
  }
  async evaluate({ isolateId, libraryUri, targetId, expression } = {}) {
    if (!isolateId || !expression) throw new Error('evaluate requires isolateId and expression');
    if (!!libraryUri === !!targetId) throw new Error('Provide exactly one of libraryUri or targetId');
    let resolvedTargetId = targetId, isolate;
    if (libraryUri) {
      isolate = await this.rpc('getIsolate', { isolateId });
      const libs = Array.isArray(isolate?.libraries) ? isolate.libraries : [], match = libs.find((x) => x?.uri === libraryUri);
      if (!match?.id) throw new Error('Library URI not found: ' + libraryUri + (libs.length ? '; getIsolate returned ' + libs.length + ' libraries' : ''));
      resolvedTargetId = match.id;
    }
    let value, error;
    try { value = await this.rpc('evaluate', { isolateId, targetId: resolvedTargetId, expression }); }
    catch (e) { error = errorRecord(e); }
    const result = { ok: !error && value?.type !== 'ErrorRef', capturedAt: new Date().toISOString(), isolateId, ...(libraryUri ? { libraryUri } : {}), targetId: resolvedTargetId, expression, ...(isolate ? { isolate: { id: isolate.id, name: isolate.name } } : {}), ...(value !== undefined ? { value } : {}), ...(error ? { error } : {}) };
    result.file = await this._save('evaluate-' + safeName(isolateId) + '-' + stamp() + '.json', result); return result;
  }
  async sample({ isolateId, pid, gc = false } = {}) {
    if (typeof gc !== 'boolean') throw new Error('gc must be boolean');
    const vm = await this.rpc('getVM'), refs = vmIsolates(vm).filter((r) => !isolateId || objId(r) === isolateId);
    if (isolateId && !refs.length) throw new Error('isolateId not found: ' + isolateId);
    const errors = [];
    const isolates = await Promise.all(refs.map(async (ref) => {
      const id = objId(ref), one = { id, name: ref.name ?? '', isSystemIsolate: ref.isSystemIsolate === true };
      const [memory, profile] = await Promise.allSettled([
        this.rpc('getMemoryUsage', { isolateId: id }),
        this.rpc('getAllocationProfile', { isolateId: id, ...(gc ? { gc: true } : {}) }),
      ]);
      if (memory.status === 'fulfilled') one.memory = memory.value; else { one.memoryError = errorRecord(memory.reason); errors.push({ isolateId: id, method: 'getMemoryUsage', error: one.memoryError }); }
      if (profile.status === 'fulfilled') one.allocationProfile = profile.value; else { one.allocationProfileError = errorRecord(profile.reason); errors.push({ isolateId: id, method: 'getAllocationProfile', error: one.allocationProfileError }); }
      one.file = await this._save('sample-' + safeName(id) + '-' + stamp() + '.json', one); return one;
    }));
    let processMemory;
    try { processMemory = await this.rpc('getProcessMemoryUsage'); }
    catch (e) { processMemory = { error: errorRecord(e) }; errors.push({ method: 'getProcessMemoryUsage', error: processMemory.error }); }
    const processMemoryFile = await this._save('process-memory-' + stamp() + '.json', processMemory);
    const proc = await this._sampleProc(pid ?? vm?.pid); errors.push(...proc.errors);
    const result = { ok: errors.length === 0, capturedAt: new Date().toISOString(), vmPid: vm?.pid ?? null, requestedPid: pid ?? null, gcRequested: gc, gcNote: gc ? 'VM Service attempts GC; it is not guaranteed.' : 'No GC was requested.', isolates, processMemory, processMemoryFile, proc, errors, outputDir: this.outputDir };
    result.file = await this._save('sample-manifest-' + stamp() + '.json', result); return result;
  }
  async _sampleProc(pid) {
    const n = Number(pid); if (!Number.isSafeInteger(n) || n <= 0) throw new Error('PID must be a positive safe integer');
    const errors = [], files = {};
    for (const name of ['status', 'smaps_rollup', 'smaps']) {
      const source = '/proc/' + n + '/' + name, destination = path.join(this.outputDir, 'proc-' + n + '-' + name + '.txt');
      try { await mkdir(this.outputDir, { recursive: true }); await pipeline(createReadStream(source), createWriteStream(destination)); files[name] = { path: destination, bytes: (await stat(destination)).size }; }
      catch (e) { const failure = { source, destination, error: errorRecord(e) }; errors.push(failure); await this._append('proc-errors.jsonl', failure); }
    }
    return { pid: n, files, errors };
  }
  async snapshot({ isolateId, outputFile, gzip, timeoutMs = 15 * 60_000, firstChunkTimeoutMs = 30_000, quietMs = 2_000, maxQueuedBytes = 128 * 1024 * 1024 } = {}) {
    if (!isolateId) throw new Error('snapshot requires isolateId');
    const defaultName = 'heap-' + safeName(isolateId) + '-' + stamp() + (gzip === false ? '.snapshot' : '.snapshot.gz');
    const requested = path.resolve(outputFile ?? path.join(this.outputDir, defaultName));
    const compressed = gzip ?? requested.endsWith('.gz');
    let outputPath = compressed && !requested.endsWith('.gz') ? requested + '.gz' : requested;
    if (!compressed && outputPath.endsWith('.gz')) outputPath = outputPath.slice(0, -3);
    await mkdir(path.dirname(outputPath), { recursive: true });
    const queue = new AsyncChunkQueue(maxQueuedBytes), source = Readable.from(queue), file = createWriteStream(outputPath);
    const transform = compressed ? createGzip({ level: 6 }) : new PassThrough();
    const pipePromise = pipeline(source, transform, file);
    const state = { chunks: 0, bytes: 0, framing: new Set(), firstChunkAt: null, lastChunkAt: null };
    let settled = false, requestReturned = false, quietTimer, firstTimer, totalTimer, settle;
    const completion = new Promise((resolve, reject) => { settle = { resolve, reject }; });
    completion.catch(() => {});
    const clearTimers = () => { clearTimeout(quietTimer); clearTimeout(firstTimer); clearTimeout(totalTimer); };
    const fail = (e) => { if (settled) return; settled = true; clearTimers(); queue.fail(e); settle.reject(e); };
    const end = () => { if (settled) return; settled = true; clearTimers(); queue.close(); settle.resolve(); };
    const armQuiet = () => { clearTimeout(quietTimer); if (requestReturned && state.bytes) quietTimer = setTimeout(end, quietMs); };
    pipePromise.catch(fail);
    const unsubscribe = this.onStream(HEAP_SNAPSHOT_STREAM, (info) => {
      if (info.error) { fail(info.error); return; }
      if (info.streamId !== HEAP_SNAPSHOT_STREAM || !info.payload?.byteLength) return;
      if (!state.firstChunkAt) { state.firstChunkAt = new Date().toISOString(); clearTimeout(firstTimer); }
      state.chunks += 1; state.bytes += info.payload.byteLength; state.lastChunkAt = new Date().toISOString(); if (info.framing) state.framing.add(info.framing);
      queue.push(info.payload); if (queue.failure) { fail(queue.failure); return; } armQuiet();
    });
    firstTimer = setTimeout(() => fail(new Error('No HeapSnapshot chunk within ' + firstChunkTimeoutMs + ' ms')), firstChunkTimeoutMs);
    totalTimer = setTimeout(() => fail(new Error('HeapSnapshot timeout after ' + timeoutMs + ' ms')), timeoutMs);
    let listenResult, requestResult, operationError, cancelError;
    try {
      listenResult = await this.rpc('streamListen', { streamId: HEAP_SNAPSHOT_STREAM });
      requestResult = await this.rpc('requestHeapSnapshot', { isolateId });
      requestReturned = true; armQuiet(); await completion; await pipePromise;
      if (!state.bytes) throw new Error('requestHeapSnapshot returned but no binary graph bytes arrived');
    } catch (e) {
      operationError = e; queue.fail(e); try { await pipePromise; } catch {}
    } finally {
      unsubscribe(); clearTimers();
      try { await this.rpc('streamCancel', { streamId: HEAP_SNAPSHOT_STREAM }); }
      catch (e) { cancelError = errorRecord(e); }
    }
    const info = await stat(outputPath).catch(() => null);
    const result = { ok: !operationError && !cancelError && state.bytes > 0, capturedAt: new Date().toISOString(), isolateId, outputFile: outputPath, compressed, bytesReceived: state.bytes, bytesOnDisk: info?.size ?? 0, chunkCount: state.chunks, framing: [...state.framing], listenResult, requestResult, completion: 'quiet-period', quietMs, firstChunkAt: state.firstChunkAt, lastChunkAt: state.lastChunkAt, ...(operationError ? { error: errorRecord(operationError) } : {}), ...(cancelError ? { streamCancelError: cancelError } : {}) };
    result.file = await this._save('snapshot-manifest-' + safeName(isolateId) + '-' + stamp() + '.json', result);
    if (operationError) throw Object.assign(new Error('HeapSnapshot failed: ' + (operationError.message ?? String(operationError))), { result, cause: operationError });
    return result;
  }
  async retaining({ isolateId, targetId, limit = 30 } = {}) {
    if (!isolateId || !targetId) throw new Error('retaining requires isolateId and targetId');
    const n = Number(limit); if (!Number.isSafeInteger(n) || n <= 0) throw new Error('limit must be a positive integer');
    let value, error; try { value = await this.rpc('getRetainingPath', { isolateId, targetId, limit: n }); } catch (e) { error = errorRecord(e); }
    const result = { ok: !error, capturedAt: new Date().toISOString(), isolateId, targetId, limit: n, ...(value !== undefined ? { value } : {}), ...(error ? { error } : {}) };
    result.file = await this._save('retaining-' + safeName(isolateId) + '-' + stamp() + '.json', result); return result;
  }
  async trace({ isolateId, classId, enable } = {}) {
    if (!isolateId || !classId) throw new Error('trace requires isolateId and classId');
    if (typeof enable !== 'boolean') throw new Error('trace requires enable: true or false');
    let value, error; try { value = await this.rpc('setTraceClassAllocation', { isolateId, classId, enable }); } catch (e) { error = errorRecord(e); }
    const result = { ok: !error, capturedAt: new Date().toISOString(), isolateId, classId, enable, ...(value !== undefined ? { value } : {}), ...(error ? { error } : {}) };
    result.file = await this._save('trace-' + safeName(isolateId) + '-' + stamp() + '.json', result); return result;
  }
  async close() {
    if (this.closed) return;
    this.socket.removeEventListener('message', this.onMessage); this.socket.removeEventListener('error', this.onError); this.socket.removeEventListener('close', this.onClose);
    this.closed = true;
    for (const [id, p] of this.pending) { clearTimeout(p.timer); p.reject(new Error('VM Service probe closed')); this.pending.delete(id); }
    try { if (this.socket.readyState === globalThis.WebSocket.OPEN || this.socket.readyState === globalThis.WebSocket.CONNECTING) this.socket.close(1000, 'probe complete'); } catch {}
    await this.writeChain;
  }
}

export async function connectVmService(uri, options = {}) {
  if (!uri) throw new Error('connectVmService requires a URI');
  return VmServiceProbe.connect(uri, options);
}

function parseArgs(argv) {
  const values = {}, flags = new Set(), positional = [], bools = new Set(['help', 'gc', 'enable', 'disable', 'raw']);
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i];
    if (!token.startsWith('--')) { positional.push(token); continue; }
    const eq = token.indexOf('='), name = eq < 0 ? token : token.slice(0, eq), key = name.slice(2);
    if (bools.has(key)) { if (eq < 0) flags.add(key); else values[key] = token.slice(eq + 1) !== 'false'; continue; }
    const value = eq < 0 ? argv[++i] : token.slice(eq + 1);
    if (value == null || String(value).startsWith('--')) throw new Error('Missing value for ' + name);
    values[key === 'expr' ? 'expression' : key] = value;
  }
  return { values, flags, positional };
}
function stdoutSafe(value, depth = 0) {
  if (depth > 7) return '[nested omitted; see JSON file]';
  if (Array.isArray(value)) return value.length <= 40 ? value.map((v) => stdoutSafe(v, depth + 1)) : [...value.slice(0, 30).map((v) => stdoutSafe(v, depth + 1)), '[omitted ' + (value.length - 30) + ' items; see JSON file]'];
  if (value && typeof value === 'object') { const entries = Object.entries(value), out = {}; for (const [k, v] of entries.slice(0, 100)) out[k] = stdoutSafe(v, depth + 1); if (entries.length > 100) out.__omittedKeys = entries.length - 100; return out; }
  return typeof value === 'string' && value.length > 4000 ? value.slice(0, 4000) + '…[truncated; see JSON file]' : value;
}
const HELP = [
  'Usage: node memory_vm_probe.mjs (--uri URI | --log FILE) COMMAND [options]', '',
  'Commands:',
  '  inventory                 VM/isolate inventory and process memory',
  '  eval                      --isolate ID (--library URI | --target OBJECT_ID) --expression EXPR',
  '  sample                    optional --isolate ID --pid PID --gc (GC is opt-in)',
  '  snapshot                  --isolate ID [--output FILE] [--raw] [--quiet-ms N]',
  '  retaining                 --isolate ID --target OBJECT_ID [--limit N]',
  '  trace                     --isolate ID --class-id CLASS_ID (--enable | --disable)',
  '', 'Common: --output-dir DIR (default ./memory-vm-probe-output), --timeout-ms N',
  'Snapshot defaults to gzip. Decompress .snapshot.gz to obtain HeapSnapshotGraph.',
  'Completion uses a quiet-period heuristic because the protocol has no final chunk marker.', ''
].join('\n');

export async function runCli(argv = process.argv.slice(2)) {
  let probe;
  try {
    const { values, flags, positional } = parseArgs(argv);
    if (flags.has('help') || positional.length === 0) { process.stdout.write(HELP); return 0; }
    const command = positional[0], uri = await discoverVmServiceUri({ uri: values.uri, logPath: values.log });
    probe = await connectVmService(uri, { outputDir: values['output-dir'] ? path.resolve(values['output-dir']) : DEFAULT_OUTPUT_DIR, rpcTimeoutMs: values['timeout-ms'] ? Number(values['timeout-ms']) : DEFAULT_RPC_TIMEOUT_MS });
    const isolateId = values.isolate; let result;
    if (command === 'inventory') result = await probe.inventory();
    else if (command === 'eval') result = await probe.evaluate({ isolateId, libraryUri: values.library, targetId: values.target, expression: values.expression });
    else if (command === 'sample') result = await probe.sample({ isolateId, pid: values.pid == null ? undefined : Number(values.pid), gc: flags.has('gc') });
    else if (command === 'snapshot') result = await probe.snapshot({ isolateId, outputFile: values.output, gzip: flags.has('raw') ? false : undefined, timeoutMs: values['timeout-ms'] ? Number(values['timeout-ms']) : undefined, quietMs: values['quiet-ms'] ? Number(values['quiet-ms']) : undefined });
    else if (command === 'retaining') result = await probe.retaining({ isolateId, targetId: values.target, limit: values.limit == null ? undefined : Number(values.limit) });
    else if (command === 'trace') result = await probe.trace({ isolateId, classId: values['class-id'], enable: flags.has('enable') ? true : flags.has('disable') ? false : undefined });
    else throw new Error('Unknown command: ' + command + '\n' + HELP);
    process.stdout.write(JSON.stringify(stdoutSafe(result), null, 2) + '\n'); return result?.ok === false ? 1 : 0;
  } catch (e) {
    process.stderr.write(JSON.stringify({ ok: false, error: errorRecord(e), ...(e?.result ? { result: stdoutSafe(e.result) } : {}) }, null, 2) + '\n');
    if (probe) try { await probe._save('command-failure-' + stamp() + '.json', errorRecord(e)); } catch (saveError) { process.stderr.write('Could not persist error: ' + errorText(saveError) + '\n'); }
    return 1;
  } finally {
    if (probe) try { await probe.close(); } catch (e) { process.stderr.write('WebSocket close failed: ' + errorText(e) + '\n'); }
  }
}
const invoked = process.argv[1] ? pathToFileURL(path.resolve(process.argv[1])).href : null;
if (invoked === import.meta.url) process.exitCode = await runCli();
