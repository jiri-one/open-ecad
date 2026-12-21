// SPDX-License-Identifier: GPL-3.0-or-later
part of '../project_file_lock.dart';

final _libc = DynamicLibrary.process();
final _open = _libc.lookupFunction<
  Int32 Function(Pointer<Utf8>, Int32, VarArgs<(Uint32,)>),
  int Function(Pointer<Utf8>, int, int)
>('open');
final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
  'close',
);
final _fcntl = _libc.lookupFunction<
  Int32 Function(Int32, Int32, VarArgs<(Pointer<Int16>,)>),
  int Function(int, int, Pointer<Int16>)
>('fcntl');
final _errno = _libc
    .lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
      Platform.isMacOS ? '__error' : '__errno_location',
      isLeaf: true,
    );
final _suffix = Abi.current() == Abi.macosX64 ? r'$INODE64' : '';
final _fstat = _libc.lookupFunction<
  Int32 Function(Int32, Pointer<Uint64>),
  int Function(int, Pointer<Uint64>)
>('fstat$_suffix');
final _lstat = _libc.lookupFunction<
  Int32 Function(Pointer<Utf8>, Pointer<Uint64>),
  int Function(Pointer<Utf8>, Pointer<Uint64>)
>('lstat$_suffix');

bool _sameFile(String path, int fd, Arena arena) {
  // On 64-bit Linux and Darwin stat starts with the device and inode.
  // Darwin packs mode and link count beside the 32-bit device number.
  final opened = arena<Uint64>(32), named = arena<Uint64>(32);
  if (_fstat(fd, opened) != 0) throw const FileSystemException();
  if (_lstat(path.toNativeUtf8(allocator: arena), named) != 0) return false;
  final mask = Platform.isMacOS ? 0xffffffff : -1;
  return (opened[0] & mask) == (named[0] & mask) && opened[1] == named[1];
}

int? _openPosix(String path) => using((arena) {
  if (sizeOf<IntPtr>() != 8 || (!Platform.isMacOS && !Platform.isLinux)) {
    throw _unavailable;
  }
  final mac = Platform.isMacOS;
  final noFollow =
      mac
          ? 0x100
          : Abi.current() == Abi.linuxArm64
          ? 0x8000
          : 0x20000;
  final create = mac ? 0x200 : 0x40;
  final nonBlocking = mac ? 4 : 0x800;
  final closeOnExec = mac ? 0x1000000 : 0x80000;
  const readWrite = 2, ownerOnly = 0x180;
  final fd = _open(
    path.toNativeUtf8(allocator: arena),
    readWrite | create | noFollow | nonBlocking | closeOnExec,
    ownerOnly,
  );
  if (fd < 0) throw _unavailable;
  var acquired = false;
  try {
    // OFD locks also serialize isolates and survive closes of unrelated descriptors.
    final setLock = mac ? 90 : 37;
    final writeLock = mac ? 3 : 1;
    final typeOffset = mac ? 20 : 0;
    final lock = arena<Int16>(16);
    lock[typeOffset ~/ sizeOf<Int16>()] = writeLock;
    final errno = _errno;
    if (_fcntl(fd, setLock, lock) != 0) {
      final code = errno().value;
      if (code == 13 || code == (mac ? 35 : 11)) return null;
      throw _unavailable;
    }
    // A preceding owner can unlink this inode between our open and lock.
    if (!_sameFile(path, fd, arena)) return null;
    final stat = FileStat.statSync(path);
    if (stat.type != FileSystemEntityType.file || stat.size != 0) {
      throw _unavailable;
    }
    acquired = true;
    return fd;
  } finally {
    if (!acquired) _close(fd);
  }
});

void _closePosix(String path, int fd) {
  try {
    // Unlink while still holding the lock so a successor cannot lose its name.
    if (using((arena) => _sameFile(path, fd, arena))) File(path).deleteSync();
  } on FileSystemException {
    // An abandoned lock file can be reused by the next writer.
  } finally {
    _close(fd);
  }
}
