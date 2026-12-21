// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'export_images.dart';

Future<PrintBitmap> loadPrintBitmap(String data) =>
    computeLocalized(PrintBitmap.new, data);
