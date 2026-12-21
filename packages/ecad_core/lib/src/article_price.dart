// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

final class ArticlePrice {
  factory ArticlePrice({required String amount, required String currency}) {
    if (!RegExp(r'^[0-9]{1,12}(\.[0-9]{1,6})?$').hasMatch(amount) ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw const EcadException(Msg.invalidArticlePrice, code: 'invalid_price');
    }
    final parts = amount.split('.');
    final fraction = parts.length == 1 ? '' : parts.last;
    return ArticlePrice._(
      BigInt.parse(parts.first + fraction.padRight(6, '0')),
      currency,
    );
  }

  ArticlePrice._(this._micros, this.currency);

  final BigInt _micros;
  final String currency;

  String get amount => formatCost(_micros * _thousand);

  // A millimetre at a six-decimal price per metre needs nine decimal places.
  static final _thousand = BigInt.from(1000);
  BigInt costInBillionths(QuantityUnit unit, int baseUnits) =>
      _micros *
      BigInt.from(baseUnits) *
      (unit == QuantityUnit.piece ? _thousand : BigInt.one);

  static String formatCost(BigInt value) {
    final digits = value.toString().padLeft(10, '0');
    final n = digits.length - 9;
    final fraction = digits.substring(n).replaceFirst(RegExp(r'0+$'), '');
    return '${digits.substring(0, n)}.${fraction.padRight(2, '0')}';
  }

  Map<String, Object?> toJson() => {'amount': amount, 'currency': currency};

  factory ArticlePrice.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaArticlePrice,
      allowed: const {'amount', 'currency'},
    );
    return ArticlePrice(
      amount: jsonString(map, 'amount', max: 19),
      currency: jsonString(map, 'currency', max: 3),
    );
  }
}
