import 'package:bitcoin_base/bitcoin_base.dart' show CashToken;
import 'package:cupcake/coins/bitcoin_cash/address.dart';
import 'package:cupcake/coins/bitcoin_cash/amount.dart';
import 'package:flutter/material.dart';

/// Symbol and decimals of the tokens that this app knows, by category.
///
/// They are not taken from the request, because the online wallet could give a worthless token the
/// name of a good one or move the decimal point.
const _knownTokens = {
  // Moria USD
  '905c7a59452f4d2bad9a5d4938dd1c3e08aa77148b34d42ec5d5b7e419216e70': ('MUSD', 6),
  // ParyonUSD
  '2469acc5afa4b10cb5b5c04afb89c3a3ffd61c5da9c01e26d00951cae2a02544': ('PUSD', 2),
};

/// What an output with a CashToken holds: the tokens, and the satoshis every output needs.
class BitcoinCashTokenAmount extends BitcoinCashAmount {
  BitcoinCashTokenAmount(super.amount, this.token);

  final CashToken token;

  @override
  String toString() {
    final known = _knownTokens[token.category];
    return [
      if (token.amount > BigInt.zero)
        known == null ? '${token.amount} units' : '${_decimal(token.amount, known.$2)} ${known.$1}',
      if (token.hasNFT) known == null ? '1 NFT' : '1 ${known.$1} NFT',
      '${super.toString()} BCH',
    ].join('\n');
  }

  static String _decimal(final BigInt amount, final int decimals) {
    final digits = '$amount'.padLeft(decimals + 1, '0');
    final point = digits.length - decimals;
    return '${digits.substring(0, point)}.${digits.substring(point)}';
  }
}

/// The address of an output with a CashToken, and which token it is when only the user can know.
class BitcoinCashTokenAddress extends BitcoinCashAddress {
  BitcoinCashTokenAddress(super.label, super.address, this.token);

  final CashToken token;

  @override
  TextSpan get formatted {
    final commitment = token.commitmentInHex;
    return TextSpan(
      children: [
        super.formatted,
        if (!_knownTokens.containsKey(token.category))
          TextSpan(text: '\nUnknown token ${token.category}'),
        if (token.hasNFT)
          TextSpan(text: '\nNFT (${token.capability}) ${commitment ?? 'without data'}'),
      ],
    );
  }
}
