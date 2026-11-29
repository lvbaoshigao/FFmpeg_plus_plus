import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:ffmpegpp_gui/services/system_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('MEMORYSTATUSEX includes the full 64-byte native structure', () {
    expect(sizeOf<WindowsMemoryStatusEx>(), 64);
  });

  test(
    'MEMORYSTATUSEX reads the documented native field offsets and widths',
    () {
      final memory = calloc<WindowsMemoryStatusEx>();
      addTearDown(() => calloc.free(memory));
      final bytes = ByteData.sublistView(
        memory.cast<Uint8>().asTypedList(sizeOf<WindowsMemoryStatusEx>()),
      );
      // Canonical Win32 layout: two DWORDs followed by seven DWORDLONGs.
      // The high bits detect truncated fields, even on non-Windows test hosts.
      bytes
        ..setUint32(0, 0xfedcba98, Endian.little)
        ..setUint32(4, 0x87654321, Endian.little)
        ..setUint64(8, 0x100000001, Endian.little)
        ..setUint64(16, 0x200000002, Endian.little)
        ..setUint64(24, 0x300000003, Endian.little)
        ..setUint64(32, 0x400000004, Endian.little)
        ..setUint64(40, 0x500000005, Endian.little)
        ..setUint64(48, 0x600000006, Endian.little)
        ..setUint64(56, 0x700000007, Endian.little);

      final status = memory.ref;
      expect(status.dwLength, 0xfedcba98);
      expect(status.dwMemoryLoad, 0x87654321);
      expect(status.ullTotalPhys, 0x100000001);
      expect(status.ullAvailPhys, 0x200000002);
      expect(status.ullTotalPageFile, 0x300000003);
      expect(status.ullAvailPageFile, 0x400000004);
      expect(status.ullTotalVirtual, 0x500000005);
      expect(status.ullAvailVirtual, 0x600000006);
      expect(status.ullAvailExtendedVirtual, 0x700000007);

      status.dwLength = sizeOf<WindowsMemoryStatusEx>();
      expect(bytes.getUint32(0, Endian.little), 64);
      expect(bytes.getUint32(4, Endian.little), 0x87654321);
    },
  );

  test('GlobalMemoryStatusEx accepts the layout on Windows', () {
    final read = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(Pointer<WindowsMemoryStatusEx>),
          int Function(Pointer<WindowsMemoryStatusEx>)
        >('GlobalMemoryStatusEx');
    final memory = calloc<WindowsMemoryStatusEx>();
    addTearDown(() => calloc.free(memory));
    memory.ref.dwLength = sizeOf<WindowsMemoryStatusEx>();

    expect(read(memory), isNot(0));
    expect(memory.ref.ullTotalPhys, greaterThan(0));
    expect(memory.ref.dwMemoryLoad, inInclusiveRange(0, 100));
  }, skip: !Platform.isWindows);
}
