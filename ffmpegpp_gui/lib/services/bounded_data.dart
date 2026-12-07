import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A size failure is distinct from malformed text and ordinary I/O failures.
class BoundedDataLimitException extends FormatException {
  const BoundedDataLimitException() : super('Data exceeds the memory size limit.');
}

/// Checks metadata before allocation and counts actual chunks as well, since a
/// file can grow (or be replaced) between stat and openRead.
Future<Uint8List> readBoundedBytes(File file, {required int maxBytes}) async {
  if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
  if (await file.length() > maxBytes) {
    throw const BoundedDataLimitException();
  }
  return readBoundedStream(file.openRead(), maxBytes: maxBytes);
}

Future<Uint8List> readBoundedStream(
  Stream<List<int>> stream, {
  required int maxBytes,
}) async {
  if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (chunk.length > maxBytes - bytes.length) {
      throw const BoundedDataLimitException();
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Future<String> readBoundedText(File file, {required int maxBytes}) async =>
    utf8.decode(await readBoundedBytes(file, maxBytes: maxBytes));

/// Bound serialized snapshots before they enter asynchronous write queues.
/// Chunked conversion avoids constructing an unlimited intermediate JSON string.
String encodeBoundedJson(Object? value, {required int maxBytes, String? indent}) {
  if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
  final output = _BoundedJsonSink(maxBytes);
  final jsonEncoder = indent == null ? const JsonEncoder() : JsonEncoder.withIndent(indent);
  final encoder = jsonEncoder.fuse(utf8.encoder).startChunkedConversion(output);
  encoder.add(value);
  encoder.close();
  return utf8.decode(output.bytes.takeBytes());
}

class _BoundedJsonSink implements Sink<List<int>> {
  _BoundedJsonSink(this.limit);
  final int limit;
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> chunk) {
    if (chunk.length > limit - bytes.length) {
      throw const BoundedDataLimitException();
    }
    // Converter buffers may be reused by the producer. Keep an owned snapshot.
    bytes.add(Uint8List.fromList(chunk));
  }
  @override
  void close() {}
}
