// Usage: node collect_editor_allocation.mjs http://127.0.0.1:PORT/TOKEN/
// Run only after linux_audio_editor_smoke reports AUDIO_EDITOR_READY_FOR_GC.
const base = new URL(process.argv[2]);
let requestId = 0;
async function rpc(method, params = {}) {
  const url = new URL(method, base);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, value);
  const response = await fetch(url, {
    headers: { 'X-Dart-VM-Service-Request-Id': String(++requestId) },
  });
  const body = await response.json();
  if (body.error) throw new Error(JSON.stringify(body.error));
  return body.result;
}
const vm = await rpc('getVM');
const isolate = vm.isolates.find((value) => value.name === 'main') ?? vm.isolates[0];
if (!isolate) throw new Error('No isolate');
const profile = await rpc('getAllocationProfile', { isolateId: isolate.id, gc: 'true' });
const names = new Set([
  '_ExtractAudioStepEditorState', 'AudioPreviewSession', '_PreviewRun',
  'TextEditingController', 'EditableTextState', 'DetachableAudioTextCallback',
]);
const classes = profile.members.filter((entry) => names.has(entry.class.name));
for (const name of ['_ExtractAudioStepEditorState', 'AudioPreviewSession', '_PreviewRun']) {
  if (!classes.some((entry) => entry.class.name === name)) {
    throw new Error('Allocation profile did not report required class: ' + name);
  }
}
console.log(JSON.stringify({
  vmVersion: vm.version,
  isolate: { id: isolate.id, name: isolate.name },
  memoryUsage: profile.memoryUsage,
  classes: classes.map((entry) => ({
    name: entry.class.name, id: entry.class.id,
    instancesCurrent: entry.instancesCurrent, bytesCurrent: entry.bytesCurrent,
    accumulatedSize: entry.accumulatedSize, instancesAccumulated: entry.instancesAccumulated,
  })),
}, null, 2));
if (classes.some((entry) => ['_ExtractAudioStepEditorState', 'AudioPreviewSession', '_PreviewRun'].includes(entry.class.name) && entry.instancesCurrent !== 0)) {
  process.exitCode = 1;
}
