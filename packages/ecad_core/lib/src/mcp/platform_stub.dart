// SPDX-License-Identifier: GPL-3.0-or-later
import 'local_peer.dart';

bool get supported => false;
Future<LocalListener> listen(String name) => disconnected();
Future<LocalPeer> connect(String name) => disconnected();
