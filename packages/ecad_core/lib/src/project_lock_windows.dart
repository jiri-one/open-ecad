// SPDX-License-Identifier: GPL-3.0-or-later
part of '../project_file_lock.dart';

final _kernel = DynamicLibrary.open('kernel32.dll');
final _createFile = _kernel.lookupFunction<
  IntPtr Function(
    Pointer<Utf16>,
    Uint32,
    Uint32,
    Pointer<Void>,
    Uint32,
    Uint32,
    IntPtr,
  ),
  int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
>('CreateFileW');
final _closeHandle = _kernel
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _lastError = _kernel.lookupFunction<Uint32 Function(), int Function()>(
  'GetLastError',
  isLeaf: true,
);

final class _FileInformation extends Struct {
  @Uint32()
  external int attributes;
  @Array(6)
  external Array<Uint32> timestamps;
  @Uint32()
  external int volume;
  @Uint32()
  external int sizeHigh;
  @Uint32()
  external int sizeLow;
  @Uint32()
  external int links;
  @Uint32()
  external int indexHigh;
  @Uint32()
  external int indexLow;
}

final _fileInfo = _kernel.lookupFunction<
  Int32 Function(IntPtr, Pointer<_FileInformation>),
  int Function(int, Pointer<_FileInformation>)
>('GetFileInformationByHandle');
final _setFileInfo = _kernel.lookupFunction<
  Int32 Function(IntPtr, Uint32, Pointer<Uint8>, Uint32),
  int Function(int, int, Pointer<Uint8>, int)
>('SetFileInformationByHandle');

int? _openWindows(String path) => using((arena) {
  final name = path.toNativeUtf16(allocator: arena);
  const writeAndDelete = 0x40010000, readAttributes = 0x80;
  const shareRead = 1, shareAll = 7;
  const openAlways = 4, openExisting = 3, openReparsePoint = 0x200000;
  final lastError = _lastError;
  // Denying delete sharing pins the name until this handle closes.
  final handle = _createFile(
    name,
    writeAndDelete | readAttributes,
    shareRead,
    nullptr,
    openAlways,
    openReparsePoint,
    0,
  );
  if (handle == -1) {
    final code = lastError();
    if (code == 32 || code == 33) return null;
    throw _unavailable;
  }
  var acquired = false;
  try {
    final opened = arena<_FileInformation>(), named = arena<_FileInformation>();
    const reparsePoint = 0x400;
    if (_fileInfo(handle, opened) == 0 ||
        opened.ref.attributes & reparsePoint != 0 ||
        opened.ref.sizeHigh != 0 ||
        opened.ref.sizeLow != 0) {
      throw _unavailable;
    }
    final check = _createFile(
      name,
      readAttributes,
      shareAll,
      nullptr,
      openExisting,
      openReparsePoint,
      0,
    );
    if (check == -1) throw _unavailable;
    try {
      if (_fileInfo(check, named) == 0) throw _unavailable;
      if (opened.ref.volume != named.ref.volume ||
          opened.ref.indexHigh != named.ref.indexHigh ||
          opened.ref.indexLow != named.ref.indexLow) {
        return null;
      }
    } finally {
      _closeHandle(check);
    }
    acquired = true;
    return handle;
  } finally {
    if (!acquired) _closeHandle(handle);
  }
});

void _closeWindows(int handle) {
  try {
    using((arena) {
      const fileDispositionInfo = 4;
      final remove = arena<Uint8>()..value = 1;
      _setFileInfo(handle, fileDispositionInfo, remove, sizeOf<Uint8>());
    });
  } finally {
    _closeHandle(handle);
  }
}
