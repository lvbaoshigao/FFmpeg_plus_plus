import 'package:file_picker/file_picker.dart';

import 'file_picker_gate.dart';

/// Picks a filesystem directory for the local FFmpeg process.
///
/// Keep the filesystem-path API supported by file_picker 13.x. Android directory
/// URI APIs require SAF grant handling in the native backend before their results
/// can be passed to the local FFmpeg process.
Future<String?> pickLocalDirectory() {
  // Keep the path API until the native backend supports directory URI grants.
  // ignore: deprecated_member_use
  return FilePickerGate.run<String?>(() => FilePicker.getDirectoryPath());
}
