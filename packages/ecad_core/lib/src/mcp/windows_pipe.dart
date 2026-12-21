// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ffi';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'local_peer.dart';

final _kernel = DynamicLibrary.open('kernel32.dll');
final _security = DynamicLibrary.open('advapi32.dll');
final _close = _kernel
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _free = _kernel
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('LocalFree');
const _bufferSize = 65536;
const _poll = Duration(milliseconds: 25);
const _nowait = 1;
const _rejectRemote = 8;
const _firstInstance = 0x80000;
const _duplex = 3;

final class _SecurityAttributes extends Struct {
  @Uint32()
  external int size;
  external Pointer<Void> descriptor;
  @Int32()
  external int inherit;
}

void _check(int result) {
  if (result == 0) disconnected();
}

String _sid(int process) => using((arena) {
  final open = _security.lookupFunction<
    Int32 Function(IntPtr, Uint32, Pointer<IntPtr>),
    int Function(int, int, Pointer<IntPtr>)
  >('OpenProcessToken');
  final info = _security.lookupFunction<
    Int32 Function(IntPtr, Uint32, Pointer<Void>, Uint32, Pointer<Uint32>),
    int Function(int, int, Pointer<Void>, int, Pointer<Uint32>)
  >('GetTokenInformation');
  final convert = _security.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Pointer<Utf16>>),
    int Function(Pointer<Void>, Pointer<Pointer<Utf16>>)
  >('ConvertSidToStringSidW');
  final token = arena<IntPtr>();
  _check(open(process, 8, token));
  try {
    final length = arena<Uint32>();
    info(token.value, 1, nullptr, 0, length);
    if (length.value == 0 || length.value > 4096) disconnected();
    final user = arena<Uint8>(length.value);
    _check(info(token.value, 1, user.cast(), length.value, length));
    final sid = arena<Pointer<Utf16>>();
    _check(convert(user.cast<Pointer<Void>>().value, sid));
    try {
      return sid.value.toDartString();
    } finally {
      _free(sid.value.address);
    }
  } finally {
    _close(token.value);
  }
});

final _owner = _sid(
  _kernel.lookupFunction<IntPtr Function(), int Function()>(
    'GetCurrentProcess',
  )(),
);

int _peerPid(int pipe, {required bool server}) => using((arena) {
  final getPid = _kernel.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint32>),
    int Function(int, Pointer<Uint32>)
  >(server ? 'GetNamedPipeClientProcessId' : 'GetNamedPipeServerProcessId');
  final pid = arena<Uint32>();
  if (getPid(pipe, pid) == 0 || pid.value == 0) return 0;
  final open = _kernel.lookupFunction<
    IntPtr Function(Uint32, Int32, Uint32),
    int Function(int, int, int)
  >('OpenProcess');
  final process = open(0x1000, 0, pid.value);
  _check(process);
  try {
    if (_sid(process) != _owner) disconnected();
  } finally {
    _close(process);
  }
  return pid.value;
});

Pointer<Utf16> _path(Arena arena, String name) =>
    '\\\\.\\pipe\\open-ecad-$name'.toNativeUtf16(allocator: arena);

class PipeListener implements LocalListener {
  PipeListener._(this._handle);
  int? _handle;

  static PipeListener bind(String name) => using((arena) {
    final convert = _security.lookupFunction<
      Int32 Function(
        Pointer<Utf16>,
        Uint32,
        Pointer<Pointer<Void>>,
        Pointer<Uint32>,
      ),
      int Function(Pointer<Utf16>, int, Pointer<Pointer<Void>>, Pointer<Uint32>)
    >('ConvertStringSecurityDescriptorToSecurityDescriptorW');
    final create = _kernel.lookupFunction<
      IntPtr Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Pointer<_SecurityAttributes>,
      ),
      int Function(
        Pointer<Utf16>,
        int,
        int,
        int,
        int,
        int,
        int,
        Pointer<_SecurityAttributes>,
      )
    >('CreateNamedPipeW');
    final descriptor = arena<Pointer<Void>>();
    final acl = 'D:P(A;;GA;;;$_owner)'.toNativeUtf16(allocator: arena);
    _check(convert(acl, 1, descriptor, nullptr));
    try {
      final attributes = arena<_SecurityAttributes>();
      attributes.ref
        ..size = sizeOf<_SecurityAttributes>()
        ..descriptor = descriptor.value
        ..inherit = 0;
      final handle = create(
        _path(arena, name),
        _duplex | _firstInstance,
        _nowait | _rejectRemote,
        1,
        _bufferSize,
        _bufferSize,
        0,
        attributes,
      );
      if (handle == -1) disconnected();
      return PipeListener._(handle);
    } finally {
      _free(descriptor.value.address);
    }
  });

  @override
  Future<LocalPeer> accept() async {
    final connect = _kernel.lookupFunction<
      Int32 Function(IntPtr, Pointer<Void>),
      int Function(int, Pointer<Void>)
    >('ConnectNamedPipe');
    // A client can already be connected before ConnectNamedPipe returns.
    while (_handle != null) {
      final handle = _handle!;
      connect(handle, nullptr);
      final pid = _peerPid(handle, server: true);
      if (pid != 0) {
        _handle = null;
        return _Pipe(handle, pid);
      }
      await Future<void>.delayed(_poll);
    }
    disconnected();
  }

  @override
  Future<void> close() async {
    if (_handle case final handle?) _close(handle);
    _handle = null;
  }
}

typedef _CreateFile =
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int);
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
  _CreateFile
>('CreateFileW');

LocalPeer connectPipe(String name, {_CreateFile? createFile}) => using((arena) {
  const securitySqosPresent = 0x00100000;
  const securityIdentification = 0x00010000;
  final handle = (createFile ?? _createFile)(
    _path(arena, name),
    0xc0000000,
    0,
    nullptr,
    3,
    securitySqosPresent | securityIdentification,
    0,
  );
  if (handle == -1) disconnected();
  try {
    final setMode = _kernel.lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>)
    >('SetNamedPipeHandleState');
    final pid = _peerPid(handle, server: false);
    _check(pid);
    _check(setMode(handle, arena<Uint32>()..value = _nowait, nullptr, nullptr));
    return _Pipe(handle, pid);
  } catch (_) {
    _close(handle);
    rethrow;
  }
});

typedef _IoNative =
    Int32 Function(
      IntPtr,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint32>,
      Pointer<Void>,
    );
typedef _Io =
    int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>);
final _read = _kernel.lookupFunction<_IoNative, _Io>('ReadFile');
final _write = _kernel.lookupFunction<_IoNative, _Io>('WriteFile');
final _peek = _kernel.lookupFunction<
  Int32 Function(
    IntPtr,
    Pointer<Void>,
    Uint32,
    Pointer<Uint32>,
    Pointer<Uint32>,
    Pointer<Uint32>,
  ),
  int Function(
    int,
    Pointer<Void>,
    int,
    Pointer<Uint32>,
    Pointer<Uint32>,
    Pointer<Uint32>,
  )
>('PeekNamedPipe');

class _Pipe implements LocalPeer {
  _Pipe(this.handle, this.pid);
  final int handle;
  @override
  final int pid;
  bool _closed = false;

  @override
  Stream<Uint8List> get bytes async* {
    final data = calloc<Uint8>(_bufferSize);
    final count = calloc<Uint32>();
    try {
      while (!_closed &&
          _peek(handle, nullptr, 0, nullptr, count, nullptr) != 0) {
        if (count.value == 0) {
          await Future<void>.delayed(_poll);
          continue;
        }
        _check(
          _read(handle, data, min(count.value, _bufferSize), count, nullptr),
        );
        yield Uint8List.fromList(data.asTypedList(count.value));
      }
    } finally {
      calloc.free(data);
      calloc.free(count);
    }
  }

  @override
  Future<void> send(Uint8List data) async {
    final buffer = calloc<Uint8>(data.length);
    final count = calloc<Uint32>();
    try {
      buffer.asTypedList(data.length).setAll(0, data);
      var offset = 0;
      while (offset < data.length) {
        if (_closed) disconnected();
        _check(
          _write(
            handle,
            buffer + offset,
            min(_bufferSize, data.length - offset),
            count,
            nullptr,
          ),
        );
        offset += count.value;
        if (count.value == 0) await Future<void>.delayed(_poll);
      }
    } finally {
      calloc.free(buffer);
      calloc.free(count);
    }
  }

  @override
  void close() {
    if (!_closed) _close(handle);
    _closed = true;
  }
}
